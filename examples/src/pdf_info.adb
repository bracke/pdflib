with Ada.Command_Line;
with Ada.Environment_Variables;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Ada.Strings.Wide_Wide_Unbounded;
with Ada.Text_IO;
with Pdflib;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Limits;
with Pdflib.Metadata;
with Pdflib.Pages;

--  Development example: pdf_info FILE prints the version, page sizes and
--  document information of a PDF. Metadata is untrusted text: control
--  characters are replaced before printing. An encrypted document's
--  password, if any, comes from the PDF_PASSWORD environment variable.
procedure Pdf_Info is
   use type Pdflib.Status;

   function Safe (Text : Ada.Strings.Wide_Wide_Unbounded.Unbounded_Wide_Wide_String) return String is
      Value : Wide_Wide_String := Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String (Text);
   begin
      for C of Value loop
         if Wide_Wide_Character'Pos (C) < 32 or else Wide_Wide_Character'Pos (C) in 16#7F# .. 16#9F# then
            C := '?';
         end if;
      end loop;
      return Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode (Value);
   end Safe;

   Doc    : Pdflib.Documents.Document;
   Result : Pdflib.Status;
begin
   Ada.Text_IO.Put_Line ("pdflib " & Pdflib.Version);
   if Ada.Command_Line.Argument_Count /= 1 then
      Ada.Text_IO.Put_Line ("usage: pdf_info FILE");
      return;
   end if;
   Pdflib.Documents.Open_File (Doc, Ada.Command_Line.Argument (1), Pdflib.Limits.Default_Profile, Result,
      Password => (if Ada.Environment_Variables.Exists ("PDF_PASSWORD")
                   then Ada.Environment_Variables.Value ("PDF_PASSWORD") else ""));
   if Result /= Pdflib.Success then
      Ada.Text_IO.Put_Line ("open failed: " & Result'Image & " "
                            & Pdflib.Diagnostics.Identifier (Doc.Open_Diagnostics.Primary_Failure.Id));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return;
   end if;
   declare
      Version  : constant Pdflib.Metadata.Pdf_Version := Pdflib.Metadata.Effective_Version (Doc);
      Info     : Pdflib.Metadata.Document_Info;
      Messages : Pdflib.Diagnostics.Diagnostic_List;
   begin
      Ada.Text_IO.Put_Line ("version:" & Version.Major'Image & "." & Version.Minor'Image);
      Ada.Text_IO.Put_Line ("revisions:" & Doc.Revision_Count'Image);
      Ada.Text_IO.Put_Line ("pages:" & Pdflib.Pages.Count (Doc)'Image);
      Pdflib.Metadata.Get_Info (Doc, Info, Messages, Result);
      if Result = Pdflib.Success then
         for Key in Pdflib.Metadata.Info_Key loop
            if Info.Texts (Key).Present then
               Ada.Text_IO.Put_Line (Key'Image & ": " & Safe (Info.Texts (Key).Text));
            end if;
         end loop;
      end if;
   end;
   for Index in 1 .. Pdflib.Pages.Count (Doc) loop
      declare
         Page : Pdflib.Pages.Page_Descriptor;
      begin
         Pdflib.Pages.Get (Doc, Index, Page, Result);
         if Result = Pdflib.Success then
            Ada.Text_IO.Put_Line ("page" & Index'Image & ":" & Page.Width'Image & " x" & Page.Height'Image
                                  & " pt, rotate" & Page.Rotation'Image);
         else
            Ada.Text_IO.Put_Line ("page" & Index'Image & ": " & Result'Image);
         end if;
      end;
   end loop;
end Pdf_Info;
