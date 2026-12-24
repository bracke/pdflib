with Ada.Unchecked_Conversion;
with AUnit.Assertions;
with Interfaces;
with Pdflib.Cancellation;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Limits;
with Pdflib.Pages;
with Pdflib.Rendering;
with Pdflib.Testing.Font_Files;
with Pdflib.Text;

package body Pdflib.Testing.Test_Text is
   use AUnit.Assertions;
   use Pdflib.Testing.Font_Files;
   use type Pdflib.Text.Mapping_Source;
   use type Pdflib.Diagnostics.Code;
   use type Pdflib.Text.Text_Cluster;
   use type Interfaces.Unsigned_32;

   package TX renames Pdflib.Text;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P09 text extraction and geometry; text parts of P11-05 and P12-02");
   end Name;

   ---------------------------------------------------------------------------
   --  Helpers

   function W (Code : Natural) return Wide_Wide_String is [1 => Wide_Wide_Character'Val (Code)];

   function W (Text : String) return Wide_Wide_String is
     ([for C of Text => Wide_Wide_Character'Val (Character'Pos (C))]);

   LF : constant Wide_Wide_String := W (10);

   function Image (Text : Wide_Wide_String) return String is
      Result : String (1 .. 8 * Text'Length) := [others => ' '];
      N      : Natural := 0;
   begin
      for C of Text loop
         declare
            V : constant Natural := Wide_Wide_Character'Pos (C);
         begin
            if V in 32 .. 126 then
               N := N + 1;
               Result (N) := Character'Val (V);
            else
               declare
                  Hex : constant String := "0123456789ABCDEF";
                  S   : String (1 .. 7) := "<U+0000";
                  X   : Natural := V;
               begin
                  for K in reverse 4 .. 7 loop
                     S (K) := Hex (X mod 16 + 1);
                     X := X / 16;
                  end loop;
                  Result (N + 1 .. N + 7) := S;
                  N := N + 7;
                  N := N + 1;
                  Result (N) := '>';
               end;
            end if;
         end;
      end loop;
      return Result (1 .. N);
   end Image;

   --  A ToUnicode CMap with the given entries (one-byte or two-byte codes).
   function To_Unicode (Entries : String; Two_Bytes : Boolean := False) return String is
     ("/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CMapName /T def 1 begincodespacerange "
      & (if Two_Bytes then "<0000> <FFFF>" else "<00> <FF>") & " endcodespacerange " & Entries
      & " endcmap CMapName currentdict /CMap defineresource pop end end");

   --  /F1 5 0 R: Helvetica without a program, WinAnsi, with ToUnicode 9 0 R when Map is given.
   function Helvetica (Map : String := ""; Encoding : String := "/WinAnsiEncoding") return Extra_List is
     ((if Map'Length = 0
       then Extra_List'[1 => Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding " & Encoding
                                  & " >>")]
       else Extra_List'[Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding " & Encoding
                                & " /ToUnicode 9 0 R >>"),
                        Str (9, "", To_Unicode (Map))]));

   --  /F1 5 0 R: a Type0 font without a program, over a CIDFontType0 of the
   --  collection Registry-Ordering.
   function CID_Without_Program (Encoding : String; Ordering : String := "Identity"; Map : String := "")
                                 return Extra_List is
     (Extra_List'[Obj (5, "<< /Type /Font /Subtype /Type0 /BaseFont /NoProgram /Encoding " & Encoding
                      & " /DescendantFonts [8 0 R]" & (if Map'Length > 0 then " /ToUnicode 9 0 R" else "") & " >>"),
                  Obj (8, "<< /Type /Font /Subtype /CIDFontType0 /BaseFont /NoProgram /CIDSystemInfo << /Registry"
                      & " (Adobe) /Ordering (" & Ordering & ") /Supplement 0 >> /DW 1000 >>")]
      & (if Map'Length > 0 then Extra_List'[1 => Str (9, "", To_Unicode (Map, Two_Bytes => True))] else No_Extra));

   procedure Extract
     (Data     : Byte_Array;
      Target   : in out TX.Extracted_Text;
      Messages : out Diag.Diagnostic_List;
      Result   : out Status;
      Options  : TX.Extraction_Options := TX.Default_Options;
      Mode     : DL.Build_Mode := DL.Strict;
      Profile  : Limits.Limit_Profile := Limits.Default_Profile)
   is
      List : DL.Display_List;
   begin
      Build (Data, List, Messages, Result, Mode, Profile);
      Assert (Result in Success | Incomplete_Rendering, "build: " & Result'Image);
      TX.Extract (List, Target, Messages, Result, Options);
   end Extract;

   --  The text of one page: Content with Objects, built strictly.
   function Text_Of
     (Content : String;
      Objects : Extra_List;
      Order   : TX.Text_Order := TX.Reading_Order;
      Expect  : Status := Success;
      Fonts   : String := "/F1 5 0 R") return Wide_Wide_String
   is
      Target   : TX.Extracted_Text;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
   begin
      Extract (File (Content, Fonts, Objects), Target, Messages, Result, (Order => Order, others => <>));
      Assert (Result = Expect, Content & ": " & Result'Image);
      return TX.Text (Target);
   end Text_Of;

   procedure Check_Text (Got, Expected : Wide_Wide_String; What : String) is
   begin
      Assert (Got = Expected, What & ": got """ & Image (Got) & """, expected """ & Image (Expected) & """");
   end Check_Text;

   function Near (A, B : Geometry.Point; Tolerance : Long_Float := 1.0E-6) return Boolean is
     (abs (A.X - B.X) < Tolerance and then abs (A.Y - B.Y) < Tolerance);

   function Near (A, B : Geometry.Rectangle) return Boolean is
     (Near (A.Lower_Left, B.Lower_Left) and then Near (A.Upper_Right, B.Upper_Right));

   function Apply (M : Geometry.Matrix; X, Y : Long_Float) return Geometry.Point is
     ((M.A * X + M.C * Y + M.E, M.B * X + M.D * Y + M.F));

   ---------------------------------------------------------------------------
   --  P09-01

   procedure Test_Exact_Unicode (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      TT : constant Extra_List := TrueType_Objects;
   begin
      --  Latin through glyph names; mapped spaces; gaps become spaces and
      --  baselines line breaks.
      Check_Text (Text_Of ("BT /F1 10 Tf 20 50 Td (ABC DA) Tj ET", TT), W ("ABC DA"), "Latin");
      Check_Text (Text_Of ("BT /F1 10 Tf 20 50 Td (AB) Tj 16 0 Td (CD) Tj 0 -20 Td (A) Tj ET", TT),
                  W ("AB CD") & LF & W ("A"), "gaps and lines");
      Check_Text (Text_Of ("BT /F1 10 Tf 20 50 Td (AB) Tj 30 0 Td (CD) Tj 0 -20 Td (A) Tj ET", TT),
                  W ("AB") & LF & W ("CD") & LF & W ("A"), "a gap over 1.5 em separates columns");
      declare
         Target   : TX.Extracted_Text;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Extract (File ("BT /F1 10 Tf 20 50 Td (AB) Tj 16 0 Td (CD) Tj ET", "/F1 5 0 R", TT), Target, Messages,
                  Result);
         Assert (Result = Success and then TX.Is_Complete (Target), "complete: " & Result'Image);
         Assert (TX.Is_Inserted (Target, 3) and then TX.Cluster_Of (Target, 3) = 0, "the gap's space is inserted");
         Assert (not TX.Is_Inserted (Target, 1) and then TX.Cluster_Of (Target, 4) = 3, "glyph characters");
         for K in 1 .. TX.Cluster_Count (Target) loop
            Assert (TX.Cluster (Target, K).Source = TX.Glyph_Name, "WinAnsi names map");
         end loop;
         Assert (Diag.Flags (Messages) (Diag.Heuristic_Reading_Order), "reading order is flagged heuristic");
         Extract (File ("BT /F1 10 Tf 20 50 Td (AB) Tj ET", "/F1 5 0 R", TT), Target, Messages, Result,
                  (Order => TX.Source_Order, others => <>));
         Assert (not Diag.Flags (Messages) (Diag.Heuristic_Reading_Order), "source order is not heuristic");
      end;

      --  ToUnicode: a surrogate pair, a ligature, sequential bfrange, a
      --  bfrange with an array destination.
      declare
         Map : constant String :=
           "2 beginbfchar <41> <D83DDE00> <42> <006600660069> endbfchar "
           & "2 beginbfrange <43> <45> <0061> <46> <47> [<0078> <00790079>] endbfrange";
         Target   : TX.Extracted_Text;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Extract (File ("BT 3 Tr /F1 10 Tf 20 50 Td (ABCDEFG) Tj ET", "/F1 5 0 R", Helvetica (Map)), Target,
                  Messages, Result);
         Assert (Result = Success, "ToUnicode: " & Result'Image);
         Check_Text (TX.Text (Target), W (16#1F600#) & W ("ffiabcxyy"), "ToUnicode text");
         Assert (TX.Cluster_Count (Target) = 7, "one cluster per glyph");
         Assert (TX.Cluster (Target, 2).Text_First = 2 and then TX.Cluster (Target, 2).Text_Last = 4,
                 "the ligature glyph covers its three characters");
         Assert ((for all K in 2 .. 4 => TX.Cluster_Of (Target, K) = 2), "each ligature character maps to it");
         Assert ((for all K in 1 .. 7 => TX.Cluster (Target, K).Source = TX.To_Unicode), "ToUnicode source");
         Assert (TX.UTF_8 (Target)'Length = 4 + 9, "UTF-8: four bytes for U+1F600");
      end;

      --  CJK: a Uni... encoding (codes are UTF-16), and a collection map.
      declare
         Target   : TX.Extracted_Text;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Extract (File ("BT 3 Tr /F1 10 Tf 20 50 Td <65E5672C> Tj ET", "/F1 5 0 R",
                        CID_Without_Program ("/UniJIS-UCS2-H", "Japan1")), Target, Messages, Result);
         Assert (Result = Success, "Uni encoding: " & Result'Image);
         Check_Text (TX.Text (Target), W (16#65E5#) & W (16#672C#), "UniJIS-UCS2-H codes");
         Assert (TX.Cluster (Target, 1).Source = TX.Unicode_Encoding, "Unicode encoding source");
         Extract (File ("BT 3 Tr /F1 10 Tf 20 50 Td <0465> Tj ET", "/F1 5 0 R",
                        CID_Without_Program ("/Identity-H", "Japan1")), Target, Messages, Result);
         Assert (Result = Success, "collection: " & Result'Image);
         Check_Text (TX.Text (Target), W (16#4E9C#), "Adobe-Japan1 CID 1125");
         Assert (TX.Cluster (Target, 1).Source = TX.Collection_Map, "collection source");
      end;

      --  Right to left: glyphs placed visually ("12 " then gimel bet alef)
      --  read right to left, the number kept left to right.
      declare
         Map : constant String := "1 beginbfrange <41> <43> <05D0> endbfrange";
         Hebrew : constant Wide_Wide_String := W (16#05D0#) & W (16#05D1#) & W (16#05D2#);
      begin
         Check_Text (Text_Of ("BT 3 Tr /F1 10 Tf 20 50 Td (12 CBA) Tj ET", Helvetica (Map)), Hebrew & W (" 12"),
                     "RTL reading order");
         Check_Text (Text_Of ("BT 3 Tr /F1 10 Tf 20 50 Td (12 CBA) Tj ET", Helvetica (Map), TX.Source_Order),
                     W ("12 ") & W (16#05D2#) & W (16#05D1#) & W (16#05D0#), "RTL source order");
      end;

      --  Vertical: columns read top to bottom, right to left.
      declare
         Map : constant String := "2 beginbfchar <0001> <4E00> <0002> <4E8C> endbfchar";
         Content : constant String :=
           "BT 3 Tr /F1 10 Tf 100 90 Td <0002> Tj ET BT 3 Tr /F1 10 Tf 150 90 Td <00010001> Tj ET";
      begin
         Check_Text (Text_Of (Content, CID_Without_Program ("/Identity-V", Map => Map)),
                     W (16#4E00#) & W (16#4E00#) & LF & W (16#4E8C#), "vertical reading order");
         Check_Text (Text_Of (Content, CID_Without_Program ("/Identity-V", Map => Map), TX.Source_Order),
                     W (16#4E8C#) & LF & W (16#4E00#) & W (16#4E00#), "vertical source order");
      end;

      --  ActualText replaces its glyphs' text once; UTF-16 ActualText; an
      --  empty one removes text; one without glyphs is kept at its place.
      declare
         Target   : TX.Extracted_Text;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Extract (File ("BT /F1 10 Tf 20 50 Td /Span << /ActualText (Ff) >> BDC (AB) Tj EMC (C) Tj ET", "/F1 5 0 R",
                        TT), Target, Messages, Result);
         Assert (Result = Success, "ActualText: " & Result'Image);
         Check_Text (TX.Text (Target), W ("FfC"), "ActualText replaces once");
         Assert (TX.Cluster_Count (Target) = 3, "the span's glyphs stay clusters");
         Assert (TX.Cluster (Target, 1).Text_First = 1 and then TX.Cluster (Target, 1).Text_Last = 2
                 and then TX.Cluster (Target, 2).Text_First = 1 and then TX.Cluster (Target, 2).Text_Last = 2,
                 "both glyphs share the span's characters");
         Assert (TX.Cluster (Target, 1).Source = TX.Actual_Text and then TX.Cluster (Target, 3).Source = TX.Glyph_Name,
                 "ActualText source");
      end;
      Check_Text (Text_Of ("BT /F1 10 Tf 20 50 Td /Span << /ActualText <FEFF00E9> >> BDC (A) Tj EMC ET", TT),
                  W (16#E9#), "UTF-16 ActualText");
      Check_Text (Text_Of ("BT /F1 10 Tf 20 50 Td (A) Tj /Span << /ActualText () >> BDC (B) Tj EMC (C) Tj ET", TT),
                  W ("AC"), "empty ActualText");
      Check_Text (Text_Of ("BT /F1 10 Tf 20 50 Td (A) Tj ET /Span << /ActualText (x) >> BDC EMC BT /F1 10 Tf"
                           & " 27 50 Td (B) Tj ET", TT, TX.Source_Order), W ("AxB"), "ActualText without glyphs");
   end Test_Exact_Unicode;

   ---------------------------------------------------------------------------
   --  P09-02

   procedure Test_Fallback (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      --  A symbolic font that renders completely but maps no text.
      declare
         List     : DL.Display_List;
         Target   : TX.Extracted_Text;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Build (File ("BT /F1 10 Tf 20 50 Td (AB) Tj ET", "/F1 5 0 R",
                      TrueType_Objects (FB.Symbol_Only, Flags => 4, Encoding => "")), List, Messages, Result);
         Assert (Result = Success and then DL.Is_Complete (List), "the symbolic font renders: " & Result'Image);
         TX.Extract (List, Target, Messages, Result);
         Assert (Result = Incomplete_Text, "but its text is unmapped: " & Result'Image);
         Check_Text (TX.Text (Target), W (16#FFFD#) & W (16#FFFD#), "U+FFFD per unmapped glyph");
         Assert (Diag.Flags (Messages) (Diag.Unmapped_Text) and then Diag.Contains (Messages, Diag.Text_Unmapped),
                 "Unmapped_Text reported");
         Assert (TX.Cluster (Target, 1).Source = TX.Unmapped and then not TX.Is_Complete (Target), "unmapped");
      end;

      --  An unreadable ToUnicode is ignored: glyph names still map.
      declare
         Objects  : constant Extra_List :=
           [Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding"
                 & " /ToUnicode 9 0 R >>"),
            Str (9, "", "begincmap 1 beginbfchar <41> endcmap")];
         Target   : TX.Extracted_Text;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Extract (File ("BT 3 Tr /F1 10 Tf 20 50 Td (AB) Tj ET", "/F1 5 0 R", Objects), Target, Messages, Result);
         Assert (Result = Success, "a bad ToUnicode falls back: " & Result'Image);
         Check_Text (TX.Text (Target), W ("AB"), "glyph-name fallback");
         Assert (TX.Cluster (Target, 1).Source = TX.Glyph_Name, "fallback source");
      end;

      --  An unpaired surrogate is invalid, never passed on.
      declare
         Target   : TX.Extracted_Text;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Extract (File ("BT 3 Tr /F1 10 Tf 20 50 Td (AB) Tj ET", "/F1 5 0 R",
                        Helvetica ("1 beginbfchar <41> <D800> endbfchar")), Target, Messages, Result);
         Assert (Result = Incomplete_Text, "invalid UTF-16: " & Result'Image);
         Check_Text (TX.Text (Target), W (16#FFFD#) & W ("B"), "invalid mapping replaced");
         Assert (TX.Cluster (Target, 1).Source = TX.Invalid_Mapping
                 and then Diag.Contains (Messages, Diag.Text_Invalid_Unicode), "invalid mapping reported");
      end;

      --  Identity-H TrueType without ToUnicode: the program's cmap inverted;
      --  without a cmap nothing maps.
      declare
         Target   : TX.Extracted_Text;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Extract (File ("BT /F1 10 Tf 20 50 Td <000100020005> Tj ET", "/F1 5 0 R",
                        CID_TrueType_Objects (FB.Unicode_And_Mac)), Target, Messages, Result);
         Assert (Result = Success, "inverted cmap: " & Result'Image);
         Check_Text (TX.Text (Target), W ("AB "), "inverted cmap text");
         Assert (TX.Cluster (Target, 1).Source = TX.Font_Cmap, "font cmap source");
         Extract (File ("BT /F1 10 Tf 20 50 Td <0001> Tj ET", "/F1 5 0 R", CID_TrueType_Objects (FB.No_Cmap)), Target,
                  Messages, Result);
         Assert (Result = Incomplete_Text, "no cmap: " & Result'Image);
      end;

      --  A Type3 font: drawn by its procedures; its text extracts completely,
      --  and a d1 glyph's ink is its box.
      declare
         Type3 : constant Extra_List :=
           [Obj (5, "<< /Type /Font /Subtype /Type3 /FontBBox [0 0 1000 1000] /FontMatrix [0.001 0 0 0.001 0 0]"
                 & " /CharProcs << /A 6 0 R /B 7 0 R >> /Encoding << /Type /Encoding /Differences [65 /A /B] >>"
                 & " /FirstChar 65 /LastChar 66 /Widths [700 600] /Resources << >> >>"),
            Str (6, "", "700 0 100 0 600 700 d1 100 0 500 700 re f"),
            Str (7, "", "600 0 d0 0 0 600 700 re f")];
         List     : DL.Display_List;
         Target   : TX.Extracted_Text;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Build (File ("BT /F1 10 Tf 20 50 Td (AB) Tj ET", "/F1 5 0 R", Type3), List, Messages, Result);
         Assert (Result = Success, "Type3 glyphs are drawn: " & Result'Image);
         TX.Extract (List, Target, Messages, Result);
         Assert (Result = Success, "Type3 text: " & Result'Image);
         Check_Text (TX.Text (Target), W ("AB"), "Type3 text");
         Assert (Near (TX.Cluster (Target, 2).Baseline_Start, (27.0, 50.0)), "Type3 widths in glyph space");
         Assert (TX.Cluster (Target, 1).Has_Ink, "a d1 glyph has ink");
         Assert (Near (TX.Cluster (Target, 1).Ink.Lower_Left, (21.0, 50.0))
                 and then Near (TX.Cluster (Target, 1).Ink.Upper_Right, (26.0, 57.0)), "the d1 box is the ink");
         Assert (not TX.Cluster (Target, 2).Has_Ink, "a d0 glyph declares no box");
      end;

      --  Text lost while building makes the extraction incomplete; the rest
      --  is still extracted.
      declare
         Objects  : constant Extra_List :=
           TrueType_Objects
           & Extra_List'
               [Obj (10, "<< /Type /Font /Subtype /Type0 /BaseFont /X /Encoding /Unknown-H"
                     & " /DescendantFonts [11 0 R] >>"),
                Obj (11, "<< /Type /Font /Subtype /CIDFontType0 /BaseFont /X /CIDSystemInfo << /Registry (Adobe)"
                     & " /Ordering (Identity) /Supplement 0 >> >>")];
         Target   : TX.Extracted_Text;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Extract (File ("BT /F1 10 Tf 20 50 Td (A) Tj /F2 10 Tf (B) Tj ET", "/F1 5 0 R /F2 10 0 R", Objects),
                  Target, Messages, Result, Mode => DL.Best_Effort);
         Assert (Result = Incomplete_Text, "lost text: " & Result'Image);
         Check_Text (TX.Text (Target), W ("A"), "the readable text");
      end;

      --  Names outside the glyph list are not guessed.
      Check_Text (Text_Of ("BT 3 Tr /F1 10 Tf 20 50 Td (A) Tj ET",
                           Helvetica (Encoding => "<< /Differences [65 /g123] >>"), Expect => Incomplete_Text),
                  W (16#FFFD#), "unknown glyph name");
   end Test_Fallback;

   ---------------------------------------------------------------------------
   --  P09-03

   procedure Test_Geometry (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      TT : constant Extra_List := TrueType_Objects;

      function First_Cluster (Data : Byte_Array; Options : TX.Extraction_Options := TX.Default_Options)
                              return TX.Text_Cluster
      is
         Target   : TX.Extracted_Text;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Extract (Data, Target, Messages, Result, Options);
         Assert (Result = Success and then TX.Cluster_Count (Target) >= 1, "cluster: " & Result'Image);
         return TX.Cluster (Target, 1);
      end First_Cluster;

      --  Upright: the glyph box, ink, baseline, advance and identity.
      procedure Upright_Glyph is
         C : constant TX.Text_Cluster := First_Cluster (File ("BT /F1 10 Tf 20 30 Td (A) Tj ET", "/F1 5 0 R", TT));
      begin
         Assert (Near (C.Box (1), (20.0, 28.0)) and then Near (C.Box (2), (27.0, 28.0))
                 and then Near (C.Box (3), (27.0, 38.0)) and then Near (C.Box (4), (20.0, 38.0)), "upright quad");
         Assert (Near (C.Baseline_Start, (20.0, 30.0)) and then Near (C.Baseline_End, (27.0, 30.0)), "baseline");
         Assert (Near (C.Advance, (7.0, 0.0)), "advance");
         Assert (C.Has_Ink and then Near (C.Ink, ((21.0, 30.0), (26.0, 35.0))), "ink");
         Assert (C.Visible and then not C.Vertical and then C.Code = 65 and then C.Code_Length = 1
                 and then C.Glyph = 1 and then C.Font = 1 and then C.Source_Index = 1, "cluster identity");
      end Upright_Glyph;

      --  A glyph rotated by the CTM.
      procedure Rotated_By_CTM is
         C : constant TX.Text_Cluster :=
           First_Cluster (File ("q 0 1 -1 0 100 0 cm BT /F1 10 Tf 20 30 Td (A) Tj ET Q", "/F1 5 0 R", TT));
      begin
         Assert (Near (C.Box (1), (72.0, 20.0)) and then Near (C.Box (2), (72.0, 27.0))
                 and then Near (C.Box (3), (62.0, 27.0)) and then Near (C.Box (4), (62.0, 20.0)), "rotated quad");
         Assert (Near (C.Ink, ((65.0, 21.0), (70.0, 26.0))), "rotated ink");
         Assert (Near (C.Advance, (0.0, 7.0)), "rotated advance");
      end Rotated_By_CTM;

      --  Page rotation: canonical coordinates through the page transform.
      procedure Rotated_Page is
         Data   : constant Byte_Array := File ("BT /F1 10 Tf 20 30 Td (A) Tj ET", "/F1 5 0 R", TT,
                                               Page_Extra => "/Rotate 90");
         Doc    : Documents.Document;
         Page   : Pages.Page_Descriptor;
         Messages : Diag.Diagnostic_List;
         Result : Status;
         C      : constant TX.Text_Cluster := First_Cluster (Data);
      begin
         Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
         Pages.Get (Doc, 1, Page, Messages, Result);
         Assert (Result = Success, "page");
         Assert (Near (C.Box (1), Apply (Page.To_Canonical, 20.0, 28.0))
                 and then Near (C.Box (3), Apply (Page.To_Canonical, 27.0, 38.0)), "quad under /Rotate 90");
         Assert (Near (C.Baseline_Start, Apply (Page.To_Canonical, 20.0, 30.0)), "baseline under /Rotate 90");
         declare
            Target : TX.Extracted_Text;
         begin
            Extract (Data, Target, Messages, Result);
            Assert (TX.Line_Count (Target) = 1
                    and then Near (TX.Line (Target, 1).Direction,
                                   (Page.To_Canonical.A, Page.To_Canonical.B)), "line direction");
         end;
      end Rotated_Page;

      --  Region selection: intersecting and center-inside modes.
      procedure Region_Modes is
         List     : DL.Display_List;
         Target   : TX.Extracted_Text;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Build (File ("BT /F1 10 Tf 20 30 Td (A) Tj 100 0 Td (B) Tj ET", "/F1 5 0 R", TT), List, Messages, Result);
         TX.Extract_Region (List, ((0.0, 0.0), (100.0, 100.0)), TX.Intersecting, Target, Messages, Result);
         Assert (Result = Success, "region");
         Check_Text (TX.Text (Target), W ("A"), "region text");
         TX.Extract_Region (List, ((20.0, 28.0), (22.0, 38.0)), TX.Intersecting, Target, Messages, Result);
         Check_Text (TX.Text (Target), W ("A"), "touching selects");
         TX.Extract_Region (List, ((20.0, 28.0), (22.0, 38.0)), TX.Center_Inside, Target, Messages, Result);
         Check_Text (TX.Text (Target), W (""), "center outside does not");
         TX.Extract_Region (List, ((22.0, 28.0), (25.0, 38.0)), TX.Center_Inside, Target, Messages, Result);
         Check_Text (TX.Text (Target), W ("A"), "center inside selects");
      end Region_Modes;

      --  An ActualText span is selected whole.
      procedure ActualText_Selection is
         List     : DL.Display_List;
         Target   : TX.Extracted_Text;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Build (File ("BT /F1 10 Tf 20 30 Td /Span << /ActualText (xy) >> BDC (AB) Tj EMC ET", "/F1 5 0 R", TT), List,
                Messages, Result);
         TX.Extract_Region (List, ((30.0, 28.0), (31.0, 38.0)), TX.Intersecting, Target, Messages, Result);
         Check_Text (TX.Text (Target), W ("xy"), "an ActualText span is selected whole");
         Assert (TX.Cluster_Count (Target) = 2, "with all its glyphs");
      end ActualText_Selection;

      --  A ligature is selected whole; invisible text selectable or excluded.
      procedure Ligature_And_Invisible is
         Map      : constant String := "1 beginbfchar <42> <006600660069> endbfchar";
         List     : DL.Display_List;
         Target   : TX.Extracted_Text;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Build (File ("BT 3 Tr /F1 10 Tf 20 30 Td (ABA) Tj ET", "/F1 5 0 R", Helvetica (Map)), List, Messages, Result);
         Assert (Result = Success, "invisible build");
         --  Helvetica: A 667, B 667; B spans x 26.67 .. 33.34.
         TX.Extract_Region (List, ((28.0, 29.0), (29.0, 31.0)), TX.Intersecting, Target, Messages, Result);
         Check_Text (TX.Text (Target), W ("ffi"), "a ligature is selected whole");
         Assert (not TX.Cluster (Target, 1).Visible and then not TX.Cluster (Target, 1).Has_Ink,
                 "invisible text is selectable, without ink");
         TX.Extract (List, Target, Messages, Result, (Include_Invisible => False, others => <>));
         Check_Text (TX.Text (Target), W (""), "invisible text excluded on request");
      end Ligature_And_Invisible;

      --  Hidden optional content is not extracted; MCIDs are linked.
      procedure Hidden_And_MCID is
         Target   : TX.Extracted_Text;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Extract (File ("/P << /MCID 7 >> BDC BT /F1 10 Tf 20 30 Td (A) Tj ET EMC /OC /L1 BDC BT /F1 10 Tf 40 30 Td"
                        & " (B) Tj ET EMC", "/F1 5 0 R", TT & Extra_List'[1 => Obj (12, "<< /Type /OCG /Name (L) >>")],
                        Other_Resources => "/Properties << /L1 12 0 R >>",
                        Catalog_Extra => "/OCProperties << /OCGs [12 0 R] /D << /OFF [12 0 R] >> >>"),
                  Target, Messages, Result);
         Assert (Result = Success, "OC: " & Result'Image);
         Check_Text (TX.Text (Target), W ("A"), "hidden text is not extracted");
         Assert (TX.Cluster (Target, 1).Marked_Content_Id = 7, "MCID linkage");
      end Hidden_And_MCID;

      --  Lines and words.
      procedure Lines_And_Words is
         Target   : TX.Extracted_Text;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Extract (File ("BT /F1 10 Tf 20 60 Td (AB A) Tj 0 -20 Td (C) Tj ET", "/F1 5 0 R", TT), Target, Messages,
                  Result);
         Check_Text (TX.Text (Target), W ("AB A") & LF & W ("C"), "two lines");
         Assert (TX.Line_Count (Target) = 2 and then TX.Line (Target, 1).Text_First = 1
                 and then TX.Line (Target, 1).Text_Last = 4 and then TX.Line (Target, 2).Text_First = 6,
                 "line ranges");
         Assert (TX.Word_Count (Target) = 3 and then TX.Word (Target, 2).Text_First = 4
                 and then Near (TX.Word (Target, 1).Bounds, ((20.0, 58.0), (33.0, 68.0))), "words");
      end Lines_And_Words;
   begin
      --  Upright: the glyph box from the font's ascent and descent, the
      --  outline's ink, the baseline and the advance.
      Upright_Glyph;

      --  Rotated by the CTM.
      Rotated_By_CTM;

      --  Page rotation: canonical coordinates through the page transform.
      Rotated_Page;

      --  Selection: region, modes, ligature and ActualText granularity,
      --  invisible text.
      Region_Modes;
      ActualText_Selection;
      Ligature_And_Invisible;

      --  Hidden optional content is not extracted; MCIDs are linked.
      Hidden_And_MCID;

      --  Lines and words.
      Lines_And_Words;
   end Test_Geometry;

   --  P09-03: selection against turned and degenerate boxes, an invalid region, line breaks as spaces.
   procedure Test_Selection_Edges (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      TT       : constant Extra_List := TrueType_Objects;
      List     : DL.Display_List;
      Target   : TX.Extracted_Text;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
   begin
      --  A glyph turned 45 degrees: its quad spans x 44.3 .. 56.4, y 48.6 .. 60.6, but a region in the
      --  corner of that bounding box, below the quad's base edge, does not touch it.
      Build (File ("BT /F1 10 Tf 0.7071 0.7071 -0.7071 0.7071 50 50 Tm (A) Tj ET", "/F1 5 0 R", TT), List,
             Messages, Result);
      Assert (Result = Success, "turned build: " & Result'Image);
      TX.Extract_Region (List, ((55.0, 49.0), (56.0, 50.0)), TX.Intersecting, Target, Messages, Result);
      Assert (Result = Success, "turned region: " & Result'Image);
      Check_Text (TX.Text (Target), W (""), "outside the turned quad, inside its bounds");
      TX.Extract_Region (List, ((50.0, 52.0), (51.0, 53.0)), TX.Intersecting, Target, Messages, Result);
      Check_Text (TX.Text (Target), W ("A"), "inside the turned quad");
      --  Horizontal scale 0: a quad without width is still selected by a region holding it.
      Build (File ("BT /F1 10 Tf 0 Tz 20 30 Td (A) Tj ET", "/F1 5 0 R", TT), List, Messages, Result);
      Assert (Result = Success, "flat build: " & Result'Image);
      TX.Extract_Region (List, ((10.0, 20.0), (30.0, 50.0)), TX.Intersecting, Target, Messages, Result);
      Assert (Result = Success, "flat region: " & Result'Image);
      Check_Text (TX.Text (Target), W ("A"), "a quad of no width");
      --  A region that is not finite is an invalid argument, the text emptied.
      declare
         type Words is array (1 .. 4) of Interfaces.Unsigned_64;
         function To_Region is new Ada.Unchecked_Conversion (Words, Geometry.Rectangle);
         --  (0, 0) .. (+Inf, 100), as IEEE bits: no scalar of the test holds the infinity.
         Region : constant Geometry.Rectangle :=
           To_Region ([0, 0, 16#7FF0_0000_0000_0000#, 16#4059_0000_0000_0000#]);
      begin
         TX.Extract_Region (List, Region, TX.Intersecting, Target, Messages, Result);
         Assert (Result = Invalid_Argument and then Diag.Contains (Messages, Diag.Invalid_Argument_Value)
                 and then TX.Length (Target) = 0, "an infinite region: " & Result'Image);
         TX.Extract_Region (List, To_Region ([0, 16#7FF8_0000_0000_0000#, 0, 0]), TX.Center_Inside, Target, Messages,
                            Result);
         Assert (Result = Invalid_Argument, "a NaN region: " & Result'Image);
      end;
      --  Without line breaks, lines are separated by a space.
      Build (File ("BT /F1 10 Tf 20 50 Td (AB) Tj 0 -20 Td (CD) Tj ET", "/F1 5 0 R", TT), List, Messages, Result);
      TX.Extract (List, Target, Messages, Result, (Insert_Line_Breaks => False, others => <>));
      Assert (Result = Success, "no line breaks: " & Result'Image);
      Check_Text (TX.Text (Target), W ("AB CD"), "a line break as a space");
      TX.Extract (List, Target, Messages, Result, (Insert_Line_Breaks => False, Insert_Spaces => False, others => <>));
      Check_Text (TX.Text (Target), W ("ABCD"), "neither breaks nor spaces");
      --  A number inside a right-to-left run of a left-to-right line keeps its order.
      Check_Text (Text_Of ("BT 3 Tr /F1 10 Tf 20 50 Td (Label: CB 12 A end) Tj ET",
                           Helvetica ("1 beginbfrange <41> <43> <05D0> endbfrange")),
                  "Label: " & W (16#05D0#) & " 12 " & W (16#05D1#) & W (16#05D2#) & " end",
                  "a number in an embedded right-to-left run");
   end Test_Selection_Edges;

   ---------------------------------------------------------------------------
   --  P09-04

   procedure Test_Limits (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      TT       : constant Extra_List := TrueType_Objects;
      Data     : constant Byte_Array := File ("BT /F1 10 Tf 20 50 Td (ABC DA) Tj ET", "/F1 5 0 R", TT);
      Target   : TX.Extracted_Text;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
   begin
      --  The character cap, the caller's and the profile's: a failure, no part.
      Extract (Data, Target, Messages, Result, (Max_Characters => 3, others => <>));
      Assert (Result = Resource_Limit_Exceeded and then TX.Length (Target) = 0
              and then Diag.Contains (Messages, Diag.Limit_Exceeded), "caller cap: " & Result'Image);
      declare
         Few : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         Few.Extracted_Characters := 5;
         Extract (Data, Target, Messages, Result, Profile => Few);
         Assert (Result = Resource_Limit_Exceeded and then TX.Cluster_Count (Target) = 0, "profile cap");
         Few.Extracted_Characters := 6;
         Extract (Data, Target, Messages, Result, Profile => Few);
         Assert (Result = Success and then TX.Length (Target) = 6, "exactly at the cap");
      end;

      --  Invalid Unicode in ActualText is reported, never passed on.
      Extract (File ("BT /F1 10 Tf 20 50 Td /Span << /ActualText <FEFFD800> >> BDC (A) Tj EMC ET", "/F1 5 0 R", TT),
               Target, Messages, Result);
      Assert (Result = Incomplete_Text and then Diag.Contains (Messages, Diag.Text_Invalid_Unicode),
              "invalid ActualText: " & Result'Image);
      Assert ((for all C of TX.Text (Target) => Wide_Wide_Character'Pos (C) not in 16#D800# .. 16#DFFF#),
              "no surrogate in the text");

      --  Reading-order work is charged: a tight work ceiling fails.
      declare
         Many  : String (1 .. 3_000) := [others => 'A'];
         Tight : Limits.Limit_Profile := Limits.Default_Profile;
         List  : DL.Display_List;
         Built : Status;
      begin
         for K in Many'Range loop
            if K mod 7 = 0 then
               Many (K) := ' ';
            end if;
         end loop;
         Tight.Work_Units := 60_000;   --  the build needs far less, heuristic ordering more
         Build (File ("BT 3 Tr /F1 1 Tf 0 50 Td (" & Many & ") Tj ET", "/F1 5 0 R", Helvetica), List, Messages, Built,
                Profile => Tight);
         Assert (Built = Success, "build within the ceiling: " & Built'Image);
         TX.Extract (List, Target, Messages, Result);
         Assert (Result = Resource_Limit_Exceeded and then TX.Length (Target) = 0, "work ceiling: " & Result'Image);
         TX.Extract (List, Target, Messages, Result, (Order => TX.Source_Order, others => <>));
         Assert (Result = Success, "source order is cheaper: " & Result'Image);
      end;

      --  Cancellation before the call: nothing is returned.
      declare
         List  : DL.Display_List;
         Token : aliased Cancellation.Token;
      begin
         Build (Data, List, Messages, Result);
         Cancellation.Request (Token);
         TX.Extract (List, Target, Messages, Result, Cancel => Token'Unchecked_Access);
         Assert (Result = Cancelled and then TX.Length (Target) = 0, "cancelled: " & Result'Image);
      end;

      --  No text is fabricated: an empty page, repeatable results.
      Check_Text (Text_Of ("0 0 10 10 re f", TT), W (""), "no text");
      declare
         List   : DL.Display_List;
         First  : TX.Extracted_Text;
         Second : TX.Extracted_Text;
      begin
         Build (File ("BT /F1 10 Tf 20 60 Td (AB) Tj 0 -20 Td (C DA) Tj 120 0 Td (B) Tj ET", "/F1 5 0 R", TT), List,
                Messages, Result);
         TX.Extract (List, First, Messages, Result);
         TX.Extract (List, Second, Messages, Result);
         Assert (TX.Text (First) = TX.Text (Second) and then TX.Cluster_Count (First) = TX.Cluster_Count (Second)
                 and then (for all K in 1 .. TX.Cluster_Count (First) =>
                             TX.Cluster (First, K) = TX.Cluster (Second, K)), "deterministic");
         Check_Text (TX.Text (First), W ("AB") & LF & W ("C DA") & LF & W ("B"), "columns split by a wide gap");
      end;
   end Test_Limits;

   ---------------------------------------------------------------------------
   --  P12-02: text in annotation appearances

   procedure Test_Appearance_Text (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use type Pdflib.Rendering.Pixel_Value;
      White : constant Pdflib.Rendering.Pixel_Value := (255, 255, 255, 255);
      Form  : constant String :=
        "/Type /XObject /Subtype /Form /BBox [0 0 40 20] /Resources << /Font << /F1 5 0 R >> >>";
      --  Page text "C" at (20, 50); a widget at [100 20 140 40] whose
      --  appearance shows "AB" at (2, 5) in form space; a hidden one shows "D".
      Data  : constant Byte_Array :=
        File ("BT /F1 10 Tf 20 50 Td (C) Tj ET", "/F1 5 0 R",
              TrueType_Objects
              & Extra_List'[Obj (20, "<< /Type /Annot /Subtype /Widget /Rect [100 20 140 40] /F 4"
                                 & " /AP << /N 22 0 R >> >>"),
                            Obj (21, "<< /Type /Annot /Subtype /FreeText /Rect [150 20 190 40] /F 6 /AP << /N 23 0 R >>"
                                 & " /DA (/F1 10 Tf) >>"),
                            Str (22, Form, "BT /F1 10 Tf 2 5 Td (AB) Tj ET"),
                            Str (23, Form, "BT /F1 10 Tf 2 5 Td (D) Tj ET")],
              Page_Extra => "/Annots [20 0 R 21 0 R]");
      List     : DL.Display_List;
      Target   : TX.Extracted_Text;
      Surface  : Pdflib.Rendering.Surface;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
      --  Row of canonical y on the 100-point page at 72 dpi.
      function Row (Y : Natural) return Natural is (99 - Y);
   begin
      Build (Data, List, Messages, Result);
      Assert (Result = Success and then DL.Is_Complete (List), "annotated text page: " & Result'Image);
      Pdflib.Rendering.Render (List, 72.0, Surface, Messages, Result);
      Assert (Result = Success, "render: " & Result'Image);
      --  The test font's "A" inks 0.1 .. 0.6 em: from (102, 25), x 103 .. 108, y 25 .. 30.
      Assert (Pdflib.Rendering.Pixel (Surface, 105, Row (27)) /= White, "appearance text is drawn");
      Assert (Pdflib.Rendering.Pixel (Surface, 155, Row (27)) = White, "hidden annotation text is not drawn");

      TX.Extract (List, Target, Messages, Result, (Order => TX.Source_Order, others => <>));
      Assert (Result = Success, "extract: " & Result'Image);
      Check_Text (TX.Text (Target), W ("C") & LF & W ("AB"), "page then appearance text, hidden left out");
      declare
         A : constant TX.Text_Cluster := TX.Cluster (Target, 2);
      begin
         Assert (Near (A.Box (1), (102.0, 23.0)) and then Near (A.Box (3), (109.0, 33.0)),
                 "appearance quad mapped through Matrix, BBox and Rect");
         Assert (Near (A.Baseline_Start, (102.0, 25.0)) and then Near (A.Advance, (7.0, 0.0)),
                 "appearance baseline");
         Assert (A.Has_Ink and then Near (A.Ink, ((103.0, 25.0), (108.0, 30.0))), "appearance ink");
      end;
      TX.Extract_Region (List, ((100.0, 20.0), (140.0, 40.0)), TX.Intersecting, Target, Messages, Result);
      Check_Text (TX.Text (Target), W ("AB"), "the widget's region");

      --  Annotations left out: only the page text.
      declare
         Doc : Documents.Document;
      begin
         Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
         DL.Build (List, Doc, 1, Messages, Result, Annotations => False);
         Assert (Result = Success, "build without annotations");
         TX.Extract (List, Target, Messages, Result);
         Check_Text (TX.Text (Target), W ("C"), "no appearance text without annotations");
      end;
   end Test_Appearance_Text;

   ---------------------------------------------------------------------------
   --  P11-05: font paths with groups, soft masks, patterns, image masks and
   --  clips on one page; tiles equal the whole page.

   procedure Test_Combined_Text (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      package R renames Pdflib.Rendering;
      use type R.Pixel_Value;
      use type Pdflib.Byte;
      White : constant R.Pixel_Value := (255, 255, 255, 255);
      Fonts : constant String := "/Resources << /Font << /F1 5 0 R >> >>";
      --  The test font's "A" inks 0.1 .. 0.6 em by 0 .. 0.5 em: at 40 points
      --  from (X, 50), x X+4 .. X+24 and y 50 .. 70.
      Content : constant String :=
        "q 10 10 180 80 re W n"
        & " /G1 Do"                                                                --  text in a group, ca 0.5
        & " q /Pattern cs /P1 scn BT /F1 40 Tf 60 50 Td (A) Tj ET Q"               --  pattern-filled text
        & " q /SM gs 0 0 1 rg 100 40 50 50 re f Q"                                 --  a mask drawn by text
        & " q BT 7 Tr /F1 40 Tf 150 50 Td (A) Tj ET 0 1 0 rg 140 40 50 50 re f Q"  --  text clip
        & " q 1 0 1 rg 40 0 0 10 20 15 cm /Mk Do Q"                                --  image mask
        & " Q 0 g 0 0 200 5 re f";                                                 --  past the vector clip
      Data : constant Byte_Array :=
        File (Content, "/F1 5 0 R",
              TrueType_Objects
              & Extra_List'
                  [Str (10, "/Type /XObject /Subtype /Form /BBox [0 0 200 100] /Group << /S /Transparency >>"
                        & " /Resources << /Font << /F1 5 0 R >> /ExtGState << /H << /ca 0.5 >> >> >>",
                        "/H gs 1 0 0 rg BT /F1 40 Tf 10 50 Td (A) Tj ET"),
                   Str (11, "/PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 8 8] /XStep 8 /YStep 8 " & Fonts,
                        "1 0 0 rg 0 0 4 8 re f 0 0 1 rg BT /F1 8 Tf 4 0 Td (B) Tj ET"),
                   Str (12, "/Type /XObject /Subtype /Form /BBox [0 0 200 100] /Group << /S /Transparency"
                        & " /CS /DeviceGray >> " & Fonts, "1 g BT /F1 40 Tf 110 50 Td (C) Tj ET"),
                   Str (13, "/Type /XObject /Subtype /Image /Width 8 /Height 1 /ImageMask true",
                        [1 => Character'Val (16#A5#)])],
              Other_Resources =>
                "/XObject << /G1 10 0 R /Mk 13 0 R >> /Pattern << /P1 11 0 R >>"
                & " /ExtGState << /SM << /SMask << /S /Luminosity /G 12 0 R >> >> >>");
      List     : DL.Display_List;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
      function Row (Y : Natural) return Natural is (99 - Y);

      --  The whole page against tiles, for every antialiasing grid.
      procedure Tiles_Equal_Whole is
      begin
         for Samples in R.Antialiasing loop
            declare
               Device : constant Geometry.Matrix := R.Page_Transform (List, 97.0);
               Opts   : constant R.Render_Options := (Samples => Samples, others => <>);
               Whole  : R.Surface;
               Page   : R.Pixel_Rectangle;
               Y      : Natural := 0;
            begin
               R.Page_Region (List, 97.0, Page, Result);
               R.Render_Tile (List, Device, Page, Whole, Messages, Result, Opts);
               Assert (Result = Success, "whole: " & Result'Image);
               while Y < Page.Height loop
                  declare
                     H : constant Positive := Natural'Min (17, Page.Height - Y);
                     X : Natural := 0;
                  begin
                     while X < Page.Width loop
                        declare
                           W    : constant Positive := Natural'Min (29, Page.Width - X);
                           Tile : R.Surface;
                        begin
                           R.Render_Tile (List, Device, (X, Y, W, H), Tile, Messages, Result, Opts);
                           Assert (Result = Success, "tile: " & Result'Image);
                           for TY in 0 .. H - 1 loop
                              for TX in 0 .. W - 1 loop
                                 if R.Pixel (Tile, TX, TY) /= R.Pixel (Whole, X + TX, Y + TY) then
                                    Assert (False, "seam at" & Natural'(X + TX)'Image & Natural'(Y + TY)'Image
                                            & " samples " & Samples'Image);
                                 end if;
                              end loop;
                           end loop;
                        end;
                        X := X + 29;
                     end loop;
                  end;
                  Y := Y + 17;
               end loop;
            end;
         end loop;
      end Tiles_Equal_Whole;

      --  Each glyph role is visible where expected.
      procedure Glyph_Roles is
         S : R.Surface;
      begin
         R.Render (List, 72.0, S, Messages, Result);
         Assert (Result = Success, "render: " & Result'Image);
         declare
            Group_Text : constant R.Pixel_Value := R.Pixel (S, 24, Row (60));
         begin
            Assert (Group_Text.R = 255 and then Group_Text.G in 120 .. 136 and then Group_Text.B in 120 .. 136,
                    "text in a group at half opacity:" & Group_Text.G'Image);
         end;
         Assert (R.Pixel (S, 8, Row (60)) = White, "outside the group's glyph");
         Assert (R.Pixel (S, 74, Row (60)) /= White and then R.Pixel (S, 90, Row (60)) = White,
                 "pattern-filled glyph");
         Assert (R.Pixel (S, 124, Row (60)) = (0, 0, 255, 255), "glyph-shaped soft mask lets the fill through");
         Assert (R.Pixel (S, 145, Row (80)) = White and then R.Pixel (S, 105, Row (45)) = White,
                 "outside the mask's glyph nothing is painted");
         Assert (R.Pixel (S, 164, Row (60)) = (0, 255, 0, 255), "inside the text clip");
         Assert (R.Pixel (S, 185, Row (45)) = White, "outside the text clip");
         --  Mask bits 1010 0101, a 0 bit paints: sample 0 (x 20 .. 25) is clear, sample 1 painted.
         Assert (R.Pixel (S, 22, Row (20)) = White and then R.Pixel (S, 27, Row (20)) = (255, 0, 255, 255),
                 "image mask samples");
         Assert (R.Pixel (S, 100, Row (2)) = (0, 0, 0, 255), "content after the vector clip");
         Assert (R.Pixel (S, 100, Row (95)) = White, "the vector clip");
      end Glyph_Roles;

      --  Extraction: the group, pattern-filled and clipping glyphs only.
      procedure Extracted_Glyphs is
         Target : TX.Extracted_Text;
         Letters : Natural := 0;
      begin
         TX.Extract (List, Target, Messages, Result, (Order => TX.Source_Order, others => <>));
         Assert (Result = Success, "extract: " & Result'Image);
         for C of TX.Text (Target) loop
            if C /= ' ' then
               Assert (C = 'A', "only the page's own glyphs: " & Image (TX.Text (Target)));
               Letters := Letters + 1;
            end if;
         end loop;
         Assert (Letters = 3 and then TX.Cluster_Count (Target) = 3, "three glyphs: " & Image (TX.Text (Target)));
         Assert (TX.Cluster (Target, 1).Visible and then TX.Cluster (Target, 2).Visible
                 and then not TX.Cluster (Target, 3).Visible, "the clip glyph is invisible");
         Assert (Near (TX.Cluster (Target, 3).Baseline_Start, (150.0, 50.0)), "clip glyph placed");
      end Extracted_Glyphs;
   begin
      Build (Data, List, Messages, Result);
      Assert (Result = Success and then DL.Is_Complete (List), "combined text build: " & Result'Image);
      Assert (not (for some F of Diag.Flags (Messages) => F), "no approximation flags: embedded font, RGB groups");

      --  Whole page against tiles, every antialiasing grid.
      Tiles_Equal_Whole;
      --  Each glyph role is visible where expected.
      Glyph_Roles;

      --  Extraction: the group, pattern-filled and clipping glyphs; never
      --  the pattern cell's or the soft mask's text.
      Extracted_Glyphs;
   end Test_Combined_Text;

   --  P15-04: reading-order faults found by the corpus, each reduced to a page.
   procedure Corpus_Regressions (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Map    : constant String := "1 beginbfrange <41> <45> <05D0> endbfrange";
      Hebrew : constant Wide_Wide_String := W (16#05D0#) & W (16#05D1#) & W (16#05D2#);
      Five   : constant Wide_Wide_String := Hebrew & W (16#05D3#) & W (16#05D4#);
   begin
      --  A right-to-left run inside a left-to-right line (XeLaTeX
      --  "Arabic: ..."): reversed in place, the line stays left to right
      --  although it has more right-to-left than left-to-right letters.
      Check_Text (Text_Of ("BT 3 Tr /F1 10 Tf 20 62 Td (Plain words) Tj 0 -12 Td (Hi: CBA) Tj ET", Helvetica (Map)),
                  "Plain words" & LF & "Hi: " & Hebrew, "right-to-left run in a left-to-right line");
      --  Alone on a page the same line is right-to-left dominant: read so.
      Check_Text (Text_Of ("BT 3 Tr /F1 10 Tf 20 50 Td (Hi: CBA) Tj ET", Helvetica (Map)), Hebrew & " :Hi",
                  "a mixed line alone takes the page's dominant direction");
      Check_Text (Text_Of ("BT 3 Tr /F1 10 Tf 20 50 Td (Label: CBA end) Tj ET", Helvetica (Map)),
                  "Label: " & Hebrew & " end", "right-to-left run between left-to-right words");
      --  On a right-to-left page a mixed line reads right to left even when
      --  its left-to-right letters are more.
      Check_Text (Text_Of ("BT 3 Tr /F1 10 Tf 20 80 Td (EDCBA) Tj 0 -12 Td (EDCBA) Tj 0 -12 Td (wxyz CBA) Tj ET",
                           Helvetica (Map)),
                  Five & LF & Five & LF & Hebrew & " wxyz", "left-to-right run on a right-to-left page");
      --  A title 2 degrees off the body (Tesseract gives each line of a
      --  skewed scan its own angle) is read first, with its column.
      Check_Text (Text_Of ("BT 3 Tr /F1 10 Tf 0.99939 0.03490 -0.03490 0.99939 20 90 Tm (Title) Tj ET"
                           & " BT 3 Tr /F1 10 Tf 20 70 Td (one) Tj 0 -12 Td (two) Tj 0 -12 Td (three) Tj ET",
                           Helvetica),
                  "Title" & LF & "one" & LF & "two" & LF & "three", "slightly skewed lines share a direction");
      --  A label at 45 degrees stays a separate direction group.
      Check_Text (Text_Of ("BT 3 Tr /F1 10 Tf 20 70 Td (one) Tj 0 -12 Td (two) Tj ET"
                           & " BT 3 Tr /F1 10 Tf 0.7071 0.7071 -0.7071 0.7071 60 20 Tm (diag) Tj ET", Helvetica),
                  "one" & LF & "two" & LF & "diag", "a rotated label is not merged");
      --  Two cells 0.17 em apart (LibreOffice Calc right-aligned columns):
      --  a space; 0.1 em apart: none. "ab" is 11.12 points at 10 points.
      Check_Text (Text_Of ("BT 3 Tr /F1 10 Tf 20 50 Td (ab) Tj ET BT 3 Tr /F1 10 Tf 32.82 50 Td (cd) Tj ET",
                           Helvetica), "ab cd", "a gap of 0.17 em is a space");
      Check_Text (Text_Of ("BT 3 Tr /F1 10 Tf 20 50 Td (ab) Tj ET BT 3 Tr /F1 10 Tf 32.12 50 Td (cd) Tj ET",
                           Helvetica), "abcd", "a gap of 0.1 em is not");
   end Corpus_Regressions;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Exact_Unicode'Access,
                        "P09-01 Latin, CJK, RTL, vertical, surrogates, ligatures, ActualText, bfrange forms");
      Register_Routine (T, Test_Fallback'Access,
                        "P09-02 missing or bad ToUnicode falls back only to verified maps, else U+FFFD");
      Register_Routine (T, Test_Geometry'Access,
                        "P09-03 quads under transforms and rotation, selection granularity, invisible and hidden");
      Register_Routine (T, Test_Selection_Edges'Access,
                        "P09-03 selection of turned and flat quads, infinite regions, lines joined by spaces, "
                        & "bidi numbers");
      Register_Routine (T, Test_Limits'Access,
                        "P09-04 extraction cap, invalid Unicode, bounded work, cancellation, no fabrication");
      Register_Routine (T, Test_Combined_Text'Access,
                        "P11-05 font paths with group, pattern, soft mask, text clip, image mask; tiles equal whole");
      Register_Routine (T, Corpus_Regressions'Access,
                        "P15-04 corpus regressions: embedded and page bidi direction, skewed scan lines, cell gaps");
      Register_Routine (T, Test_Appearance_Text'Access,
                        "P12-02 text in annotation appearances: drawn, extracted, placed, hidden and omitted");
   end Register_Tests;

end Pdflib.Testing.Test_Text;
