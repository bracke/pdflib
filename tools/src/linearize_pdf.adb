with Ada.Command_Line;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Text_IO;
with Pdflib.Documents;
with Pdflib.Limits;
with Pdflib.Linearized_Copies;
with Pdflib.Security;
--  Writes a linearized copy of a PDF (SPECIFICATION D74 and D75), so that other tools can check its layout.
--  Usage: linearize_pdf INPUT OUTPUT [PASSWORD [USER OWNER]]. PASSWORD opens an encrypted INPUT; USER and OWNER
--  protect the copy. Exit status 0 when the copy was written, 1 otherwise.
procedure Linearize_Pdf is
   use Ada.Streams.Stream_IO;
   use type Pdflib.Status;
   package CL renames Ada.Command_Line;
   Output : File_Type;
   Doc : Pdflib.Documents.Document;
   Result : Pdflib.Status;
   Lock : aliased Pdflib.Security.Protection;

   procedure Emit (Data : Pdflib.Byte_Array) is
   begin
      Pdflib.Byte_Array'Write (Stream (Output), Data);
   end Emit;

   function Read (Path : String) return Pdflib.Byte_Array is
      Input : File_Type;
      Size : constant Natural := Natural (Ada.Directories.Size (Path));
   begin
      Open (Input, In_File, Path);
      return Data : Pdflib.Byte_Array (1 .. Size) do
         Pdflib.Byte_Array'Read (Stream (Input), Data);
         Close (Input);
      end return;
   end Read;
begin
   if CL.Argument_Count not in 2 | 3 | 5 then
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "usage: linearize_pdf INPUT OUTPUT [PASSWORD [USER OWNER]]");
      CL.Set_Exit_Status (1);
      return;
   end if;
   Pdflib.Documents.Open_Memory (Doc, Read (CL.Argument (1)), Pdflib.Limits.Default_Profile, Result,
                                 Password => (if CL.Argument_Count >= 3 then CL.Argument (3) else ""));
   if CL.Argument_Count = 5 then
      Pdflib.Security.Protect (Lock, CL.Argument (4), CL.Argument (5));
   end if;
   if Result = Pdflib.Success then
      Create (Output, Out_File, CL.Argument (2));
      Pdflib.Linearized_Copies.Write (Doc, Emit'Access, Result, Protect => Lock'Access);
      Close (Output);
   end if;
   Ada.Text_IO.Put_Line (Result'Image);
   CL.Set_Exit_Status (if Result = Pdflib.Success then 0 else 1);
end Linearize_Pdf;
