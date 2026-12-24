with Ada.Directories;
with Ada.Strings.Unbounded;
with AUnit.Assertions;
with Pdflib.Cancellation;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Internal.Cancellation_Hooks;
with Pdflib.Internal.Test_Support;
with Pdflib.Internal.Unicode;
with Pdflib.Limits;
with Pdflib.Pages;
with Pdflib.Search;
with Pdflib.Selection;
with Pdflib.Testing.Font_Builder;
with Pdflib.Testing.Font_Files;
with Pdflib.Testing.Writer;
with Pdflib.Text;

package body Pdflib.Testing.Test_Search is
   use AUnit.Assertions;

   package U renames Pdflib.Internal.Unicode;
   package S renames Pdflib.Search;
   package Sel renames Pdflib.Selection;
   package TX renames Pdflib.Text;
   package DL renames Pdflib.Display_Lists;
   package Diag renames Pdflib.Diagnostics;
   use Pdflib.Testing.Font_Files;
   use type Pdflib.Selection.Edge;
   use type Pdflib.Search.Match;
   use type Pdflib.Search.Search_Cursor;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P13 search, selection and consumer APIs");
   end Name;

   function W (Code : Natural) return Wide_Wide_String is [1 => Wide_Wide_Character'Val (Code)];

   function Values (Items : U.Unit_Vectors.Vector) return Wide_Wide_String is
      Result : Wide_Wide_String (1 .. Natural (Items.Length));
   begin
      for K in Result'Range loop
         Result (K) := Wide_Wide_Character'Val (Items (K).Value);
      end loop;
      return Result;
   end Values;

   function Normalized (Text : Wide_Wide_String; Options : U.Transform) return Wide_Wide_String is
      Items : U.Unit_Vectors.Vector;
   begin
      U.Normalize (Text, Options, Items);
      for Item of Items loop
         Assert (Item.First <= Item.Last and then Item.Last <= Text'Length, "origin within the input");
      end loop;
      return Values (Items);
   end Normalized;

   --  Space-separated hex code points.
   function Parse (Field : String) return Wide_Wide_String is
      Result : Wide_Wide_String (1 .. Field'Length);
      N      : Natural := 0;
      Value  : Natural := 0;
      Active : Boolean := False;
   begin
      for K in Field'First .. Field'Last + 1 loop
         if K > Field'Last or else Field (K) = ' ' then
            if Active then
               N := N + 1;
               Result (N) := Wide_Wide_Character'Val (Value);
               Value := 0;
               Active := False;
            end if;
         else
            Value := Value * 16 + (case Field (K) is
                                      when '0' .. '9' => Character'Pos (Field (K)) - Character'Pos ('0'),
                                      when others => Character'Pos (Field (K)) - Character'Pos ('A') + 10);
            Active := True;
         end if;
      end loop;
      return Result (1 .. N);
   end Parse;

   ---------------------------------------------------------------------------
   --  P13-01 (Unicode part): the full NormalizationTest, case folding.

   procedure Test_Unicode (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      NFC   : constant U.Transform := (NFC => True, others => False);
      Data  : constant String :=
        Internal.Test_Support.To_String
          (Internal.Test_Support.Read_File (Internal.Test_Support.Fixture_Dir & "/unicode/NormalizationTest.txt"));
      Start : Positive := Data'First;
      Count : Natural := 0;

      --  Checks one NormalizationTest line, skipping comments and part headers, and counts it.
      procedure Check_Line (Line : String) is
      begin
         if Line'Length > 0 and then Line (Line'First) not in '#' | '@' then
            declare
               Fields : array (1 .. 5) of Natural;   --  ';' positions
               F      : Natural := 0;
            begin
               for J in Line'Range loop
                  if Line (J) = ';' and then F < 5 then
                     F := F + 1;
                     Fields (F) := J;
                  end if;
               end loop;
               declare
                  C1 : constant Wide_Wide_String := Parse (Line (Line'First .. Fields (1) - 1));
                  C2 : constant Wide_Wide_String := Parse (Line (Fields (1) + 1 .. Fields (2) - 1));
                  C3 : constant Wide_Wide_String := Parse (Line (Fields (2) + 1 .. Fields (3) - 1));
                  C4 : constant Wide_Wide_String := Parse (Line (Fields (3) + 1 .. Fields (4) - 1));
                  C5 : constant Wide_Wide_String := Parse (Line (Fields (4) + 1 .. Fields (5) - 1));
               begin
                  if Normalized (C1, NFC) /= C2 or else Normalized (C2, NFC) /= C2
                    or else Normalized (C3, NFC) /= C2 or else Normalized (C4, NFC) /= C4
                    or else Normalized (C5, NFC) /= C4
                  then
                     Assert (False, "NFC conformance: " & Line);
                  end if;
                  Count := Count + 1;
               end;
            end;
         end if;
      end Check_Line;

      --  Full case folding, with expansions and origins.
      procedure Case_Folding is
         Fold  : constant U.Transform := (Fold => True, others => False);
         Items : U.Unit_Vectors.Vector;
      begin
         Assert (Normalized ("Stra" & W (16#DF#) & "e", Fold) = "strasse", "sharp s folds to ss");
         Assert (Normalized (W (16#FB03#), Fold) = "ffi", "ligature ffi folds to three letters");
         Assert (Normalized (W (16#130#), Fold) = "i" & W (16#307#), "I with dot above: full folding, not Turkic");
         Assert (Normalized (W (16#3A3#) & W (16#391#) & W (16#3C2#), Fold) = W (16#3C3#) & W (16#3B1#) & W (16#3C3#),
                 "capital and final sigma fold to sigma");
         U.Normalize ("a" & W (16#DF#), Fold, Items);
         Assert (Natural (Items.Length) = 3 and then Items (2).First = 2 and then Items (3).First = 2,
                 "both s keep the origin of the sharp s");
      end Case_Folding;

      --  White space runs, including inserted line breaks.
      procedure Whitespace_Runs is
         Items : U.Unit_Vectors.Vector;
      begin
         U.Normalize ("a " & W (10) & W (16#3000#) & "b", (Whitespace => True, others => False), Items);
         Assert (Values (Items) = "a b" and then Items (2).First = 2 and then Items (2).Last = 4,
                 "one space for the run, covering it");
      end Whitespace_Runs;
   begin
      Assert (U.Version = "17.0.0", "pinned Unicode version");
      for K in Data'Range loop
         if Data (K) = ASCII.LF then
            Check_Line (Data (Start .. K - 1));
            Start := K + 1;
         end if;
      end loop;
      Assert (Count > 19_000, "the whole conformance file was read:" & Count'Image);

      --  Full case folding, with expansions and origins.
      Case_Folding;
      --  Caseless canonical matching: folding then NFC.
      Assert (Normalized ("A" & W (16#30A#), (Fold => True, NFC => True, others => False)) = W (16#E5#),
              "A + ring folds and composes to a-ring");
      Assert (Normalized (W (16#212B#), (Fold => True, NFC => True, others => False)) = W (16#E5#),
              "the Angstrom sign normalizes to a-ring");
      --  White space runs, including inserted line breaks.
      Whitespace_Runs;
      Assert (U.Is_Word (Character'Pos ('a')) and then U.Is_Word (16#4E00#) and then U.Is_Word (16#301#)
              and then not U.Is_Word (Character'Pos ('-')) and then not U.Is_Word (16#20#), "word characters");
   end Test_Unicode;

   ---------------------------------------------------------------------------
   --  Page helpers

   LF : constant Wide_Wide_String := W (10);

   function To_Unicode (Entries : String; Two_Bytes : Boolean := False) return String is
     ("/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CMapName /T def 1 begincodespacerange "
      & (if Two_Bytes then "<0000> <FFFF>" else "<00> <FF>") & " endcodespacerange " & Entries
      & " endcmap CMapName currentdict /CMap defineresource pop end end");

   --  /F1: Helvetica without a program (draw with 3 Tr), ToUnicode Map.
   function Mapped (Map : String) return Extra_List is
     (Extra_List'[Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding"
                      & " /ToUnicode 9 0 R >>"),
                  Str (9, "", To_Unicode (Map))]);

   function Open (Data : Byte_Array) return Documents.Document is
   begin
      return Doc : Documents.Document do
         declare
            Result : Status;
         begin
            Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
            Assert (Result = Success, "open: " & Result'Image);
         end;
      end return;
   end Open;

   --  Searches page 1 of Data.
   procedure Find
     (Data    : Byte_Array;
      Query   : Wide_Wide_String;
      Target  : in out S.Search_Result;
      Result  : out Status;
      Options : S.Search_Options := S.Default_Options)
   is
      Doc      : constant Documents.Document := Open (Data);
      Messages : Diag.Diagnostic_List;
   begin
      S.Find (Doc, Query, 1, 1, Target, Messages, Result, Options);
   end Find;

   function Count_Of (Data : Byte_Array; Query : Wide_Wide_String; Options : S.Search_Options := S.Default_Options)
                      return Natural
   is
      Target : S.Search_Result;
      Result : Status;
   begin
      Find (Data, Query, Target, Result, Options);
      Assert (Result = Success, "search: " & Result'Image);
      return S.Match_Count (Target);
   end Count_Of;

   Fold : constant S.Search_Options := (Case_Fold => True, others => <>);

   function Same (A, B : TX.Quad) return Boolean is
     (for all K in 1 .. 4 => abs (A (K).X - B (K).X) < 1.0E-9 and then abs (A (K).Y - B (K).Y) < 1.0E-9);

   ---------------------------------------------------------------------------
   --  P13-01 matching

   procedure Test_Matching (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      TT    : constant Extra_List := TrueType_Objects;
      Latin : constant Byte_Array := File ("BT /F1 10 Tf 20 50 Td (ABC AB DA) Tj ET", "/F1 5 0 R", TT);
   begin
      --  Literal and case-sensitive by default; folding on request.
      Assert (Count_Of (Latin, "AB") = 2 and then Count_Of (Latin, "ab") = 0, "literal, case-sensitive");
      Assert (Count_Of (Latin, "ab", Fold) = 2 and then Count_Of (Latin, "dA", Fold) = 1, "case folded");
      Assert (Count_Of (Latin, "AB", (Whole_Word => True, others => <>)) = 1, "whole word skips ABC");
      Assert (Count_Of (Latin, "B", (Whole_Word => True, others => <>)) = 0, "no whole word inside words");
      Assert (Count_Of (Latin, " AB", (Whole_Word => True, others => <>)) = 1,
              "a query beginning with a space needs no boundary before it");
      declare
         Target : S.Search_Result;
         Result : Status;
      begin
         Find (Latin, "AB", Target, Result, (Whole_Word => True, others => <>));
         Assert (S.Get (Target, 1) = (Page => 1, Text_First => 5, Text_Last => 6), "match range in the page text");
         Assert (S.Matched_Text (Target, 1) = "AB" and then S.Quad_Count (Target, 1) = 2, "two glyphs");
         Assert (S.Cluster_Index (Target, 1, 1) = 5 and then S.Cluster_Index (Target, 1, 2) = 6,
                 "source mapping to clusters");
      end;

      --  Multi-scalar folds keep their origin: sharp s matches "ss" whole.
      declare
         Map    : constant String :=
           "6 beginbfchar <41> <0053> <42> <0074> <43> <0072> <44> <0061> <45> <00DF> <46> <0065> endbfchar";
         Data   : constant Byte_Array := File ("BT 3 Tr /F1 10 Tf 20 50 Td (ABCDEF) Tj ET", "/F1 5 0 R", Mapped (Map));
         Target : S.Search_Result;
         Result : Status;
      begin
         Find (Data, "STRASSE", Target, Result, Fold);
         Assert (Result = Success and then S.Match_Count (Target) = 1, "Strasse matches Stra" & "sse");
         Assert (S.Matched_Text (Target, 1) = "Stra" & W (16#DF#) & "e" and then S.Quad_Count (Target, 1) = 6,
                 "the original text and every glyph");
         Find (Data, "strass", Target, Result, Fold);
         Assert (S.Match_Count (Target) = 1 and then S.Get (Target, 1).Text_Last = 5,
                 "half of a folded sharp s takes the whole character");
         Assert (Count_Of (Data, "STRASSE") = 0, "no match without folding");
      end;

      --  Canonical equivalents under NFC.
      declare
         Map  : constant String := "2 beginbfchar <41> <0065> <42> <0301> endbfchar";
         Data : constant Byte_Array := File ("BT 3 Tr /F1 10 Tf 20 50 Td (AB) Tj ET", "/F1 5 0 R", Mapped (Map));
         Target : S.Search_Result;
         Result : Status;
      begin
         Assert (Count_Of (Data, W (16#E9#)) = 0, "e + combining acute is not U+00E9 literally");
         Find (Data, W (16#E9#), Target, Result, (Normalize_NFC => True, others => <>));
         Assert (S.Match_Count (Target) = 1 and then S.Quad_Count (Target, 1) = 2, "NFC: both glyphs");
         Assert (Count_Of (Data, W (16#C9#), (Case_Fold => True, Normalize_NFC => True, others => <>)) = 1,
                 "caseless canonical match of E-acute");
      end;

      --  White space: across a line break only when normalized.
      declare
         Data : constant Byte_Array :=
           File ("BT /F1 10 Tf 20 60 Td (AB) Tj 0 -20 Td (CD) Tj ET", "/F1 5 0 R", TT);
         Target : S.Search_Result;
         Result : Status;
      begin
         Assert (Count_Of (Data, "AB CD") = 0, "the line break is not a space literally");
         Find (Data, "AB CD", Target, Result, (Normalize_Whitespace => True, others => <>));
         Assert (S.Match_Count (Target) = 1 and then S.Quad_Count (Target, 1) = 4
                 and then S.Matched_Text (Target, 1) = "AB" & LF & "CD", "across the line, inserted break kept");
         Assert (Count_Of (Data, "B   C", (Normalize_Whitespace => True, others => <>)) = 1,
                 "query white space is normalized too");
      end;

      --  Ligatures and ActualText: the whole group's quads.
      declare
         Map    : constant String := "2 beginbfchar <41> <0061> <42> <006600660069> endbfchar";
         Data   : constant Byte_Array := File ("BT 3 Tr /F1 10 Tf 20 50 Td (AB) Tj ET", "/F1 5 0 R", Mapped (Map));
         Target : S.Search_Result;
         Result : Status;
      begin
         Find (Data, "fi", Target, Result);
         Assert (S.Match_Count (Target) = 1 and then S.Quad_Count (Target, 1) = 1
                 and then S.Cluster_Index (Target, 1, 1) = 2, "a match inside a ligature reports the ligature");
         Assert (S.Get (Target, 1).Text_First = 3 and then S.Matched_Text (Target, 1) = "fi", "its characters");
      end;
      declare
         Data   : constant Byte_Array :=
           File ("BT /F1 10 Tf 20 50 Td /Span << /ActualText (Ff) >> BDC (AB) Tj EMC (C) Tj ET", "/F1 5 0 R", TT);
         Target : S.Search_Result;
         Result : Status;
      begin
         Find (Data, "fC", Target, Result);
         Assert (S.Match_Count (Target) = 1 and then S.Quad_Count (Target, 1) = 3,
                 "an ActualText span reports all its glyphs");
         Assert (Count_Of (Data, "AB") = 0, "glyph text replaced by ActualText is not searched");
      end;
   end Test_Matching;

   ---------------------------------------------------------------------------
   --  P13-02 selection and inclusion

   procedure Test_Selection (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      TT : constant Extra_List := TrueType_Objects;

      procedure Extract (Data : Byte_Array; Target : in out TX.Extracted_Text) is
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Build (Data, List, Messages, Result);
         Assert (Result = Success, "build: " & Result'Image);
         TX.Extract (List, Target, Messages, Result);
         Assert (Result = Success, "extract: " & Result'Image);
      end Extract;

      --  Hit-testing: inside, sides and the distance bound; range text and quads.
      procedure Hit_Testing is
         Item : TX.Extracted_Text;
         H    : Sel.Hit;
      begin
         Extract (File ("BT /F1 10 Tf 20 50 Td (ABC DA) Tj ET", "/F1 5 0 R", TT), Item);
         H := Sel.Hit_Test (Item, (22.0, 52.0));
         Assert (H.Found and then H.Inside and then H.Cluster = 1 and then H.Side = Sel.Leading
                 and then H.Position = 1 and then H.Distance = 0.0, "leading half of A");
         H := Sel.Hit_Test (Item, (26.0, 52.0));
         Assert (H.Side = Sel.Trailing and then H.Position = 2, "trailing half of A");
         H := Sel.Hit_Test (Item, (24.0, 70.0));
         Assert (H.Found and then not H.Inside and then abs (H.Distance - 12.0) < 1.0E-9 and then H.Cluster = 1,
                 "nearest cluster above the line");
         Assert (not Sel.Hit_Test (Item, (24.0, 70.0), Max_Distance => 5.0).Found, "beyond the distance asked");
         Assert (Sel.Range_Text (Item, 2, 4) = "BC" and then Sel.Range_Text (Item, 4, 2) = "BC", "range either way");
         Assert (Sel.Range_Quads (Item, 1, 4)'Length = 3, "a quad per glyph");
         Assert (Sel.Range_Text (Item, 3, 3) = "", "an empty range");
      end Hit_Testing;

      --  A range across two columns follows reading order.
      procedure Two_Columns is
         Item : TX.Extracted_Text;
         From, To : Sel.Hit;
      begin
         Extract (File ("BT /F1 10 Tf 20 60 Td (AB) Tj 0 -14 Td (CD) Tj ET BT /F1 10 Tf 120 60 Td (DA) Tj 0 -14 Td"
                        & " (BA) Tj ET", "/F1 5 0 R", TT), Item);
         Assert (TX.Text (Item) = "AB" & LF & "CD" & LF & "DA" & LF & "BA", "columns: " & TX.UTF_8 (Item));
         From := Sel.Hit_Test (Item, (28.0, 62.0));    --  B, leading
         To := Sel.Hit_Test (Item, (125.0, 62.0));     --  D of the second column, trailing
         Assert (From.Position = 2 and then To.Side = Sel.Trailing, "column hits");
         Assert (Sel.Range_Text (Item, From.Position, To.Position) = "B" & LF & "CD" & LF & "D",
                 "selection across columns: " & TX.UTF_8 (Item));
         Assert (Sel.Range_Quads (Item, From.Position, To.Position)'Length = 4, "four glyphs, no break quads");
      end Two_Columns;

      --  The leading half of a right-to-left glyph is its right half.
      procedure Right_To_Left is
         Map  : constant String := "1 beginbfrange <41> <43> <05D0> endbfrange";
         Item : TX.Extracted_Text;
         H    : Sel.Hit;
         Alef : Natural := 0;
      begin
         Extract (File ("BT 3 Tr /F1 10 Tf 20 50 Td (CBA) Tj ET", "/F1 5 0 R", Mapped (Map)), Item);
         Assert (TX.Text (Item) = W (16#5D0#) & W (16#5D1#) & W (16#5D2#), "RTL text");
         for K in 1 .. TX.Cluster_Count (Item) loop
            if TX.Cluster (Item, K).Text_First = 1 then
               Alef := K;
            end if;
         end loop;
         declare
            C : constant TX.Text_Cluster := TX.Cluster (Item, Alef);
            X0 : constant Long_Float := C.Baseline_Start.X;
            X1 : constant Long_Float := C.Baseline_End.X;
         begin
            Assert (C.Right_To_Left, "alef is read right to left");
            H := Sel.Hit_Test (Item, (X1 - 0.5, 52.0));
            Assert (H.Cluster = Alef and then H.Side = Sel.Leading and then H.Position = 1, "right half leads");
            H := Sel.Hit_Test (Item, (X0 + 0.5, 52.0));
            Assert (H.Side = Sel.Trailing and then H.Position = 2, "left half trails");
         end;
      end Right_To_Left;

      --  A vertical range follows the columns, read right to left.
      procedure Vertical_Ranges is
         Map  : constant String := "2 beginbfchar <0001> <4E00> <0002> <4E8C> endbfchar";
         Objects : constant Extra_List :=
           [Obj (5, "<< /Type /Font /Subtype /Type0 /BaseFont /NoProgram /Encoding /Identity-V"
                 & " /DescendantFonts [8 0 R] /ToUnicode 9 0 R >>"),
            Obj (8, "<< /Type /Font /Subtype /CIDFontType0 /BaseFont /NoProgram /CIDSystemInfo << /Registry"
                 & " (Adobe) /Ordering (Identity) /Supplement 0 >> /DW 1000 >>"),
            Str (9, "", To_Unicode (Map, Two_Bytes => True))];
         Item : TX.Extracted_Text;
      begin
         Extract (File ("BT 3 Tr /F1 10 Tf 100 90 Td <00020002> Tj ET BT 3 Tr /F1 10 Tf 150 90 Td <00010001> Tj ET",
                        "/F1 5 0 R", Objects), Item);
         Assert (TX.Text (Item) = W (16#4E00#) & W (16#4E00#) & LF & W (16#4E8C#) & W (16#4E8C#), "vertical text");
         declare
            --  Upper part of the right column's lower glyph; lower part of the left column's.
            From : constant Sel.Hit := Sel.Hit_Test (Item, (150.0, 78.0));
            To   : constant Sel.Hit := Sel.Hit_Test (Item, (100.0, 72.0));
         begin
            Assert (TX.Cluster (Item, From.Cluster).Text_First = 2 and then From.Side = Sel.Leading
                    and then From.Position = 2, "upper half of a vertical glyph leads");
            Assert (TX.Cluster (Item, To.Cluster).Text_First = 5 and then To.Side = Sel.Trailing
                    and then To.Position = 6, "lower half trails");
            Assert (Sel.Range_Text (Item, From.Position, To.Position) = W (16#4E00#) & LF & W (16#4E8C#) & W (16#4E8C#)
                    and then Sel.Range_Quads (Item, From.Position, To.Position)'Length = 3,
                    "a range from the right column into the left");
         end;
      end Vertical_Ranges;

      --  Hit-testing a rotated page in canonical coordinates.
      procedure Rotated_Hits is
         Item : TX.Extracted_Text;
      begin
         Extract (File ("BT /F1 10 Tf 20 30 Td (AB) Tj ET", "/F1 5 0 R", TT, Page_Extra => "/Rotate 90"), Item);
         declare
            B      : constant TX.Text_Cluster := TX.Cluster (Item, 2);
            Center : constant Geometry.Point :=
              ((B.Box (1).X + B.Box (3).X) / 2.0, (B.Box (1).Y + B.Box (3).Y) / 2.0);
            H      : constant Sel.Hit := Sel.Hit_Test (Item, Center);
         begin
            Assert (H.Inside and then H.Cluster = 2, "rotated glyph hit at its canonical center");
         end;
      end Rotated_Hits;

      --  Hidden optional content is never searched, invisible text by default.
      procedure Inclusion is
         Data : constant Byte_Array :=
           File ("BT /F1 10 Tf 20 50 Td (AB) Tj ET BT 3 Tr /F1 10 Tf 60 50 Td (CD) Tj ET /OC /L1 BDC BT /F1 10 Tf"
                 & " 100 50 Td (DA) Tj ET EMC", "/F1 5 0 R",
                 TT & Extra_List'[1 => Obj (12, "<< /Type /OCG /Name (L) >>")],
                 Other_Resources => "/Properties << /L1 12 0 R >>",
                 Catalog_Extra => "/OCProperties << /OCGs [12 0 R] /D << /OFF [12 0 R] >> >>");
      begin
         Assert (Count_Of (Data, "CD") = 1, "an invisible (OCR) layer is searched");
         Assert (Count_Of (Data, "CD", (Include_Invisible => False, others => <>)) = 0, "unless excluded");
         Assert (Count_Of (Data, "DA") = 0, "hidden optional content is not searched");
      end Inclusion;

      --  Search quads under page rotation are the clusters' canonical quads.
      procedure Rotated_Quads is
         Data   : constant Byte_Array := File ("BT /F1 10 Tf 20 30 Td (AB) Tj ET", "/F1 5 0 R", TT,
                                              Page_Extra => "/Rotate 270");
         Item   : TX.Extracted_Text;
         Target : S.Search_Result;
         Result : Status;
      begin
         Extract (Data, Item);
         Find (Data, "B", Target, Result);
         Assert (S.Match_Count (Target) = 1 and then Same (S.Quad (Target, 1, 1), TX.Cluster (Item, 2).Box),
                 "match quad equals the cluster quad");
      end Rotated_Quads;
   begin
      --  Hit-testing: inside, sides, distance bound.
      Hit_Testing;

      --  Two columns: a range from the first into the second follows
      --  reading order (the rest of the first column, then the second).
      Two_Columns;

      --  Right to left: the leading half of an RTL glyph is its right half.
      Right_To_Left;

      --  Vertical: a range follows the columns, read right to left.
      Vertical_Ranges;

      --  Rotated page: hit-testing in canonical coordinates.
      Rotated_Hits;

      --  Inclusion: hidden optional content never, invisible text by default.
      Inclusion;

      --  Search quads under page rotation are the clusters' canonical quads.
      Rotated_Quads;
   end Test_Selection;

   ---------------------------------------------------------------------------
   --  P13-03 validation, bounds, continuation, cancellation

   --  Pages pages of "AB AB AB" sharing one embedded font.
   function Book (Page_Count : Positive) return Byte_Array is
      use Ada.Strings.Unbounded;
      Wr   : Writer.Writer;
      Kids : Unbounded_String;
   begin
      for P in 1 .. Page_Count loop
         Append (Kids, Natural'Image (10 + P) & " 0 R");
      end loop;
      Wr.Header;
      Wr.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      Wr.Object (2, "<< /Type /Pages /Kids [" & To_String (Kids) & " ] /Count" & Page_Count'Image
                 & " /MediaBox [0 0 200 100] /Resources << /Font << /F1 5 0 R >> >> >>");
      Wr.Object (5, "<< /Type /Font /Subtype /TrueType /BaseFont /TestTT /FirstChar 32 /LastChar 97 /Widths "
                 & Widths & " /Encoding /WinAnsiEncoding /FontDescriptor 6 0 R >>");
      Wr.Object (6, "<< /Type /FontDescriptor /FontName /TestTT /Flags 32" & Descriptor_Tail
                 & " /FontFile2 7 0 R >>");
      Wr.Stream (7, "", Font_Builder.TrueType (Font_Builder.Unicode_And_Mac));
      Wr.Stream (8, "", "BT /F1 10 Tf 20 50 Td (AB AB AB) Tj ET");
      for P in 1 .. Page_Count loop
         Wr.Object (10 + P, "<< /Type /Page /Parent 2 0 R /Contents 8 0 R >>");
      end loop;
      Wr.Classic_Xref ("<< /Size" & Natural'Image (11 + Page_Count) & " /Root 1 0 R >>");
      return Wr.Bytes;
   end Book;

   procedure Test_Bounds (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc      : constant Documents.Document := Open (Book (3));
      Target   : S.Search_Result;
      Messages : Diag.Diagnostic_List;
      Result   : Status;

      function Signature (Item : S.Search_Result) return String is
         use Ada.Strings.Unbounded;
         Sig : Unbounded_String;
      begin
         for K in 1 .. S.Match_Count (Item) loop
            Append (Sig, S.Get (Item, K).Page'Image & S.Get (Item, K).Text_First'Image);
            for J in 1 .. S.Quad_Count (Item, K) loop
               Append (Sig, S.Quad (Item, K, J) (1).X'Image);
            end loop;
         end loop;
         return To_String (Sig);
      end Signature;

      --  The same matches in batches of 4 through continuation.
      procedure Continuation is
         Full    : constant String := Signature (Target);
         Batches : Ada.Strings.Unbounded.Unbounded_String;
         Cursor  : S.Search_Cursor := S.From_Start;
         Rounds  : Natural := 0;
      begin
         loop
            S.Find (Doc, "AB", 1, 3, Target, Messages, Result, (Max_Matches => 4, others => <>), Cursor);
            Assert (Result = Success and then S.Match_Count (Target) <= 4, "a batch");
            Ada.Strings.Unbounded.Append (Batches, Signature (Target));
            Rounds := Rounds + 1;
            exit when not S.Truncated (Target);
            Cursor := S.Next (Target);
         end loop;
         Assert (Ada.Strings.Unbounded.To_String (Batches) = Full and then Rounds = 3,
                 "batches of 4 continue exactly:" & Rounds'Image);
      end Continuation;

      --  The profile's Search_Matches caps a search.
      procedure Profile_Cap is
         Few  : constant Limits.Limit_Profile := (Limits.Default_Profile with delta Search_Matches => 2);
         Data : constant Byte_Array := Book (1);
         Small : Documents.Document;
      begin
         Documents.Open_Memory (Small, Data, Few, Result);
         S.Find (Small, "AB", 1, 1, Target, Messages, Result, (Max_Matches => 100, others => <>));
         Assert (S.Match_Count (Target) = 2 and then S.Truncated (Target), "the profile's Search_Matches caps");
      end Profile_Cap;

      --  A repeated query gives the same result.
      procedure Determinism is
         First : constant String := Signature (Target);
      begin
         S.Find (Doc, "b a", 1, 3, Target, Messages, Result, Fold);
         Assert (Signature (Target) = First and then S.Match_Count (Target) = 6, "repeated query, same result");
      end Determinism;

      --  Concurrent searches of one shared document give the serial result.
      procedure Concurrent is
         Serial : constant String := Signature (Target);
         type Outcome is record
            Sig  : Ada.Strings.Unbounded.Unbounded_String;
            Code : Status := Success;
         end record;
         Outcomes : array (1 .. 4) of Outcome;
      begin
         declare
            task type Searcher is
               entry Start (Slot : Positive);
            end Searcher;
            task body Searcher is
               Index : Positive;
            begin
               accept Start (Slot : Positive) do
                  Index := Slot;
               end Start;
               for Round in 1 .. 3 loop
                  declare
                     Mine  : S.Search_Result;
                     Notes : Diag.Diagnostic_List;
                     Code  : Status;
                  begin
                     S.Find (Doc, "a b", 1, 3, Mine, Notes, Code, Fold);
                     if Code /= Success then
                        Outcomes (Index).Code := Code;
                     elsif Round = 3 then
                        Outcomes (Index).Sig := Ada.Strings.Unbounded.To_Unbounded_String (Signature (Mine));
                     end if;
                  end;
               end loop;
            end Searcher;
            Searchers : array (1 .. 4) of Searcher;
         begin
            for K in Searchers'Range loop
               Searchers (K).Start (K);
            end loop;
         end;
         for O of Outcomes loop
            Assert (O.Code = Success and then Ada.Strings.Unbounded.To_String (O.Sig) = Serial,
                    "concurrent search matches the serial one: " & O.Code'Image);
         end loop;
      end Concurrent;

      --  Cancellation at every poll leaves no partial result.
      procedure Cancel_Every_Poll is
         Token : aliased Cancellation.Token;
         Probe : constant Cancellation.Token_Access := Token'Unchecked_Access;
         Polls : Natural;
      begin
         Internal.Cancellation_Hooks.Arm (Probe, 0);
         S.Find (Doc, "AB", 1, 3, Target, Messages, Result, Cancel => Probe);
         Polls := Internal.Cancellation_Hooks.Observed (Probe);
         Assert (Result = Success and then Polls >= 6, "search polls per page step:" & Polls'Image);
         for Point in 1 .. Polls loop
            Cancellation.Reset (Token);
            Internal.Cancellation_Hooks.Arm (Probe, Point);
            S.Find (Doc, "AB", 1, 3, Target, Messages, Result, Cancel => Probe);
            Assert (Result = Cancelled and then S.Match_Count (Target) = 0,
                    "cancelled at poll" & Point'Image & ": " & Result'Image);
         end loop;
         Internal.Cancellation_Hooks.Disarm (Probe);
      end Cancel_Every_Poll;

      --  Unmapped text is incomplete, its matches still returned.
      procedure Unmapped_Text is
         Data : constant Byte_Array :=
           File ("BT /F1 10 Tf 20 50 Td (AB) Tj ET", "/F1 5 0 R",
                 TrueType_Objects (Font_Builder.Symbol_Only, Flags => 4, Encoding => ""));
      begin
         Find (Data, W (16#FFFD#), Target, Result);
         Assert (Result = Incomplete_Text and then S.Match_Count (Target) = 2 and then not S.Is_Complete (Target),
                 "unmapped text is reported, its U+FFFD searchable");
      end Unmapped_Text;

      --  A display list can be searched on its own.
      procedure List_Search is
         List : DL.Display_List;
      begin
         Build (Book (1), List, Messages, Result);
         S.Find (List, "AB", Target, Messages, Result);
         Assert (Result = Success and then S.Match_Count (Target) = 3, "list search");
         S.Find (List, "AB", Target, Messages, Result, From => (Page => 2, After => 0));
         Assert (Result = Invalid_Argument, "a cursor of another page");
      end List_Search;
   begin
      Assert (Pages.Count (Doc) = 3, "three pages");
      --  Arguments.
      S.Find (Doc, "", 1, 3, Target, Messages, Result);
      Assert (Result = Invalid_Argument and then Diag.Contains (Messages, Diag.Invalid_Argument_Value), "empty query");
      S.Find (Doc, [1 .. S.Max_Query_Length + 1 => 'A'], 1, 3, Target, Messages, Result);
      Assert (Result = Invalid_Argument, "query too long");
      S.Find (Doc, "AB", 2, 1, Target, Messages, Result);
      Assert (Result = Invalid_Argument, "reversed range");
      S.Find (Doc, "AB", 1, 4, Target, Messages, Result);
      Assert (Result = Invalid_Argument, "range past the last page");
      S.Find (Doc, "AB", 2, 3, Target, Messages, Result, From => (Page => 1, After => 0));
      Assert (Result = Invalid_Argument and then S.Match_Count (Target) = 0, "cursor outside the range");

      --  All matches, then the same in batches through continuation.
      S.Find (Doc, "AB", 1, 3, Target, Messages, Result);
      Assert (Result = Success and then S.Match_Count (Target) = 9 and then not S.Truncated (Target), "nine matches");
      Continuation;
      S.Find (Doc, "AB", 1, 3, Target, Messages, Result, (Max_Matches => 3, others => <>));
      Assert (S.Truncated (Target) and then S.Next (Target) = (Page => 2, After => 0),
              "a bound reached at a page end continues on the next page");
      S.Find (Doc, "AB", 3, 3, Target, Messages, Result, (Max_Matches => 3, others => <>));
      Assert (not S.Truncated (Target) and then S.Match_Count (Target) = 3, "exactly the bound, nothing left");
      Profile_Cap;

      --  Determinism.
      S.Find (Doc, "b a", 1, 3, Target, Messages, Result, Fold);
      Determinism;

      --  Concurrent searches of one shared document give the serial result.
      S.Find (Doc, "a b", 1, 3, Target, Messages, Result, Fold);
      Concurrent;

      --  Cancellation at every poll: no partial result.
      Cancel_Every_Poll;

      --  Unmapped text: incomplete, matches still returned.
      Unmapped_Text;

      --  A display list can be searched on its own.
      List_Search;
   end Test_Bounds;

   --  P13-03 on one built page: argument checks, the bound, cancellation, a long page, a match in a
   --  right-to-left run.
   procedure Test_List_Bounds (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      List     : DL.Display_List;
      Target   : S.Search_Result;
      Messages : Diag.Diagnostic_List;
      Result   : Status;

      --  Cancelled before extraction: no partial result.
      procedure Cancelled_List is
         Token : aliased Cancellation.Token;
      begin
         Cancellation.Request (Token);
         S.Find (List, "AB", Target, Messages, Result, Cancel => Token'Unchecked_Access);
         Assert (Result = Cancelled and then S.Match_Count (Target) = 0, "cancelled list search: " & Result'Image);
      end Cancelled_List;

      --  Builds a page of over 4096 characters in 50 lines into List.
      procedure Long_Page is
         Line    : constant String := "(" & [1 .. 100 => 'A'] & ") Tj T* ";
         Content : Ada.Strings.Unbounded.Unbounded_String :=
           Ada.Strings.Unbounded.To_Unbounded_String ("BT /F1 1 Tf 1.5 TL 10 90 Td ");
      begin
         for K in 1 .. 49 loop
            Ada.Strings.Unbounded.Append (Content, Line);
         end loop;
         Build (File (Ada.Strings.Unbounded.To_String (Content) & "(" & [1 .. 99 => 'A'] & "B) Tj ET", "/F1 5 0 R",
                      TrueType_Objects), List, Messages, Result);
      end Long_Page;
   begin
      Build (File ("BT /F1 10 Tf 20 50 Td (AB AB AB) Tj ET", "/F1 5 0 R", TrueType_Objects), List, Messages, Result);
      Assert (Result = Success, "build: " & Result'Image);
      S.Find (List, "", Target, Messages, Result);
      Assert (Result = Invalid_Argument and then Diag.Contains (Messages, Diag.Invalid_Argument_Value),
              "empty query on a list");
      S.Find (List, " " & W (9) & " ", Target, Messages, Result, (Normalize_Whitespace => True, others => <>));
      Assert (Result = Success and then S.Match_Count (Target) = 2, "white space is one space: " & Result'Image);
      S.Find (List, "AB", Target, Messages, Result, From => (Page => 2, After => 0));
      Assert (Result = Invalid_Argument and then S.Match_Count (Target) = 0, "a cursor on another page");
      --  The bound cuts the page; the cursor continues after the last match.
      S.Find (List, "AB", Target, Messages, Result, (Max_Matches => 2, others => <>));
      Assert (Result = Success and then S.Match_Count (Target) = 2 and then S.Truncated (Target)
              and then S.Next (Target).Page = 1, "two of three, truncated");
      S.Find (List, "AB", Target, Messages, Result, (Max_Matches => 2, others => <>), S.Next (Target));
      Assert (Result = Success and then S.Match_Count (Target) = 1 and then not S.Truncated (Target)
              and then S.Get (Target, 1).Text_First = 7, "the third after continuation");
      --  Cancelled before extraction: no partial result.
      Cancelled_List;
      --  A page of over 4096 characters in 50 lines (matching charges as it goes): the one match at its end is found.
      Long_Page;
      Assert (Result = Success, "long page build: " & Result'Image);
      S.Find (List, "AB", Target, Messages, Result);
      Assert (Result = Success and then S.Match_Count (Target) = 1
              and then S.Get (Target, 1).Text_First = 49 * 101 + 99,
              "the match after 4096 characters: " & Result'Image & S.Match_Count (Target)'Image);
      --  Right to left: glyphs C B A shown left to right read alef bet gimel; a match of alef bet has
      --  their two quads, the clusters of A and B.
      Build (File ("BT 3 Tr /F1 10 Tf 20 50 Td (CBA) Tj ET", "/F1 5 0 R",
                   [Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding"
                         & " /ToUnicode 9 0 R >>"),
                    Str (9, "", "1 begincodespacerange <00> <FF> endcodespacerange"
                         & " 1 beginbfrange <41> <43> <05D0> endbfrange")]), List, Messages, Result);
      Assert (Result = Success, "RTL build: " & Result'Image);
      S.Find (List, W (16#05D0#) & W (16#05D1#), Target, Messages, Result);
      Assert (Result = Success and then S.Match_Count (Target) = 1 and then S.Quad_Count (Target, 1) = 2,
              "RTL match: " & Result'Image & S.Match_Count (Target)'Image);
      Assert (S.Cluster_Index (Target, 1, 1) = 1 and then S.Cluster_Index (Target, 1, 2) = 2,
              "alef and bet are the first clusters in text order");
   end Test_List_Bounds;

   ---------------------------------------------------------------------------
   --  P13-04 the external smoke uses public packages only

   procedure Test_Smoke_Boundary (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Path : constant String :=
        Ada.Directories.Containing_Directory (Internal.Test_Support.Fixture_Dir)
        & "/../public_api_smoke/src/pdflib_public_api_smoke.adb";
      Source : constant String := Internal.Test_Support.To_String (Internal.Test_Support.Read_File (Path));
      function Has (Text : String) return Boolean is
      begin
         for K in Source'First .. Source'Last - Text'Length + 1 loop
            if Source (K .. K + Text'Length - 1) = Text then
               return True;
            end if;
         end loop;
         return False;
      end Has;
   begin
      Assert (not Has ("with Pdflib.Internal") and then not Has ("with Pdflib.Testing"), "only public packages");
      for Unit in 1 .. 6 loop
         declare
            Name : constant String :=
              (case Unit is
                  when 1 => "with Pdflib.Documents;", when 2 => "with Pdflib.Rendering;",
                  when 3 => "with Pdflib.Text;", when 4 => "with Pdflib.Search;",
                  when 5 => "with Pdflib.Selection;", when others => "with Pdflib.Navigation;");
         begin
            Assert (Has (Name), "smoke uses " & Name);
         end;
      end loop;
      Assert (Has ("Thumbnail") and then Has ("Search.Find") and then Has ("Hit_Test") and then Has ("Close"),
              "open, render, thumbnail, extract, search, select, link, close");
   end Test_Smoke_Boundary;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Unicode'Access,
                        "P13-01 Unicode 17.0.0 NFC conformance, full case folding with expansions, white space");
      Register_Routine (T, Test_Matching'Access,
                        "P13-01 case folds, NFC, white space, whole word, ligatures, ActualText, quads, source map");
      Register_Routine (T, Test_Selection'Access,
                        "P13-02 hit-test and ranges in columns, RTL, vertical, rotated; hidden excluded, OCR included");
      Register_Routine (T, Test_Bounds'Access,
                        "P13-03 range validation, empty query, caps, continuation, cancellation, determinism");
      Register_Routine (T, Test_List_Bounds'Access,
                        "P13-03 list searches: arguments, bound and continuation, cancellation, long pages, RTL parts");
      Register_Routine (T, Test_Smoke_Boundary'Access,
                        "P13-04 external public_api_smoke uses only public packages for every consumer task");
   end Register_Tests;

end Pdflib.Testing.Test_Search;
