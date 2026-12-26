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
with Pdflib.Limits;
with Pdflib.Rendering;
with Pdflib.Testing.Encryptor;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Saving_Repaired is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Ada.Strings.Wide_Wide_Unbounded;
   use type Pdflib.Annotations.Annotation_Kind;
   use type Byte;

   package Copies renames Pdflib.Annotation_Copies;
   package Enc renames Pdflib.Testing.Encryptor;
   package DL renames Pdflib.Display_Lists;
   package R renames Pdflib.Rendering;
   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte);

   Received : Byte_Vectors.Vector;
   Catalog : aliased constant String := "<< /Type /Catalog /Pages 2 0 R >>";
   Pages : aliased constant String := "<< /Type /Pages /Kids [3 0 R] /Count 1 >>";
   ID : constant String := "0123456789abcdef";

   procedure Collect (Data : Byte_Array) is
   begin
      for B of Data loop
         Received.Append (B);
      end loop;
   end Collect;

   function Text_Of (Data : Byte_Array) return String is ([for I in Data'Range => Character'Val (Data (I))]);

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D52 copies of repaired and encrypted documents");
   end Name;

   --  A yellow highlight over (20, 30) .. (80, 40) and a note, both with text.
   function Markups return Copies.Markup_Vectors.Vector is
      Result : Copies.Markup_Vectors.Vector;
      Mark : Copies.Markup;
   begin
      Mark.Kind := Copies.Highlight;
      Mark.Quads.Append (Copies.Quad'[(20.0, 30.0), (80.0, 30.0), (80.0, 40.0), (20.0, 40.0)]);
      Mark.Colour := (1.0, 0.9, 0.2);
      Mark.Contents := To_Unbounded_String ("secret words");
      Mark.Modified := "20261226120000";
      Result.Append (Mark);
      Mark := (Kind => Copies.Note, Anchor => (150.0, 60.0), Contents => To_Unbounded_String ("note"),
               others => <>);
      Result.Append (Mark);
      return Result;
   end Markups;

   --  The copy of Data with Markups, opened with Password; Expect is what writing returns.
   function Copy (Data : Byte_Array; Password : String := ""; Expect : Status := Success) return Byte_Array is
      Doc : Documents.Document;
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Password => Password);
      Assert (Result = Success, "open source " & Result'Image);
      Received.Clear;
      Copies.Write (Doc, Markups, Collect'Access, Result);
      Assert (Result = Expect, "write " & Result'Image & ", expected " & Expect'Image);
      return [for I in 1 .. Natural (Received.Length) => Received (I)];
   end Copy;

   --  The copy opens without repair, with both annotations and their text, and the highlight's
   --  appearance stream draws yellow at (50, 35).
   procedure Check (Original, Data : Byte_Array; Label : String; Password : String := "") is
      Doc : Documents.Document;
      List : Annotations.Annotation_List;
      Messages : Diagnostics.Diagnostic_List;
      Result : Status;
      Page : DL.Display_List;
      Picture : R.Surface;
   begin
      Assert (Data'Length > Original'Length and then Data (1 .. Original'Length) = Original,
              Label & ": the original bytes come first");
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Password => Password, Repair => False);
      Assert (Result = Success and then not Doc.Was_Repaired, Label & ": opens without repair " & Result'Image);
      Annotations.Get_Annotations (Doc, 1, List, Messages, Result);
      Assert (Result = Success and then List.Length = 2, Label & ": two annotations" & List.Length'Image);
      Assert (List.Element (1).Kind = Annotations.Highlight
              and then To_Wide_Wide_String (List.Element (1).Contents.Text) = "secret words"
              and then List.Element (2).Kind = Annotations.Text
              and then To_Wide_Wide_String (List.Element (2).Contents.Text) = "note", Label & ": text read back");
      DL.Build (Page, Doc, 1, Messages, Result);
      Assert (Result = Success, Label & ": page builds " & Result'Image);
      R.Render (Page, 72.0, Picture, Messages, Result, (others => <>));
      Assert (Result = Success, Label & ": renders " & Result'Image);
      declare
         P : constant R.Pixel_Value := R.Pixel (Picture, 50, R.Height (Picture) - 1 - 35);
      begin
         Assert (P.R > 200 and then P.G > 180 and then P.B < 120, Label & ": the highlight's appearance draws");
      end;
   end Check;

   procedure Page_Objects (W : in out Writer.Writer) is
   begin
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] >>");
   end Page_Objects;

   --  A file whose startxref points nowhere: repair rebuilds the cross-reference by scanning.
   procedure Test_Repaired (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      Page_Objects (W);
      W.Raw ("trailer" & ASCII.LF & "<< /Size 4 /Root 1 0 R >>" & ASCII.LF & "startxref" & ASCII.LF & "0"
             & ASCII.LF & "%%EOF" & ASCII.LF);
      declare
         Original : constant Byte_Array := W.Bytes;
         Data : constant Byte_Array := Copy (Original);
         Tail : constant String := Text_Of (Data (Original'Length + 1 .. Data'Last));
      begin
         Check (Original, Data, "repaired");
         Assert (Ada.Strings.Fixed.Index (Tail, "/Prev") = 0 and then Ada.Strings.Fixed.Index (Tail, " f") > 0,
                 "a complete table from object 0, without /Prev");
      end;
   end Test_Repaired;

   --  The catalog and page tree are members of an object stream, behind a broken startxref: the
   --  update's cross-reference stream lists them as members (type 2 rows).
   procedure Test_Repaired_Members (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      W : Writer.Writer;
   begin
      W.Header;
      W.Object_Stream (4, 1, [Catalog'Access, Pages'Access]);
      Page_Objects (W);
      W.Stream_Xref (5, " /Root 1 0 R", With_Eof => False);
      W.Raw ("startxref" & ASCII.LF & "7" & ASCII.LF & "%%EOF" & ASCII.LF);
      declare
         Original : constant Byte_Array := W.Bytes;
      begin
         Check (Original, Copy (Original), "repaired, with object streams");
      end;
   end Test_Repaired_Members;

   --  The same page encrypted with Settings and the user password "u".
   function Encrypted (Settings : Enc.Config) return Byte_Array is
      E : constant Enc.Encryption := Enc.Make (Settings, "u", "owner", ID);
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      Page_Objects (W);
      W.Object (4, Enc.Dictionary (E));
      W.Classic_Xref ("<< /Size 5 /Root 1 0 R /Encrypt 4 0 R /ID [" & Enc.Hex (ID) & " " & Enc.Hex (ID) & "] >>");
      return W.Bytes;
   end Encrypted;

   --  Strings and the highlight's appearance stream are encrypted with the document's key: the copy
   --  reads back through the password, and the plain text is nowhere in the update.
   procedure Test_Encrypted (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      type Case_Config is record
         Label : access constant String;
         Settings : Enc.Config;
      end record;
      RC4_Label : aliased constant String := "RC4 128";
      AES_Label : aliased constant String := "AESV2";
      AES3_Label : aliased constant String := "AESV3";
      Cases : constant array (1 .. 3) of Case_Config :=
        [(RC4_Label'Access, (Version => 2, Revision => 3, Key_Bytes => 16, Strings => Enc.RC4, Streams => Enc.RC4,
                             others => <>)),
         (AES_Label'Access, (Version => 4, Revision => 4, others => <>)),
         (AES3_Label'Access, (Version => 5, Revision => 6, Key_Bytes => 32, Strings => Enc.AESV3,
                              Streams => Enc.AESV3, others => <>))];
   begin
      for C of Cases loop
         declare
            Original : constant Byte_Array := Encrypted (C.Settings);
            Data : constant Byte_Array := Copy (Original, "u");
            Tail : constant String := Text_Of (Data (Original'Length + 1 .. Data'Last));
            --  "secret words" in the writer's hexadecimal.
            Plain : constant String := "736563726574";
         begin
            Check (Original, Data, C.Label.all, "u");
            Assert (Ada.Strings.Fixed.Index (Tail, Plain) = 0, C.Label.all & ": the text is encrypted");
            Assert (Ada.Strings.Fixed.Index (Tail, "/Encrypt 4 0 R") > 0, C.Label.all & ": the trailer keeps /Encrypt");
         end;
      end loop;
   end Test_Encrypted;

   --  A page tree rebuilt from loose page objects is still refused: a cross-reference alone does not fix it.
   --  The catalog names a missing tree, so repair rebuilds the page list from the loose page, which
   --  inherits its MediaBox from a node the catalog never reaches. The copy writes a new tree and the page
   --  with that MediaBox on it, and opens without repair at the same size (D53).
   procedure Test_Rebuilt_Pages (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 5 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 100] >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R >>");
      W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
      declare
         Original : constant Byte_Array := W.Bytes;
         Data : constant Byte_Array := Copy (Original);
         Text : constant String := Text_Of (Data (Original'Length + 1 .. Data'Last));
         Doc : Documents.Document;
         Result : Status;
         Page : DL.Display_List;
         Picture : R.Surface;
         Messages : Diagnostics.Diagnostic_List;
      begin
         Check (Original, Data, "rebuilt page tree");
         Assert (Ada.Strings.Fixed.Index (Text, "/Type/Pages/Kids[ 3 0 R]/Count 1") > 0, "a new tree: " & Text);
         Assert (Ada.Strings.Fixed.Index (Text, "/MediaBox [0 0 200 100]") > 0, "the inherited box on the page");
         Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Repair => False);
         DL.Build (Page, Doc, 1, Messages, Result);
         R.Render (Page, 72.0, Picture, Messages, Result, (others => <>));
         Assert (Result = Success and then R.Width (Picture) = 200 and then R.Height (Picture) = 100,
                 "the page keeps its size");
      end;
   end Test_Rebuilt_Pages;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Repaired'Access, "D52-01 a repaired document's copy carries a complete table");
      Register_Routine (T, Test_Repaired_Members'Access, "D52-02 members of object streams in a complete table");
      Register_Routine (T, Test_Encrypted'Access, "D52-03 an encrypted document's update is encrypted");
      Register_Routine (T, Test_Rebuilt_Pages'Access, "D53-01 a rebuilt page tree is written again");
   end Register_Tests;

end Pdflib.Testing.Test_Saving_Repaired;
