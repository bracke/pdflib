with Ada.Unchecked_Deallocation;
with Pdflib.Diagnostics;

package body Pdflib.Internal.Byte_Buffers is

   procedure Free_Array is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);

   Initial_Capacity : constant := 4_096;

   function Is_Empty (Item : Owned) return Boolean is (Item.Buffer = null);
   function Length (Item : Owned) return Natural is (Item.Size);
   function Data (Item : Owned) return Byte_Array_Access is (Item.Buffer);

   procedure Free (Item : in out Owned) is
   begin
      Free_Array (Item.Buffer);
      if Item.Reserved > 0 and then Item.Op /= null and then Item.Op.Is_Started then
         Item.Op.Release_Work (Item.Reserved);
      end if;
      Item.Reserved := 0;
      Item.Size := 0;
   end Free;

   procedure Give_To_Source (Item : in out Owned; Target : in out Sources.Source'Class) is
   begin
      Target.Adopt_Memory (Item.Buffer);
   end Give_To_Source;

   procedure Move (Target : in out Owned; Source : in out Owned) is
   begin
      Free (Target);
      Target.Op := Source.Op;
      Target.Buffer := Source.Buffer;
      Target.Reserved := Source.Reserved;
      Target.Size := Source.Size;
      Source.Buffer := null;
      Source.Reserved := 0;
      Source.Size := 0;
   end Move;

   procedure Allocate
     (Item : in out Owned; Op : not null access Budgets.Operation; Size : Natural; Result : out Status)
   is
   begin
      Free (Item);
      Op.Reserve_Work (Byte_Count (Size), Result);
      if Result /= Success then
         return;
      end if;
      Item.Op := Op;
      Item.Buffer := new Byte_Array'[1 .. Size => 0];
      Item.Reserved := Byte_Count (Size);
      Item.Size := Size;
   end Allocate;

   procedure Shorten (Item : in out Owned; Size : Natural; Result : out Status) is
      Shorter : Owned;
   begin
      if Size = Item.Size then
         Result := Success;
         return;
      end if;
      Allocate (Shorter, Item.Op, Size, Result);
      if Result /= Success then
         Free (Item);
         return;
      end if;
      Shorter.Buffer.all := Item.Buffer (1 .. Size);
      Move (Item, Shorter);
   end Shorten;

   overriding procedure Finalize (Item : in out Owned) is
   begin
      Free (Item);
   end Finalize;

   procedure Start (Item : in out Builder; Op : not null access Budgets.Operation; Ceiling : Byte_Count) is
   begin
      Finalize (Item);
      Item.Op := Op;
      Item.Ceiling := Byte_Count'Min (Ceiling, Byte_Count (Natural'Last));
   end Start;

   procedure Grow (Item : in out Builder; Needed : Natural; Result : out Status) is
      New_Capacity : Byte_Count;
      Current      : constant Byte_Count := (if Item.Buffer = null then 0 else Byte_Count (Item.Buffer'Length));
   begin
      if Byte_Count (Needed) > Item.Ceiling then
         Item.Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      New_Capacity := Byte_Count'Max (Initial_Capacity, Current);
      while New_Capacity < Byte_Count (Needed) loop
         New_Capacity := New_Capacity * 2;
      end loop;
      New_Capacity := Byte_Count'Min (New_Capacity, Item.Ceiling);
      Item.Op.Reserve_Work (New_Capacity, Result);
      if Result /= Success then
         return;
      end if;
      declare
         Fresh : constant Byte_Array_Access := new Byte_Array (1 .. Natural (New_Capacity));
      begin
         if Item.Buffer /= null then
            Fresh (1 .. Item.Size) := Item.Buffer (1 .. Item.Size);
            Free_Array (Item.Buffer);
         end if;
         Item.Buffer := Fresh;
      end;
      if Item.Reserved > 0 then
         Item.Op.Release_Work (Item.Reserved);
      end if;
      Item.Reserved := New_Capacity;
   end Grow;

   procedure Append (Item : in out Builder; Value : Byte; Result : out Status) is
   begin
      if Item.Buffer = null or else Item.Size = Item.Buffer'Length then
         if Item.Size = Natural'Last then
            Item.Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         Grow (Item, Item.Size + 1, Result);
         if Result /= Success then
            return;
         end if;
      end if;
      Item.Size := Item.Size + 1;
      Item.Buffer (Item.Size) := Value;
      Result := Success;
   end Append;

   procedure Append (Item : in out Builder; Values : Byte_Array; Result : out Status) is
   begin
      if Values'Length = 0 then
         Result := Success;
         return;
      end if;
      if Natural'Last - Item.Size < Values'Length then
         Item.Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      if Item.Buffer = null or else Item.Size + Values'Length > Item.Buffer'Length then
         Grow (Item, Item.Size + Values'Length, Result);
         if Result /= Success then
            return;
         end if;
      end if;
      Item.Buffer (Item.Size + 1 .. Item.Size + Values'Length) := Values;
      Item.Size := Item.Size + Values'Length;
      Result := Success;
   end Append;

   function Length (Item : Builder) return Natural is (Item.Size);

   function Element (Item : Builder; Index : Positive) return Byte is (Item.Buffer (Index));

   procedure Finish (Item : in out Builder; Result_Buffer : in out Owned'Class; Result : out Status) is
   begin
      Free (Result_Buffer);
      Item.Op.Reserve_Work (Byte_Count (Item.Size), Result);
      if Result /= Success then
         return;
      end if;
      Result_Buffer.Op := Item.Op;
      Result_Buffer.Buffer := new Byte_Array (1 .. Item.Size);
      if Item.Size > 0 then
         Result_Buffer.Buffer.all := Item.Buffer (1 .. Item.Size);
      end if;
      Result_Buffer.Reserved := Byte_Count (Item.Size);
      Result_Buffer.Size := Item.Size;
      Finalize (Item);
   end Finish;

   overriding procedure Finalize (Item : in out Builder) is
   begin
      Free_Array (Item.Buffer);
      if Item.Reserved > 0 and then Item.Op /= null and then Item.Op.Is_Started then
         Item.Op.Release_Work (Item.Reserved);
      end if;
      Item.Reserved := 0;
      Item.Size := 0;
   end Finalize;

end Pdflib.Internal.Byte_Buffers;
