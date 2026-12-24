separate (Pdflib.Testing.Test_Fonts)
procedure Encodings_And_Maps (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   Square   : constant Box := (21.0, 30.0, 26.0, 35.0);
   Triangle : constant Box := (20.0, 30.0, 25.0, 35.0);

   --  The Annex D encoding tables and the Mac OS Roman codes.
   procedure Annex_D_Tables is
   begin
      --  The Annex D tables.
      Assert (Enc.Glyph_Name (Enc.Win_Ansi, 128) = "Euro" and then Enc.Glyph_Name (Enc.Win_Ansi, 127) = "bullet"
              and then Enc.Glyph_Name (Enc.Win_Ansi, 39) = "quotesingle"
              and then Enc.Glyph_Name (Enc.Win_Ansi, 160) = "space", "WinAnsiEncoding");
      Assert (Enc.Glyph_Name (Enc.Standard, 16#A4#) = "fraction" and then Enc.Glyph_Name (Enc.Standard, 39)
              = "quoteright" and then Enc.Glyph_Name (Enc.Standard, 128) = "", "StandardEncoding");
      Assert (Enc.Glyph_Name (Enc.Mac_Roman, 219) = "currency" and then Enc.Glyph_Name (Enc.Mac_Roman, 173) = "",
              "MacRomanEncoding");
      Assert (Enc.Glyph_Name (Enc.Mac_Expert, 16#21#) = "exclamsmall"
              and then Enc.Glyph_Name (Enc.Mac_Expert, 16#59#) = "ffi", "MacExpertEncoding");
      Assert (Enc.Glyph_Name (Enc.Symbol_Builtin, 16#61#) = "alpha"
              and then Enc.Glyph_Name (Enc.Zapf_Dingbats_Builtin, 16#21#) = "a1", "built-in encodings");
      declare
         Code : Byte;
      begin
         Assert (Enc.Mac_OS_Roman_Code ("notequal", Code) and then Code = 173, "Mac OS Roman extra");
         Assert (Enc.Mac_OS_Roman_Code ("Adieresis", Code) and then Code = 128, "Mac OS Roman");
      end;
   end Annex_D_Tables;

   --  Glyph names to Unicode scalars.
   procedure Glyph_Name_Values is
   begin
      --  Glyph names.
      Assert (Internal.Glyph_Names.Single_Scalar ("A") = 65 and then Internal.Glyph_Names.Single_Scalar ("Euro")
              = 16#20AC#, "AGL");
      Assert (Internal.Glyph_Names.Single_Scalar ("uni20AC") = 16#20AC#
              and then Internal.Glyph_Names.Single_Scalar ("u1F600") = 16#1F600#
              and then Internal.Glyph_Names.Single_Scalar ("a.sc") = 97, "uniXXXX, uXXXXX, suffix");
      Assert (Internal.Glyph_Names.Single_Scalar ("uniD800") = -1 and then Internal.Glyph_Names.Single_Scalar
              ("uni20ac") = -1 and then Internal.Glyph_Names.Single_Scalar (".notdef") = -1, "invalid names");
      declare
         Values : Internal.Glyph_Names.Scalar_Array;
         N      : Natural;
      begin
         Internal.Glyph_Names.To_Unicode ("uni00660069", Values, N);
         Assert (N = 2 and then Values (1) = 16#66# and then Values (2) = 16#69#, "uni sequence");
      end;
   end Glyph_Name_Values;

   --  Variable-length codes in an embedded CMap with W widths.
   procedure Variable_Length_Codes is
      CMap_Text : constant String :=
        "/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CMapName /Test-H def"
        & " 2 begincodespacerange <00> <7F> <8000> <FFFF> endcodespacerange"
        & " 2 begincidchar <41> 100 <8001> 200 endcidchar 1 begincidrange <8100> <8101> 300 endcidrange"
        & " endcmap CMapName currentdict /CMap defineresource pop end end";
      Objects : constant Extra_List :=
        CID_Objects ("9 0 R", "/W [100 [500] 200 [600]]",
                     [Str (9, "/Type /CMap /CMapName /Test-H /CIDSystemInfo << /Registry (Adobe) /Ordering"
                           & " (Identity) /Supplement 0 >>", CMap_Text)]);
   begin
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td <41> Tj ET", Objects), Square), "1-byte code");
      --  <41> (width 500) then <8001>: the triangle 5 units on.
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td <418001> Tj ET", Objects), (21.0, 30.0, 30.0, 35.0)),
              "1- and 2-byte codes with W widths");
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td <8100> Tj ET", Objects), (20.0, 30.0, 25.0, 33.0)),
              "cidrange: <8100> is CID 300, the cubic arch");
      Assert (Build_Status ("BT /F1 10 Tf <8101> Tj ET", Objects, Expect => Diag.Glyph_Missing)
              = Unsupported_Feature, "cidrange: <8101> is CID 301, which the font lacks");
   end Variable_Length_Codes;

   --  ToUnicode and predefined CMap unit behaviour.
   procedure CMap_Units is
      Env  : Internal.Test_Support.Environment;
      Map  : CMaps.CMap;
      R    : Status;
      CID  : Natural;
      Units : CMaps.Unit_Array;
      N    : Natural;
      Pos  : Natural;
      Code : Interfaces.Unsigned_32;
      Len  : CMaps.Code_Length;
      Hit  : Boolean;
   begin
      Internal.Test_Support.Start (Env);
      CMaps.Parse (Env.Op, Internal.Test_Support.To_Bytes
                     ("1 begincodespacerange <0000> <FFFF> endcodespacerange"
                      & " 2 beginbfchar <0001> <0041> <0002> <D83DDE00> endbfchar"
                      & " 2 beginbfrange <0010> <0012> <0061> <0020> <0021> [<00660069> <0066006C>] endbfrange"),
                   Map, R);
      Assert (R = Success, "ToUnicode parse: " & R'Image);
      CMaps.Lookup_Unicode (Map, 1, 2, Units, N);
      Assert (N = 1 and then Units (1) = 16#41#, "bfchar");
      CMaps.Lookup_Unicode (Map, 2, 2, Units, N);
      Assert (N = 2 and then Units (1) = 16#D83D# and then Units (2) = 16#DE00#, "surrogate pair");
      CMaps.Lookup_Unicode (Map, 16#12#, 2, Units, N);
      Assert (N = 1 and then Units (1) = 16#63#, "bfrange increments");
      CMaps.Lookup_Unicode (Map, 16#21#, 2, Units, N);
      Assert (N = 2 and then Units (1) = 16#66# and then Units (2) = 16#6C#, "bfrange array destination");
      CMaps.Lookup_Unicode (Map, 16#30#, 2, Units, N);
      Assert (N = 0, "unmapped");
      --  Predefined maps, the V maps through usecmap of their H maps.
      for Name of Map_Names loop
         declare
            M : CMaps.CMap;
         begin
            Assert (CMaps.Is_Predefined (To_String (Name)), To_String (Name) & " bundled");
            CMaps.Load_Predefined (Env.Op, To_String (Name), M, R);
            Assert (R = Success, To_String (Name) & ": " & R'Image);
            Assert (CMaps.Entry_Count (M) > 100, To_String (Name) & " entries");
         end;
      end loop;
      CMaps.Load_Predefined (Env.Op, "UniJIS-UTF16-V", Map, R);
      Assert (CMaps.Writing_Mode (Map) = 1, "V map is vertical");
      --  90ms-RKSJ: one-byte ASCII and two-byte Shift-JIS codes.
      CMaps.Load_Predefined (Env.Op, "90ms-RKSJ-H", Map, R);
      declare
         Data : constant Byte_Array := [16#41#, 16#88#, 16#9F#];
      begin
         Pos := Data'First;
         CMaps.Next_Code (Map, Data, Pos, Code, Len, Hit);
         Assert (Hit and then Len = 1 and then Code = 16#41#, "RKSJ one-byte code");
         Assert (CMaps.Lookup_CID (Map, Code, Len, CID) and then CID = 264, "RKSJ A is CID 231 + 16#21#");
         CMaps.Next_Code (Map, Data, Pos, Code, Len, Hit);
         Assert (Hit and then Len = 2 and then Code = 16#889F#, "RKSJ two-byte code");
         Assert (CMaps.Lookup_CID (Map, Code, Len, CID) and then CID = 1125, "RKSJ 889F is CID 1125");
      end;
      Assert (not CMaps.Is_Predefined ("Adobe-Unknown-H"), "unknown map");
   end CMap_Units;

   --  Identity-V: vertical displacement and position vectors (DW2).
   procedure Vertical_Displacement is
      Objects : constant Extra_List := CID_Objects ("/Identity-V", "/DW 1000 /DW2 [880 -1000]");
      First   : constant Box := Fill_Bounds ("BT /F1 10 Tf 50 50 Td <00640064> Tj ET", Objects);
   begin
      --  Origin at (50 - 5, 50 - 8.8) for the first glyph, 10 lower for the second.
      Assert (Near (First, (46.0, 31.2, 51.0, 46.2), 1.0E-6), "vertical text: " & Image (First));
   end Vertical_Displacement;

   --  W2 overrides DW2 for CID 100.
   procedure W2_Override is
      Objects : constant Extra_List :=
        CID_Objects ("/Identity-V", "/DW 1000 /W2 [100 100 -500 0 500]");
      B : constant Box := Fill_Bounds ("BT /F1 10 Tf 50 50 Td <00640064> Tj ET", Objects);
   begin
      Assert (Near (B, (51.0, 40.0, 56.0, 50.0), 1.0E-6), "W2 vertical metrics: " & Image (B));
   end W2_Override;
begin
   Annex_D_Tables;
   Glyph_Name_Values;
   --  Differences over a base encoding: code A draws glyph B.
   Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (A) Tj ET",
                              TrueType_Objects (Encoding => "<< /BaseEncoding /WinAnsiEncoding /Differences"
                                                & " [65 /B] >>")), Triangle), "Differences");
   Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (B) Tj ET",
                              CFF_Objects ("<< /Differences [66 /A 98 /custom.glyph] >>")), Square),
           "CFF Differences by glyph name");
   Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (B) Tj ET",
                              Type1_Objects ("<< /Differences [66 /A 98 /custom.glyph] >>")), Square),
           "Type 1 Differences by glyph name");
   --  Symbolic TrueType: the (3,0) map at F000 + code.
   Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (A) Tj ET",
                              TrueType_Objects (FB.Symbol_Only, Flags => 4, Encoding => "")), Square),
           "symbolic (3,0)");
   --  Nonsymbolic with only a (1,0) map: glyph name to Mac OS Roman code.
   Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (A) Tj ET", TrueType_Objects (FB.Mac_Only)), Square),
           "(1,0) through Mac OS Roman");
   --  Variable-length codes in an embedded CMap, W widths.
   Variable_Length_Codes;
   --  CMap unit behaviour.
   CMap_Units;
   --  Identity-V: vertical displacement and position vectors (DW2).
   Vertical_Displacement;
   --  W2 overrides DW2 for CID 100.
   W2_Override;
end Encodings_And_Maps;
