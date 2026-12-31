with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with AUnit.Assertions;
with Pdflib.Annotations;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Limits;
with Pdflib.Page_Copies.Flattenings;
with Pdflib.Rendering;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Flattenings is

   use AUnit.Assertions;
   use type Byte;
   use type Pdflib.Annotations.Annotation_Kind;
   use type Pdflib.Page_Copies.Flattenings.Report;

   package DL renames Pdflib.Display_Lists;
   package Flat renames Pdflib.Page_Copies.Flattenings;
   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte);

   Received : Byte_Vectors.Vector;

   procedure Collect (Data : Byte_Array) is
   begin
      for B of Data loop
         Received.Append (B);
      end loop;
   end Collect;

   function Received_Bytes return Byte_Array is ([for I in 1 .. Natural (Received.Length) => Received (I)]);

   function As_Text (Data : Byte_Array) return String is ([for B of Data => Character'Val (B)]);

   function Has (Whole, Part : String) return Boolean is (Ada.Strings.Fixed.Index (Whole, Part) > 0);

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D70 flattened copies");
   end Name;

   --  A 200 by 200 page with a red square at [10, 10] - [30, 30] and annotations: a Square whose appearance,
   --  without /Type or /Subtype, is turned a quarter by its matrix and fills it blue at [50, 10] - [70, 50]; a
   --  text field widget, green at [100, 10] - [120, 30]; a check box whose /AS On appearance is magenta at
   --  [150, 10] - [170, 30] (Off would be cyan); a hidden annotation that would be yellow at [10, 100] - [30, 120];
   --  a pop-up; and a link. The form holds both fields.
   function Page_File return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [8 0 R 10 0 R] /DA (/Helv 0 Tf 0 g) >> >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents 4 0 R"
                & " /Annots [5 0 R 8 0 R 10 0 R 13 0 R 15 0 R 16 0 R] >>");
      W.Stream (4, "", "1 0 0 rg 10 10 20 20 re f");
      W.Object (5, "<< /Type /Annot /Subtype /Square /Rect [50 10 70 50] /AP << /N 6 0 R >> /Popup 15 0 R >>");
      W.Stream (6, "/BBox [0 0 20 10] /Matrix [0 1 -1 0 10 0]", "0 0 1 rg 0 0 20 10 re f");
      W.Object (7, "<< >>");
      W.Object (8, "<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /V (x) /Rect [100 10 120 30]"
                & " /AP << /N 9 0 R >> >>");
      W.Stream (9, "/Type /XObject /Subtype /Form /BBox [0 0 20 20]", "0 1 0 rg 0 0 20 20 re f");
      W.Object (10, "<< /Type /Annot /Subtype /Widget /FT /Btn /T (box) /V /On /AS /On /Rect [150 10 170 30]"
                & " /AP << /N << /On 11 0 R /Off 12 0 R >> >> >>");
      W.Stream (11, "/BBox [0 0 20 20]", "1 0 1 rg 0 0 20 20 re f");
      W.Stream (12, "/BBox [0 0 20 20]", "0 1 1 rg 0 0 20 20 re f");
      W.Object (13, "<< /Type /Annot /Subtype /Square /F 2 /Rect [10 100 30 120] /AP << /N 14 0 R >> >>");
      W.Stream (14, "/BBox [0 0 20 20]", "1 1 0 rg 0 0 20 20 re f");
      W.Object (15, "<< /Type /Annot /Subtype /Popup /Parent 5 0 R /Rect [100 100 180 150] >>");
      W.Object (16, "<< /Type /Annot /Subtype /Link /Rect [10 150 60 170] /Dest [3 0 R /Fit] >>");
      W.Classic_Xref ("<< /Size 17 /Root 1 0 R >>");
      return W.Bytes;
   end Page_File;

   procedure Open (Doc : in out Documents.Document; Data : Byte_Array) is
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Repair => False);
      Assert (Result = Success, "the document opens " & Result'Image);
   end Open;

   --  The colour of the pixel at (X, Y) of page 1 of Doc, in page units from the bottom left, as
   --  'r', 'g', 'b', 'm', 'c', 'y', 'w' or '?'; drawn without annotations when Plain.
   function Colour (Doc : Documents.Document; X, Y : Natural; Plain : Boolean := False) return Character is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      Surface  : Rendering.Surface;
   begin
      DL.Build (List, Doc, 1, Messages, Result, Annotations => not Plain);
      Assert (Result = Success, "build: " & Result'Image);
      Rendering.Render (List, 72.0, Surface, Messages, Result);
      Assert (Result = Success, "render: " & Result'Image);
      declare
         P : constant Rendering.Pixel_Value := Rendering.Pixel (Surface, X, 200 - Y);
         function On (V : Byte) return Boolean is (V > 200);
         function Off (V : Byte) return Boolean is (V < 60);
      begin
         return (if On (P.R) and then Off (P.G) and then Off (P.B) then 'r'
                 elsif Off (P.R) and then On (P.G) and then Off (P.B) then 'g'
                 elsif Off (P.R) and then Off (P.G) and then On (P.B) then 'b'
                 elsif On (P.R) and then Off (P.G) and then On (P.B) then 'm'
                 elsif Off (P.R) and then On (P.G) and then On (P.B) then 'c'
                 elsif On (P.R) and then On (P.G) and then Off (P.B) then 'y'
                 elsif On (P.R) and then On (P.G) and then On (P.B) then 'w' else '?');
      end;
   end Colour;

   --  The page's appearance at the five places, as Colour gives them.
   function Places (Doc : Documents.Document; Plain : Boolean := False) return String is
     ([Colour (Doc, 20, 20, Plain), Colour (Doc, 60, 30, Plain), Colour (Doc, 110, 20, Plain),
       Colour (Doc, 160, 20, Plain), Colour (Doc, 20, 110, Plain)]);

   procedure Test_Flatten (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc, Copy : Documents.Document;
      Result    : Status;
      Done      : Flat.Report;
      Items     : Pdflib.Annotations.Annotation_List;
      Messages  : Diagnostics.Diagnostic_List;
   begin
      Open (Doc, Page_File);
      Assert (Places (Doc) = "rbgmw", "the source with its annotations: " & Places (Doc));
      Assert (Places (Doc, Plain => True) = "rwwww", "the source's page alone: " & Places (Doc, Plain => True));
      Received.Clear;
      Flat.Write (Doc, Collect'Access, Result, Done);
      Assert (Result = Success, "flatten: " & Result'Image);
      Assert (Done.Annotations = 5 and then Done.Drawn = 3 and then Done.Fields = 2 and then Done.Form,
              "report:" & Done.Annotations'Image & Done.Drawn'Image & Done.Fields'Image & " " & Done.Form'Image);
      Assert (not Has (As_Text (Received_Bytes), "/AcroForm"), "the form is left out");
      Open (Copy, Received_Bytes);
      Assert (Places (Copy, Plain => True) = "rbgmw", "the copy's page alone: " & Places (Copy, Plain => True));
      Pdflib.Annotations.Get_Annotations (Copy, 1, Items, Messages, Result);
      Assert (Result = Success and then Items.Length = 1
              and then Items.Element (1).Kind = Pdflib.Annotations.Link, "only the link stays:" & Items.Length'Image);
   end Test_Flatten;

   procedure Test_Plain (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      W : Writer.Writer;
      Doc, Copy : Documents.Document;
      Result : Status;
      Done : Flat.Report;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents 4 0 R >>");
      W.Stream (4, "", "1 0 0 rg 10 10 20 20 re f");
      W.Classic_Xref ("<< /Size 5 /Root 1 0 R >>");
      Open (Doc, W.Bytes);
      Received.Clear;
      Flat.Write (Doc, Collect'Access, Result, Done);
      Assert (Result = Success and then Done = (others => <>), "nothing to flatten: " & Result'Image);
      Open (Copy, Received_Bytes);
      Assert (Places (Copy) = "rwwww", "the page as it was: " & Places (Copy));
   end Test_Plain;

   --  A page with a Square without appearance, red and 10 points wide over [10, 10] - [40, 40], whose look pdflib
   --  makes from its entries, and a blue appearance at [100, 10] - [130, 40] in a layer that is off.
   function Synthesized_File return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R /OCProperties << /OCGs [7 0 R] /D << /OFF [7 0 R] >> >> >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents 4 0 R /Annots [5 0 R 6 0 R] >>");
      W.Stream (4, "", "");
      W.Object (5, "<< /Type /Annot /Subtype /Square /Rect [10 10 40 40] /C [1 0 0] /BS << /W 10 >> >>");
      W.Object (6, "<< /Type /Annot /Subtype /Square /Rect [100 10 130 40] /OC 7 0 R /AP << /N 8 0 R >> >>");
      W.Object (7, "<< /Type /OCG /Name (Hidden) >>");
      W.Stream (8, "/BBox [0 0 30 30]", "0 0 1 rg 0 0 30 30 re f");
      W.Classic_Xref ("<< /Size 9 /Root 1 0 R >>");
      return W.Bytes;
   end Synthesized_File;

   procedure Test_Synthesized (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc, Copy : Documents.Document;
      Result : Status;
      Done : Flat.Report;
      function Seen (D : Documents.Document; Plain : Boolean) return String is
        ([Colour (D, 12, 25, Plain), Colour (D, 115, 25, Plain)]);
   begin
      Open (Doc, Synthesized_File);
      Assert (Seen (Doc, False) = "rw", "the source: the square's border, the layer off: " & Seen (Doc, False));
      Received.Clear;
      Flat.Write (Doc, Collect'Access, Result, Done);
      Assert (Result = Success and then Done.Drawn = 2, "flatten: " & Result'Image & Done.Drawn'Image);
      Open (Copy, Received_Bytes);
      Assert (Seen (Copy, True) = "rw", "the made appearance drawn, the layer still off: " & Seen (Copy, True));
   end Test_Synthesized;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Flatten'Access,
                        "D70-01 annotations and fields drawn into the page and taken off; links kept, form left out");
      Register_Routine (T, Test_Plain'Access, "D70-02 a document without annotations is copied as it looks");
      Register_Routine (T, Test_Synthesized'Access,
                        "D70-03 an appearance made from the entries drawn; an annotation keeps its layer");
   end Register_Tests;

end Pdflib.Testing.Test_Flattenings;
