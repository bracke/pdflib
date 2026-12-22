with AUnit.Assertions;
with Ada.Command_Line;
with Ada.Directories;
with Ada.Streams.Stream_IO;

package body Pdflib.Internal.Test_Support is

   function To_Bytes (Text : String) return Byte_Array is
   begin
      return Result : Byte_Array (1 .. Text'Length) do
         for I in Text'Range loop
            Result (I - Text'First + 1) := Character'Pos (Text (I));
         end loop;
      end return;
   end To_Bytes;

   function To_String (Data : Byte_Array) return String is
   begin
      return Result : String (1 .. Data'Length) do
         for I in Data'Range loop
            Result (I - Data'First + 1) := Character'Val (Data (I));
         end loop;
      end return;
   end To_String;

   procedure Start (Env : in out Environment; Profile : Limits.Limit_Profile := Limits.Default_Profile) is
      R : Status;
   begin
      Contexts.Create (Env.Context, Profile, R);
      AUnit.Assertions.Assert (R = Success, "test context");
      Env.Op.Start (Env.Context.Session, Profile, Result => R);
      AUnit.Assertions.Assert (R = Success, "test operation");
      Env.Pool.Bind (Env.Context.Session, Profile.Document_Live_Bytes);
   end Start;

   procedure Setup (Env : in out Environment; Text : String;
                    Profile : Limits.Limit_Profile := Limits.Default_Profile)
   is
      R : Status;
   begin
      Start (Env, Profile);
      Env.Source.Open_Memory (To_Bytes (Text), Env.Pool, Profile.Memory_Source_Bytes, R);
      AUnit.Assertions.Assert (R = Success, "memory source");
      Env.Lex.Initialize (Env.Source'Unchecked_Access, Env.Op'Unchecked_Access, 0, Env.Source.Length);
   end Setup;

   function Artifact_Dir return String is
      Exe : constant String := Ada.Directories.Full_Name (Ada.Command_Line.Command_Name);
      Dir : constant String := Ada.Directories.Containing_Directory (Ada.Directories.Containing_Directory (Exe))
        & "/artifacts";
   begin
      if not Ada.Directories.Exists (Dir) then
         Ada.Directories.Create_Path (Dir);
      end if;
      return Dir;
   end Artifact_Dir;

   function Fixture_Dir return String is
      Exe : constant String := Ada.Directories.Full_Name (Ada.Command_Line.Command_Name);
   begin
      return Ada.Directories.Containing_Directory (Ada.Directories.Containing_Directory (Exe)) & "/fixtures";
   end Fixture_Dir;

   function Read_File (Path : String) return Byte_Array is
      use Ada.Streams.Stream_IO;
      F : File_Type;
   begin
      Open (F, In_File, Path, Form => "shared=no");
      declare
         Size : constant Natural := Natural (Ada.Streams.Stream_IO.Size (F));
         Text : String (1 .. Size);
      begin
         String'Read (Stream (F), Text);
         Close (F);
         return To_Bytes (Text);
      end;
   end Read_File;

   procedure Write_File (Path : String; Data : String) is
      use Ada.Streams.Stream_IO;
      F : File_Type;
   begin
      Create (F, Out_File, Path, Form => "shared=no,encoding=utf8");
      String'Write (Stream (F), Data);
      Close (F);
   end Write_File;

end Pdflib.Internal.Test_Support;
