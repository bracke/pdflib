with Ada.Strings.Fixed;
with Ada.Command_Line;
with Ada.Environment_Variables;
with Ada.Streams.Stream_IO;
with Ada.Text_IO;
with Pdflib;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Limits;
with Pdflib.Rendering;

--  Development example: pdf_render FILE PAGE DPI OUT renders one page with
--  the software renderer and writes it to the path the caller chose: a
--  binary PPM (P6) image, or with an OUT ending in ".rgba" the raw
--  premultiplied RGBA8 rows (top row first, Width * 4 bytes each; the size
--  is printed). pdflib itself never writes files. Substitute fonts come
--  from the environment: PDF_FONT_DIR names the standard font directory
--  (share/fonts/urw-base35), and PDF_CJK_<COLLECTION>_<STYLE> (for example
--  PDF_CJK_JAPAN1_SANS or PDF_CJK_GB1_SERIF) a CJK font file, with "#N" for
--  face N of a collection file.
procedure Pdf_Render is
   use type Pdflib.Status;

   package Cl renames Ada.Command_Line;

   Doc      : Pdflib.Documents.Document;
   List     : Pdflib.Display_Lists.Display_List;
   Surface  : Pdflib.Rendering.Surface;
   Messages : Pdflib.Diagnostics.Diagnostic_List;
   Result   : Pdflib.Status;
   Options  : Pdflib.Rendering.Render_Options := Pdflib.Rendering.Default_Options;
   Raw      : Boolean;
   --  One line per diagnostic: level, stable identifier, object, operator.
   procedure Report (Stage : String) is
   begin
      for K in 1 .. Messages.Length loop
         declare
            Item : constant Pdflib.Diagnostics.Diagnostic := Messages.Element (K);
         begin
            Ada.Text_IO.Put_Line
              ("  " & Stage & ": " & Item.Level'Image & " " & Pdflib.Diagnostics.Identifier (Item.Id)
               & (if Item.Object_Number >= 0 then " object" & Item.Object_Number'Image else "")
               & (if Item.Operator /= Pdflib.Diagnostics.No_Operator
                  then " operator " & Ada.Strings.Fixed.Trim (String (Item.Operator), Ada.Strings.Both) else ""));
         end;
      end loop;
   end Report;
begin
   if Cl.Argument_Count /= 4 then
      Ada.Text_IO.Put_Line ("usage: pdf_render FILE PAGE DPI OUT.ppm|OUT.rgba");
      Cl.Set_Exit_Status (Cl.Failure);
      return;
   end if;
   Pdflib.Documents.Open_File (Doc, Cl.Argument (1), Pdflib.Limits.Default_Profile, Result,
      Password => (if Ada.Environment_Variables.Exists ("PDF_PASSWORD")
                   then Ada.Environment_Variables.Value ("PDF_PASSWORD") else ""));
   if Result /= Pdflib.Success then
      Ada.Text_IO.Put_Line ("open: " & Result'Image);
      Cl.Set_Exit_Status (Cl.Failure);
      return;
   end if;
   if Ada.Environment_Variables.Exists ("PDF_FONT_DIR") then
      Pdflib.Documents.Set_Standard_Font_Directory (Doc, Ada.Environment_Variables.Value ("PDF_FONT_DIR"), Result);
      Ada.Text_IO.Put_Line ("font directory: " & Result'Image);
   end if;
   for Collection in Pdflib.Documents.CJK_Collection loop
      for Style in Pdflib.Documents.CJK_Style loop
         declare
            Name : constant String := "PDF_CJK_" & Collection'Image & "_" & Style'Image;
         begin
            if Ada.Environment_Variables.Exists (Name) then
               declare
                  Value : constant String := Ada.Environment_Variables.Value (Name);
                  Hash  : constant Natural := Ada.Strings.Fixed.Index (Value, "#", Ada.Strings.Backward);
               begin
                  if Hash = 0 then
                     Pdflib.Documents.Set_CJK_Font (Doc, Collection, Style, Value, Result);
                  else
                     Pdflib.Documents.Set_CJK_Font
                       (Doc, Collection, Style, Value (Value'First .. Hash - 1), Result,
                        Face_Index => Natural'Value (Value (Hash + 1 .. Value'Last)));
                  end if;
                  Ada.Text_IO.Put_Line (Name & ": " & Result'Image);
               end;
            end if;
         end;
      end loop;
   end loop;
   --  The list is only rendered at DPI: JPEG 2000 images need no more samples than that.
   Pdflib.Display_Lists.Build
     (List, Doc, Positive'Value (Cl.Argument (2)), Messages, Result, Pdflib.Display_Lists.Best_Effort,
      Image_Resolution => Long_Float'Value (Cl.Argument (3)) / 72.0);
   Report ("build");
   if Result not in Pdflib.Success | Pdflib.Incomplete_Rendering then
      Ada.Text_IO.Put_Line ("build: " & Result'Image);
      Cl.Set_Exit_Status (Cl.Failure);
      return;
   end if;
   declare
      Path : constant String := Cl.Argument (4);
   begin
      Raw := Path'Length > 5 and then Path (Path'Last - 4 .. Path'Last) = ".rgba";
   end;
   Options.Format := (if Raw then Pdflib.Rendering.RGBA8_Premultiplied else Pdflib.Rendering.RGB8);
   Pdflib.Rendering.Render (List, Long_Float'Value (Cl.Argument (3)), Surface, Messages, Result, Options);
   Report ("render");
   if Result not in Pdflib.Success | Pdflib.Incomplete_Rendering then
      Ada.Text_IO.Put_Line ("render: " & Result'Image);
      Cl.Set_Exit_Status (Cl.Failure);
      return;
   end if;
   declare
      use Ada.Streams.Stream_IO;
      File   : File_Type;
      Header : constant String :=
        "P6" & ASCII.LF & Natural'Image (Surface.Width) & Natural'Image (Surface.Height) & ASCII.LF & "255" & ASCII.LF;
   begin
      Create (File, Out_File, Cl.Argument (4));
      if not Raw then
         String'Write (Stream (File), Header);
      end if;
      Pdflib.Byte_Array'Write (Stream (File), Surface.Bytes);
      Close (File);
   end;
   Ada.Text_IO.Put_Line (Natural'Image (Surface.Width) & " x" & Natural'Image (Surface.Height) & " " & Result'Image);
end Pdf_Render;
