with Ada.Command_Line;
with Ada.Text_IO;
with Pdflib;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Limits;
with Pdflib.Pages;
with Pdflib.Rendering;
with Pdflib.Text;

--  The program quoted in docs/QUICKSTART.md: open a PDF, render its first
--  page at 72 DPI, print the page's text, and report every diagnostic.
--  It uses only public packages. Usage: pdf_quickstart FILE.pdf [FONT_DIR]
--  (FONT_DIR: a directory holding the URW base35 substitute fonts, for
--  documents that do not embed their fonts).
procedure Pdf_Quickstart is
   use type Pdflib.Status;

   procedure Show (Step : String; Result : Pdflib.Status; Messages : Pdflib.Diagnostics.Diagnostic_List) is
   begin
      Ada.Text_IO.Put_Line (Step & ": " & Result'Image);
      for K in 1 .. Messages.Length loop
         declare
            Item : constant Pdflib.Diagnostics.Diagnostic := Messages.Element (K);
         begin
            Ada.Text_IO.Put_Line ("  " & Item.Level'Image & " " & Pdflib.Diagnostics.Identifier (Item.Id));
         end;
      end loop;
   end Show;

   Doc    : Pdflib.Documents.Document;
   Result : Pdflib.Status;
begin
   if Ada.Command_Line.Argument_Count not in 1 .. 2 then
      Ada.Text_IO.Put_Line ("usage: pdf_quickstart FILE.pdf [FONT_DIR]");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return;
   end if;

   --  1. Open. The default profile bounds memory, work, nesting and output.
   Pdflib.Documents.Open_File (Doc, Ada.Command_Line.Argument (1), Pdflib.Limits.Default_Profile, Result);
   Show ("open", Result, Doc.Open_Diagnostics);
   if Result /= Pdflib.Success then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return;
   end if;
   if Ada.Command_Line.Argument_Count = 2 then
      Pdflib.Documents.Set_Standard_Font_Directory (Doc, Ada.Command_Line.Argument (2), Result);
   end if;
   Ada.Text_IO.Put_Line ("pages:" & Pdflib.Pages.Count (Doc)'Image);

   declare
      List     : Pdflib.Display_Lists.Display_List;
      Surface  : Pdflib.Rendering.Surface;
      Text     : Pdflib.Text.Extracted_Text;
      Messages : Pdflib.Diagnostics.Diagnostic_List;
   begin
      --  2. Compile page 1 once. Best_Effort leaves out what pdflib cannot
      --  draw and says so (Incomplete_Rendering); Strict would fail instead.
      Pdflib.Display_Lists.Build (List, Doc, 1, Messages, Result, Pdflib.Display_Lists.Best_Effort);
      Show ("build", Result, Messages);
      if not List.Is_Built then
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         return;
      end if;

      --  3. Render the display list: premultiplied RGBA on opaque white.
      Pdflib.Rendering.Render (List, 72.0, Surface, Messages, Result);
      Show ("render", Result, Messages);
      if Result in Pdflib.Success | Pdflib.Incomplete_Rendering then
         declare
            Centre : constant Pdflib.Rendering.Pixel_Value :=
              Surface.Pixel (Surface.Width / 2, Surface.Height / 2);
         begin
            Ada.Text_IO.Put_Line
              ("surface:" & Surface.Width'Image & " x" & Surface.Height'Image & ", centre pixel"
               & Centre.R'Image & Centre.G'Image & Centre.B'Image & Centre.A'Image);
         end;
      end if;

      --  4. Extract the text of the same display list, in reading order.
      Pdflib.Text.Extract (List, Text, Messages, Result);
      Show ("extract", Result, Messages);
      if Result in Pdflib.Success | Pdflib.Incomplete_Text then
         Ada.Text_IO.Put_Line (Pdflib.Text.UTF_8 (Text));
      else
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      end if;
   end;

   --  5. Close. The display list, surface and text stay valid on their own.
   Doc.Close;
end Pdf_Quickstart;
