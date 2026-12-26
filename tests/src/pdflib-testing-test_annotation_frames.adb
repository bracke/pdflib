with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Strings.Wide_Wide_Unbounded;
with AUnit.Assertions;
with Pdflib.Annotation_Copies;
with Pdflib.Annotations;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Limits;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Annotation_Frames is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Ada.Strings.Wide_Wide_Unbounded;
   use type Byte;

   package Copies renames Pdflib.Annotation_Copies;
   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte);

   Received : Byte_Vectors.Vector;

   procedure Collect (Data : Byte_Array) is
   begin
      for B of Data loop
         Received.Append (B);
      end loop;
   end Collect;

   function Text_Of (V : Byte_Vectors.Vector) return String is
     ([for I in 1 .. Natural (V.Length) => Character'Val (V (I))]);

   function Has (Part : String) return Boolean is (Ada.Strings.Fixed.Index (Text_Of (Received), Part) > 0);

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D46 annotation frames and colours");
   end Name;

   --  One page whose /Annots holds, in order: a red square with margins and an appearance, ink with an
   --  appearance, a highlight, a stamp, a locked line and a line whose /L is an indirect array.
   function Source return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 100] >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /Annots [4 0 R 5 0 R 6 0 R 7 0 R 8 0 R 9 0 R] >>");
      W.Object (4, "<< /Type /Annot /Subtype /Square /Rect [20 20 60 60] /C [1 0 0] /RD [2 2 2 2]"
                & " /AP << /N 11 0 R >> >>");
      W.Object (5, "<< /Type /Annot /Subtype /Ink /Rect [10 10 30 30] /InkList [[10 10 30 30]]"
                & " /AP << /N 11 0 R >> >>");
      W.Object (6, "<< /Type /Annot /Subtype /Highlight /Rect [0 0 40 10] /QuadPoints [0 10 40 10 0 0 40 0] >>");
      W.Object (7, "<< /Type /Annot /Subtype /Stamp /Rect [100 50 150 90] /Name /Approved >>");
      W.Object (8, "<< /Type /Annot /Subtype /Line /Rect [0 50 50 60] /L [0 55 50 55] /F 128 >>");
      W.Object (9, "<< /Type /Annot /Subtype /Line /Rect [0 70 50 80] /L 10 0 R >>");
      W.Object (10, "[0 75 50 75]");
      W.Stream (11, "/Type /XObject /Subtype /Form /BBox [0 0 40 40]", "0 g 0 0 40 40 re S");
      W.Classic_Xref ("<< /Size 12 /Root 1 0 R >>");
      return W.Bytes;
   end Source;

   --  The annotation rectangles of the source, in canonical page space.
   function Rects (Data : Byte_Array) return Annotations.Annotation_List is
      Doc : Documents.Document;
      List : Annotations.Annotation_List;
      Messages : Diagnostics.Diagnostic_List;
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Repair => False);
      Assert (Result = Success and then not Doc.Was_Repaired, "the document opens strictly " & Result'Image);
      Annotations.Get_Annotations (Doc, 1, List, Messages, Result);
      Assert (Result = Success, "annotations " & Result'Image);
      return List;
   end Rects;

   --  A rectangle moved by DX and made Widen times as wide.
   function Moved (R : Geometry.Rectangle; DX : Long_Float; Widen : Long_Float := 1.0) return Geometry.Rectangle is
     ((R.Lower_Left.X + DX, R.Lower_Left.Y),
      (R.Lower_Left.X + DX + Widen * Geometry.Width (R), R.Upper_Right.Y));

   function Near (A, B : Geometry.Rectangle) return Boolean is
     (abs (A.Lower_Left.X - B.Lower_Left.X) < 0.01 and then abs (A.Lower_Left.Y - B.Lower_Left.Y) < 0.01
      and then abs (A.Upper_Right.X - B.Upper_Right.X) < 0.01
      and then abs (A.Upper_Right.Y - B.Upper_Right.Y) < 0.01);

   function Edit (Position : Positive; Action : Copies.Edit_Action := Copies.Keep_Contents; Text : String := "")
                  return Copies.Annotation_Edit is
     (Page => 1, Position => Position, Action => Action, Contents => To_Unbounded_String (Text), others => <>);

   procedure Copy (Data : Byte_Array; Edits : Copies.Edit_Vectors.Vector; Expect : Status) is
      Doc : Documents.Document;
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
      Assert (Result = Success, "open source " & Result'Image);
      Received.Clear;
      Copies.Write (Doc, Copies.Markup_Vectors.Empty_Vector, Copies.Fill_Vectors.Empty_Vector, Edits,
                    Collect'Access, Result);
      Assert (Result = Expect, "write " & Result'Image & ", expected " & Expect'Image);
   end Copy;

   --  The square moves right and doubles in width in blue, the ink and the highlight move, the highlight
   --  gets new text; their points and margins follow.
   procedure Test_Frames (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Original : constant Byte_Array := Source;
      Before : constant Annotations.Annotation_List := Rects (Original);
      Square : Copies.Annotation_Edit := Edit (1);
      Ink : Copies.Annotation_Edit := Edit (2);
      Mark : Copies.Annotation_Edit := Edit (3, Copies.Replace_Contents, "moved");
   begin
      Square.Reframe := True;
      Square.Frame := Moved (Before.Element (1).Rect, 100.0, 2.0);
      Square.Recolour := True;
      Square.Colour := (0.0, 0.0, 1.0);
      Ink.Reframe := True;
      Ink.Frame := Moved (Before.Element (2).Rect, 10.0);
      Mark.Reframe := True;
      Mark.Frame := Moved (Before.Element (3).Rect, 50.0);
      Copy (Original, [Square, Ink, Mark], Success);
      Assert (Has ("/Rect[ 120 20 200 60]") and then Has ("/RD[ 4 2 4 2]") and then Has ("/C[0 0 1]"),
              "the square's frame, margins and colour");
      Assert (Has ("/InkList[[ 20 10 40 30]]"), "the ink stroke follows its frame");
      Assert (Has ("/QuadPoints[ 50 10 90 10 50 0 90 0]"), "the highlight's quads follow its frame");
      declare
         Copy_Bytes : constant Byte_Array := [for I in 1 .. Natural (Received.Length) => Received (I)];
         After : constant Annotations.Annotation_List := Rects (Copy_Bytes);
      begin
         Assert (Copy_Bytes (1 .. Original'Length) = Original, "the original bytes come first, unchanged");
         Assert (Near (After.Element (1).Rect, Square.Frame) and then Near (After.Element (2).Rect, Ink.Frame)
                 and then Near (After.Element (3).Rect, Mark.Frame), "the frames read back in canonical space");
         Assert (not After.Element (1).Has_Appearance, "the recoloured square lost its old appearance");
         Assert (After.Element (2).Has_Appearance, "the moved ink keeps its appearance");
         Assert (To_Wide_Wide_String (After.Element (3).Contents.Text) = "moved", "the highlight has its new text");
         Assert (Near (After.Element (4).Rect, Before.Element (4).Rect), "the stamp is unchanged");
      end;
   end Test_Frames;

   procedure Test_Refusals (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Before : constant Annotations.Annotation_List := Rects (Source);
      procedure Refused (Label : String; Item : Copies.Annotation_Edit; Expect : Status := Invalid_Argument) is
      begin
         Copy (Source, [Item], Expect);
         Assert (Received.Is_Empty, Label & ": nothing emitted");
      end Refused;
      Thin, Stamp, Locked, Indirect : Copies.Annotation_Edit := Edit (1);
   begin
      Refused ("nothing to change", Edit (1));
      Thin.Reframe := True;
      Thin.Frame := ((10.0, 10.0), (10.5, 40.0));
      Refused ("less than a point wide", Thin);
      Stamp := Edit (4);
      Stamp.Recolour := True;
      Refused ("a stamp cannot be recoloured", Stamp);
      Locked := Edit (5);
      Locked.Reframe := True;
      Locked.Frame := Moved (Before.Element (5).Rect, 10.0);
      Refused ("locked", Locked);
      Indirect := Edit (6);
      Indirect.Reframe := True;
      Indirect.Frame := Moved (Before.Element (6).Rect, 10.0);
      Refused ("indirect /L", Indirect, Unsupported_Feature);
   end Test_Refusals;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Frames'Access, "D46-01 moved, resized and recoloured annotations in a copy");
      Register_Routine (T, Test_Refusals'Access, "D46-02 refusals emit nothing");
   end Register_Tests;

end Pdflib.Testing.Test_Annotation_Frames;
