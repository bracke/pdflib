with AUnit.Assertions;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Internal.Test_Support;
with Pdflib.Internal.Unicode;
with Pdflib.Limits;
with Pdflib.Search;
with Pdflib.Testing.Font_Files;

package body Pdflib.Testing.Test_Search_Compat is
   use AUnit.Assertions;
   use Pdflib.Testing.Font_Files;

   package U renames Pdflib.Internal.Unicode;
   package S renames Pdflib.Search;
   package Diag renames Pdflib.Diagnostics;
   use type Pdflib.Search.Match;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D35 search: compatibility normalization and Turkic folding");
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

   NFKC     : constant U.Transform := (NFKC => True, others => <>);
   NFKD     : constant U.Transform := (NFKC => True, Decompose_Only => True, others => <>);
   NFD      : constant U.Transform := (NFC => True, Decompose_Only => True, others => <>);
   NFKC_CF  : constant U.Transform := (NFKC => True, Fold => True, others => <>);
   NFC_CF   : constant U.Transform := (NFC => True, Fold => True, others => <>);
   Turkic_K : constant U.Transform := (NFKC => True, Fold => True, Turkic => True, others => <>);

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

   type Listed_Table is array (0 .. 16#10FFFF#) of Boolean;
   type Listed_Access is access Listed_Table;

   ---------------------------------------------------------------------------
   --  D35-01: NormalizationTest 17.0.0, the NFKC and NFKD (and NFD) columns of every line; every code
   --  point outside part 1 is its own NFKC and NFKD; expansion bound and closure of the caseless forms.

   procedure Test_Conformance (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data   : constant String :=
        Internal.Test_Support.To_String
          (Internal.Test_Support.Read_File (Internal.Test_Support.Fixture_Dir & "/unicode/NormalizationTest.txt"));
      Listed : constant Listed_Access := new Listed_Table'[others => False];
      Start  : Positive := Data'First;
      Count  : Natural := 0;
      Part_1 : Boolean := False;

      --  The NFKC, NFKD and NFD invariants of one line's columns.
      procedure Check_Columns (C1, C2, C3, C4, C5 : Wide_Wide_String; Line : String) is
      begin
         Assert (Normalized (C1, NFKC) = C4 and then Normalized (C2, NFKC) = C4
                 and then Normalized (C3, NFKC) = C4 and then Normalized (C4, NFKC) = C4
                 and then Normalized (C5, NFKC) = C4, "NFKC conformance: " & Line);
         Assert (Normalized (C1, NFKD) = C5 and then Normalized (C2, NFKD) = C5
                 and then Normalized (C3, NFKD) = C5 and then Normalized (C4, NFKD) = C5
                 and then Normalized (C5, NFKD) = C5, "NFKD conformance: " & Line);
         Assert (Normalized (C1, NFD) = C3 and then Normalized (C2, NFD) = C3 and then Normalized (C3, NFD) = C3
                 and then Normalized (C4, NFD) = C5 and then Normalized (C5, NFD) = C5, "NFD conformance: " & Line);
      end Check_Columns;

      --  Checks one NormalizationTest line, skipping comments, noting part headers, and counts it.
      procedure Check_Line (Line : String) is
         Fields : array (1 .. 5) of Natural;   --  ';' positions
         F      : Natural := 0;
      begin
         if Line'Length > 1 and then Line (Line'First) = '@' then
            Part_1 := Line (Line'First .. Line'First + 5) = "@Part1";
         end if;
         if Line'Length = 0 or else Line (Line'First) in '#' | '@' then
            return;
         end if;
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
            Check_Columns (C1, C2, C3, C4, C5, Line);
            if Part_1 and then C1'Length = 1 then
               Listed (Wide_Wide_Character'Pos (C1 (1))) := True;
            end if;
            Count := Count + 1;
         end;
      end Check_Line;

      --  Every code point: unlisted ones are their own NFKC and NFKD; no transformation gives more than 18
      --  scalars; the caseless forms are closed (normalizing them again changes nothing).
      procedure Check_Code_Points is
         Longest : Natural := 0;
      begin
         for C in Listed_Table'Range loop
            declare
               X  : constant Wide_Wide_String := W (C);
               K  : constant Wide_Wide_String := Normalized (X, NFKC_CF);
               N  : constant Wide_Wide_String := Normalized (X, NFC_CF);
               TK : constant Wide_Wide_String := Normalized (X, Turkic_K);
            begin
               if not Listed (C) then
                  Assert (Normalized (X, NFKC) = X and then Normalized (X, NFKD) = X, "unlisted code point changed");
               end if;
               Longest := Natural'Max (Longest, Natural'Max (K'Length, Natural'Max (N'Length, TK'Length)));
               Longest := Natural'Max (Longest, Normalized (X, NFKD)'Length);
               if Normalized (K, NFKC_CF) /= K or else Normalized (N, NFC_CF) /= N
                 or else Normalized (TK, Turkic_K) /= TK
               then
                  Assert (False, "caseless form not closed at" & C'Image);
               end if;
            end;
         end loop;
         Assert (Longest = 18, "at most 18 scalars per character, reached:" & Longest'Image);
      end Check_Code_Points;
   begin
      for K in Data'Range loop
         if Data (K) = ASCII.LF then
            Check_Line (Data (Start .. K - 1));
            Start := K + 1;
         end if;
      end loop;
      Assert (Count > 19_000, "the whole conformance file was read:" & Count'Image);
      Check_Code_Points;
   end Test_Conformance;

   ---------------------------------------------------------------------------
   --  D35-02: compatibility caseless matching (Unicode §3.13 D146), origins, Turkic folding.

   procedure Test_Transforms (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      --  Expansions and contractions keep their origins.
      procedure Origins is
         Items : U.Unit_Vectors.Vector;
      begin
         --  Expansions keep the origin of their character.
         U.Normalize ("a" & W (16#FB01#) & "b", NFKC, Items);
         Assert (Values (Items) = "afib" and then Items (2).First = 2 and then Items (2).Last = 2
                 and then Items (3).First = 2 and then Items (3).Last = 2 and then Items (4).First = 3,
                 "the ligature fi expands to f, i with its origin");
         U.Normalize (W (16#338F#), NFKC, Items);
         Assert (Values (Items) = "kg" and then Items (1).First = 1 and then Items (2).Last = 1, "kg square");
         --  Contractions cover every character composed.
         U.Normalize (W (16#3131#) & W (16#314F#), NFKC, Items);
         Assert (Values (Items) = W (16#AC00#) and then Items (1).First = 1 and then Items (1).Last = 2,
                 "compatibility jamo compose to a Hangul syllable covering both");
      end Origins;

      --  Compatibility forms, with and without folding.
      procedure Forms is
      begin
         Assert (Normalized ("x" & W (16#B2#), NFKC) = "x2", "superscript two");
         Assert (Normalized (W (16#FF30#) & W (16#FF24#) & W (16#FF26#), NFKC) = "PDF", "full-width letters");
         Assert (Normalized (W (16#FF30#) & W (16#FF24#) & W (16#FF26#), NFKC_CF) = "pdf", "full-width, folded");
         --  NFKC includes canonical equivalence.
         Assert (Normalized ("e" & W (16#301#), NFKC) = W (16#E9#)
                 and then Normalized (W (16#212B#), NFKC) = W (16#C5#), "NFKC composes canonically too");
         --  D146 folds again after the compatibility decomposition: U+3371 is <square> h P a.
         Assert (Normalized (W (16#3371#), NFKC) = "hPa" and then Normalized (W (16#3371#), NFKC_CF) = "hpa",
                 "second folding after NFKD");
         Assert (Normalized (W (16#1F138#), NFKC_CF) = "i", "squared capital I folds after decomposition");
      end Forms;

      --  Turkic: status T for I and I with dot above, Before_Dot for I + U+0307.
      procedure Turkic is
         Items : U.Unit_Vectors.Vector;
         F     : U.Folding;
         N     : Positive;
      begin
         U.Fold (16#49#, F, N, Turkic => True);
         Assert (N = 1 and then F (1) = 16#131#, "Turkic: I folds to dotless i");
         U.Fold (16#130#, F, N, Turkic => True);
         Assert (N = 1 and then F (1) = 16#69#, "Turkic: I with dot above folds to i");
         U.Fold (16#130#, F, N);
         Assert (N = 2 and then F (1) = 16#69# and then F (2) = 16#307#,
                 "default: I with dot above folds to i + dot");
         Assert (Normalized ("I", (Fold => True, Turkic => True, others => <>)) = W (16#131#), "dotless i");
         Assert (Normalized ("I", (Turkic => True, others => <>)) = "I", "Turkic alone does nothing");
         U.Normalize ("I" & W (16#307#), (Fold => True, Turkic => True, others => <>), Items);
         Assert (Values (Items) = "i" and then Items (1).First = 1 and then Items (1).Last = 2,
                 "I + dot above folds to i covering both");
         Assert (Normalized ("I" & W (16#316#) & W (16#307#), (Fold => True, Turkic => True, others => <>))
                 = "i" & W (16#316#), "a class 220 mark between I and the dot");
         Assert (Normalized ("I" & W (16#301#) & W (16#307#), (Fold => True, Turkic => True, others => <>))
                 = W (16#131#) & W (16#301#) & W (16#307#), "a class 230 mark blocks the dot");
         Assert (Normalized (W (16#130#), (Fold => True, NFC => True, Turkic => True, others => <>)) = "i",
                 "I with dot above, decomposed first, still folds to i");
         Assert (Normalized (W (16#130#) & "STANBUL", Turkic_K) = "istanbul", "Istanbul, Turkic NFKC caseless");
         Assert (Normalized (W (16#130#) & "STANBUL", NFKC_CF) = "i" & W (16#307#) & "stanbul",
                 "Istanbul, default folding keeps the dot");
      end Turkic;
   begin
      Origins;
      Forms;
      Turkic;
   end Test_Transforms;

   ---------------------------------------------------------------------------
   --  Pages

   function Hex4 (C : Natural) return String is
      Digits_Text : constant String := "0123456789ABCDEF";
   begin
      return [1 => Digits_Text (C / 4096 mod 16 + 1), 2 => Digits_Text (C / 256 mod 16 + 1),
              3 => Digits_Text (C / 16 mod 16 + 1), 4 => Digits_Text (C mod 16 + 1)];
   end Hex4;

   --  Glyph code K of a page (1 .. 52): A .. Z, a .. z.
   function Code (K : Positive) return Character is
     (if K <= 26 then Character'Val (16#40# + K) else Character'Val (16#60# + K - 26));

   function To_Unicode (Entries : String) return String is
     ("/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CMapName /T def 1 begincodespacerange "
      & "<00> <FF> endcodespacerange " & Entries & " endcmap CMapName currentdict /CMap defineresource pop end end");

   --  A one-page file whose extracted text is Content (BMP, at most 52 characters): glyph K of Helvetica
   --  (drawn invisibly, 3 Tr) maps to Content (K) through its ToUnicode CMap.
   function Page (Content : Wide_Wide_String) return Byte_Array is
      Codes   : String (1 .. Content'Length);
      Entries : String (1 .. 12 * Content'Length);
   begin
      for K in 1 .. Content'Length loop
         Codes (K) := Code (K);
         Entries (12 * K - 11 .. 12 * K) :=
           "<" & Hex4 (Character'Pos (Code (K))) (3 .. 4) & "> <"
           & Hex4 (Wide_Wide_Character'Pos (Content (Content'First + K - 1))) & "> ";
      end loop;
      return File ("BT 3 Tr /F1 10 Tf 20 50 Td (" & Codes & ") Tj ET", "/F1 5 0 R",
                   Extra_List'[Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica"
                                    & " /Encoding /WinAnsiEncoding /ToUnicode 9 0 R >>"),
                               Str (9, "", To_Unicode (Integer'Image (Content'Length) & " beginbfchar "
                                                       & Entries & "endbfchar"))]);
   end Page;

   --  A one-page file of Glyphs glyphs, each with the text Per_Glyph times the BMP character Item.
   function Repeated (Item : Natural; Per_Glyph, Glyphs : Positive) return Byte_Array is
     (File ("BT 3 Tr /F1 10 Tf 20 50 Td (" & [1 .. Glyphs => 'A'] & ") Tj ET", "/F1 5 0 R",
            Extra_List'[Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica"
                             & " /Encoding /WinAnsiEncoding /ToUnicode 9 0 R >>"),
                        Str (9, "", To_Unicode ("1 beginbfchar <41> <"
                                                & [for K in 1 .. 4 * Per_Glyph => Hex4 (Item) ((K - 1) mod 4 + 1)]
                                                & "> endbfchar"))]));

   function Open (Data : Byte_Array; Profile : Limits.Limit_Profile := Limits.Default_Profile)
                  return Documents.Document is
   begin
      return Doc : Documents.Document do
         declare
            Result : Status;
         begin
            Documents.Open_Memory (Doc, Data, Profile, Result);
            Assert (Result = Success, "open: " & Result'Image);
         end;
      end return;
   end Open;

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

   Compat      : constant S.Search_Options := (Normalize_NFKC => True, others => <>);
   Compat_Fold : constant S.Search_Options := (Normalize_NFKC => True, Case_Fold => True, others => <>);

   ---------------------------------------------------------------------------
   --  D35-03: search through compatibility forms, with source ranges, quads and whole words.

   procedure Test_Search_Compatibility (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Target : S.Search_Result;
      Result : Status;

      --  The ligature fi.
      procedure Ligature is
         Data : constant Byte_Array := Page (W (16#FB01#) & "nd");
      begin
         Assert (Count_Of (Data, "find") = 0
                 and then Count_Of (Data, "find", (Normalize_NFC => True, others => <>)) = 0,
                 "the ligature fi is not f, i literally or canonically");
         Find (Data, "find", Target, Result, Compat);
         Assert (Result = Success and then S.Match_Count (Target) = 1, "find through the ligature");
         Assert (S.Get (Target, 1) = (Page => 1, Text_First => 1, Text_Last => 3)
                 and then S.Matched_Text (Target, 1) = W (16#FB01#) & "nd" and then S.Quad_Count (Target, 1) = 3,
                 "match range, original text and quads");
         Find (Data, "i", Target, Result, Compat);
         Assert (S.Match_Count (Target) = 1 and then S.Get (Target, 1).Text_Last = 1
                 and then S.Quad_Count (Target, 1) = 1, "half of the ligature takes the whole character");
         Assert (Count_Of (Data, "FIND", Compat_Fold) = 1 and then Count_Of (Data, "FIND", Compat) = 0,
                 "caseless only with Case_Fold");
      end Ligature;

      --  Full-width letters and a superscript.
      procedure Full_Width is
         Data : constant Byte_Array := Page (W (16#FF30#) & W (16#FF24#) & W (16#FF26#) & " x" & W (16#B2#));
      begin
         Assert (Count_Of (Data, "PDF", Compat) = 1 and then Count_Of (Data, "pdf", Compat_Fold) = 1
                 and then Count_Of (Data, "pdf", Compat) = 0 and then Count_Of (Data, "PDF") = 0, "full-width");
         Assert (Count_Of (Data, "x2", Compat) = 1 and then Count_Of (Data, "x2", (Normalize_NFC => True, others => <>))
                 = 0, "superscript two");
      end Full_Width;

      --  A squared unit and compatibility jamo.
      procedure Square_And_Jamo is
         Data : constant Byte_Array := Page ("5" & W (16#338F#) & " " & W (16#3131#) & W (16#314F#));
      begin
         Find (Data, "kg", Target, Result, Compat);
         Assert (S.Match_Count (Target) = 1 and then S.Get (Target, 1) = (Page => 1, Text_First => 2, Text_Last => 2),
                 "kg square");
         Find (Data, "5k", Target, Result, Compat);
         Assert (S.Match_Count (Target) = 1 and then S.Get (Target, 1).Text_Last = 2, "5 and half of the square");
         Find (Data, W (16#AC00#), Target, Result, Compat);
         Assert (S.Match_Count (Target) = 1 and then S.Get (Target, 1) = (Page => 1, Text_First => 4, Text_Last => 5)
                 and then S.Quad_Count (Target, 1) = 2, "a syllable composed from two compatibility jamo");
         Assert (Count_Of (Data, W (16#AC00#), (Normalize_NFC => True, others => <>)) = 0,
                 "compatibility jamo are not canonical equivalents");
      end Square_And_Jamo;

      --  Whole_Word works on the normalized text as before.
      procedure Whole_Words is
         Data : constant Byte_Array := Page (W (16#FB01#) & "x " & W (16#FB01#) & "xed " & W (16#FF41#) & W (16#FF42#));
      begin
         Assert (Count_Of (Data, "fix", Compat) = 2, "fix twice");
         Assert (Count_Of (Data, "fix", (Normalize_NFKC => True, Whole_Word => True, others => <>)) = 1,
                 "fix as a whole word once");
         Assert (Count_Of (Data, "AB", (Normalize_NFKC => True, Case_Fold => True, Whole_Word => True, others => <>))
                 = 1, "full-width word");
      end Whole_Words;
   begin
      Ligature;
      Full_Width;
      Square_And_Jamo;
      Whole_Words;
   end Test_Search_Compatibility;

   ---------------------------------------------------------------------------
   --  D35-04: Turkic folding in search.

   procedure Test_Search_Turkic (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Turkic : constant S.Search_Options := (Case_Fold => True, Turkic_Folding => True, others => <>);
      Target : S.Search_Result;
      Result : Status;
      Data   : constant Byte_Array := Page (W (16#130#) & "STANBUL ISPARTA");
   begin
      Assert (Count_Of (Data, "istanbul", (Case_Fold => True, others => <>)) = 0
              and then Count_Of (Data, "istanbul", (Case_Fold => True, Normalize_NFC => True, others => <>)) = 0,
              "default folding: I with dot above is not i");
      Find (Data, "istanbul", Target, Result, Turkic);
      Assert (Result = Success and then S.Match_Count (Target) = 1
              and then S.Get (Target, 1) = (Page => 1, Text_First => 1, Text_Last => 8)
              and then S.Quad_Count (Target, 1) = 8, "Turkic folding finds istanbul, with its range and quads");
      Assert (Count_Of (Data, "istanbul", (Turkic with delta Normalize_NFKC => True)) = 1
              and then Count_Of (Data, "istanbul", (Turkic with delta Normalize_NFC => True)) = 1,
              "with NFC and NFKC");
      Assert (Count_Of (Data, "istanbul", (Turkic_Folding => True, others => <>)) = 0,
              "Turkic_Folding without Case_Fold has no effect");
      Assert (Count_Of (Data, W (16#131#) & "sparta", Turkic) = 1
              and then Count_Of (Data, W (16#131#) & "sparta", (Case_Fold => True, others => <>)) = 0,
              "I is dotless i only under Turkic folding");
      Assert (Count_Of (Data, "isparta", (Case_Fold => True, others => <>)) = 1
              and then Count_Of (Data, "isparta", Turkic) = 0, "I is i only under default folding");
      Assert (Count_Of (Data, "ISPARTA", (Turkic with delta Whole_Word => True)) = 1, "whole word, Turkic");
   end Test_Search_Turkic;

   ---------------------------------------------------------------------------
   --  D35-05: the normalized page's storage beyond the estimate is reserved under the work limit.

   procedure Test_Expansion_Bound (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data     : constant Byte_Array := Repeated (16#FDFA#, 16, 125);
      Tight    : constant Limits.Limit_Profile :=
        (Limits.Default_Profile with delta Operation_Work_Bytes => 300_000);
      Doc      : constant Documents.Document := Open (Data, Tight);
      Target   : S.Search_Result;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
   begin
      S.Find (Doc, W (16#FDFA#), 1, 1, Target, Messages, Result);
      Assert (Result = Success and then S.Match_Count (Target) = 2_000, "literal search fits: " & Result'Image);
      S.Find (Doc, W (16#FDFA#), 1, 1, Target, Messages, Result, Compat);
      Assert (Result = Resource_Limit_Exceeded and then S.Match_Count (Target) = 0,
              "18 scalars per character exceed the work limit: " & Result'Image);
      Assert (Count_Of (Data, W (16#FDFA#), Compat) = 2_000, "the default limit holds them");
   end Test_Expansion_Bound;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Conformance'Access,
                        "D35-01 NormalizationTest 17.0.0 NFKC, NFKD, NFD columns; every code point; caseless closure");
      Register_Routine (T, Test_Transforms'Access,
                        "D35-02 compatibility caseless matching (D146), origins, Turkic status T and I + dot above");
      Register_Routine (T, Test_Search_Compatibility'Access,
                        "D35-03 search through ligatures, full-width, superscripts, jamo, squared units; whole word");
      Register_Routine (T, Test_Search_Turkic'Access,
                        "D35-04 search with Turkic folding: Istanbul, I and dotless i, without Case_Fold no effect");
      Register_Routine (T, Test_Expansion_Bound'Access,
                        "D35-05 NFKC expansion of a page is reserved under Operation_Work_Bytes");
   end Register_Tests;

end Pdflib.Testing.Test_Search_Compat;
