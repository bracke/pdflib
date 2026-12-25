with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Ada.Strings.Wide_Wide_Unbounded;
with AUnit.Assertions;
with Pdflib.Annotation_Copies;
with Pdflib.Annotations;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Limits;
with Pdflib.Testing.Encryptor;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Annotation_Copies is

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

   function Bytes_Of (V : Byte_Vectors.Vector) return Byte_Array is
     ([for I in 1 .. Natural (V.Length) => V (I)]);

   function Text_Of (Data : Byte_Array) return String is
     ([for I in Data'Range => Character'Val (Data (I))]);

   Greeting : constant Wide_Wide_String := "Gr" & Wide_Wide_Character'Val (16#FC#) & Wide_Wide_Character'Val (16#DF#)
     & "e " & Wide_Wide_Character'Val (16#1_D11E#);

   function UTF8 (Text : Wide_Wide_String) return String is
     (Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode (Text));

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D41 annotation copies");
   end Name;

   --  One page with an existing link in an indirect /Annots array; Page_Extra goes into the page dictionary.
   function Source (Streams : Boolean := False; Page_Extra : String := "") return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 100] >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /Annots 5 0 R" & Page_Extra & " >>");
      W.Object (4, "<< /Type /Annot /Subtype /Link /Rect [0 0 10 10] >>");
      W.Object (5, "[4 0 R]");
      if Streams then
         W.Stream_Xref (6, " /Root 1 0 R");
      else
         W.Classic_Xref ("<< /Size 6 /Root 1 0 R >>");
      end if;
      return W.Bytes;
   end Source;

   function Box (X0, Y0, X1, Y1 : Long_Float) return Copies.Quad is
     [(X0, Y0), (X1, Y0), (X1, Y1), (X0, Y1)];

   function Markups return Copies.Markup_Vectors.Vector is
      Result : Copies.Markup_Vectors.Vector;
      Mark : Copies.Markup;
   begin
      Mark.Kind := Copies.Highlight;
      Mark.Quads.Append (Box (20.0, 30.0, 80.0, 40.0));
      Mark.Colour := (1.0, 0.9, 0.2);
      Mark.Contents := To_Unbounded_String (UTF8 (Greeting));
      Mark.Name := To_Unbounded_String ("mark-1");
      Mark.Modified := "20261225120000";
      Result.Append (Mark);
      Mark := (Kind => Copies.Note, Anchor => (50.0, 60.0), Contents => To_Unbounded_String ("note"),
               others => <>);
      Result.Append (Mark);
      return Result;
   end Markups;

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
      return Bytes_Of (Received);
   end Copy;

   --  The annotations of page 1 of Data, opened without repair.
   function Read_Back (Data : Byte_Array) return Annotations.Annotation_List is
      Doc : Documents.Document;
      List : Annotations.Annotation_List;
      Messages : Pdflib.Diagnostics.Diagnostic_List;
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Repair => False);
      Assert (Result = Success, "open copy strictly " & Result'Image);
      Assert (not Doc.Was_Repaired, "copy needs no repair");
      Annotations.Get_Annotations (Doc, 1, List, Messages, Result);
      Assert (Result = Success, "annotations " & Result'Image);
      return List;
   end Read_Back;

   function Near (A, B : Long_Float) return Boolean is (abs (A - B) < 0.01);

   function Near (R : Geometry.Rectangle; X0, Y0, X1, Y1 : Long_Float) return Boolean is
     (Near (R.Lower_Left.X, X0) and then Near (R.Lower_Left.Y, Y0) and then Near (R.Upper_Right.X, X1)
      and then Near (R.Upper_Right.Y, Y1));

   procedure Check_Copy (Original, Result : Byte_Array; Label : String) is
      List : constant Annotations.Annotation_List := Read_Back (Result);
      H, N : Annotations.Annotation_Info;
   begin
      Assert (Result'Length > Original'Length and then Result (1 .. Original'Length) = Original,
              Label & ": the original bytes come first, unchanged");
      Assert (List.Length = 3, Label & ": three annotations, got" & List.Length'Image);
      Assert (List.Element (1).Kind = Annotations.Link, Label & ": the link stays first");
      H := List.Element (2);
      N := List.Element (3);
      Assert (H.Kind = Annotations.Highlight and then H.Has_Appearance, Label & ": highlight with appearance");
      Assert (Near (H.Rect, 20.0, 30.0, 80.0, 40.0), Label & ": highlight rectangle in canonical space");
      Assert (To_Wide_Wide_String (H.Contents.Text) = Greeting, Label & ": contents round-trip");
      Assert (To_Wide_Wide_String (H.Name.Text) = "mark-1" and then H.Modified.Present, Label & ": name and time");
      Assert (N.Kind = Annotations.Text and then Near (N.Rect, 40.0, 50.0, 60.0, 70.0),
              Label & ": note around its anchor");
   end Check_Copy;

   procedure Test_Classic (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Original : constant Byte_Array := Source;
      Result : constant Byte_Array := Copy (Original, Markups);
      Update : constant String := Text_Of (Result (Original'Length + 1 .. Result'Last));
   begin
      Check_Copy (Original, Result, "classic");
      Assert (Ada.Strings.Fixed.Index (Update, "trailer") > 0 and then Ada.Strings.Fixed.Index (Update, "/Prev") > 0,
              "a classic section with /Prev");
   end Test_Classic;

   procedure Test_Stream (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Original : constant Byte_Array := Source (Streams => True);
      Result : constant Byte_Array := Copy (Original, Markups);
      Update : constant String := Text_Of (Result (Original'Length + 1 .. Result'Last));
   begin
      Check_Copy (Original, Result, "stream");
      Assert (Ada.Strings.Fixed.Index (Update, "/Type/XRef") > 0
              and then Ada.Strings.Fixed.Index (Update, "trailer") = 0,
              "a cross-reference stream follows one");
   end Test_Stream;

   --  Canonical quads map back through rotation and the crop box.
   procedure Test_Rotated (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Original : constant Byte_Array := Source (Page_Extra => " /Rotate 90 /CropBox [10 10 190 90]");
   begin
      Check_Copy (Original, Copy (Original, Markups), "rotated");
   end Test_Rotated;

   --  A copy of a copy chains a second update.
   procedure Test_Again (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Once : constant Byte_Array := Copy (Source, Markups);
      Twice : constant Byte_Array := Copy (Once, Markups);
   begin
      Assert (Read_Back (Twice).Length = 5, "five annotations after two updates");
   end Test_Again;

   procedure Test_Refusals (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Items : Copies.Markup_Vectors.Vector := Markups;
      procedure Refused (Label : String; Data : Byte_Array; List : Copies.Markup_Vectors.Vector; Expect : Status) is
      begin
         Assert (Copy (Data, List, Expect)'Length = 0, Label & ": nothing emitted");
      end Refused;
   begin
      Refused ("empty", Source, Copies.Markup_Vectors.Empty_Vector, Invalid_Argument);
      Items (1).Page := 2;
      Refused ("page", Source, Items, Invalid_Argument);
      Items := Markups;
      Items (1).Quads.Clear;
      Refused ("no quads", Source, Items, Invalid_Argument);
      Items := Markups;
      Items (2).Contents := To_Unbounded_String ([1 => Character'Val (16#C3#)]);
      Refused ("UTF-8", Source, Items, Invalid_Argument);
      Items := Markups;
      Items (1).Modified := "2026-12-25 12:";
      Refused ("time", Source, Items, Invalid_Argument);
      declare
         W : Writer.Writer;
      begin
         W.Header;
         W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
         W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
         W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] >>");
         W.Raw ("trailer" & ASCII.LF & "<< /Size 4 /Root 1 0 R >>" & ASCII.LF & "startxref" & ASCII.LF & "0"
                & ASCII.LF & "%%EOF" & ASCII.LF);
         Refused ("repaired", W.Bytes, Markups, Unsupported_Feature);
      end;
      declare
         package Enc renames Pdflib.Testing.Encryptor;
         ID : constant String := "0123456789abcdef";
         E : constant Enc.Encryption := Enc.Make ((others => <>), "", "owner", ID);
         W : Writer.Writer;
      begin
         W.Header;
         W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
         W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
         W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] >>");
         W.Object (4, Enc.Dictionary (E));
         W.Classic_Xref ("<< /Size 5 /Root 1 0 R /Encrypt 4 0 R /ID [" & Enc.Hex (ID) & " " & Enc.Hex (ID) & "] >>");
         Refused ("encrypted", W.Bytes, Markups, Unsupported_Feature);
      end;
   end Test_Refusals;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Classic'Access, "D41-01 classic update keeps the original and adds both kinds");
      Register_Routine (T, Test_Stream'Access, "D41-02 a cross-reference stream gets a stream update");
      Register_Routine (T, Test_Rotated'Access, "D41-03 canonical geometry maps through rotation and crop box");
      Register_Routine (T, Test_Again'Access, "D41-04 updates chain");
      Register_Routine (T, Test_Refusals'Access, "D41-05 refusals emit nothing");
   end Register_Tests;

end Pdflib.Testing.Test_Annotation_Copies;
