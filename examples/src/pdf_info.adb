with Ada.Text_IO;
with Pdflib;
with Pdflib.Limits;

--  Development example: prints library version and default limits. Grows into
--  a document information tool as Documents/Pages/Metadata are implemented.
procedure Pdf_Info is
   P : constant Pdflib.Limits.Limit_Profile := Pdflib.Limits.Default_Profile;
begin
   Ada.Text_IO.Put_Line ("pdflib " & Pdflib.Version);
   Ada.Text_IO.Put_Line ("max input bytes:" & P.Input_File_Bytes'Image);
   Ada.Text_IO.Put_Line ("max pages:" & P.Page_Count'Image);
end Pdf_Info;
