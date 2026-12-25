with AUnit.Assertions;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Internal.Test_Support;
with Pdflib.Internal.Word_Breaks;
with Pdflib.Limits;
with Pdflib.Search;
with Pdflib.Testing.Font_Files;

package body Pdflib.Testing.Test_Word_Breaks is
   use AUnit.Assertions;
   use Pdflib.Testing.Font_Files;

   package WB renames Pdflib.Internal.Word_Breaks;
   package S renames Pdflib.Search;
   use type WB.Boundary_Array;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D36 word boundaries and whole-word search");
   end Name;

   --  The value of the hexadecimal digit C.
   function Digit (C : Character) return Natural is
     (case C is
         when '0' .. '9' => Character'Pos (C) - Character'Pos ('0'),
         when 'a' .. 'f' => Character'Pos (C) - Character'Pos ('a') + 10,
         when others => Character'Pos (C) - Character'Pos ('A') + 10);

   --  Space-separated hexadecimal code points.
   function Text_Of (Codes : String) return Wide_Wide_String is
      Result : Wide_Wide_String (1 .. Codes'Length);
      N      : Natural := 0;
      Value  : Natural := 0;
      Active : Boolean := False;
   begin
      for K in Codes'First .. Codes'Last + 1 loop
         if K > Codes'Last or else Codes (K) = ' ' then
            if Active then
               N := N + 1;
               Result (N) := Wide_Wide_Character'Val (Value);
               Value := 0;
               Active := False;
            end if;
         else
            Value := Value * 16 + Digit (Codes (K));
            Active := True;
         end if;
      end loop;
      return Result (1 .. N);
   end Text_Of;

   Divide : constant String := Character'Val (16#C3#) & Character'Val (16#B7#);   --  U+00F7 in UTF-8
   Times  : constant String := Character'Val (16#C3#) & Character'Val (16#97#);   --  U+00D7 in UTF-8

   --  Checks one line in the format of WordBreakTest.txt ("÷ 0061 × 0062 ÷ # comment") and counts it.
   procedure Check_Line (Line : String; Dictionaries : Boolean; Count : in out Natural) is
      Text     : Wide_Wide_String (1 .. Line'Length);
      Expected : WB.Boundary_Array (0 .. Line'Length) := [others => False];
      N        : Natural := 0;
      K        : Positive := Line'First;
   begin
      while K <= Line'Last and then Line (K) /= '#' loop
         if K < Line'Last and then Line (K .. K + 1) = Divide then
            Expected (N) := True;
            K := K + 2;
         elsif K < Line'Last and then Line (K .. K + 1) = Times then
            K := K + 2;
         elsif Line (K) in '0' .. '9' | 'A' .. 'F' then
            declare
               Stop : Positive := K;
            begin
               while Stop < Line'Last and then Line (Stop + 1) in '0' .. '9' | 'A' .. 'F' loop
                  Stop := Stop + 1;
               end loop;
               N := N + 1;
               Text (N) := Text_Of (Line (K .. Stop)) (1);
               K := Stop + 1;
            end;
         else
            K := K + 1;
         end if;
      end loop;
      if N > 0 then
         declare
            Found : WB.Boundary_Array (0 .. N);
         begin
            WB.Find_Boundaries (Text (1 .. N), Found, Dictionaries);
            Assert (Found = Expected (0 .. N), "boundaries differ: " & Line);
         end;
         Count := Count + 1;
      end if;
   end Check_Line;

   --  Checks every line of the fixture Name (under unicode/) and returns their number.
   function Check_File (Name : String; Dictionaries : Boolean) return Natural is
      Data  : constant String :=
        Internal.Test_Support.To_String
          (Internal.Test_Support.Read_File (Internal.Test_Support.Fixture_Dir & "/unicode/" & Name));
      Start : Positive := Data'First;
      Count : Natural := 0;
   begin
      for K in Data'Range loop
         if Data (K) = ASCII.LF then
            Check_Line (Data (Start .. K - 1), Dictionaries, Count);
            Start := K + 1;
         end if;
      end loop;
      return Count;
   end Check_File;

   --  The boundaries of Text as the list of their positions, for messages.
   function Image (Text : Wide_Wide_String) return String is
      Found  : WB.Boundary_Array (0 .. Text'Length);
      Result : String (1 .. 6 * (Text'Length + 1));
      Last   : Natural := 0;
   begin
      WB.Find_Boundaries (Text, Found);
      for K in Found'Range loop
         if Found (K) then
            declare
               Item : constant String := K'Image;
            begin
               Result (Last + 1 .. Last + Item'Length) := Item;
               Last := Last + Item'Length;
            end;
         end if;
      end loop;
      return Result (1 .. Last);
   end Image;

   ---------------------------------------------------------------------------
   --  D36-01: UAX #29 conformance.

   procedure Test_Conformance (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      Assert (Check_File ("WordBreakTest.txt", Dictionaries => False) = 1_944, "all 1944 test lines, rules only");
      Assert (Check_File ("WordBreakTest.txt", Dictionaries => True) = 1_944, "all 1944 test lines, dictionaries");
      Assert (Image ("") = "", "an empty text has no boundaries");
   end Test_Conformance;

   ---------------------------------------------------------------------------
   --  D36-02: dictionary runs as ICU divides them.

   procedure Test_Dictionaries (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      --  ฉันกินข้าวที่บ้าน: ฉัน|กิน|ข้าว|ที่|บ้าน
      Thai : constant Wide_Wide_String :=
        Text_Of ("0E09 0E31 0E19 0E01 0E34 0E19 0E02 0E49 0E32 0E27 0E17 0E35 0E48 0E1A 0E49 0E32 0E19");
      --  ไปๆมาๆ: MAIYAMOK joins the word before it (ICU's TestMaiyamok).
      Repeat : constant Wide_Wide_String := Text_Of ("0E44 0E1B 0E46 0E21 0E32 0E46");
      --  ขแ: two characters, too short for two words.
      Short : constant Wide_Wide_String := Text_Of ("0E02 0E41");
   begin
      Assert (Check_File ("IcuWordBreaks.txt", Dictionaries => True) = 347, "all 347 ICU reference lines");
      Assert (Image (Thai) = " 0 3 6 10 13 17", "Thai words: " & Image (Thai));
      Assert (Image (Repeat) = " 0 3 6", "MAIYAMOK: " & Image (Repeat));
      Assert (Image (Short) = " 0 2", "a short run is one word: " & Image (Short));
      declare
         Found : WB.Boundary_Array (0 .. Thai'Length);
      begin
         WB.Find_Boundaries (Thai, Found, Dictionaries => False);
         Assert (Found (2) and then Found (3), "without dictionaries UAX #29 breaks between Thai letters");
      end;
      --  Khmer, Lao and Myanmar sentences (ICU 74.2's segmentation; the Lao and Myanmar ones from ICU's
      --  rbbitst.txt).
      Assert (Image (Text_Of ("1781 17D2 1789 17BB 17C6 179F 17D2 179A 179B 17B6 1789 17CB 17A2 17D2 1793 1780"))
              = " 0 5 12 16", "Khmer");
      Assert (Image (Text_Of ("0EC0 0E88 0EBB 0EC9 0EB2 0EC0 0EA7 0EBB 0EC9 0EB2 0E9E 0EB2 0EAA 0EB2 0EAD 0EB1 0E87"
                              & " 0E81 0EB4 0E94 0EC4 0E94 0EC9 0E9A 0ECD 0EC8")) = " 0 5 10 14 20 23 26", "Lao");
      Assert (Image (Text_Of ("101C 1030 1010 102D 102F 1004 103A 1038 101E 100A 103A")) = " 0 2 8 11", "Myanmar");
   end Test_Dictionaries;

   ---------------------------------------------------------------------------
   --  D36-03: whole-word search on these boundaries.

   function To_Unicode (Entries : String) return String is
     ("/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CMapName /T def 1 begincodespacerange "
      & "<00> <FF> endcodespacerange " & Entries & " endcmap CMapName currentdict /CMap defineresource pop end end");

   --  Page 1 shows Codes (drawn invisibly with Helvetica) whose ToUnicode map is Map.
   function Page (Codes : String; Map : String) return Byte_Array is
     (File ("BT 3 Tr /F1 10 Tf 20 50 Td (" & Codes & ") Tj ET", "/F1 5 0 R",
            Extra_List'[Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding"
                               & " /ToUnicode 9 0 R >>"),
                        Str (9, "", To_Unicode (Map))]));

   Whole : constant S.Search_Options := (Whole_Word => True, others => <>);

   function Count_Of (Data : Byte_Array; Query : Wide_Wide_String; Options : S.Search_Options := Whole)
                      return Natural
   is
      Doc      : Documents.Document;
      Target   : S.Search_Result;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
      S.Find (Doc, Query, 1, 1, Target, Messages, Result, Options);
      Assert (Result = Success, "search: " & Result'Image);
      return S.Match_Count (Target);
   end Count_Of;

   procedure Test_Search (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Plain  : constant S.Search_Options := S.Default_Options;
      Folded : constant S.Search_Options := (Case_Fold => True, Whole_Word => True, others => <>);
      --  A = ฉ, B = ั, C = น, D = ก, E = ิ, F = ข, G = ้,
      --  H = า, I = ว, J = ท, K = ี, L = ่, M = บ.
      Thai  : constant Byte_Array :=
        Page ("ABCDECFGHIJKLMGHC",
              "13 beginbfchar <41> <0E09> <42> <0E31> <43> <0E19> <44> <0E01> <45> <0E34> <46> <0E02>"
              & " <47> <0E49> <48> <0E32> <49> <0E27> <4A> <0E17> <4B> <0E35> <4C> <0E48> <4D> <0E1A> endbfchar");
      --  A .. M = 東京都に住んでいますカタナ (K = カ).
      CJK   : constant Byte_Array :=
        Page ("ABCDEFGHIJKLKM",
              "13 beginbfchar <41> <6771> <42> <4EAC> <43> <90FD> <44> <306B> <45> <4F4F> <46> <3093>"
              & " <47> <3067> <48> <3044> <49> <307E> <4A> <3059> <4B> <30AB> <4C> <30BF> <4D> <30CA> endbfchar");
      Latin : constant Byte_Array :=
        Page ("can't 3.14 e.g. foo.bar co-op", "1 beginbfrange <20> <7E> <0020> endbfrange");
      Sharp : constant Byte_Array :=
        Page ("ABCDEF",
              "6 beginbfchar <41> <0053> <42> <0074> <43> <0072> <44> <0061> <45> <00DF> <46> <0065> endbfchar");
   begin
      --  Thai: ฉัน|กิน|ข้าว|ที่|บ้าน.
      Assert (Count_Of (Thai, Text_Of ("0E02 0E49 0E32 0E27")) = 1, "a dictionary word inside the run");
      Assert (Count_Of (Thai, Text_Of ("0E01 0E34 0E19 0E02 0E49 0E32 0E27")) = 1, "two words");
      Assert (Count_Of (Thai, Text_Of ("0E1A 0E49 0E32 0E19")) = 1, "the last word");
      Assert (Count_Of (Thai, Text_Of ("0E19 0E02 0E49")) = 0
              and then Count_Of (Thai, Text_Of ("0E19 0E02 0E49"), Plain) = 1, "not across a word boundary");
      Assert (Count_Of (Thai, Text_Of ("0E02 0E49 0E32")) = 0
              and then Count_Of (Thai, Text_Of ("0E02 0E49 0E32"), Plain) = 1, "not a word's prefix");

      --  Han and Hiragana: every character is a word; Katakana runs (WB13) are one.
      Assert (Count_Of (CJK, Text_Of ("4EAC")) = 1, "one ideograph");
      Assert (Count_Of (CJK, Text_Of ("90FD 306B 4F4F")) = 1, "ideographs and kana");
      Assert (Count_Of (CJK, Text_Of ("30BF 30AB")) = 0
              and then Count_Of (CJK, Text_Of ("30AB 30BF 30AB 30CA")) = 1, "a Katakana run is one word");

      --  Latin: UAX #29 keeps apostrophes, decimal points and letter-dot-letter inside words.
      Assert (Count_Of (Latin, "can't") = 1 and then Count_Of (Latin, "can") = 0, "can't is one word");
      Assert (Count_Of (Latin, "3.14") = 1 and then Count_Of (Latin, "3") = 0, "3.14 is one number");
      Assert (Count_Of (Latin, "foo") = 0 and then Count_Of (Latin, "foo.bar") = 1, "foo.bar is one word");
      Assert (Count_Of (Latin, "e.g") = 1 and then Count_Of (Latin, "e.g.") = 1, "e.g and the full stop");
      Assert (Count_Of (Latin, "co") = 1 and then Count_Of (Latin, "op") = 1, "a hyphen separates words");
      Assert (Count_Of (Latin, " co") = 1 and then Count_Of (Latin, "foo.bar co") = 1
              and then Count_Of (Latin, "bar co") = 0, "white space at match ends");

      --  A match covering part of a folded character is not whole.
      Assert (Count_Of (Sharp, "strasse", Folded) = 1 and then Count_Of (Sharp, "strass", Folded) = 0
              and then Count_Of (Sharp, "strass", (Case_Fold => True, others => <>)) = 1,
              "half of a folded sharp s is not a whole word");
   end Test_Search;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Conformance'Access,
                        "D36-01 UAX #29 (Unicode 17.0.0) WordBreakTest: every line, with and without dictionaries");
      Register_Routine (T, Test_Dictionaries'Access,
                        "D36-02 Thai, Lao, Khmer and Myanmar runs divided as ICU's dictionary break engines do");
      Register_Routine (T, Test_Search'Access,
                        "D36-03 whole-word search on word boundaries: Thai, CJK per character, Latin, folding");
   end Register_Tests;

end Pdflib.Testing.Test_Word_Breaks;
