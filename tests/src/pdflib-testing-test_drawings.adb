with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Strings.Wide_Wide_Unbounded;
with AUnit.Assertions;
with Pdflib.Annotation_Copies;
with Pdflib.Annotations;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Limits;
with Pdflib.Rendering;
with Pdflib.Testing.Font_Files;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Drawings is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Ada.Strings.Wide_Wide_Unbounded;
   use type Pdflib.Annotations.Annotation_Kind;
   use type Byte;

   package Copies renames Pdflib.Annotation_Copies;
   package DL renames Pdflib.Display_Lists;
   package R renames Pdflib.Rendering;
   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte);

   Received : Byte_Vectors.Vector;

   procedure Collect (Data : Byte_Array) is
   begin
      for B of Data loop
         Received.Append (B);
      end loop;
   end Collect;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D44 drawings");
   end Name;

   --  A blank 200 x 100 page; Extra goes into the page dictionary.
   function Source (Extra : String := "") return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 100] >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /Resources << >> /Contents 4 0 R" & Extra & " >>");
      W.Stream (4, "", "");
      W.Classic_Xref ("<< /Size 5 /Root 1 0 R >>");
      return W.Bytes;
   end Source;

   function Box (X0, Y0, X1, Y1 : Long_Float) return Geometry.Rectangle is ((X0, Y0), (X1, Y1));

   --  An ink stroke, a rectangle, an ellipse and a free text, all red, in canonical space.
   function Drawings return Copies.Markup_Vectors.Vector is
      Result : Copies.Markup_Vectors.Vector;
      Stroke : Copies.Point_Vectors.Vector;
      Red : constant Copies.Colour := (1.0, 0.0, 0.0);
   begin
      Stroke.Append (Geometry.Point'(10.0, 10.0));
      Stroke.Append (Geometry.Point'(40.0, 40.0));
      Stroke.Append (Geometry.Point'(70.0, 10.0));
      Result.Append (Copies.Markup'(Kind => Copies.Ink, Line_Width => 3.0, Colour => Red, others => <>));
      Result (1).Strokes.Append (Stroke);
      Result.Append (Copies.Markup'(Kind => Copies.Square, Box => Box (80.0, 10.0, 120.0, 40.0), Line_Width => 2.0,
                                    Colour => Red, others => <>));
      Result.Append (Copies.Markup'(Kind => Copies.Circle, Box => Box (130.0, 10.0, 190.0, 40.0),
                                    Line_Width => 2.0, Colour => Red, others => <>));
      Result.Append (Copies.Markup'(Kind => Copies.Free_Text, Box => Box (10.0, 50.0, 190.0, 90.0),
                                    Font_Size => 14.0, Colour => Red,
                                    Contents => To_Unbounded_String ("Drawn text"), others => <>));
      return Result;
   end Drawings;

   function Copy (Data : Byte_Array; Items : Copies.Markup_Vectors.Vector; Expect : Status := Success)
                  return Byte_Array
   is
      Doc : Documents.Document;
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
      Assert (Result = Success, "open source " & Result'Image);
      Received.Clear;
      Copies.Write (Doc, Items, Collect'Access, Result);
      Assert (Result = Expect, "write " & Result'Image & ", expected " & Expect'Image);
      return [for I in 1 .. Natural (Received.Length) => Received (I)];
   end Copy;

   function Near (A, B : Long_Float) return Boolean is (abs (A - B) < 0.01);

   function Near (Rect : Geometry.Rectangle; X0, Y0, X1, Y1 : Long_Float) return Boolean is
     (Near (Rect.Lower_Left.X, X0) and then Near (Rect.Lower_Left.Y, Y0) and then Near (Rect.Upper_Right.X, X1)
      and then Near (Rect.Upper_Right.Y, Y1));

   --  Whether the canonical point (X, Y) of page 1 of the page drawn at 72 dpi is reddish.
   function Red_At (Picture : R.Surface; X, Y : Natural) return Boolean is
      P : constant R.Pixel_Value := R.Pixel (Picture, X, R.Height (Picture) - 1 - Y);
   begin
      return P.R > 150 and then P.G < 120 and then P.B < 120;
   end Red_At;

   procedure Check (Data : Byte_Array; Label : String) is
      Doc : Documents.Document;
      List : Annotations.Annotation_List;
      Messages : Diagnostics.Diagnostic_List;
      Result : Status;
      Page : DL.Display_List;
      Picture : R.Surface;
      Reddish : Natural := 0;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Repair => False);
      Assert (Result = Success and then not Doc.Was_Repaired, Label & ": opens strictly " & Result'Image);
      Annotations.Get_Annotations (Doc, 1, List, Messages, Result);
      Assert (Result = Success and then List.Length = 4, Label & ": four annotations" & List.Length'Image);
      Assert (List.Element (1).Kind = Annotations.Ink and then List.Element (2).Kind = Annotations.Square
              and then List.Element (3).Kind = Annotations.Circle
              and then List.Element (4).Kind = Annotations.Free_Text, Label & ": kinds");
      Assert ((for all I in 1 .. 4 => List.Element (I).Has_Appearance), Label & ": appearances");
      Assert (Near (List.Element (2).Rect, 80.0, 10.0, 120.0, 40.0)
              and then Near (List.Element (4).Rect, 10.0, 50.0, 190.0, 90.0), Label & ": boxes in canonical space");
      Assert (Near (List.Element (1).Rect, 7.5, 7.5, 72.5, 42.5), Label & ": ink extent");
      Assert (To_Wide_Wide_String (List.Element (4).Contents.Text) = "Drawn text", Label & ": text");
      Documents.Set_Standard_Font_Directory (Doc, Font_Files.Fonts_Dir, Result);
      Assert (Result = Success, "font directory");
      DL.Build (Page, Doc, 1, Messages, Result, DL.Strict);
      Assert (Result = Success, Label & ": page builds strictly " & Result'Image);
      R.Render (Page, 72.0, Picture, Messages, Result, (others => <>));
      Assert (Result = Success, Label & ": renders " & Result'Image);
      --  The stroke turns at (40, 40), and its curve peaks halfway there from the midpoints, at (40, 32.5).
      Assert (Red_At (Picture, 40, 32) and then not Red_At (Picture, 40, 39)
              and then Red_At (Picture, 81, 25) and then Red_At (Picture, 189, 25),
              Label & ": the stroke, the rectangle's and the ellipse's left and right sides");
      Assert (not Red_At (Picture, 100, 25) and then not Red_At (Picture, 160, 25), Label & ": hollow shapes");
      for X in 10 .. 189 loop
         for Y in 51 .. 89 loop
            if Red_At (Picture, X, Y) then
               Reddish := Reddish + 1;
            end if;
         end loop;
      end loop;
      Assert (Reddish > 20, Label & ": the text is drawn" & Reddish'Image);
   end Check;

   procedure Test_Upright (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Original : constant Byte_Array := Source;
      Result : constant Byte_Array := Copy (Original, Drawings);
      Update : constant String := [for I in Original'Length + 1 .. Result'Length => Character'Val (Result (I))];
   begin
      Assert (Result (1 .. Original'Length) = Original, "the original bytes come first");
      Assert (Ada.Strings.Fixed.Index (Update, "/InkList[[") > 0 and then Ada.Strings.Fixed.Index (Update, "/BS<<") > 0
              and then Ada.Strings.Fixed.Index (Update, "/DA(/Helv 14.00 Tf 1.00 0.00 0.00 rg)") > 0,
              "ink list, border and default appearance");
      Assert (Ada.Strings.Fixed.Index (Update, "10.00 10.00 m" & ASCII.LF & "25.00 25.00 l" & ASCII.LF
                                       & "35.00 35.00 45.00 35.00 55.00 25.00 c" & ASCII.LF & "70.00 10.00 l") > 0,
              "the ink drawn as a curve through the midpoints");
      Check (Result, "upright");
   end Test_Upright;

   --  On a turned page the same canonical drawing shows in the same place.
   procedure Test_Turned (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Original : constant Byte_Array := Source (" /Rotate 90 /MediaBox [0 0 100 200]");
   begin
      Check (Copy (Original, Drawings), "turned");
   end Test_Turned;

   --  A line with an arrowhead on a turned page: /L in default space, /LE, and the line and head drawn.
   procedure Test_Line (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Original : constant Byte_Array := Source (" /Rotate 90 /MediaBox [0 0 100 200]");
      Items : Copies.Markup_Vectors.Vector;
      Doc : Documents.Document;
      List : Annotations.Annotation_List;
      Messages : Diagnostics.Diagnostic_List;
      Result : Status;
      Page : DL.Display_List;
      Picture : R.Surface;
   begin
      Items.Append (Copies.Markup'(Kind => Copies.Line, Anchor => (20.0, 50.0), Line_End => (180.0, 50.0),
                                   Arrow => True, Line_Width => 2.0, Colour => (1.0, 0.0, 0.0), others => <>));
      declare
         Data : constant Byte_Array := Copy (Original, Items);
         Update : constant String := [for I in Original'Length + 1 .. Data'Length => Character'Val (Data (I))];
      begin
         Assert (Ada.Strings.Fixed.Index (Update, "/Subtype/Line") > 0
                 and then Ada.Strings.Fixed.Index (Update, "/L[ 50 20 50 180]") > 0
                 and then Ada.Strings.Fixed.Index (Update, "/LE[/None/OpenArrow]") > 0, "line ends in default space");
         Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Repair => False);
         Assert (Result = Success, "opens strictly " & Result'Image);
      end;
      Annotations.Get_Annotations (Doc, 1, List, Messages, Result);
      Assert (Result = Success and then List.Length = 1 and then List.Element (1).Kind = Annotations.Line
              and then List.Element (1).Has_Appearance, "a line with an appearance");
      Assert (Near (List.Element (1).Rect, 18.0, 43.206, 182.0, 56.794), "extent with the arrowhead");
      DL.Build (Page, Doc, 1, Messages, Result, DL.Strict);
      Assert (Result = Success, "page builds strictly " & Result'Image);
      R.Render (Page, 72.0, Picture, Messages, Result, (others => <>));
      Assert (Result = Success and then Red_At (Picture, 100, 50) and then Red_At (Picture, 175, 52)
              and then Red_At (Picture, 175, 47) and then not Red_At (Picture, 100, 55), "the line and its head");
      Items (1).Line_End := (20.5, 50.2);
      Assert (Copy (Original, Items, Invalid_Argument)'Length = 0, "a line shorter than a point");
   end Test_Line;

   --  A highlighter stroke across a black square: half opaque, and multiplied so the square stays black.
   procedure Test_Marker (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      W : Writer.Writer;
      Items : Copies.Markup_Vectors.Vector;
      Stroke : Copies.Point_Vectors.Vector;
      Doc : Documents.Document;
      Messages : Diagnostics.Diagnostic_List;
      Result : Status;
      Page : DL.Display_List;
      Picture : R.Surface;
      function At_Point (X, Y : Natural) return R.Pixel_Value is (R.Pixel (Picture, X, R.Height (Picture) - 1 - Y));
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 100] >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /Resources << >> /Contents 4 0 R >>");
      W.Stream (4, "", "0 g 20 40 40 20 re f");
      W.Classic_Xref ("<< /Size 5 /Root 1 0 R >>");
      Stroke.Append (Geometry.Point'(10.0, 50.0));
      Stroke.Append (Geometry.Point'(190.0, 50.0));
      Items.Append (Copies.Markup'(Kind => Copies.Ink, Line_Width => 12.0, Marker => True,
                                   Colour => (1.0, 1.0, 0.0), others => <>));
      Items (1).Strokes.Append (Stroke);
      declare
         Original : constant Byte_Array := W.Bytes;
         Data : constant Byte_Array := Copy (Original, Items);
         Update : constant String := [for I in Original'Length + 1 .. Data'Length => Character'Val (Data (I))];
      begin
         Assert (Ada.Strings.Fixed.Index (Update, "/CA 0.5") > 0
                 and then Ada.Strings.Fixed.Index (Update, "/BM/Multiply") > 0, "half opaque and multiplied");
         Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Repair => False);
         Assert (Result = Success, "opens strictly " & Result'Image);
      end;
      DL.Build (Page, Doc, 1, Messages, Result, DL.Strict);
      Assert (Result = Success, "page builds strictly " & Result'Image);
      R.Render (Page, 72.0, Picture, Messages, Result, (others => <>));
      Assert (Result = Success and then At_Point (100, 50).R > 200 and then At_Point (100, 50).G > 200
              and then At_Point (100, 50).B < 100, "yellow over the white page");
      Assert (At_Point (40, 50).R < 60 and then At_Point (40, 50).G < 60, "the black square shows through");
      Items (1).Kind := Copies.Line;
      Items (1).Line_End := (190.0, 50.0);
      Assert (Copy (W.Bytes, Items, Invalid_Argument)'Length = 0,
              "only ink is a highlighter");
   end Test_Marker;

   --  A triangle and an Approved stamp: /Vertices and /Name, outlines and the stamp's text drawn.
   procedure Test_Polygon_And_Stamp (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Original : constant Byte_Array := Source;
      Items : Copies.Markup_Vectors.Vector;
      Corners : Copies.Point_Vectors.Vector;
      Doc : Documents.Document;
      List : Annotations.Annotation_List;
      Messages : Diagnostics.Diagnostic_List;
      Result : Status;
      Page : DL.Display_List;
      Picture : R.Surface;
      Red : constant Copies.Colour := (1.0, 0.0, 0.0);
      function Text_Drawn return Boolean is
        (for some X in 70 .. 130 => (for some Y in 62 .. 82 => Red_At (Picture, X, Y)));
   begin
      Corners.Append (Geometry.Point'(10.0, 10.0));
      Corners.Append (Geometry.Point'(90.0, 10.0));
      Corners.Append (Geometry.Point'(50.0, 45.0));
      Items.Append (Copies.Markup'(Kind => Copies.Polygon, Line_Width => 2.0, Colour => Red, others => <>));
      Items (1).Strokes.Append (Corners);
      Items.Append (Copies.Markup'(Kind => Copies.Stamp, Box => Box (20.0, 55.0, 180.0, 95.0), Line_Width => 2.0,
                                   Colour => Red, Contents => To_Unbounded_String ("Approved"), others => <>));
      Items.Append (Copies.Markup'(Kind => Copies.Stamp, Box => Box (150.0, 5.0, 195.0, 30.0), Line_Width => 2.0,
                                   Colour => Red, Contents => To_Unbounded_String ("GODKENDT"),
                                   Stamp_Name => To_Unbounded_String ("Approved"), others => <>));
      declare
         Data : constant Byte_Array := Copy (Original, Items);
         Update : constant String := [for I in Original'Length + 1 .. Data'Length => Character'Val (Data (I))];
      begin
         Assert (Ada.Strings.Fixed.Index (Update, "/Subtype/Polygon") > 0
                 and then Ada.Strings.Fixed.Index (Update, "/Vertices[") > 0
                 and then Ada.Strings.Fixed.Index (Update, "/Subtype/Stamp") > 0
                 and then Ada.Strings.Fixed.Index (Update, "/Name/Approved") > 0
                 and then Ada.Strings.Fixed.Index
                   (Update, "/Name/Approved", Ada.Strings.Fixed.Index (Update, "/Name/Approved") + 1) > 0,
                 "vertices and the stamps' names");
         Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Repair => False);
         Assert (Result = Success, "opens strictly " & Result'Image);
      end;
      Annotations.Get_Annotations (Doc, 1, List, Messages, Result);
      Assert (Result = Success and then List.Length = 3 and then List.Element (1).Kind = Annotations.Polygon
              and then List.Element (2).Kind = Annotations.Stamp and then List.Element (1).Has_Appearance
              and then List.Element (2).Has_Appearance, "a polygon and a stamp with appearances");
      Documents.Set_Standard_Font_Directory (Doc, Font_Files.Fonts_Dir, Result);
      Assert (Result = Success, "font directory");
      DL.Build (Page, Doc, 1, Messages, Result, DL.Strict);
      Assert (Result = Success, "page builds strictly " & Result'Image);
      R.Render (Page, 72.0, Picture, Messages, Result, (others => <>));
      Assert (Result = Success, "renders " & Result'Image);
      Assert (Red_At (Picture, 50, 10), "the triangle's base");
      Assert ((for some Y in 25 .. 30 => Red_At (Picture, 70, Y)), "the triangle's right side");
      Assert ((for some Y in 25 .. 30 => Red_At (Picture, 30, Y)), "the triangle is closed");
      Assert (not Red_At (Picture, 50, 25), "the triangle is hollow");
      Assert (Red_At (Picture, 100, 56) and then Red_At (Picture, 21, 75) and then Text_Drawn,
              "the stamp's frame and text");
      Items (3).Stamp_Name := To_Unbounded_String ("Godkendt");
      Assert (Copy (Original, Items, Invalid_Argument)'Length = 0, "a stamp name that is not standard");
      Items (3).Stamp_Name := To_Unbounded_String ("Approved");
      Items (1).Strokes (1).Delete_Last;
      Assert (Copy (Original, Items, Invalid_Argument)'Length = 0, "a polygon of two corners");
      Items (1).Strokes (1).Append (Geometry.Point'(50.0, 45.0));
      Items (2).Contents := Null_Unbounded_String;
      Assert (Copy (Original, Items, Invalid_Argument)'Length = 0, "a stamp without text");
   end Test_Polygon_And_Stamp;

   procedure Test_Refusals (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Items : Copies.Markup_Vectors.Vector;
      procedure Refused (Label : String) is
      begin
         Assert (Copy (Source, Items, Invalid_Argument)'Length = 0, Label & ": nothing emitted");
         Items := Drawings;
      end Refused;
   begin
      Items := Drawings;
      Items (1).Strokes.Clear;
      Refused ("no strokes");
      Items (1).Strokes (1).Delete_Last (2);
      Refused ("one point");
      Items (1).Line_Width := 0.0;
      Refused ("thin line");
      Items (2).Box := Box (10.0, 10.0, 10.5, 20.0);
      Refused ("narrow box");
      Items (3).Box.Upper_Right.X := Long_Float'Last;
      Refused ("huge box");
      Items (4).Font_Size := 100.0;
      Refused ("large text");
   end Test_Refusals;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Upright'Access, "D44-01 drawings on an upright page");
      Register_Routine (T, Test_Turned'Access, "D44-02 drawings on a turned page");
      Register_Routine (T, Test_Refusals'Access, "D44-03 refused drawings");
      Register_Routine (T, Test_Line'Access, "D44-04 a line with an arrowhead");
      Register_Routine (T, Test_Marker'Access, "D44-05 a highlighter stroke");
      Register_Routine (T, Test_Polygon_And_Stamp'Access, "D44-06 a polygon and a stamp");
   end Register_Tests;

end Pdflib.Testing.Test_Drawings;
