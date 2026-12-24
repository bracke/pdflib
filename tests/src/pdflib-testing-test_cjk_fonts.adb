with Ada.Directories;
with Ada.Strings.Unbounded;
with AUnit.Assertions;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Internal.Font_Substitutes;
with Pdflib.Internal.Test_Support;
with Pdflib.Limits;
with Pdflib.Testing.Font_Builder;
with Pdflib.Testing.Font_Files;
with Pdflib.Text;

package body Pdflib.Testing.Test_CJK_Fonts is
   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Pdflib.Testing.Font_Files;
   use type Pdflib.Display_Commands.Command_Kind;
   use type Pdflib.Display_Commands.Segment_Kind;

   package DC renames Pdflib.Display_Commands;
   package DL renames Pdflib.Display_Lists;
   package Diag renames Pdflib.Diagnostics;
   package Docs renames Pdflib.Documents;
   package FB renames Pdflib.Testing.Font_Builder;
   package Support renames Pdflib.Internal.Test_Support;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D31 CJK substitutes for CID fonts without a program");
   end Name;

   ---------------------------------------------------------------------------
   --  Fixtures: the test TrueType font with a CJK cmap (glyph 1 a square of
   --  advance 700 at U+3042 and U+D55C, glyph 2 a triangle of advance 600 at
   --  U+65E5, glyph 4 a quadratic arch of advance 500 at U+672C), alone and as
   --  face 1 of a collection whose face 0 maps only Latin letters.

   function CJK_Font return String is (Support.Artifact_Dir & "/d31-cjk.ttf");
   function Pair_Font return String is (Support.Artifact_Dir & "/d31-pair.ttc");
   function Vertical_Font return String is (Support.Artifact_Dir & "/d31-vertical.ttf");

   procedure Write_Fonts is
   begin
      Support.Write_File (CJK_Font, FB.TrueType (FB.CJK_Unicode));
      Support.Write_File (Vertical_Font, FB.TrueType (FB.CJK_Unicode, Vertical_Forms => True));
      Support.Write_File (Pair_Font, FB.Collection (FB.TrueType (FB.Unicode_And_Mac), FB.TrueType (FB.CJK_Unicode)));
   end Write_Fonts;

   type Role_Setting is record
      Collection : Docs.CJK_Collection;
      Style      : Docs.CJK_Style;
      Path       : Unbounded_String;
      Face       : Natural := 0;
   end record;

   type Role_List is array (Positive range <>) of Role_Setting;

   function Role (Collection : Docs.CJK_Collection; Style : Docs.CJK_Style; Path : String; Face : Natural := 0)
                  return Role_Setting is (Collection, Style, To_Unbounded_String (Path), Face);

   No_Roles : constant Role_List (1 .. 0) := [others => <>];

   function Japan1_Sans return Role_List is [1 => Role (Docs.Japan1, Docs.Sans, CJK_Font)];

   procedure Build
     (Data     : Byte_Array;
      Roles    : Role_List;
      List     : in out DL.Display_List;
      Messages : out Diag.Diagnostic_List;
      Result   : out Status;
      Mode     : DL.Build_Mode := DL.Strict;
      Profile  : Limits.Limit_Profile := Limits.Default_Profile)
   is
      Doc : Docs.Document;
   begin
      Docs.Open_Memory (Doc, Data, Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
      for R of Roles loop
         Docs.Set_CJK_Font (Doc, R.Collection, R.Style, To_String (R.Path), Result, R.Face);
         Assert (Result = Success, "Set_CJK_Font " & To_String (R.Path) & ": " & Result'Image);
      end loop;
      DL.Build (List, Doc, 1, Messages, Result, Mode);
   end Build;

   --  A ToUnicode stream mapping two-byte codes to UTF-16 values, as pairs of hexadecimal strings.
   function To_Unicode (Pairs : String) return String is
     ("/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CMapName /D31 def /CMapType 2 def"
      & " 1 begincodespacerange <0000> <FFFF> endcodespacerange"
      & Natural'Image ([for C of Pairs => (if C = '<' then 1 else 0)]'Reduce ("+", 0) / 2) & " beginbfchar " & Pairs
      & " endbfchar endcmap CMapName currentdict /CMap defineresource pop end end");

   --  /F1 5 0 R: a Type0 font whose CIDFont has no embedded program.
   function CID_Font
     (Ordering   : String := "Japan1";
      Font_Name  : String := "TestGothic";
      Flags      : Natural := 4;
      Descendant : String := "CIDFontType2";
      Encoding   : String := "/Identity-H";
      Metrics    : String := "/W [34 [500] 526 [1400] 3284 [600] 3722 [500] 3248 [600] 3296 [1400]]";
      Map        : String := "") return Extra_List
   is
     (Extra_List'[Obj (5, "<< /Type /Font /Subtype /Type0 /BaseFont /" & Font_Name & " /Encoding " & Encoding
           & " /DescendantFonts [8 0 R]" & (if Map'Length > 0 then " /ToUnicode 9 0 R" else "") & " >>"),
      Obj (8, "<< /Type /Font /Subtype /" & Descendant & " /BaseFont /" & Font_Name
           & " /CIDSystemInfo << /Registry (Adobe) /Ordering (" & Ordering & ") /Supplement 0 >>"
           & " /FontDescriptor 6 0 R " & Metrics & " >>"),
      Obj (6, "<< /Type /FontDescriptor /FontName /" & Font_Name & " /Flags" & Flags'Image & Descriptor_Tail & " >>")]
      & (if Map'Length > 0 then Extra_List'[1 => Str (9, "", To_Unicode (Map))] else No_Extra));

   type Box is record
      X0, Y0, X1, Y1 : Long_Float;
   end record;

   function Image (B : Box) return String is (B.X0'Image & B.Y0'Image & B.X1'Image & B.Y1'Image);

   function Near (A, B : Box) return Boolean is
     (abs (A.X0 - B.X0) < 1.0E-6 and then abs (A.Y0 - B.Y0) < 1.0E-6 and then abs (A.X1 - B.X1) < 1.0E-6
      and then abs (A.Y1 - B.Y1) < 1.0E-6);

   --  The bounds of the first fill's points and whether it has curves.
   procedure Fill (List : DL.Display_List; Bounds : out Box; Curved : out Boolean) is
      procedure Add (P : Geometry.Point) is
      begin
         Bounds := (Long_Float'Min (Bounds.X0, P.X), Long_Float'Min (Bounds.Y0, P.Y),
                    Long_Float'Max (Bounds.X1, P.X), Long_Float'Max (Bounds.Y1, P.Y));
      end Add;
   begin
      Bounds := (Long_Float'Last, Long_Float'Last, Long_Float'First, Long_Float'First);
      Curved := False;
      for K in 1 .. DL.Length (List) loop
         if DL.Element (List, K).Kind = DC.Fill_Path then
            for S of DL.Segments (List, DL.Element (List, K).Path) loop
               case S.Kind is
                  when DC.Move_To | DC.Line_To => Add (S.P1);
                  when DC.Curve_To =>
                     Curved := True;
                     Add (S.P1);
                     Add (S.P2);
                     Add (S.P3);
                  when DC.Close_Path => null;
               end case;
            end loop;
            return;
         end if;
      end loop;
      Assert (False, "no fill");
   end Fill;

   --  Builds Content (strict) and checks the first fill's bounds.
   procedure Expect_Fill
     (Content : String;
      Objects : Extra_List;
      Roles   : Role_List;
      Expect  : Box;
      Label   : String;
      Curved  : Boolean := False;
      Catalog : String := "")
   is
      List     : DL.Display_List;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
      Bounds   : Box;
      Curves   : Boolean;
   begin
      Build (File (Content, "/F1 5 0 R", Objects, Catalog_Extra => Catalog), Roles, List, Messages, Result);
      Assert (Result = Success, Label & ": build " & Result'Image);
      Assert (Diag.Flags (Messages) (Diag.Font_Substituted), Label & ": Font_Substituted");
      Fill (List, Bounds, Curves);
      Assert (Near (Bounds, Expect), Label & ": bounds" & Image (Bounds));
      Assert (Curves = Curved, Label & ": outline kind");
   end Expect_Fill;

   --  Builds Content and checks the status and a diagnostic.
   procedure Expect_Status
     (Content : String;
      Objects : Extra_List;
      Roles   : Role_List;
      Expect  : Status;
      Code    : Diag.Code;
      Label   : String;
      Mode    : DL.Build_Mode := DL.Strict;
      Profile : Limits.Limit_Profile := Limits.Default_Profile;
      Catalog : String := "")
   is
      List     : DL.Display_List;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
   begin
      Build (File (Content, "/F1 5 0 R", Objects, Catalog_Extra => Catalog), Roles, List, Messages, Result, Mode,
             Profile);
      Assert (Result = Expect, Label & ": " & Result'Image);
      Assert (Diag.Contains (Messages, Code), Label & ": " & Code'Image & " missing");
   end Expect_Status;

   Square   : constant Box := (22.0, 30.0, 32.0, 35.0);   --  glyph 1 stretched 1400/700 at size 10 from (20, 30)
   Triangle : constant Box := (20.0, 30.0, 25.0, 35.0);   --  glyph 2 at its own width
   Arch     : constant Box := (20.0, 30.0, 25.0, 30.0 + 10.0 / 3.0);   --  glyph 4: the cubic's control points

   ---------------------------------------------------------------------------
   --  D31-01

   procedure Setting (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc    : Docs.Document;
      Result : Status;
      Note   : constant String := Support.Artifact_Dir & "/d31-note.txt";
   begin
      Write_Fonts;
      Support.Write_File (Note, "not a font file at all");
      Docs.Set_CJK_Font (Doc, Docs.Japan1, Docs.Sans, CJK_Font, Result);
      Assert (Result = Invalid_State, "closed document: " & Result'Image);
      Docs.Open_Memory (Doc, File ("", "", No_Extra), Limits.Default_Profile, Result);
      Assert (Result = Success, "open");
      Docs.Set_CJK_Font (Doc, Docs.Japan1, Docs.Sans, Support.Artifact_Dir & "/d31-none.ttf", Result);
      Assert (Result = Invalid_Argument, "missing file: " & Result'Image);
      Docs.Set_CJK_Font (Doc, Docs.Japan1, Docs.Sans, Support.Artifact_Dir, Result);
      Assert (Result = Invalid_Argument, "a directory: " & Result'Image);
      Docs.Set_CJK_Font (Doc, Docs.GB1, Docs.Serif, Note, Result);
      Assert (Result = Invalid_Argument, "not a font: " & Result'Image);
      Docs.Set_CJK_Font (Doc, Docs.CNS1, Docs.Sans, Pair_Font, Result, Face_Index => 2);
      Assert (Result = Invalid_Argument, "no face 2: " & Result'Image);
      Docs.Set_CJK_Font (Doc, Docs.CNS1, Docs.Sans, CJK_Font, Result, Face_Index => 1);
      Assert (Result = Invalid_Argument, "a single font has only face 0: " & Result'Image);
      Docs.Set_CJK_Font (Doc, Docs.CNS1, Docs.Sans, Pair_Font, Result, Face_Index => 1);
      Assert (Result = Success, "face 1: " & Result'Image);
      Docs.Set_CJK_Font (Doc, Docs.Korea1, Docs.Serif, CJK_Font, Result);
      Assert (Result = Success, "a single font: " & Result'Image);
      Docs.Set_CJK_Font (Doc, Docs.Korea1, Docs.Serif, "", Result, Face_Index => 7);
      Assert (Result = Success, "cleared: " & Result'Image);
      --  A cleared role draws nothing again.
      declare
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
      begin
         Expect_Status ("BT /F1 10 Tf 20 30 Td <0CE0> Tj ET", CID_Font ("Korea1", "TestBatang"),
                        [Role (Docs.Korea1, Docs.Serif, CJK_Font), Role (Docs.Korea1, Docs.Serif, "")],
                        Unsupported_Feature, Diag.Font_Unsupported, "a cleared role");
         Build (File ("BT /F1 10 Tf 20 30 Td <0CE0> Tj ET", "/F1 5 0 R", CID_Font ("Korea1", "TestBatang")),
                [Role (Docs.Korea1, Docs.Serif, Pair_Font, 1)], List, Messages, Result);
         Assert (Result = Success, "a collection's face: " & Result'Image);
      end;
      Docs.Close (Doc);
   end Setting;

   ---------------------------------------------------------------------------
   --  D31-02

   procedure Drawing (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Show : constant String := "BT /F1 10 Tf 20 30 Td <020E> Tj ET";
   begin
      Write_Fonts;
      --  Without a font for the collection: as before.
      Expect_Status (Show, CID_Font, No_Roles, Unsupported_Feature, Diag.Font_Unsupported, "no role: strict");
      Expect_Status (Show, CID_Font, No_Roles, Incomplete_Rendering, Diag.Font_Unsupported, "no role: best effort",
                     DL.Best_Effort);
      --  CID 526 is U+3042 in Adobe-Japan1-UCS2: the square, stretched to W 1400.
      Expect_Fill (Show, CID_Font, Japan1_Sans, Square, "CIDFontType2");
      Expect_Fill (Show, CID_Font (Descendant => "CIDFontType0"), Japan1_Sans, Square, "CIDFontType0");
      Expect_Fill ("BT /F1 10 Tf 20 30 Td <0CD4> Tj ET", CID_Font, Japan1_Sans, Triangle, "CID 3284 (U+65E5)");
      Expect_Fill ("BT /F1 10 Tf 20 30 Td <0E8A> Tj ET", CID_Font, Japan1_Sans, Arch,
                   "CID 3722 (U+672C), the arch", Curved => True);
      --  Vertical writing: upright at the position vector (w0 / 2, 880).
      Expect_Fill (Show, CID_Font (Encoding => "/Identity-V"), Japan1_Sans, (15.0, 21.2, 25.0, 26.2), "Identity-V");
      --  The face of a collection.
      Expect_Fill (Show, CID_Font, [1 => Role (Docs.Japan1, Docs.Sans, Pair_Font, 1)], Square, "face 1");
      Expect_Status (Show, CID_Font, [1 => Role (Docs.Japan1, Docs.Sans, Pair_Font, 0)], Unsupported_Feature,
                     Diag.Glyph_Missing, "face 0 lacks the glyph");
      --  Text is unchanged: the collection map.
      declare
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
         Target   : Pdflib.Text.Extracted_Text;
      begin
         Build (File ("BT /F1 10 Tf 20 30 Td <020E0CD4> Tj ET", "/F1 5 0 R", CID_Font), Japan1_Sans, List, Messages,
                Result);
         Assert (Result = Success, "two glyphs: " & Result'Image);
         Pdflib.Text.Extract (List, Target, Messages, Result);
         Assert (Result = Success, "extract: " & Result'Image);
         Assert (Pdflib.Text.Text (Target) = [Wide_Wide_Character'Val (16#3042#), Wide_Wide_Character'Val (16#65E5#)],
                 "text from the collection map");
      end;
   end Drawing;

   ---------------------------------------------------------------------------
   --  D31-03

   procedure Selection (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      --  Sans maps no CJK (face 0), Serif does (face 1): only Serif draws.
      Split : constant Role_List :=
        [Role (Docs.Japan1, Docs.Sans, Pair_Font, 0), Role (Docs.Japan1, Docs.Serif, Pair_Font, 1)];
      Show  : constant String := "BT /F1 10 Tf 20 30 Td <020E> Tj ET";
   begin
      Write_Fonts;
      --  The collection comes from CIDSystemInfo.
      Expect_Status ("BT /F1 10 Tf 20 30 Td <0CB0> Tj ET", CID_Font ("GB1", "TestHei"), Japan1_Sans,
                     Unsupported_Feature, Diag.Font_Unsupported, "GB1 without a GB1 font");
      Expect_Fill ("BT /F1 10 Tf 20 30 Td <0CB0> Tj ET", CID_Font ("GB1", "TestHei"),
                   [1 => Role (Docs.GB1, Docs.Sans, CJK_Font)], Triangle, "GB1 CID 3248 (U+65E5)");
      Expect_Fill ("BT /F1 10 Tf 20 30 Td <0CE0> Tj ET", CID_Font ("Korea1", "TestDotum"),
                   [1 => Role (Docs.Korea1, Docs.Sans, CJK_Font)], Square, "Korea1 CID 3296 (U+D55C)");
      --  Serif by the descriptor's flag or the name, else Sans.
      Expect_Fill (Show, CID_Font (Flags => 6), Split, Square, "Serif flag");
      Expect_Fill (Show, CID_Font (Font_Name => "MS-Mincho"), Split, Square, "Mincho");
      Expect_Fill (Show, CID_Font (Font_Name => "ABCDEF+KozMinPr6N-Regular"), Split, Square, "KozMin");
      Expect_Status (Show, CID_Font (Font_Name => "MS-Gothic"), Split, Unsupported_Feature, Diag.Glyph_Missing,
                     "Gothic is Sans");
      Expect_Fill (Show, CID_Font (Flags => 6), Japan1_Sans, Square, "Serif falls back to Sans");
      Expect_Status (Show, CID_Font, [1 => Role (Docs.Japan1, Docs.Serif, CJK_Font)], Unsupported_Feature,
                     Diag.Font_Unsupported, "Sans does not fall back to Serif");
      --  Other orderings: with ToUnicode, the first collection that has a font.
      Expect_Fill ("BT /F1 10 Tf 20 30 Td <0001> Tj ET",
                   CID_Font ("Identity", Metrics => "/W [1 [1400]]", Map => "<0001> <3042>"),
                   [Role (Docs.Korea1, Docs.Sans, Pair_Font, 0), Role (Docs.CNS1, Docs.Sans, CJK_Font)], Square,
                   "Identity ordering: CNS1 comes before Korea1");
      Expect_Status ("BT /F1 10 Tf 20 30 Td <0001> Tj ET", CID_Font ("Identity", Metrics => "/W [1 [1400]]"),
                     [1 => Role (Docs.Korea1, Docs.Sans, CJK_Font)], Unsupported_Feature, Diag.Font_Unsupported,
                     "Identity ordering without ToUnicode");
      --  The collection map before ToUnicode; ToUnicode when the map's value has no glyph.
      Expect_Fill ("BT /F1 10 Tf 20 30 Td <0CD4> Tj ET", CID_Font (Map => "<0CD4> <3042>"), Japan1_Sans, Triangle,
                   "the collection map wins");
      Expect_Fill ("BT /F1 10 Tf 20 30 Td <0022> Tj ET", CID_Font (Map => "<0022> <672C>"), Japan1_Sans,
                   Arch, "ToUnicode for a CID the font lacks", Curved => True);
   end Selection;

   ---------------------------------------------------------------------------
   --  D31-04

   procedure Failures (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Broken : constant String := Support.Artifact_Dir & "/d31-broken.ttf";
      Gone   : constant String := Support.Artifact_Dir & "/d31-gone.ttf";
      Show   : constant String := "BT /F1 10 Tf 20 30 Td <020E> Tj ET";
   begin
      Write_Fonts;
      --  A file whose header passes but which is no font: as without a font, with a warning.
      Support.Write_File (Broken, "true" & [1 .. 60 => Character'Val (0)]);
      Expect_Status (Show, CID_Font, [1 => Role (Docs.Japan1, Docs.Sans, Broken)], Unsupported_Feature,
                     Diag.Font_Unsupported, "an invalid font: strict");
      Expect_Status (Show, CID_Font, [1 => Role (Docs.Japan1, Docs.Sans, Broken)], Incomplete_Rendering,
                     Diag.Font_Unsupported, "an invalid font: best effort", DL.Best_Effort);
      --  A file removed after it was named.
      declare
         Doc      : Docs.Document;
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Support.Write_File (Gone, FB.TrueType (FB.CJK_Unicode));
         Docs.Open_Memory (Doc, File (Show, "/F1 5 0 R", CID_Font), Limits.Default_Profile, Result);
         Docs.Set_CJK_Font (Doc, Docs.Japan1, Docs.Sans, Gone, Result);
         Assert (Result = Success, "named");
         Ada.Directories.Delete_File (Gone);
         DL.Build (List, Doc, 1, Messages, Result, DL.Best_Effort);
         Assert (Result = Incomplete_Rendering and then Diag.Contains (Messages, Diag.Font_Unsupported),
                 "a removed file: " & Result'Image);
      end;
      --  Font_Bytes bounds the substitute.
      declare
         Profile : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         Profile.Font_Bytes := Byte_Count (FB.TrueType (FB.CJK_Unicode)'Length - 1);
         Expect_Status (Show, CID_Font, Japan1_Sans, Resource_Limit_Exceeded, Diag.Limit_Exceeded, "Font_Bytes",
                        Profile => Profile);
      end;
      --  A CID whose value the substitute does not map.
      Expect_Status ("BT /F1 10 Tf 20 30 Td <0001> Tj ET", CID_Font, Japan1_Sans, Unsupported_Feature,
                     Diag.Glyph_Missing, "no glyph: strict");
      Expect_Status ("BT /F1 10 Tf 20 30 Td <0001020E> Tj ET", CID_Font, Japan1_Sans, Incomplete_Rendering,
                     Diag.Glyph_Missing, "no glyph: best effort", DL.Best_Effort);
      --  An embedded program is never replaced.
      declare
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
         Bounds   : Box;
         Curves   : Boolean;
      begin
         Build (File ("BT /F1 100 Tf 10 10 Td <0064> Tj ET", "/F1 5 0 R", CID_Objects), Japan1_Sans, List, Messages,
                Result);
         Assert (Result = Success, "embedded: " & Result'Image);
         Assert (not Diag.Flags (Messages) (Diag.Font_Substituted), "embedded: not substituted");
         Fill (List, Bounds, Curves);
         Assert (Near (Bounds, (20.0, 10.0, 70.0, 60.0)), "embedded square" & Image (Bounds));
      end;
   end Failures;


   ---------------------------------------------------------------------------
   --  D31-05

   procedure Vertical_Forms (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Show  : constant String := "BT /F1 10 Tf 20 30 Td <020E> Tj ET";
      Roles : constant Role_List := [1 => Role (Docs.Japan1, Docs.Sans, Vertical_Font)];
   begin
      Write_Fonts;
      --  Horizontal writing keeps the horizontal form: the square.
      Expect_Fill (Show, CID_Font, Roles, Square, "horizontal");
      --  Vertical writing draws the vertical form (the triangle, stretched by
      --  1400 / 600) at the position vector (w0 / 2, 880).
      Expect_Fill (Show, CID_Font (Encoding => "/Identity-V"), Roles,
                   (13.0, 21.2, 20.0 + (500.0 * 1400.0 / 600.0 - 700.0) / 100.0, 26.2), "Identity-V");
      --  A font without vertical forms draws the horizontal one upright.
      Expect_Fill (Show, CID_Font (Encoding => "/Identity-V"), Japan1_Sans, (15.0, 21.2, 25.0, 26.2),
                   "no GSUB");
   end Vertical_Forms;

   ---------------------------------------------------------------------------
   --  D31-06

   procedure Other_Orderings (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      package FS renames Pdflib.Internal.Font_Substitutes;
      use type FS.Collection;

      procedure Expect_Language (Tag : String; Found : Boolean; Item : FS.Collection := FS.Japan1) is
         Hit    : Boolean;
         Result : FS.Collection;
      begin
         FS.Language_Collection (Tag, Hit, Result);
         Assert (Hit = Found and then (not Found or else Result = Item), "language " & Tag & ": " & Hit'Image
                 & " " & Result'Image);
      end Expect_Language;

      procedure Expect_Name (Name : String; Found : Boolean; Item : FS.Collection := FS.Japan1) is
         Hit    : Boolean;
         Result : FS.Collection;
      begin
         FS.Name_Collection (Name, Hit, Result);
         Assert (Hit = Found and then (not Found or else Result = Item), "name " & Name & ": " & Hit'Image
                 & " " & Result'Image);
      end Expect_Name;

      Show : constant String := "BT /F1 10 Tf 20 30 Td <0001> Tj ET";

      --  An Identity font named Name whose code 1 is U+65E5 (the triangle), with more ToUnicode pairs.
      function Identity (Name : String; More : String := ""; Ordering : String := "Identity") return Extra_List is
        (CID_Font (Ordering, Name, Metrics => "/W [1 [600]]", Map => "<0001> <65E5>" & More));

      --  The collection that draws: every other one set maps no CJK (face 0).
      function Only (Drawn : Docs.CJK_Collection) return Role_List is
         use type Docs.CJK_Collection;
         function Pick (C : Docs.CJK_Collection) return Role_Setting is
           (if C = Drawn then Role (C, Docs.Sans, CJK_Font) else Role (C, Docs.Sans, Pair_Font, 0));
      begin
         return [Pick (Docs.Japan1), Pick (Docs.GB1), Pick (Docs.CNS1), Pick (Docs.Korea1)];
      end Only;
   begin
      Write_Fonts;
      --  BCP 47 tags.
      Expect_Language ("ja", True, FS.Japan1);
      Expect_Language ("JA-jp", True, FS.Japan1);
      Expect_Language ("ko-KR", True, FS.Korea1);
      Expect_Language ("zh", True, FS.GB1);
      Expect_Language ("zh-CN", True, FS.GB1);
      Expect_Language ("zh-SG", True, FS.GB1);
      Expect_Language ("zh-Hans", True, FS.GB1);
      Expect_Language ("zh-Hans-HK", True, FS.GB1);
      Expect_Language ("zh-Hant-CN", True, FS.CNS1);
      Expect_Language ("ZH_tw", True, FS.CNS1);
      Expect_Language ("zh-HK", True, FS.CNS1);
      Expect_Language ("zh-MO", True, FS.CNS1);
      Expect_Language ("zh-x-tw", True, FS.GB1);
      Expect_Language ("en-US", False);
      Expect_Language ("jav", False);
      Expect_Language ("", False);
      Expect_Language ("-", False);
      Expect_Language ("x-ja", False);
      --  Family names.
      Expect_Name ("MS-PGothic", True, FS.Japan1);
      Expect_Name ("KozGoPr6N-Medium", True, FS.Japan1);
      Expect_Name ("IPAexMincho", True, FS.Japan1);
      Expect_Name ("Yu Gothic UI", True, FS.Japan1);
      Expect_Name ("SimHei", True, FS.GB1);
      Expect_Name ("NSimSun", True, FS.GB1);
      Expect_Name ("Microsoft YaHei", True, FS.GB1);
      Expect_Name ("FZShuSong-Z01-GB", True, FS.GB1);
      Expect_Name ("PMingLiU", True, FS.CNS1);
      Expect_Name ("MicrosoftJhengHei", True, FS.CNS1);
      Expect_Name ("MSungStd-Light-Acro", True, FS.CNS1);
      Expect_Name ("Malgun Gothic", True, FS.Korea1);
      Expect_Name ("NanumGothic", True, FS.Korea1);
      Expect_Name ("HYGoThic-Medium", True, FS.Korea1);
      Expect_Name ("KS-Myungjo", True, FS.Korea1);
      Expect_Name ("Arial", False);
      Expect_Name ("RGBGothic", False);
      Expect_Name ("Samsung-Sans", False);
      Expect_Name ("Bookshelf", False);
      Expect_Name ("", False);

      --  1. The name, when its collection has a font; else the next rule.
      Expect_Fill (Show, Identity ("SimSun"), Only (Docs.GB1), Triangle, "name SimSun: GB1");
      Expect_Fill (Show, Identity ("ABCDEF+Batang"), Only (Docs.Korea1), Triangle, "subset name Batang: Korea1");
      Expect_Fill (Show, Identity ("SimSun", Ordering => "Unknown"), Only (Docs.GB1), Triangle,
                   "an Adobe registry of another ordering");
      Expect_Status (Show, Identity ("TestFont"), Only (Docs.GB1), Unsupported_Feature, Diag.Glyph_Missing,
                     "no hint: Japan1 first");
      Expect_Fill (Show, Identity ("Batang"), [Role (Docs.Japan1, Docs.Sans, Pair_Font, 0),
                                               Role (Docs.CNS1, Docs.Sans, CJK_Font)], Triangle,
                   "a hint without a font falls through", Catalog => "/Lang (zh-TW)");
      --  2. The script of ToUnicode's values: Hangul, kana.
      Expect_Fill (Show, Identity ("TestFont", " <0002> <AC00>"), Only (Docs.Korea1), Triangle, "Hangul: Korea1");
      Expect_Fill (Show, Identity ("TestFont", " <0002> <3042>"), Only (Docs.Japan1), Triangle,
                   "kana before /Lang", Catalog => "/Lang (zh-Hans)");
      Expect_Fill (Show, Identity ("TestFont", " <0002> <3042> <0003> <AC00> <0004> <D55C>"), Only (Docs.Korea1),
                   Triangle, "more Hangul than kana");
      Expect_Fill (Show, Identity ("SimSun", " <0002> <3042>"), Only (Docs.GB1), Triangle, "the name before kana");
      --  3. The catalog's /Lang, also as UTF-16.
      Expect_Fill (Show, Identity ("TestFont"), Only (Docs.CNS1), Triangle, "/Lang zh-Hant",
                   Catalog => "/Lang (zh-Hant)");
      Expect_Fill (Show, Identity ("TestFont"), Only (Docs.Korea1), Triangle, "/Lang UTF-16 ko",
                   Catalog => "/Lang <FEFF006B006F>");
      Expect_Status (Show, Identity ("TestFont"), Only (Docs.GB1), Unsupported_Feature, Diag.Glyph_Missing,
                     "/Lang en: the order", Catalog => "/Lang (en)");
      Expect_Status (Show, Identity ("TestFont"), Only (Docs.GB1), Unsupported_Feature, Diag.Glyph_Missing,
                     "/Lang not a string", Catalog => "/Lang /zh");
      --  The hints are not applied to the four Adobe orderings.
      Expect_Fill ("BT /F1 10 Tf 20 30 Td <0CD4> Tj ET", CID_Font (Font_Name => "SimSun"), Only (Docs.Japan1),
                   Triangle, "Adobe-Japan1 named SimSun stays Japan1", Catalog => "/Lang (zh)");
   end Other_Orderings;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Setting'Access,
                        "D31-01 Set_CJK_Font: closed, missing file, directory, not a font, faces, clearing");
      Register_Routine (T, Drawing'Access,
                        "D31-02 CID fonts without a program drawn with the caller's font: UCS2 map, W stretch, "
                        & "vertical upright, collection faces, text unchanged");
      Register_Routine (T, Selection'Access,
                        "D31-03 collection by ordering, Serif by flag or name with Sans fallback, Identity with "
                        & "ToUnicode, collection map before ToUnicode");
      Register_Routine (T, Failures'Access,
                        "D31-04 unusable substitutes, Font_Bytes, missing glyphs, embedded programs kept");
      Register_Routine (T, Vertical_Forms'Access,
                        "D31-05 vertical writing draws the substitute's GSUB vertical forms");
      Register_Routine (T, Other_Orderings'Access,
                        "D31-06 collection of other orderings: family names, ToUnicode script, /Lang, then order");
   end Register_Tests;

end Pdflib.Testing.Test_CJK_Fonts;
