with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Wide_Wide_Fixed;
with AUnit.Assertions;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Limits;
with Pdflib.Page_Copies.Compactions;
with Pdflib.Rendering;
with Pdflib.Testing.Font_Files;
with Pdflib.Testing.Writer;
with Pdflib.Text;

package body Pdflib.Testing.Test_Compactions is

   use AUnit.Assertions;
   use type Byte;

   package DL renames Pdflib.Display_Lists;
   package FF renames Pdflib.Testing.Font_Files;
   package Small renames Pdflib.Page_Copies.Compactions;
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
      return AUnit.Format ("D56 smaller copies");
   end Name;

   --  The samples of a 400 by 400 RGB image: red rising to the right, green rising downwards, blue 128.
   function Gradient return String is
      Text : String (1 .. 400 * 400 * 3);
   begin
      for Y in 0 .. 399 loop
         for X in 0 .. 399 loop
            Text (1 + 3 * (Y * 400 + X)) := Character'Val (X * 255 / 399);
            Text (2 + 3 * (Y * 400 + X)) := Character'Val (Y * 255 / 399);
            Text (3 + 3 * (Y * 400 + X)) := Character'Val (128);
         end loop;
      end loop;
      return Text;
   end Gradient;

   --  A 200 by 200 page: "Hello", then 300 operators that draw nothing, all uncompressed; Im1, 400 by 400
   --  pixels, drawn over 100 by 100 points (288 pixels per inch); Im2, 8 by 8, drawn over 20 by 20
   --  points; and object 8, which nothing uses.
   function Page_File return Byte_Array is
      W    : Writer.Writer;
      Idle : constant String := "q 1 0 0 1 0 0 cm Q" & ASCII.LF;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents 4 0 R"
                & " /Resources << /Font << /F1 5 0 R >> /XObject << /Im1 6 0 R /Im2 7 0 R >> >> >>");
      W.Stream (4, "", "BT /F1 12 Tf 10 180 Td (Hello) Tj ET" & ASCII.LF
                & [for K in 1 .. 300 * Idle'Length => Idle (1 + (K - 1) mod Idle'Length)]
                & "q 100 0 0 100 50 50 cm /Im1 Do Q" & ASCII.LF & "q 20 0 0 20 10 10 cm /Im2 Do Q");
      W.Object (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>");
      W.Stream (6, "/Type /XObject /Subtype /Image /Width 400 /Height 400 /ColorSpace /DeviceRGB"
                & " /BitsPerComponent 8", Gradient);
      W.Stream (7, "/Type /XObject /Subtype /Image /Width 8 /Height 8 /ColorSpace /DeviceGray /BitsPerComponent 8",
                [1 .. 64 => Character'Val (90)]);
      W.Stream (8, "", "OrphanMarker " & [1 .. 500 => 'x']);
      W.Classic_Xref ("<< /Size 9 /Root 1 0 R >>");
      return W.Bytes;
   end Page_File;

   procedure Open (Doc : in out Documents.Document; Data : Byte_Array) is
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Repair => False);
      Assert (Result = Success, "the document opens " & Result'Image);
      Documents.Set_Standard_Font_Directory (Doc, FF.Fonts_Dir, Result);
      Assert (Result = Success, "font directory: " & Result'Image);
   end Open;

   function Text_Of (Doc : Documents.Document) return Wide_Wide_String is
      List      : DL.Display_List;
      Messages  : Diagnostics.Diagnostic_List;
      Result    : Status;
      Extracted : Pdflib.Text.Extracted_Text;
   begin
      DL.Build (List, Doc, 1, Messages, Result);
      Assert (Result = Success, "build: " & Result'Image);
      Pdflib.Text.Extract (List, Extracted, Messages, Result);
      Assert (Result = Success, "extract: " & Result'Image);
      return Pdflib.Text.Text (Extracted);
   end Text_Of;

   --  Page 1 of Doc at 72 pixels per inch, so one pixel a point, top row first.
   procedure Render (Doc : Documents.Document; Surface : in out Rendering.Surface) is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      Options  : Rendering.Render_Options := Rendering.Default_Options;
   begin
      DL.Build (List, Doc, 1, Messages, Result);
      Assert (Result = Success, "build for rendering: " & Result'Image);
      Options.Format := Rendering.RGB8;
      Rendering.Render (List, 72.0, Surface, Messages, Result, Options);
      Assert (Result = Success, "render: " & Result'Image);
   end Render;

   --  Writes a smaller copy of Page_File with Settings, checks what every copy must be, and opens it.
   procedure Compact
     (Settings : Small.Options; Doc, Copy : in out Documents.Document; Done : out Small.Report)
   is
      Original : constant Byte_Array := Page_File;
      Result   : Status;
   begin
      Open (Doc, Original);
      Received.Clear;
      Small.Write (Doc, Settings, Collect'Access, Result, Done);
      Assert (Result = Success, "smaller copy: " & Result'Image);
      Assert (Natural (Received.Length) < Original'Length / 2,
              "the copy takes less space:" & Received.Length'Image & " of" & Original'Length'Image);
      Assert (not Has (As_Text (Received_Bytes), "OrphanMarker"), "what nothing uses is left out");
      Assert (Done.Streams >= 2, "streams compressed again:" & Done.Streams'Image);
      Open (Copy, Received_Bytes);
      Assert (Ada.Strings.Wide_Wide_Fixed.Index (Text_Of (Copy), "Hello") > 0, "the text is kept");
   end Compact;

   procedure Test_Reduced (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc, Copy : Documents.Document;
      Done      : Small.Report;
      Before, After : Rendering.Surface;
   begin
      Compact ((others => <>), Doc, Copy, Done);
      Assert (Done.Images = 1, "only the image drawn too finely is scaled down:" & Done.Images'Image);
      Assert (Natural (Received.Length) < Page_File'Length / 10,
              "scaling the image down saves most of the space:" & Received.Length'Image);
      Assert (Has (As_Text (Received_Bytes), "/Width 208") and then Has (As_Text (Received_Bytes), "/Height 208"),
              "Im1 is scaled to 150 pixels per inch");
      Assert (Has (As_Text (Received_Bytes), "/Width 8"), "Im2 keeps its pixels");
      Render (Doc, Before);
      Render (Copy, After);
      for Y in 0 .. 199 loop
         for X in 0 .. 199 loop
            declare
               P : constant Rendering.Pixel_Value := Before.Pixel (X, Y);
               Q : constant Rendering.Pixel_Value := After.Pixel (X, Y);
               --  Edges of the images may blend differently; inside them the colours must match.
               Inside : constant Boolean := (X in 53 .. 146 and then Y in 53 .. 146) or else (X in 12 .. 27
                                                                                             and then Y in 172 .. 187);
            begin
               if Inside then
                  Assert (abs (Integer (P.R) - Integer (Q.R)) <= 12 and then abs (Integer (P.G) - Integer (Q.G)) <= 12
                          and then abs (Integer (P.B) - Integer (Q.B)) <= 12,
                          "the page looks the same at" & X'Image & Y'Image & ":" & P.R'Image & P.G'Image & P.B'Image
                          & " became" & Q.R'Image & Q.G'Image & Q.B'Image);
               end if;
            end;
         end loop;
      end loop;
   end Test_Reduced;

   procedure Test_Kept (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc, Copy : Documents.Document;
      Done      : Small.Report;
   begin
      Compact ((Images => Small.Keep_Images, others => <>), Doc, Copy, Done);
      Assert (Done.Images = 0, "no image is scaled:" & Done.Images'Image);
      Assert (Has (As_Text (Received_Bytes), "/Width 400"), "Im1 keeps its pixels");
   end Test_Kept;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Reduced'Access, "D56-01 a smaller copy scales down images drawn too finely");
      Register_Routine (T, Test_Kept'Access, "D56-02 a smaller copy that keeps images keeps their pixels");
   end Register_Tests;

end Pdflib.Testing.Test_Compactions;
