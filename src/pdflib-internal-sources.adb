with Ada.Directories;
with Ada.IO_Exceptions;
with Ada.Unchecked_Deallocation;
with Pdflib.Internal.Checked_Arithmetic;
with Pdflib.Internal.File_Audit;

package body Pdflib.Internal.Sources is

   package Stream_IO renames Ada.Streams.Stream_IO;
   use type Stream_IO.Count;
   use type Ada.Directories.File_Size;
   use type Ada.Streams.Stream_Element_Offset;

   procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);

   protected body Semaphore is
      entry Seize when not Busy is
      begin
         Busy := True;
      end Seize;

      procedure Release is
      begin
         Busy := False;
      end Release;
   end Semaphore;

   procedure Open_File (Item : in out Source; Path : String; Max_Bytes : Byte_Count; Result : out Status) is
      Size : Stream_IO.Count;
   begin
      File_Audit.Record_Open (Path);
      begin
         --  encoding=utf8: the name is UTF-8 on every platform (Windows wide API).
         Stream_IO.Open (Item.File, Stream_IO.In_File, Path, Form => "shared=no,encoding=utf8");
      exception
         when Ada.IO_Exceptions.Name_Error | Ada.IO_Exceptions.Use_Error | Ada.IO_Exceptions.Device_Error =>
            Result := IO_Error;
            return;
      end;
      begin
         Size := Stream_IO.Size (Item.File);
      exception
         when Ada.IO_Exceptions.Use_Error | Ada.IO_Exceptions.Device_Error =>
            Stream_IO.Close (Item.File);
            Result := IO_Error;
            return;
      end;
      if Size > Stream_IO.Count (Max_Bytes) then
         Stream_IO.Close (Item.File);
         Result := Resource_Limit_Exceeded;
         return;
      end if;
      Item.Size := Byte_Count (Size);
      Item.Path := Ada.Strings.Unbounded.To_Unbounded_String (Path);
      Item.Kind := File_Kind;
      Item.Reads := 0;
      Result := Success;
   end Open_File;

   procedure Open_Memory
     (Item      : in out Source;
      Data      : Byte_Array;
      Account   : in out Budgets.Pool;
      Max_Bytes : Byte_Count;
      Result    : out Status)
   is
   begin
      if Byte_Count (Data'Length) > Max_Bytes then
         Result := Resource_Limit_Exceeded;
         return;
      end if;
      Account.Reserve (Byte_Count (Data'Length), Result);
      if Result /= Success then
         return;
      end if;
      Item.Data := new Byte_Array (1 .. Data'Length);
      Item.Data.all := Data;
      Item.Size := Byte_Count (Data'Length);
      Item.Kind := Memory_Kind;
      Item.Reads := 0;
   end Open_Memory;

   procedure Adopt_Memory (Item : in out Source; Data : in out Byte_Array_Access) is
   begin
      Item.Data := Data;
      Data := null;
      Item.Size := Byte_Count (Item.Data'Length);
      Item.Kind := Memory_Kind;
      Item.Reads := 0;
   end Adopt_Memory;

   procedure Borrow_Memory (Item : in out Source; Data : not null Byte_Array_Access) is
   begin
      Item.Data := Data;
      Item.Size := Byte_Count (Data'Length);
      Item.Kind := Borrowed_Kind;
      Item.Reads := 0;
   end Borrow_Memory;

   function Is_Open (Item : Source) return Boolean is (Item.Kind /= Closed);

   function Length (Item : Source) return Byte_Count is (Item.Size);

   procedure Read_At
     (Item   : in out Source;
      Offset : Byte_Count;
      Buffer : out Byte_Array;
      Result : out Status)
   is
   begin
      Buffer := [others => 0];
      if not Checked_Arithmetic.Slice_Within (Offset, Byte_Count (Buffer'Length), Item.Size) then
         Result := Invalid_Argument;
         return;
      end if;
      Item.Reads := (if Item.Reads = Natural'Last then Natural'Last else Item.Reads + 1);
      if Buffer'Length = 0 then
         Result := Success;
         return;
      end if;
      case Item.Kind is
         when Closed =>
            Result := Invalid_State;
         when Memory_Kind | Borrowed_Kind =>
            declare
               First : constant Positive := Item.Data'First + Natural (Offset);
            begin
               Buffer := Item.Data (First .. First + Buffer'Length - 1);
               Result := Success;
            end;
         when File_Kind =>
            Item.Lock.Seize;
            begin
               --  Stream_IO caches the size, so ask the file system.
               if Ada.Directories.Size (Ada.Strings.Unbounded.To_String (Item.Path))
                 /= Ada.Directories.File_Size (Item.Size)
               then
                  Item.Lock.Release;
                  Result := IO_Error;
                  return;
               end if;
               Stream_IO.Set_Index (Item.File, Stream_IO.Positive_Count (Offset + 1));
               declare
                  pragma Compile_Time_Error
                    (Ada.Streams.Stream_Element'Size /= Byte'Size, "a stream element is not a byte");
                  --  Read straight into Buffer: a byte and a stream element have the same representation.
                  Raw  : Ada.Streams.Stream_Element_Array (1 .. Ada.Streams.Stream_Element_Offset (Buffer'Length))
                    with Import, Address => Buffer'Address;
                  Last : Ada.Streams.Stream_Element_Offset;
               begin
                  Stream_IO.Read (Item.File, Raw, Last);
                  Item.Lock.Release;
                  if Last /= Raw'Last then
                     Result := IO_Error;
                     return;
                  end if;
                  Result := Success;
               end;
            exception
               when Ada.IO_Exceptions.Use_Error | Ada.IO_Exceptions.Device_Error | Ada.IO_Exceptions.Name_Error
                  | Ada.IO_Exceptions.End_Error | Ada.IO_Exceptions.Data_Error =>
                  Item.Lock.Release;
                  Result := IO_Error;
            end;
      end case;
   end Read_At;

   procedure Close (Item : in out Source) is
   begin
      case Item.Kind is
         when Closed =>
            null;
         when File_Kind =>
            if Stream_IO.Is_Open (Item.File) then
               Stream_IO.Close (Item.File);
            end if;
         when Memory_Kind =>
            Free (Item.Data);
         when Borrowed_Kind =>
            Item.Data := null;
      end case;
      Item.Kind := Closed;
      Item.Size := 0;
   end Close;

   function Read_Count (Item : Source) return Natural is (Item.Reads);

   overriding procedure Finalize (Item : in out Source) is
   begin
      Close (Item);
   end Finalize;

   function Security (Item : not null access Source) return not null access Internal.Security.Handler is
     (Item.Guard'Access);

end Pdflib.Internal.Sources;
