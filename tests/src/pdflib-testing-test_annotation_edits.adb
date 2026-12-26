with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Strings.Wide_Wide_Unbounded;
with AUnit.Assertions;
with Pdflib.Annotation_Copies;
with Pdflib.Annotations;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Limits;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Annotation_Edits is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Ada.Strings.Wide_Wide_Unbounded;
   use type Pdflib.Annotations.Annotation_Kind;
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

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D45 annotation edits");
   end Name;

   --  One page whose /Annots holds, in order: a link, a square with a pop-up, the pop-up, a free text with an
   --  appearance, a note whose contents are locked, a locked square, a widget and a direct circle.
   function Source return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 100] >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /Annots [4 0 R 5 0 R 6 0 R 7 0 R 9 0 R 10 0 R 11 0 R"
                & " << /Type /Annot /Subtype /Circle /Rect [0 0 5 5] >>] >>");
      W.Object (4, "<< /Type /Annot /Subtype /Link /Rect [0 0 10 10] >>");
      W.Object (5, "<< /Type /Annot /Subtype /Square /Rect [20 20 60 60] /Contents (old) /Popup 6 0 R >>");
      W.Object (6, "<< /Type /Annot /Subtype /Popup /Rect [100 20 180 60] /Parent 5 0 R >>");
      W.Object (7, "<< /Type /Annot /Subtype /FreeText /Rect [20 70 120 90] /Contents (hello)"
                & " /DA (/Helv 12 Tf 0 g) /AP << /N 8 0 R >> >>");
      W.Stream (8, "/Type /XObject /Subtype /Form /BBox [0 0 100 20]", "0 g 0 0 100 20 re f");
      W.Object (9, "<< /Type /Annot /Subtype /Text /Rect [150 70 170 90] /Contents (fixed) /F 512 >>");
      W.Object (10, "<< /Type /Annot /Subtype /Square /Rect [70 20 90 40] /F 128 >>");
      W.Object (11, "<< /Type /Annot /Subtype /Widget /Rect [100 70 140 80] /FT /Tx /T (name) >>");
      W.Classic_Xref ("<< /Size 12 /Root 1 0 R >>");
      return W.Bytes;
   end Source;

   function Edit (Position : Positive; Action : Copies.Edit_Action; Text : String := "")
                  return Copies.Annotation_Edit is
     (Page => 1, Position => Position, Action => Action, Contents => To_Unbounded_String (Text), others => <>);

   --  Writes a copy of Data with Edits and Items; Received holds it.
   procedure Copy (Data : Byte_Array; Edits : Copies.Edit_Vectors.Vector; Expect : Status;
                   Items : Copies.Markup_Vectors.Vector := Copies.Markup_Vectors.Empty_Vector)
   is
      Doc : Documents.Document;
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
      Assert (Result = Success, "open source " & Result'Image);
      Received.Clear;
      Copies.Write (Doc, Items, Copies.Fill_Vectors.Empty_Vector, Edits, Collect'Access, Result);
      Assert (Result = Expect, "write " & Result'Image & ", expected " & Expect'Image);
   end Copy;

   --  The square and its pop-up leave, the free text gets new text and no appearance, a note joins them.
   procedure Test_Edits (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Original : constant Byte_Array := Source;
      Doc, Before : Documents.Document;
      List : Annotations.Annotation_List;
      Messages : Diagnostics.Diagnostic_List;
      Result : Status;
      Note : Copies.Markup_Vectors.Vector;
   begin
      Documents.Open_Memory (Before, Original, Limits.Default_Profile, Result, Repair => False);
      Annotations.Get_Annotations (Before, 1, List, Messages, Result);
      Assert (Result = Success and then List.Length = 8 and then List.Element (4).Has_Appearance,
              "the source's eight annotations read, the free text with its appearance");
      Note.Append (Copies.Markup'(Kind => Copies.Note, Anchor => (50.0, 50.0), Contents => To_Unbounded_String ("new"),
                                  others => <>));
      Copy (Original, [Edit (2, Copies.Remove), Edit (4, Copies.Replace_Contents, "goodbye")], Success, Note);
      declare
         Copy_Bytes : constant Byte_Array := [for I in 1 .. Natural (Received.Length) => Received (I)];
      begin
         Assert (Copy_Bytes (1 .. Original'Length) = Original, "the original bytes come first, unchanged");
         Documents.Open_Memory (Doc, Copy_Bytes, Limits.Default_Profile, Result, Repair => False);
      end;
      Assert (Result = Success and then not Doc.Was_Repaired, "the copy opens strictly " & Result'Image);
      Annotations.Get_Annotations (Doc, 1, List, Messages, Result);
      Assert (Result = Success, "annotations " & Result'Image);
      Assert (List.Length = 7, "the square and its pop-up are gone, the note is added; got" & List.Length'Image);
      Assert (List.Element (1).Kind = Annotations.Link, "the link stays first");
      Assert (List.Element (2).Kind = Annotations.Free_Text, "the free text follows");
      Assert (To_Wide_Wide_String (List.Element (2).Contents.Text) = "goodbye", "the free text has its new text");
      Assert (not List.Element (2).Has_Appearance, "the free text lost its old appearance");
      Assert (To_Wide_Wide_String (List.Element (3).Contents.Text) = "fixed", "the locked note is unchanged");
      Assert (List.Element (7).Kind = Annotations.Text, "the added note comes last");
      Assert (Ada.Strings.Fixed.Index (Text_Of (Received), "/DA (/Helv 12 Tf 0 g)") > 0,
              "the free text keeps its other entries");
   end Test_Edits;

   procedure Test_Refusals (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      procedure Refused (Label : String; Edits : Copies.Edit_Vectors.Vector; Expect : Status := Invalid_Argument) is
      begin
         Copy (Source, Edits, Expect);
         Assert (Received.Is_Empty, Label & ": nothing emitted");
      end Refused;
      Bad_Page : Copies.Annotation_Edit := Edit (1, Copies.Remove);
   begin
      Bad_Page.Page := 2;
      Refused ("nothing to do", Copies.Edit_Vectors.Empty_Vector);
      Refused ("page", [Bad_Page]);
      Refused ("past the end", [Edit (9, Copies.Remove)]);
      Refused ("twice", [Edit (2, Copies.Remove), Edit (2, Copies.Replace_Contents, "x")]);
      Refused ("pop-up", [Edit (3, Copies.Remove)]);
      Refused ("widget", [Edit (7, Copies.Remove)]);
      Refused ("locked", [Edit (6, Copies.Remove)]);
      Refused ("locked contents", [Edit (5, Copies.Replace_Contents, "x")]);
      Refused ("UTF-8", [Edit (2, Copies.Replace_Contents, [1 => Character'Val (16#C3#)])]);
      Refused ("direct", [Edit (8, Copies.Remove)], Unsupported_Feature);
      Copy (Source, [Edit (5, Copies.Remove)], Success);
      Assert (not Received.Is_Empty, "a note whose contents are locked can still be removed");
   end Test_Refusals;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Edits'Access, "D45-01 removed annotations and new text in a copy");
      Register_Routine (T, Test_Refusals'Access, "D45-02 refusals emit nothing");
   end Register_Tests;

end Pdflib.Testing.Test_Annotation_Edits;
