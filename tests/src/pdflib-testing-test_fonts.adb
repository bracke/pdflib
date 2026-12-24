with Ada.Directories;
with Ada.Strings.Unbounded;
with AUnit.Assertions;
with Interfaces;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Display_Lists;
with Pdflib.Geometry;
with Pdflib.Internal.CMaps;
with Pdflib.Internal.Display_Data;
with Pdflib.Internal.Encodings;
with Pdflib.Internal.Fonts;
with Pdflib.Internal.Glyph_Names;
with Pdflib.Internal.Images;
with Pdflib.Internal.PNG;
with Pdflib.Internal.Test_Support;
with Pdflib.Limits;
with Pdflib.Rendering;
with Pdflib.Testing.Font_Builder;
with Pdflib.Testing.Font_Files;
with Pdflib.Text;

package body Pdflib.Testing.Test_Fonts is
   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Pdflib.Testing.Font_Files;
   use type Interfaces.Unsigned_16;
   use type Interfaces.Unsigned_32;
   use type Pdflib.Display_Commands.Command_Kind;
   use type Pdflib.Display_Commands.Segment_Kind;
   use type Pdflib.Display_Lists.Build_Mode;
   use type Pdflib.Byte;
   use type Pdflib.Diagnostics.Code;

   package DC renames Pdflib.Display_Commands;
   package DL renames Pdflib.Display_Lists;
   package Diag renames Pdflib.Diagnostics;
   package FB renames Pdflib.Testing.Font_Builder;
   package R renames Pdflib.Rendering;
   package CMaps renames Pdflib.Internal.CMaps;
   package Enc renames Pdflib.Internal.Encodings;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P08 fonts, encodings and text rendering");
   end Name;

   ---------------------------------------------------------------------------
   --  Inspection

   function Count (List : DL.Display_List; Kind : DC.Command_Kind) return Natural is
      N : Natural := 0;
   begin
      for K in 1 .. DL.Length (List) loop
         if DL.Element (List, K).Kind = Kind then
            N := N + 1;
         end if;
      end loop;
      return N;
   end Count;

   --  The Nth command of Kind (0 when none).
   function Find (List : DL.Display_List; Kind : DC.Command_Kind; Nth : Positive := 1) return Natural is
      N : Natural := 0;
   begin
      for K in 1 .. DL.Length (List) loop
         if DL.Element (List, K).Kind = Kind then
            N := N + 1;
            if N = Nth then
               return K;
            end if;
         end if;
      end loop;
      return 0;
   end Find;

   type Box is record
      X0, Y0, X1, Y1 : Long_Float;
   end record;

   --  The bounds of every point of a path command's segments, in user space.
   function Bounds (List : DL.Display_List; Index : Positive) return Box is
      Result : Box := (Long_Float'Last, Long_Float'Last, Long_Float'First, Long_Float'First);
      Path   : constant DL.Segment_Array := DL.Segments (List, DL.Element (List, Index).Path);

      procedure Add (P : Geometry.Point) is
      begin
         Result := (Long_Float'Min (Result.X0, P.X), Long_Float'Min (Result.Y0, P.Y),
                    Long_Float'Max (Result.X1, P.X), Long_Float'Max (Result.Y1, P.Y));
      end Add;
   begin
      for S of Path loop
         case S.Kind is
            when DC.Move_To | DC.Line_To => Add (S.P1);
            when DC.Curve_To =>
               Add (S.P1);
               Add (S.P2);
               Add (S.P3);
            when DC.Close_Path => null;
         end case;
      end loop;
      return Result;
   end Bounds;

   function Near (A, B : Box; Tolerance : Long_Float := 1.0E-6) return Boolean is
     (abs (A.X0 - B.X0) < Tolerance and then abs (A.Y0 - B.Y0) < Tolerance and then abs (A.X1 - B.X1) < Tolerance
      and then abs (A.Y1 - B.Y1) < Tolerance);

   function Image (B : Box) return String is
     (B.X0'Image & B.Y0'Image & B.X1'Image & B.Y1'Image);

   function Segment_Count (List : DL.Display_List; Index : Positive; Kind : DC.Segment_Kind) return Natural is
      N : Natural := 0;
   begin
      for S of DL.Segments (List, DL.Element (List, Index).Path) loop
         if S.Kind = Kind then
            N := N + 1;
         end if;
      end loop;
      return N;
   end Segment_Count;

   --  The fill bounds of Content with the given fonts, strict.
   function Fill_Bounds (Content : String; Objects : Extra_List; Nth : Positive := 1;
                         Kind : DC.Command_Kind := DC.Fill_Path) return Box
   is
      List     : DL.Display_List;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
   begin
      Build (File (Content, "/F1 5 0 R", Objects), List, Messages, Result);
      Assert (Result = Success, "build " & Content & ": " & Result'Image);
      Assert (Find (List, Kind, Nth) /= 0, "no " & Kind'Image & " for " & Content);
      return Bounds (List, Find (List, Kind, Nth));
   end Fill_Bounds;

   function Build_Status (Content : String; Objects : Extra_List; Mode : DL.Build_Mode := DL.Strict;
                          Profile : Limits.Limit_Profile := Limits.Default_Profile;
                          Expect  : Diag.Code := Diag.No_Code) return Status
   is
      List     : DL.Display_List;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
   begin
      Build (File (Content, "/F1 5 0 R", Objects), List, Messages, Result, Mode, Profile);
      if Expect /= Diag.No_Code then
         Assert (Diag.Contains (Messages, Expect), Content & ": diagnostic " & Expect'Image & " missing");
      end if;
      return Result;
   end Build_Status;

   ---------------------------------------------------------------------------
   --  P08-01

   procedure Programs_And_Bounds (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Square : constant Box := (21.0, 30.0, 26.0, 35.0);   --  (100,0)-(600,500) at size 10 from (20,30)
   begin
      --  Embedded TrueType: simple, composite and quadratic glyphs.
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (A) Tj ET", TrueType_Objects), Square), "TrueType square");
      declare
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Build (File ("BT /F1 10 Tf 20 30 Td (C) Tj (D) Tj ET", "/F1 5 0 R", TrueType_Objects), List, Messages,
                Result);
         Assert (Result = Success, "composite: " & Result'Image);
         Assert (Near (Bounds (List, Find (List, DC.Fill_Path)), (21.0, 30.0, 32.0, 35.0)),
                 "composite placement: " & Image (Bounds (List, Find (List, DC.Fill_Path))));
         Assert (Segment_Count (List, Find (List, DC.Fill_Path), DC.Move_To) = 2, "composite has two contours");
         Assert (Segment_Count (List, Find (List, DC.Fill_Path, 2), DC.Curve_To) >= 1, "quadratic as a curve");
         Assert (Bounds (List, Find (List, DC.Fill_Path, 2)).X0 >= 33.0 - 1.0E-6, "D placed after C's width");
      end;
      --  Bare CFF (Type1C) through its built-in encoding.
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (A) Tj ET", CFF_Objects), Square), "bare CFF square");
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (a) Tj ET", CFF_Objects), (20.5, 30.0, 21.5, 31.0)),
              "built-in encoding code 97");
      --  Embedded Type 1 (FontFile) through its built-in encoding, binary or
      --  hexadecimal, with or without /Length1.
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (A) Tj ET", Type1_Objects), Square), "Type 1 square");
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (a) Tj ET", Type1_Objects), (20.5, 30.0, 21.5, 31.0)),
              "Type 1 built-in encoding code 97");
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (A) Tj ET", Type1_Objects (Hexadecimal => True)), Square),
              "hexadecimal eexec");
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (A) Tj ET", Type1_Objects (Length1 => False)), Square),
              "without /Length1");
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (A) Tj ET", Type1_Objects ("/WinAnsiEncoding")), Square),
              "Type 1 through a named encoding");
      --  CID-keyed CFF: CID 100 is glyph 1.
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td <0064> Tj ET", CID_Objects), Square), "CID-keyed CFF");
      --  OpenType (CFF) through FontFile3 /OpenType.
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (A) Tj ET",
                                 [Obj (5, "<< /Type /Font /Subtype /TrueType /BaseFont /TestOT /FirstChar 32"
                                       & " /LastChar 97 /Widths " & Widths & " /Encoding /WinAnsiEncoding"
                                       & " /FontDescriptor 6 0 R >>"),
                                  Obj (6, "<< /Type /FontDescriptor /FontName /TestOT /Flags 32" & Descriptor_Tail
                                       & " /FontFile3 7 0 R >>"),
                                  Str (7, "/Subtype /OpenType", FB.OpenType (FB.Name_Keyed_CFF))]), Square),
              "OpenType CFF");
      --  OpenType CFF2 at its default instance, glyphs through the (3,1) cmap.
      declare
         function CFF2_Objects return Extra_List is
           ([Obj (5, "<< /Type /Font /Subtype /TrueType /BaseFont /TestOT2 /FirstChar 32 /LastChar 97 /Widths "
                  & Widths & " /Encoding /WinAnsiEncoding /FontDescriptor 6 0 R >>"),
             Obj (6, "<< /Type /FontDescriptor /FontName /TestOT2 /Flags 32" & Descriptor_Tail
                  & " /FontFile3 7 0 R >>"),
             Str (7, "/Subtype /OpenType", FB.OpenType_CFF2 (FB.CFF2))]);
         Shallow : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         Shallow.Glyph_Subroutine_Depth := 1;
         Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (A) Tj ET", CFF2_Objects), Square),
                 "CFF2 square at the default instance: " & Image (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (A) Tj ET",
                                                                                CFF2_Objects)));
         Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (C) Tj ET", CFF2_Objects), (20.0, 30.0, 25.0, 33.0)),
                 "CFF2 nested global subroutines");
         Assert (Build_Status ("BT /F1 10 Tf (C) Tj ET", CFF2_Objects, Profile => Shallow,
                               Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded,
                 "CFF2 Glyph_Subroutine_Depth");
         --  In a CIDFont the CID is the glyph index.
         Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td <0001> Tj ET",
                                    [Obj (5, "<< /Type /Font /Subtype /Type0 /BaseFont /TestCID2 /Encoding /Identity-H"
                                          & " /DescendantFonts [8 0 R] >>"),
                                     Obj (8, "<< /Type /Font /Subtype /CIDFontType0 /BaseFont /TestCID2"
                                          & " /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >>"
                                          & " /FontDescriptor 6 0 R /DW 1000 >>"),
                                     Obj (6, "<< /Type /FontDescriptor /FontName /TestCID2 /Flags 4" & Descriptor_Tail
                                          & " /FontFile3 7 0 R >>"),
                                     Str (7, "/Subtype /OpenType", FB.OpenType_CFF2 (FB.CFF2))]), Square),
                 "CFF2 CIDFont: CID 1 is glyph 1");
      end;
      --  CIDFontType2 without a cmap table, CIDToGIDMap Identity and a stream.
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td <0001> Tj ET", CID_TrueType_Objects (FB.No_Cmap)), Square),
              "CIDFontType2 without cmap");
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td <0005> Tj ET",
                                 CID_TrueType_Objects (FB.No_Cmap, "9 0 R",
                                   [Str (9, "", [1 .. 11 => Character'Val (0), 12 => Character'Val (1)])])),
                     Square), "CIDToGIDMap stream: CID 5 is glyph 1");
      --  Bounded program bytes and outline points.
      declare
         Small_Font   : Limits.Limit_Profile := Limits.Default_Profile;
         Small_Points : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         Small_Font.Font_Bytes := 256;
         Small_Points.Glyph_Outline_Points := 2;
         Assert (Build_Status ("BT /F1 10 Tf (A) Tj ET", TrueType_Objects, Profile => Small_Font,
                               Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded, "font bytes bounded");
         Assert (Build_Status ("BT /F1 10 Tf (A) Tj ET", TrueType_Objects, Profile => Small_Points,
                               Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded, "outline points bounded");
         Assert (Build_Status ("BT /F1 10 Tf (A) Tj ET", CFF_Objects, Profile => Small_Points)
                 = Resource_Limit_Exceeded, "CFF outline points bounded");
         Assert (Build_Status ("BT /F1 10 Tf (A) Tj ET", Type1_Objects, Profile => Small_Points)
                 = Resource_Limit_Exceeded, "Type 1 outline points bounded");
         Assert (Build_Status ("BT /F1 10 Tf (A) Tj ET", Type1_Objects, Profile => Small_Font,
                               Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded,
                 "Type 1 program bytes bounded");
      end;
      --  No path ever comes from a document: substitutes have fixed file
      --  names, and a hostile base font name is no standard name.
      Assert (Internal.Fonts.Standard_Index ("../../etc/passwd") = 0, "path-like base font is not standard");
      Assert (Internal.Fonts.Standard_Index ("ABCDEF+Helvetica-Bold") = 6, "subset prefix stripped");
      Assert (Internal.Fonts.Standard_Index ("Arial,BoldItalic") = 8, "Arial alias");
      Assert (Internal.Fonts.Standard_Index ("TimesNewRomanPS-ItalicMT") = 11, "Times New Roman alias");
      Assert (Internal.Fonts.Standard_Index ("CourierNewPSMT") = 1, "Courier New alias");
      for I in 1 .. 14 loop
         declare
            Name : constant String := Internal.Fonts.Substitute_File (I);
         begin
            Assert ((for all C of Name => C not in '/' | '\'), "substitute names are plain file names");
         end;
      end loop;
      declare
         Before : constant Natural := Natural (Ada.Directories.Size (Fonts_Dir & "/NimbusSans-Regular.otf"));
         Result : Status;
         List   : DL.Display_List;
         Messages : Diag.Diagnostic_List;
      begin
         Build (File ("BT /F1 10 Tf (A) Tj ET",
                      "/F1 << /Type /Font /Subtype /Type1 /BaseFont /..#2F..#2Fetc#2Fpasswd >>",
                      [1 .. 0 => Obj (1, "")]), List, Messages, Result, Font_Dir => Fonts_Dir);
         Assert (Result = Success and then Diag.Flags (Messages) (Diag.Font_Substituted),
                 "unknown non-embedded font substituted from the descriptor: " & Result'Image);
         Assert (Natural (Ada.Directories.Size (Fonts_Dir & "/NimbusSans-Regular.otf")) = Before,
                 "substitute file untouched");
      end;
   end Programs_And_Bounds;

   ---------------------------------------------------------------------------
   --  P08-02

   type Text_Array is array (Positive range <>) of Unbounded_String;

   function "+" (Text : String) return Unbounded_String renames To_Unbounded_String;

   Map_Names : constant Text_Array :=
     [+"UniJIS-UTF16-V", +"90ms-RKSJ-H", +"UniGB-UCS2-V", +"UniKS-UTF16-H", +"B5pc-V", +"KSC-EUC-H",
      +"UniCNS-UTF16-V", +"GB-EUC-V"];

   Bad_CMaps : constant Text_Array :=
     [+"2 begincodespacerange <00> <FF> endcodespacerange",
      +("1 begincodespacerange <0000> <FFFF> endcodespacerange"
        & " 2 begincidrange <0000> <00FF> 0 <0080> <0100> 1 endcidrange"),
      +"1 begincodespacerange <0000000000> <FFFFFFFFFF> endcodespacerange",
      +"1 begincodespacerange <00> <FF> endcodespacerange 1 begincidrange <0000> <00FF> 0 endcidrange",
      +"1 begincodespacerange <00> <FF> endcodespacerange 1 begincidrange <20> <10> 0 endcidrange",
      +"/WMode 2 def 1 begincodespacerange <00> <FF> endcodespacerange",
      +"1 begincidrange <20> <30> 0 endcidrange",
      +"1 begincodespacerange <00> <FF> endcodespacerange 101 begincidchar endcidchar"];

   procedure Encodings_And_Maps (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Square   : constant Box := (21.0, 30.0, 26.0, 35.0);
      Triangle : constant Box := (20.0, 30.0, 25.0, 35.0);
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
      declare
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
      end;
      --  CMap unit behaviour.
      declare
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
      end;
      --  Identity-V: vertical displacement and position vectors (DW2).
      declare
         Objects : constant Extra_List := CID_Objects ("/Identity-V", "/DW 1000 /DW2 [880 -1000]");
         First   : constant Box := Fill_Bounds ("BT /F1 10 Tf 50 50 Td <00640064> Tj ET", Objects);
      begin
         --  Origin at (50 - 5, 50 - 8.8) for the first glyph, 10 lower for the second.
         Assert (Near (First, (46.0, 31.2, 51.0, 46.2), 1.0E-6), "vertical text: " & Image (First));
      end;
      --  W2 overrides DW2 for CID 100.
      declare
         Objects : constant Extra_List :=
           CID_Objects ("/Identity-V", "/DW 1000 /W2 [100 100 -500 0 500]");
         B : constant Box := Fill_Bounds ("BT /F1 10 Tf 50 50 Td <00640064> Tj ET", Objects);
      begin
         Assert (Near (B, (51.0, 40.0, 56.0, 50.0), 1.0E-6), "W2 vertical metrics: " & Image (B));
      end;
   end Encodings_And_Maps;

   ---------------------------------------------------------------------------
   --  P08-03

   function Dark (S : R.Surface; X, Y : Natural) return Boolean is (R.Pixel (S, X, Y).R < 128);

   procedure Render_Fonts (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure Draw (Data : Byte_Array; S : in out R.Surface; Font_Dir : String := "") is
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Build (Data, List, Messages, Result, Font_Dir => Font_Dir);
         Assert (Result = Success, "build: " & Result'Image);
         R.Render (List, 72.0, S, Messages, Result, (Samples => R.Aliased_1x1, others => <>));
         Assert (Result = Success, "render: " & Result'Image);
      end Draw;
   begin
      --  The embedded square at size 100 from (10, 10): x 20 .. 70, y 10 .. 60.
      declare
         S : R.Surface;
      begin
         Draw (File ("BT /F1 100 Tf 10 10 Td (A) Tj ET", "/F1 5 0 R", TrueType_Objects), S);
         Assert (Dark (S, 45, 100 - 35) and then not Dark (S, 15, 100 - 35) and then not Dark (S, 75, 100 - 35)
                 and then not Dark (S, 45, 100 - 65), "embedded TrueType glyph rendered");
      end;
      declare
         S : R.Surface;
      begin
         Draw (File ("BT /F1 100 Tf 10 10 Td <0064> Tj ET", "/F1 5 0 R", CID_Objects), S);
         Assert (Dark (S, 45, 100 - 35) and then not Dark (S, 75, 100 - 35), "embedded CFF glyph rendered");
      end;
      --  Standard fonts from the bundled substitutes, placed by the PDF widths.
      declare
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Build (File ("BT /F1 20 Tf 10 10 Td (Hello) Tj /F2 20 Tf (World) Tj /F3 20 Tf (abc) Tj ET",
                      "/F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"
                      & " /F2 << /Type /Font /Subtype /TrueType /BaseFont /Arial,Bold >>"
                      & " /F3 << /Type /Font /Subtype /Type1 /BaseFont /Symbol >>",
                      [1 .. 0 => Obj (1, "")]), List, Messages, Result, Font_Dir => Fonts_Dir);
         Assert (Result = Success, "substitutes: " & Result'Image);
         Assert (Diag.Flags (Messages) (Diag.Font_Substituted), "Font_Substituted reported");
         Assert (Count (List, DC.Fill_Path) = 3, "three runs drawn");
         --  Helvetica 'H' is 722 wide, "Hello" = 722+556+222+222+556 = 2278 -> 45.56 at size 20.
         Assert (abs (Bounds (List, Find (List, DC.Fill_Path, 2)).X0 - (10.0 + 45.56)) < 2.5,
                 "second run starts after the AFM widths of the first");
      end;
      --  Without the directory: unsupported (Strict), left out (Best_Effort).
      Assert (Build_Status ("BT /F1 10 Tf (A) Tj ET", [Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>")],
                            Expect => Diag.Font_Unsupported) = Unsupported_Feature, "no substitute: strict");
      Assert (Build_Status ("BT /F1 10 Tf (A) Tj ET", [Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>")],
                            DL.Best_Effort, Expect => Diag.Font_Unsupported) = Incomplete_Rendering,
              "no substitute: best effort");
      --  A code with no glyph.
      Assert (Build_Status ("BT /F1 10 Tf (Z) Tj ET", TrueType_Objects, Expect => Diag.Glyph_Missing)
              = Unsupported_Feature, "missing glyph: strict");
      Assert (Build_Status ("BT /F1 10 Tf (AZ) Tj ET", TrueType_Objects, DL.Best_Effort, Expect => Diag.Glyph_Missing)
              = Incomplete_Rendering, "missing glyph: best effort");
      --  An unknown predefined CMap, a Type3 code without a procedure and an
      --  unreadable embedded Type 1 program.
      Assert (Build_Status ("BT /F1 10 Tf <0001> Tj ET", CID_Objects ("/Adobe-Unknown-H"), Expect => Diag.CMap_Invalid)
              = Unsupported_Feature, "unknown CMap");
      Assert (Build_Status ("BT /F1 10 Tf (A) Tj ET",
                            [Obj (5, "<< /Type /Font /Subtype /Type3 /FontBBox [0 0 1 1] /FontMatrix [1 0 0 1 0 0]"
                                  & " /CharProcs << >> /Encoding << /Differences [] >> /FirstChar 0 /LastChar 0"
                                  & " /Widths [0] >>")], Expect => Diag.Glyph_Missing) = Unsupported_Feature,
              "Type3 code without a procedure");
      Assert (Build_Status ("BT /F1 10 Tf (A) Tj ET",
                            [Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Custom /FontDescriptor 6 0 R >>"),
                             Obj (6, "<< /Type /FontDescriptor /FontName /Custom /Flags 32" & Descriptor_Tail
                                  & " /FontFile 7 0 R >>"),
                             Str (7, "/Length1 3 /Length2 0 /Length3 0", "%!P")], Expect => Diag.Font_Invalid)
              = Invalid_Document, "an unreadable embedded Type 1 program");
      --  A font shown but never selected, and one selected but never shown.
      Assert (Build_Status ("BT (A) Tj ET", TrueType_Objects, Expect => Diag.Font_Invalid) = Invalid_Document,
              "show before Tf");
      Assert (Build_Status ("BT /F1 10 Tf ET", [Obj (5, "<< /Type /Font /Subtype /Type3 >>")]) = Success,
              "a font that shows nothing is never loaded");
   end Render_Fonts;

   ---------------------------------------------------------------------------
   --  P08-04

   procedure Text_State (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Objects : constant Extra_List := TrueType_Objects;

      function Nth (Content : String; N : Positive; Kind : DC.Command_Kind := DC.Fill_Path) return Box is
        (Fill_Bounds (Content, Objects, N, Kind));
   begin
      --  Rotation by Tm: (x, y) -> (50 - y, 20 + x).
      Assert (Near (Nth ("BT /F1 10 Tf 0 1 -1 0 50 20 Tm (A) Tj ET", 1), (45.0, 21.0, 50.0, 26.0)), "rotated Tm");
      --  Td, TL, T*, TD and the quote operators move by lines.
      Assert (Near (Nth ("BT /F1 10 Tf 12 TL 10 80 Td (A) Tj T* (A) Tj ET", 2), (11.0, 68.0, 16.0, 73.0)), "T*");
      Assert (Near (Nth ("BT /F1 10 Tf 10 80 Td 0 -20 TD (A) Tj T* (A) Tj ET", 2), (11.0, 40.0, 16.0, 45.0)),
              "TD sets the leading");
      Assert (Near (Nth ("BT /F1 10 Tf 12 TL 10 80 Td (A) Tj (A) ' ET", 2), (11.0, 68.0, 16.0, 73.0)), "quote");
      Assert (Near (Nth ("BT /F1 10 Tf 12 TL 10 80 Td 3 1 (A) "" ET", 1), (11.0, 68.0, 16.0, 73.0)),
              "double quote moves a line");
      --  Advances: widths, TJ adjustments, Tc, Tw on code 32 only, Tz, Ts.
      Assert (Near (Nth ("BT /F1 10 Tf 20 30 Td (AA) Tj ET", 1), (21.0, 30.0, 33.0, 35.0)), "width advance");
      Assert (Near (Nth ("BT /F1 10 Tf 20 30 Td [(A) -1000 (A)] TJ ET", 2), (38.0, 30.0, 43.0, 35.0)),
              "TJ adjustment");
      Assert (Near (Nth ("BT /F1 10 Tf 2 Tc 20 30 Td (AA) Tj ET", 1), (21.0, 30.0, 35.0, 35.0)), "Tc");
      Assert (Near (Nth ("BT /F1 10 Tf 3 Tw 20 30 Td (A A) Tj ET", 1), (21.0, 30.0, 38.5, 35.0)),
              "Tw on the space: 7 + 2.5 + 3");
      Assert (Near (Nth ("BT /F1 10 Tf 3 Tw 20 30 Td (AA) Tj ET", 1), (21.0, 30.0, 33.0, 35.0)),
              "Tw not on other codes");
      Assert (Near (Nth ("BT /F1 10 Tf 50 Tz 20 30 Td (AA) Tj ET", 1), (20.5, 30.0, 26.5, 35.0)), "Tz");
      Assert (Near (Nth ("BT /F1 10 Tf 5 Ts 20 30 Td (A) Tj ET", 1), (21.0, 35.0, 26.0, 40.0)), "Ts");
      Assert (Near (Nth ("BT /F1 10 Tf -1 0 0 1 50 30 Tm (A) Tj ET", 1), (44.0, 30.0, 49.0, 35.0)), "reflection");
      --  Rendering modes: what each paints and whether it clips at ET.
      declare
         type Expectation is record
            Fill, Stroke, Both, Clip : Natural;
         end record;
         Expected : constant array (0 .. 7) of Expectation :=
           [(1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (0, 0, 0, 0),
            (1, 0, 0, 1), (0, 1, 0, 1), (0, 0, 1, 1), (0, 0, 0, 1)];
      begin
         for Mode in Expected'Range loop
            declare
               List     : DL.Display_List;
               Messages : Diag.Diagnostic_List;
               Result   : Status;
               Content  : constant String := "BT /F1 10 Tf" & Mode'Image & " Tr 20 30 Td (A) Tj ET";
            begin
               Build (File (Content, "/F1 5 0 R", Objects), List, Messages, Result);
               Assert (Result = Success, Content & ": " & Result'Image);
               Assert (Count (List, DC.Fill_Path) = Expected (Mode).Fill
                       and then Count (List, DC.Stroke_Path) = Expected (Mode).Stroke
                       and then Count (List, DC.Fill_And_Stroke_Path) = Expected (Mode).Both
                       and then Count (List, DC.Push_Clip) = Expected (Mode).Clip, "mode" & Mode'Image);
               if Expected (Mode).Clip = 1 then
                  Assert (Near (Bounds (List, Find (List, DC.Push_Clip)), (21.0, 30.0, 26.0, 35.0)),
                          "clip is the glyph outline");
                  Assert (Find (List, DC.Push_Clip) > Find (List, DC.Text_Run), "clip applied at ET");
               end if;
            end;
         end loop;
      end;
      --  A clip mode clips later painting; Q restores it.
      declare
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
         S        : R.Surface;
      begin
         Build (File ("q BT /F1 100 Tf 7 Tr 10 10 Td (A) Tj ET 0 0 200 100 re f Q 150 0 20 20 re f", "/F1 5 0 R",
                      Objects), List, Messages, Result);
         Assert (Result = Success, "clip text: " & Result'Image);
         R.Render (List, 72.0, S, Messages, Result, (Samples => R.Aliased_1x1, others => <>));
         Assert (Dark (S, 45, 100 - 35) and then not Dark (S, 80, 100 - 35) and then not Dark (S, 15, 100 - 35),
                 "fill clipped to the glyph");
         Assert (Dark (S, 160, 100 - 10), "clip restored by Q");
      end;
      --  Positioned clusters are kept for extraction: code bytes, glyph,
      --  Unicode, placement and advance of every shown glyph.
      declare
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Build (File ("BT /F1 10 Tf 3 Tw 20 30 Td (A A) Tj 3 Tr (B) Tj ET", "/F1 5 0 R", Objects), List, Messages,
                Result);
         Assert (Result = Success, "clusters: " & Result'Image);
         declare
            Snap : constant Internal.Display_Data.Snapshot_Access := Internal.Display_Data.Get (List);
            Expected_X : constant array (1 .. 4) of Long_Float := [20.0, 27.0, 32.5, 39.5];
            Expected_Advance : constant array (1 .. 4) of Long_Float := [7.0, 5.5, 7.0, 6.0];
            Expected_Unicode : constant array (1 .. 4) of Integer := [65, 32, 65, 66];
         begin
            Assert (Natural (Snap.Clusters.Length) = 4, "one cluster per glyph");
            for K in 1 .. 4 loop
               declare
                  Item : constant Internal.Display_Data.Cluster := Snap.Clusters (K);
               begin
                  Assert (abs (Item.Placement.E - Expected_X (K)) < 1.0E-9 and then Item.Placement.F = 30.0
                          and then Item.Placement.A = 10.0, "cluster" & K'Image & " placement");
                  Assert (abs (Item.Advance.X - Expected_Advance (K)) < 1.0E-9 and then Item.Advance.Y = 0.0,
                          "cluster" & K'Image & " advance");
                  Assert (Item.Text_Count = 1 and then Snap.Scalars (Item.Text_First) = Expected_Unicode (K)
                          and then Item.Code_Length = 1, "cluster mapping");
                  Assert (DL.Element (List, Item.Run).Kind = DC.Text_Run, "cluster run");
                  Assert (Snap.Bytes (Item.Code_First) = Byte (Expected_Unicode (K)), "cluster code bytes");
                  Assert (Item.Visible = (K /= 4), "invisible mode 3 kept, marked invisible");
               end;
            end loop;
            Assert (Snap.Clusters (2).Glyph = 5 and then Snap.Clusters (1).Glyph = 1, "cluster glyphs");
         end;
      end;
      --  ExtGState /Font selects a font and size as Tf does.
      declare
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Build (File ("BT /G1 gs 20 30 Td (A) Tj ET", "/F1 5 0 R", Objects,
                      "/ExtGState << /G1 << /Font [5 0 R 10] >> >>"), List, Messages, Result);
         Assert (Result = Success, "ExtGState font: " & Result'Image);
         Assert (Near (Bounds (List, Find (List, DC.Fill_Path)), (21.0, 30.0, 26.0, 35.0)), "ExtGState font size");
         Build (File ("BT /G1 gs (A) Tj ET", "/F1 5 0 R", Objects, "/ExtGState << /G1 << /Font [5 0 R] >> >>"),
                List, Messages, Result);
         Assert (Result = Invalid_Document, "malformed ExtGState font");
      end;
      --  Stroked text uses the line width in user space.
      declare
         B : constant Box := Nth ("BT /F1 10 Tf 1 Tr 20 30 Td (A) Tj ET", 1, DC.Stroke_Path);
      begin
         Assert (Near (B, (21.0, 30.0, 26.0, 35.0)), "stroked outline");
      end;
   end Text_State;

   ---------------------------------------------------------------------------
   --  P08-05

   procedure Hostile (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      TT : constant Extra_List := TrueType_Objects;
   begin
      --  A malformed glyph is never drawn in part.
      Assert (Build_Status ("BT /F1 10 Tf (A) Tj ET", TrueType_Objects (Corrupt => 1), Expect => Diag.Font_Invalid)
              = Invalid_Document, "malformed glyph: strict (malformed data, not unsupported)");
      declare
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Build (File ("BT /F1 10 Tf 20 30 Td (AB) Tj ET", "/F1 5 0 R", TrueType_Objects (Corrupt => 1)), List,
                Messages, Result, DL.Best_Effort);
         Assert (Result = Incomplete_Rendering, "malformed glyph: best effort " & Result'Image);
         Assert (Near (Bounds (List, Find (List, DC.Fill_Path)), (27.0, 30.0, 32.0, 35.0)),
                 "only the whole glyph is drawn");
      end;
      --  Garbage programs and broken dictionaries.
      Assert (Build_Status ("BT /F1 10 Tf (A) Tj ET",
                            [Obj (5, "<< /Type /Font /Subtype /TrueType /BaseFont /X /FirstChar 65 /LastChar 65"
                                  & " /Widths [500] /FontDescriptor 6 0 R >>"),
                             Obj (6, "<< /Type /FontDescriptor /FontName /X /Flags 32" & Descriptor_Tail
                                  & " /FontFile2 7 0 R >>"),
                             Str (7, "", "not a font at all")], Expect => Diag.Font_Invalid) = Invalid_Document,
              "garbage program");
      Assert (Build_Status ("BT /F1 10 Tf (A) Tj ET",
                            [Obj (5, "<< /Type /Font /Subtype /TrueType /BaseFont /TestTT /FirstChar 32"
                                  & " /Widths [(x)] /FontDescriptor 6 0 R >>"), TT (2), TT (3)],
                            Expect => Diag.Font_Invalid) = Invalid_Document,
              "malformed Widths");
      Assert (Build_Status ("BT /F1 10 Tf <0064> Tj ET", CID_Objects (Metrics => "/W [100 (x)]"),
                            Expect => Diag.Font_Invalid) = Invalid_Document, "malformed W");
      Assert (Build_Status ("BT /F1 10 Tf <0064> Tj ET", CID_Objects (Metrics => "/W2 [100 [1 2]]"),
                            Expect => Diag.Font_Invalid) = Invalid_Document, "malformed W2");
      --  Malformed CMaps.
      for Text of Bad_CMaps
      loop
         Assert (Build_Status ("BT /F1 10 Tf <0064> Tj ET",
                               CID_Objects ("9 0 R", Extra_Objects => [Str (9, "/Type /CMap", To_String (Text))]),
                               Expect => Diag.CMap_Invalid) = Invalid_Document, "malformed CMap: " & To_String (Text));
      end loop;
      --  usecmap chains bounded, CMap entries bounded.
      declare
         Shallow : Limits.Limit_Profile := Limits.Default_Profile;
         Few     : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         Shallow.CMap_Use_Depth := 1;
         Few.CMap_Entries := 3;
         Assert (Build_Status ("BT /F1 10 Tf <0064> Tj ET",
                               CID_Objects ("9 0 R", Extra_Objects =>
                                 [Str (9, "/Type /CMap /UseCMap /UniJIS-UTF16-V",
                                       "1 begincodespacerange <0000> <FFFF> endcodespacerange")]),
                               Profile => Shallow, Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded,
                 "usecmap depth");
         Assert (Build_Status ("BT /F1 10 Tf <0064> Tj ET", CID_Objects ("/UniJIS-UTF16-H"), Profile => Few,
                               Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded, "CMap entries");
      end;
      --  Charstring operators and subroutine nesting from the profile.
      declare
         One_Op  : Limits.Limit_Profile := Limits.Default_Profile;
         Shallow : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         One_Op.Glyph_Operations := 1;
         Shallow.Glyph_Subroutine_Depth := 1;
         Assert (Build_Status ("BT /F1 10 Tf (A) Tj ET", CFF_Objects, Profile => One_Op,
                               Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded, "Glyph_Operations");
         Assert (Build_Status ("BT /F1 10 Tf (C) Tj ET", CFF_Objects, Profile => Shallow,
                               Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded, "Glyph_Subroutine_Depth");
         Assert (Build_Status ("BT /F1 10 Tf (A) Tj ET", CFF_Objects, Profile => Shallow) = Success,
                 "a glyph without calls is within any depth");
         Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (C) Tj ET", CFF_Objects), (20.0, 30.0, 25.0, 33.0)),
                 "nested subroutines drawn under the default depth");
         Assert (Build_Status ("BT /F1 10 Tf (A) Tj ET", Type1_Objects, Profile => One_Op,
                               Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded, "Type 1 Glyph_Operations");
         Assert (Build_Status ("BT /F1 10 Tf (C) Tj ET", Type1_Objects, Profile => Shallow,
                               Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded,
                 "Type 1 Glyph_Subroutine_Depth");
         Assert (Build_Status ("BT /F1 10 Tf (A) Tj ET", Type1_Objects, Profile => Shallow) = Success,
                 "a Type 1 glyph without calls is within any depth");
         Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (C) Tj ET", Type1_Objects), (20.0, 30.0, 25.0, 33.0)),
                 "Type 1 nested subroutines drawn under the default depth");
      end;
      --  Glyph placements bounded.
      declare
         Two : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         Two.Glyphs_Per_Page := 2;
         Assert (Build_Status ("BT /F1 10 Tf (AAA) Tj ET", TrueType_Objects, Profile => Two,
                               Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded, "glyphs per page");
      end;
      --  The rendered glyph equals the independently expected shape: the
      --  square (100,0)-(600,500) at size 100 from (10,20) covers exactly
      --  the pixels of x 20 .. 69, y 20 .. 69.
      declare
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
         S        : R.Surface;
         Wrong    : Natural := 0;
      begin
         Build (File ("BT /F1 100 Tf 10 20 Td (A) Tj ET", "/F1 5 0 R", TrueType_Objects), List, Messages, Result);
         R.Render (List, 72.0, S, Messages, Result, (Samples => R.Aliased_1x1, others => <>));
         for Y in 0 .. 99 loop
            for X in 0 .. 199 loop
               declare
                  Inside : constant Boolean := X in 20 .. 69 and then (99 - Y) in 20 .. 69;
               begin
                  if Dark (S, X, Y) /= Inside then
                     Wrong := Wrong + 1;
                  end if;
               end;
            end loop;
         end loop;
         Assert (Wrong = 0, "glyph shape differs in" & Wrong'Image & " pixels");
      end;
   end Hostile;

   ---------------------------------------------------------------------------
   --  P08-03: Type3 glyph procedures

   --  A Type3 font (object 5) with em-square glyph space whose procedures are
   --  Procedures (name, stream object, ...), and Extra objects.
   function Type3_Objects
     (Procs : String; Bodies : Extra_List; Tail : String := ""; First : Natural := 97; Widths : String := "[1000 500]")
      return Extra_List
   is
     (Extra_List'[1 => Obj (5, "<< /Type /Font /Subtype /Type3 /FontBBox [0 0 1000 1000]"
                            & " /FontMatrix [0.001 0 0 0.001 0 0] /CharProcs << " & Procs & " >>"
                            & " /Encoding << /Type /Encoding /Differences [97 /a /b] >> /FirstChar" & First'Image
                            & " /LastChar 98 /Widths " & Widths & Tail & " >>")] & Bodies);

   procedure Type3_Glyphs (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      Square : constant Extra := Str (6, "", "1000 0 0 0 1000 1000 d1 0 0 1000 1000 re f");
      Red    : constant Extra := Str (7, "", "1000 0 d0 1 0 0 rg 0 0 500 1000 re f");

      procedure Draw (Content : String; Objects : Extra_List; S : in out R.Surface) is
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Build (File (Content, "/F1 5 0 R", Objects), List, Messages, Result);
         Assert (Result = Success, "build " & Content & ": " & Result'Image);
         R.Render (List, 72.0, S, Messages, Result, (Samples => R.Aliased_1x1, others => <>));
         Assert (Result = Success, "render: " & Result'Image);
      end Draw;

      function Colour (S : R.Surface; X, Y : Natural) return String is
        (R.Pixel (S, X, 100 - Y).R'Image & R.Pixel (S, X, 100 - Y).G'Image & R.Pixel (S, X, 100 - Y).B'Image);

      function Is_Blue (S : R.Surface; X, Y : Natural) return Boolean is
        (R.Pixel (S, X, 100 - Y).B > 200 and then R.Pixel (S, X, 100 - Y).R < 50);

      function Is_Red (S : R.Surface; X, Y : Natural) return Boolean is
        (R.Pixel (S, X, 100 - Y).R > 200 and then R.Pixel (S, X, 100 - Y).B < 50);

      function Is_White (S : R.Surface; X, Y : Natural) return Boolean is
        (R.Pixel (S, X, 100 - Y).R > 200 and then R.Pixel (S, X, 100 - Y).G > 200
         and then R.Pixel (S, X, 100 - Y).B > 200);

      Both : constant Extra_List := Type3_Objects ("/a 6 0 R /b 7 0 R", [Square, Red]);
   begin
      --  d1: the procedure paints with the text's colour; the glyph space
      --  maps through FontMatrix, size and text position: x 10 .. 30, y 10 .. 30.
      declare
         S : R.Surface;
      begin
         Draw ("0 0 1 rg BT /F1 20 Tf 10 10 Td (a) Tj ET", Both, S);
         Assert (Is_Blue (S, 20, 20), "d1 glyph in the fill colour:" & Colour (S, 20, 20));
         Assert (Is_White (S, 35, 20) and then Is_White (S, 20, 35) and then Is_White (S, 5, 20),
                 "d1 glyph within its em square");
      end;
      --  d0: the procedure's own colour; the advance from /Widths (1000 for a, 500 for b).
      declare
         S : R.Surface;
      begin
         Draw ("0 0 1 rg BT /F1 20 Tf 10 10 Td (ab) Tj ET", Both, S);
         Assert (Is_Blue (S, 20, 20), "first glyph");
         Assert (Is_Red (S, 34, 20), "d0 glyph in its own colour, placed after a's width:" & Colour (S, 34, 20));
         Assert (Is_White (S, 42, 20), "the d0 glyph is half an em wide");
      end;
      --  The text matrix, horizontal scale and rise apply; the procedure's
      --  q/Q and its colour do not leak into the text that follows.
      declare
         S : R.Surface;
      begin
         Draw ("0 0 1 rg BT /F1 20 Tf 200 Tz 10 10 Td (b) Tj 0 0 1 rg (a) Tj ET", Both, S);
         Assert (Is_Red (S, 25, 20), "horizontal scale widens the d0 glyph:" & Colour (S, 25, 20));
         Assert (Is_Blue (S, 45, 20), "the following d1 glyph uses the text colour again:" & Colour (S, 45, 20));
      end;
      --  The font's /Resources: a form drawn by the procedure.
      declare
         S : R.Surface;
      begin
         Draw ("0 0 1 rg BT /F1 20 Tf 10 10 Td (a) Tj ET",
               Type3_Objects ("/a 6 0 R", [Str (6, "", "1000 0 0 0 1000 1000 d1 /X Do"),
                                          Str (8, "/Type /XObject /Subtype /Form /BBox [0 0 1000 1000]",
                                               "0 0 1000 500 re f")],
                              Tail => " /Resources << /XObject << /X 8 0 R >> >>"), S);
         Assert (Is_Blue (S, 20, 13) and then Is_White (S, 20, 25), "form from the font's resources");
      end;
      --  Without /Resources, the resources of the content showing the text.
      declare
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
         S        : R.Surface;
      begin
         Build (File ("0 0 1 rg BT /F1 20 Tf 10 10 Td (a) Tj ET", "/F1 5 0 R",
                      Type3_Objects ("/a 6 0 R", [Str (6, "", "1000 0 0 0 1000 1000 d1 /X Do"),
                                                 Str (8, "/Type /XObject /Subtype /Form /BBox [0 0 1000 1000]",
                                                      "0 500 1000 500 re f")]),
                      Other_Resources => "/XObject << /X 8 0 R >>"), List, Messages, Result);
         Assert (Result = Success, "content resources: " & Result'Image);
         R.Render (List, 72.0, S, Messages, Result, (Samples => R.Aliased_1x1, others => <>));
         Assert (Is_Blue (S, 20, 27) and then Is_White (S, 20, 13), "form from the content's resources");
      end;
      --  Invisible text draws nothing. The rendering mode has no effect on
      --  glyph procedures (D12): modes 4 .. 6 paint as 0 .. 2, mode 7 as 3,
      --  and Type3 text adds nothing to a text clip, so it clips nothing.
      declare
         S : R.Surface;
      begin
         Draw ("0 0 1 rg BT /F1 20 Tf 3 Tr 10 10 Td (a) Tj ET", Both, S);
         Assert (Is_White (S, 20, 20), "mode 3 runs no procedure");
      end;
      declare
         S : R.Surface;
      begin
         Draw ("0 0 1 rg BT /F1 20 Tf 4 Tr 10 10 Td (a) Tj ET 1 0 0 rg 40 0 10 10 re f", Both, S);
         Assert (Is_Blue (S, 20, 20), "mode 4 paints the procedure:" & Colour (S, 20, 20));
         Assert (Is_Red (S, 45, 5), "mode 4 Type3 text clips nothing:" & Colour (S, 45, 5));
      end;
      declare
         S : R.Surface;
      begin
         Draw ("0 0 1 rg q BT /F1 20 Tf 7 Tr 10 10 Td (a) Tj ET 1 0 0 rg 0 0 200 100 re f Q", Both, S);
         Assert (Is_Red (S, 20, 20) and then Is_Red (S, 60, 50), "mode 7 Type3 text neither paints nor clips:"
                 & Colour (S, 20, 20) & Colour (S, 60, 50));
      end;
      --  Malformed procedures: no d0/d1 first, colour in d1, d0 elsewhere,
      --  unbalanced q, an image that is not a mask in d1, a cycle.
      Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET",
                            Type3_Objects ("/a 6 0 R", [Str (6, "", "0 0 1000 1000 re f")]),
                            Expect => Diag.Font_Invalid) = Invalid_Document, "no d0 or d1");
      Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET", Type3_Objects ("/a 6 0 R", [Str (6, "", "")]),
                            Expect => Diag.Font_Invalid) = Invalid_Document, "an empty procedure");
      Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET",
                            Type3_Objects ("/a 6 0 R", [Str (6, "", "1000 0 0 0 1000 1000 d1 0.5 g 0 0 9 9 re f")]),
                            Expect => Diag.Font_Invalid) = Invalid_Document, "colour in d1");
      Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET",
                            Type3_Objects ("/a 6 0 R", [Str (6, "", "1000 0 d0 1000 0 d0")]),
                            Expect => Diag.Operator_Context_Invalid) = Invalid_Document, "a second d0");
      Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET",
                            Type3_Objects ("/a 6 0 R", [Str (6, "", "1000 0 d0 q 0 0 9 9 re f")]),
                            Expect => Diag.Graphics_State_Unbalanced) = Invalid_Document, "unbalanced q");
      Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET",
                            Type3_Objects ("/a 6 0 R", [Str (6, "", "1000 0 0 0 1000 1000 d1 /I Do"),
                                                       Str (8, "/Type /XObject /Subtype /Image /Width 1 /Height 1"
                                                            & " /ColorSpace /DeviceGray /BitsPerComponent 8", "A")],
                                           Tail => " /Resources << /XObject << /I 8 0 R >> >>"),
                            Expect => Diag.Font_Invalid) = Invalid_Document, "a colour image in d1");
      Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET",
                            Type3_Objects ("/a 6 0 R", [Str (6, "", "1000 0 d0 BT /F1 1 Tf (a) Tj ET")]),
                            Expect => Diag.Object_Cycle) = Invalid_Document, "a procedure showing its own glyph");
      Assert (Build_Status ("1000 0 d0", Both, Expect => Diag.Operator_Context_Invalid) = Invalid_Document,
              "d0 in page content");
      --  Nesting is bounded with forms.
      declare
         P : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         P.Nested_Forms := 1;
         Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET", Both, Profile => P) = Success, "one level fits");
         Assert (Build_Status ("BT /F1 20 Tf (a) Tj ET",
                               Type3_Objects ("/a 6 0 R", [Str (6, "", "1000 0 0 0 1000 1000 d1 /X Do"),
                                                          Str (8, "/Type /XObject /Subtype /Form /BBox [0 0 1 1]",
                                                               "")],
                                              Tail => " /Resources << /XObject << /X 8 0 R >> >>"),
                               Profile => P, Expect => Diag.Limit_Exceeded)
                 = Resource_Limit_Exceeded, "a form in a procedure is a second level");
      end;
   end Type3_Glyphs;

   --  Type3 procedures at their limits: d0/d1 operands, shading in a d1
   --  glyph, an unbounded glyph space, nesting inside a form, undecodable data.
   procedure Type3_Limits (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Show : constant String := "BT /F1 20 Tf (a) Tj ET";
      function One (Body_Text : String; Dict : String := "") return Extra_List is
        (Type3_Objects ("/a 6 0 R", [Str (6, Dict, Body_Text)]));
      P : Limits.Limit_Profile := Limits.Default_Profile;
   begin
      Assert (Build_Status (Show, One ("/x 0 d0"), Expect => Diag.Operator_Operands_Invalid) = Invalid_Document,
              "d0 operand not a number");
      Assert (Build_Status (Show, One ("1000 0 0 0 20000000 1000 d1"), Expect => Diag.Limit_Exceeded)
              = Resource_Limit_Exceeded, "d1 box beyond the coordinate magnitude");
      Assert (Build_Status (Show, One ("1000 0 0 0 1000 1000 d1 /Sh sh"), Expect => Diag.Font_Invalid)
              = Invalid_Document, "shading in a d1 glyph");
      Assert (Build_Status (Show, One ("1000 0 d0", "/Filter /FlateDecode"), Expect => Diag.Filter_Data_Corrupt)
              = Invalid_Document, "undecodable procedure");
      Assert (Build_Status ("10000000 0 0 10000000 0 0 cm 10000000 0 0 10000000 0 0 cm 10000000 0 0 10000000 0 0 cm"
                            & " BT /F1 10000000 Tf 10000000 0 0 10000000 0 0 Tm (a) Tj ET", One ("1000 0 d0"),
                            Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded, "unbounded glyph space");
      --  A procedure run from text inside a form is one level deeper.
      P.Nested_Forms := 1;
      declare
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Build (File ("/X Do", "/F1 5 0 R",
                      One ("1000 0 d0") & Str (8, "/Type /XObject /Subtype /Form /BBox [0 0 1 1]"
                                               & " /Resources << /Font << /F1 5 0 R >> >>", Show),
                      Other_Resources => "/XObject << /X 8 0 R >>"), List, Messages, Result, Profile => P);
         Assert (Result = Resource_Limit_Exceeded and then Messages.Contains (Diag.Limit_Exceeded),
                 "procedure inside a form: " & Result'Image);
      end;
   end Type3_Limits;

   ---------------------------------------------------------------------------
   --  P08-03: bitmap-only programs

   procedure Bitmap_Glyphs (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      package TX renames Pdflib.Text;
      use type FB.Bitmap_Kind;
      Show : constant String := "BT /F1 10 Tf 20 30 Td (A) Tj ET";

      --  The square: (100,0)-(600,500) at size 10 from (20,30).
      function Inside (X, Y : Natural) return Boolean is (X in 21 .. 25 and then Y in 30 .. 34);

      procedure Check
        (Kind : FB.Bitmap_Kind; Content : String := Show; Red : Boolean; Label : String)
      is
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
         S        : R.Surface;
         Wrong    : Natural := 0;
         Target   : TX.Extracted_Text;
      begin
         Build (File (Content, "/F1 5 0 R", Bitmap_Objects (Kind)), List, Messages, Result);
         Assert (Result = Success, Label & " build: " & Result'Image);
         Assert (Count (List, DC.Draw_Image) = 1 and then Count (List, DC.Fill_Path) = 0, Label & ": one image");
         declare
            Info : constant DL.Image_Info := DL.Image (List, DL.Element (List, Find (List, DC.Draw_Image)).Image);
         begin
            Assert (Info.Width = 5 and then Info.Height = 5, Label & ": the strike's pixels");
            Assert (Info.Stencil = (Kind = FB.Coverage_Strike), Label & ": stencil only for coverage");
         end;
         R.Render (List, 72.0, S, Messages, Result, (Samples => R.Aliased_1x1, others => <>));
         Assert (Result = Success, Label & " render: " & Result'Image);
         for Y in 25 .. 39 loop
            for X in 16 .. 30 loop
               declare
                  P : constant R.Pixel_Value := R.Pixel (S, X, 99 - Y);
                  Painted : constant Boolean :=
                    (if Red then P.R > 200 and then P.G < 50 and then P.B < 50
                     else P.R < 50 and then P.G < 50 and then P.B < 50);
                  Blank   : constant Boolean := P.R > 200 and then P.G > 200 and then P.B > 200;
               begin
                  if (if Inside (X, Y) then not Painted else not Blank) then
                     Wrong := Wrong + 1;
                  end if;
               end;
            end loop;
         end loop;
         Assert (Wrong = 0, Label & ": the glyph's pixels differ in" & Wrong'Image);
         TX.Extract (List, Target, Messages, Result);
         Assert (Result = Success and then TX.Cluster_Count (Target) = 1, Label & ": one cluster");
         Assert (TX.Cluster (Target, 1).Has_Ink
                 and then abs (TX.Cluster (Target, 1).Ink.Lower_Left.X - 21.0) < 1.0E-6
                 and then abs (TX.Cluster (Target, 1).Ink.Lower_Left.Y - 30.0) < 1.0E-6
                 and then abs (TX.Cluster (Target, 1).Ink.Upper_Right.X - 26.0) < 1.0E-6
                 and then abs (TX.Cluster (Target, 1).Ink.Upper_Right.Y - 35.0) < 1.0E-6,
                 Label & ": the bitmap's box is the ink");
      end Check;
   begin
      Check (FB.Coverage_Strike, Red => False, Label => "EBDT");
      Check (FB.Coverage_Strike, "1 0 0 rg " & Show, Red => True, Label => "EBDT in the fill colour");
      Check (FB.Coverage_Strike, "1 0 0 RG 0 0 1 rg BT /F1 10 Tf 1 Tr 20 30 Td (A) Tj ET", Red => True,
             Label => "EBDT mode 1 in the stroke colour");
      Check (FB.CBDT_Strike, Red => True, Label => "CBDT");
      Check (FB.CBDT_Strike, "0 0 1 rg " & Show, Red => True, Label => "CBDT keeps its colours");
      Check (FB.Sbix_Strike, Red => True, Label => "sbix");
      Check (FB.Sbix_Jpeg_Strike, Red => True, Label => "sbix JPEG");
      Check (FB.Sbix_Tiff_Strike, Red => True, Label => "sbix TIFF");
      for Kind in FB.Bitmap_Kind loop
         --  Glyph 3 (C) has no bitmap; a clip mode cannot use one; a damaged one.
         Assert (Build_Status ("BT /F1 10 Tf (C) Tj ET", Bitmap_Objects (Kind), Expect => Diag.Glyph_Missing)
                 = Unsupported_Feature, Kind'Image & ": no bitmap, Strict");
         declare
            Outcome : constant Status := Build_Status ("BT /F1 10 Tf (C) Tj ET", Bitmap_Objects (Kind),
                                                       DL.Best_Effort, Expect => Diag.Glyph_Missing);
         begin
            Assert (Outcome = Incomplete_Rendering, Kind'Image & ": no bitmap, Best_Effort: " & Outcome'Image);
         end;
         Assert (Build_Status ("BT /F1 10 Tf 7 Tr (A) Tj ET", Bitmap_Objects (Kind),
                               Expect => Diag.Feature_Unsupported) = Unsupported_Feature, Kind'Image & ": clip");
         Assert (Build_Status ("BT /F1 10 Tf 3 Tr (A) Tj ET", Bitmap_Objects (Kind)) = Success,
                 Kind'Image & ": invisible");
         Assert (Build_Status (Show, Bitmap_Objects (Kind, Corrupt => True), Expect => Diag.Font_Invalid)
                 = Invalid_Document, Kind'Image & ": damaged, Strict");
         Assert (Build_Status (Show, Bitmap_Objects (Kind, Corrupt => True), DL.Best_Effort,
                               Expect => Diag.Font_Invalid) = Incomplete_Rendering,
                 Kind'Image & ": damaged, Best_Effort");
      end loop;
      declare
         Small : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         Small.Image_Pixels := 24;
         Assert (Build_Status (Show, Bitmap_Objects (FB.CBDT_Strike), Profile => Small,
                               Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded, "PNG pixel limit");
         Assert (Build_Status (Show, Bitmap_Objects (FB.Sbix_Jpeg_Strike), Profile => Small,
                               Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded, "JPEG pixel limit");
         Assert (Build_Status (Show, Bitmap_Objects (FB.Sbix_Tiff_Strike), Profile => Small,
                               Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded, "TIFF pixel limit");
      end;
      --  A TIFF turned a quarter (Orientation 6): stored 3 x 5, drawn 5 x 3, its box the upright size.
      declare
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
         Target   : TX.Extracted_Text;
         Turned   : constant String :=
           FB.TIFF (3, 5, [for I in 1 .. 45 => Character'Val (if I mod 3 = 1 then 255 else 0)], Orientation => 6);
      begin
         Build (File (Show, "/F1 5 0 R", Sbix_Objects ("tiff", Turned)), List, Messages, Result);
         Assert (Result = Success, "turned TIFF build: " & Result'Image);
         declare
            Info : constant DL.Image_Info := DL.Image (List, DL.Element (List, Find (List, DC.Draw_Image)).Image);
         begin
            Assert (Info.Width = 5 and then Info.Height = 3, "turned TIFF: drawn upright, 5 x 3");
         end;
         TX.Extract (List, Target, Messages, Result);
         Assert (Result = Success and then TX.Cluster_Count (Target) = 1, "turned TIFF: one cluster");
         Assert (abs (TX.Cluster (Target, 1).Ink.Upper_Right.X - TX.Cluster (Target, 1).Ink.Lower_Left.X - 5.0) < 1.0E-6
                 and then abs (TX.Cluster (Target, 1).Ink.Upper_Right.Y - TX.Cluster (Target, 1).Ink.Lower_Left.Y
                               - 3.0) < 1.0E-6,
                 "turned TIFF: the ink box is the upright picture's, 5 x 3");
      end;
      --  A TIFF with unassociated alpha: its two left columns transparent.
      declare
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
         S        : R.Surface;
         Wrong    : Natural := 0;
         Pixels   : constant String :=
           [for I in 1 .. 100 =>
              Character'Val (if (I - 1) mod 4 = 0 then 255
                             elsif (I - 1) mod 4 = 3 then (if (I - 1) / 4 mod 5 < 2 then 0 else 255) else 0)];
      begin
         Build (File (Show, "/F1 5 0 R", Sbix_Objects ("tiff", FB.TIFF (5, 5, Pixels, Alpha => True))),
                List, Messages, Result);
         Assert (Result = Success, "TIFF with alpha build: " & Result'Image);
         R.Render (List, 72.0, S, Messages, Result, (Samples => R.Aliased_1x1, others => <>));
         Assert (Result = Success, "TIFF with alpha render: " & Result'Image);
         for Y in 30 .. 34 loop
            for X in 21 .. 25 loop
               declare
                  P : constant R.Pixel_Value := R.Pixel (S, X, 99 - Y);
               begin
                  if (if X <= 22 then not (P.R > 200 and then P.G > 200 and then P.B > 200)
                      else not (P.R > 200 and then P.G < 50 and then P.B < 50))
                  then
                     Wrong := Wrong + 1;
                  end if;
               end;
            end loop;
         end loop;
         Assert (Wrong = 0, "TIFF with alpha: transparent columns show the page, in" & Wrong'Image & " pixels");
      end;
      --  Repeated glyphs share one decoded image.
      declare
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Build (File ("BT /F1 10 Tf (AAA) Tj ET", "/F1 5 0 R", Bitmap_Objects (FB.CBDT_Strike)), List, Messages,
                Result);
         Assert (Result = Success and then Count (List, DC.Draw_Image) = 3 and then DL.Image_Count (List) = 1,
                 "one image for a repeated glyph:" & DL.Image_Count (List)'Image);
      end;
   end Bitmap_Glyphs;

   ---------------------------------------------------------------------------
   --  P08-05: PNG decoding of colour glyphs

   procedure PNG_Images (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      package TS renames Pdflib.Internal.Test_Support;
      package Images renames Pdflib.Internal.Images;

      use type Images.Image_Access;
      use type Pdflib.Internal.Byte_Array_Access;
      use type FB.Sample_Array;

      function U16 (V : Natural) return String is [Character'Val (V / 256 mod 256), Character'Val (V mod 256)];
      function U32 (V : Natural) return String is (U16 (V / 65_536) & U16 (V mod 65_536));

      function Decode (File : String; Profile : Limits.Limit_Profile := Limits.Default_Profile;
                       Image : out Images.Image_Access) return Status
      is
         Env      : TS.Environment;
         Result   : Status;
         Reserved : Byte_Count;
      begin
         TS.Start (Env, Profile);
         Pdflib.Internal.PNG.Decode (Env.Op, TS.To_Bytes (File), Image, Reserved, Result);
         Assert ((Result = Success) = (Image /= null), "an image only on success");
         Env.Op.Release_Work (Reserved);
         return Result;
      end Decode;

      --  4 x 3 samples of 0 .. Max, one channel.
      function Ramp (Channels, Max : Natural) return FB.Sample_Array is
        [for I in 1 .. 12 * Channels => ((I - 1) * 5 + (I - 1) / 4) mod (Max + 1)];

      --  Decodes File and compares it with the expected 8-bit RGB and alpha.
      procedure Expect (Label, File : String; RGB : FB.Sample_Array; Alpha : FB.Sample_Array := []) is
         Image  : Images.Image_Access;
         Result : constant Status := Decode (File, Image => Image);
      begin
         Assert (Result = Success, Label & ": " & Result'Image);
         Assert (Image.Width = 4 and then Image.Height = 3 and then not Image.Stencil, Label & ": size");
         for I in RGB'Range loop
            Assert (Natural (Image.Colour (I)) = RGB (I), Label & ": colour byte" & I'Image & " is"
                    & Image.Colour (I)'Image & ", not" & RGB (I)'Image);
         end loop;
         Assert ((Alpha'Length > 0) = (Image.Alpha /= null), Label & ": alpha plane");
         for I in Alpha'Range loop
            Assert (Natural (Image.Alpha (I)) = Alpha (I), Label & ": alpha" & I'Image);
         end loop;
         Images.Free (Image);
      end Expect;

      function Grey (Samples : FB.Sample_Array; Max : Natural) return FB.Sample_Array is
        [for I in 1 .. 3 * Samples'Length => Samples ((I - 1) / 3 + 1) * 255 / Max];

      Image : Images.Image_Access;
      Good  : constant String := FB.PNG (4, 3, 2, 8, Ramp (3, 255));
   begin
      for Depth of FB.Sample_Array'[1, 2, 4, 8, 16] loop
         for Interlaced in Boolean loop
            for Filter in 0 .. 5 loop
               declare
                  Max  : constant Natural := 2 ** Depth - 1;
                  Raw  : constant FB.Sample_Array := Ramp (1, Max);
                  Want : constant FB.Sample_Array :=
                    (if Depth = 16 then [for I in 1 .. 36 => Raw ((I - 1) / 3 + 1) / 256] else Grey (Raw, Max));
               begin
                  Expect ("grey" & Depth'Image & Interlaced'Image & Filter'Image,
                          FB.PNG (4, 3, 0, Depth, Raw, Interlaced => Interlaced, Filter => Filter), Want);
               end;
            end loop;
         end loop;
      end loop;
      Expect ("grey key", FB.PNG (4, 3, 0, 4, Ramp (1, 15), Transparency => U16 (7)), Grey (Ramp (1, 15), 15),
              [for I in 1 .. 12 => (if Ramp (1, 15) (I) = 7 then 0 else 255)]);
      Expect ("RGB", Good, Ramp (3, 255));
      Expect ("RGB 16", FB.PNG (4, 3, 2, 16, Ramp (3, 65_535), Interlaced => True, Filter => 5),
              [for V of Ramp (3, 65_535) => V / 256]);
      declare
         Raw : constant FB.Sample_Array := Ramp (3, 255);
         Key : constant String := U16 (Raw (4)) & U16 (Raw (5)) & U16 (Raw (6));
      begin
         Expect ("RGB key", FB.PNG (4, 3, 2, 8, Raw, Transparency => Key), Raw,
                 [for I in 1 .. 12 => (if Raw (3 * I - 2 .. 3 * I) = Raw (4 .. 6) then 0 else 255)]);
      end;
      for Depth of FB.Sample_Array'[1, 2, 4, 8] loop
         declare
            Entries : constant Natural := 2 ** Depth;
            Palette : constant String := [for I in 1 .. 3 * Entries => Character'Val ((I * 37) mod 256)];
            Alpha   : constant String := [for I in 1 .. Entries / 2 + 1 => Character'Val ((I * 91) mod 256)];
            Raw     : constant FB.Sample_Array := Ramp (1, Entries - 1);
         begin
            Expect ("palette" & Depth'Image,
                    FB.PNG (4, 3, 3, Depth, Raw, Palette => Palette, Transparency => Alpha, Interlaced => True,
                            Filter => 5),
                    [for I in 1 .. 36 => Character'Pos (Palette (3 * Raw ((I - 1) / 3 + 1) + (I - 1) mod 3 + 1))],
                    [for I in 1 .. 12 => (if Raw (I) < Alpha'Length then Character'Pos (Alpha (Raw (I) + 1))
                                          else 255)]);
         end;
      end loop;
      Expect ("grey alpha", FB.PNG (4, 3, 4, 8, Ramp (2, 255), Filter => 5),
              [for I in 1 .. 36 => Ramp (2, 255) (2 * ((I - 1) / 3) + 1)],
              [for I in 1 .. 12 => Ramp (2, 255) (2 * I)]);
      Expect ("RGBA 16", FB.PNG (4, 3, 6, 16, Ramp (4, 65_535), Interlaced => True, Filter => 4),
              [for I in 1 .. 36 => Ramp (4, 65_535) (4 * ((I - 1) / 3) + (I - 1) mod 3 + 1) / 256],
              [for I in 1 .. 12 => Ramp (4, 65_535) (4 * I) / 256]);
      Expect ("ancillary chunks skipped", FB.PNG (4, 3, 2, 8, Ramp (3, 255), Extra => FB.PNG_Chunk ("gAMA",
              U32 (45_455)) & FB.PNG_Chunk ("tEXt", "Comment" & Character'Val (0) & "x")), Ramp (3, 255));

      --  Malformed files: each is Invalid_Document, with no image.
      declare
         type Case_Entry is record
            Label : Unbounded_String;
            File  : Unbounded_String;
         end record;
         Sig  : constant String := Good (1 .. 8);
         IHDR : constant String := Good (9 .. 33);
         Rest : constant String := Good (34 .. Good'Last);
         Bad_CRC : String := Good;
         Cases : constant array (Positive range <>) of Case_Entry :=
           [(+"empty", +""),
            (+"signature", +("x" & Good (2 .. Good'Last))),
            (+"no IEND", +Good (1 .. Good'Last - 12)),
            (+"cut chunk", +Good (1 .. Good'Last - 20)),
            (+"no IHDR first", +(Sig & Rest)),
            (+"two IHDR", +(Sig & IHDR & IHDR & Rest)),
            (+"unknown critical chunk", +(Sig & IHDR & FB.PNG_Chunk ("ABCD", "") & Rest)),
            (+"no IDAT", +(Sig & IHDR & FB.PNG_Chunk ("IEND", ""))),
            (+"zero width", +FB.PNG (0, 3, 2, 8, [])),
            (+"depth 3", +FB.PNG (4, 3, 0, 3, Ramp (1, 7))),
            (+"RGB depth 4", +FB.PNG (4, 3, 2, 4, Ramp (3, 15))),
            (+"palette missing", +FB.PNG (4, 3, 3, 2, Ramp (1, 3))),
            (+"palette index", +FB.PNG (4, 3, 3, 2, Ramp (1, 3), Palette => "abcdef")),
            (+"palette on grey", +FB.PNG (4, 3, 0, 8, Ramp (1, 255), Palette => "abc")),
            (+"tRNS on RGBA", +FB.PNG (4, 3, 6, 8, Ramp (4, 255), Transparency => "ab")),
            (+"filter 6", +FB.PNG (4, 3, 2, 8, Ramp (3, 255), Filter => 6)),
            (+"short data", +(Sig & FB.PNG_Chunk ("IHDR", U32 (4) & U32 (4) & [Character'Val (8), Character'Val (2),
                                                    Character'Val (0), Character'Val (0), Character'Val (0)])
                              & Good (34 .. Good'Last)))];
      begin
         Bad_CRC (Bad_CRC'Last - 20) := Character'Val ((Character'Pos (Bad_CRC (Bad_CRC'Last - 20)) + 1) mod 256);
         Assert (Decode (Bad_CRC, Image => Image) = Invalid_Document, "a wrong CRC");
         for C of Cases loop
            Assert (Decode (To_String (C.File), Image => Image) = Invalid_Document,
                    To_String (C.Label) & " is malformed");
         end loop;
      end;
      declare
         Small : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         Small.Image_Width := 3;
         Assert (Decode (Good, Small, Image) = Resource_Limit_Exceeded, "Image_Width");
         Small := Limits.Default_Profile;
         Small.Image_Decoded_Bytes := 47;
         Assert (Decode (Good, Small, Image) = Resource_Limit_Exceeded, "Image_Decoded_Bytes");
      end;
   end PNG_Images;

   ---------------------------------------------------------------------------
   --  P08-05: malformed dictionaries and unusual programs

   procedure Malformed_Dictionaries (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Square : constant Box := (21.0, 30.0, 26.0, 35.0);
      TT     : constant Extra_List := TrueType_Objects;
      CID    : constant Extra_List := CID_Objects;
      CT     : constant Extra_List := CID_TrueType_Objects (FB.Unicode_And_Mac);
      Show   : constant String := "BT /F1 10 Tf 20 30 Td <0064> Tj ET";
      Failures : Unbounded_String;

      --  Builds Content over Objects and checks the status and, unless No_Code, a diagnostic.
      procedure Check (Content : String; Objects : Extra_List; Expect : Status; Code : Diag.Code; Label : String;
                       Font_Dir : String := ""; Profile : Limits.Limit_Profile := Limits.Default_Profile)
      is
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Build (File (Content, "/F1 5 0 R", Objects), List, Messages, Result, Profile => Profile, Font_Dir => Font_Dir);
         if Result /= Expect or else not (Code = Diag.No_Code or else Diag.Contains (Messages, Code))
           or else Diag.Contains (Messages, Diag.Duplicate_Key)   --  each case states every key once
         then
            Append (Failures, "; " & Label & ": " & Result'Image);
         end if;
      end Check;

      function Type3 (Tail : String; Matrix : String := "[0.001 0 0 0.001 0 0]";
                      Procs : String := "/CharProcs << /a 6 0 R >>"; Box : String := "[0 0 1000 1000]")
                      return Extra_List is
        ([Obj (5, "<< /Type /Font /Subtype /Type3 /FontBBox " & Box & " /FontMatrix " & Matrix & " " & Procs
              & " /Encoding << /Differences [97 /a] >> /FirstChar 97 /LastChar 97 /Widths [1000] " & Tail & " >>"),
          Str (6, "", "1000 0 0 0 1000 1000 d1 0 0 1000 1000 re f")]);

      --  TrueType_Objects with the font dictionary's /Encoding Value.
      function With_Encoding (Value : String) return Extra_List is
        ([Obj (5, "<< /Type /Font /Subtype /TrueType /BaseFont /TestTT /FirstChar 32 /LastChar 97 /Widths "
              & Widths & " /Encoding " & Value & " /FontDescriptor 6 0 R >>"), TT (2), TT (3)]);

      --  CID_Objects with the CIDFont dictionary (object 8) ending in Tail.
      function CID_Font (Tail : String; Kind : String := "/CIDFontType0") return Extra_List is
        ([CID (1), Obj (8, "<< /Type /Font /Subtype " & Kind & " /BaseFont /TestCID /CIDSystemInfo"
                           & " << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /FontDescriptor 6 0 R "
                           & Tail & " >>"), CID (3), CID (4)]);

      Damaged : constant Extra := Obj (20, "<< /Broken (unterminated");
   begin
      --  Type3: FontMatrix, Resources and CharProcs as Table 110 requires.
      Check ("BT /F1 10 Tf (a) Tj ET", Type3 ("", Matrix => "5"), Invalid_Document, Diag.Font_Invalid,
             "FontMatrix not an array");
      Check ("BT /F1 10 Tf (a) Tj ET", Type3 ("", Matrix => "[0 0 0 0.001 0 0]"), Invalid_Document,
             Diag.Font_Invalid, "singular FontMatrix");
      Check ("BT /F1 10 Tf (a) Tj ET", Type3 ("/Resources 7"), Invalid_Document, Diag.Font_Invalid,
             "Resources not a dictionary");
      Check ("BT /F1 10 Tf (a) Tj ET", Type3 ("", Procs => ""), Invalid_Document, Diag.Font_Invalid,
             "CharProcs missing");
      Check ("BT /F1 10 Tf (a) Tj ET", Type3 ("", Procs => "/CharProcs << /a << /Length 0 >> >>"), Invalid_Document,
             Diag.Font_Invalid, "a direct glyph procedure");
      --  Simple font encodings.
      Check ("BT /F1 10 Tf 20 30 Td (A) Tj ET", With_Encoding ("/NoSuchEncoding"), Success, Diag.Font_Invalid,
             "an unknown encoding name is a warning");
      Check ("BT /F1 10 Tf (A) Tj ET", With_Encoding ("7"), Invalid_Document, Diag.Font_Invalid,
             "Encoding neither name nor dictionary");
      Check ("BT /F1 10 Tf (A) Tj ET", With_Encoding ("<< /Differences 7 >>"), Invalid_Document, Diag.Font_Invalid,
             "Differences not an array");
      --  Embedded programs that are empty.
      Check ("BT /F1 10 Tf (A) Tj ET", [TT (1), TT (2), Str (7, "", "")], Invalid_Document, Diag.Font_Invalid,
             "empty FontFile2");
      declare
         T1 : constant Extra_List := Type1_Objects;
      begin
         Check ("BT /F1 10 Tf (A) Tj ET", [T1 (1), T1 (2), Str (7, "/Length1 0 /Length2 0 /Length3 0", "")],
                Invalid_Document, Diag.Font_Invalid, "empty FontFile");
      end;
      --  An embedded program of a type this reader does not draw, of a standard font: its substitute.
      Check ("BT /F1 10 Tf 20 30 Td (A) Tj ET",
             [Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /FontDescriptor 6 0 R >>"),
              Obj (6, "<< /Type /FontDescriptor /FontName /Helvetica /Flags 32" & Descriptor_Tail
                   & " /FontFile3 7 0 R >>"),
              Str (7, "/Subtype /Unknown", "data")], Success, Diag.Font_Unsupported,
             "undrawable program of a standard font", Font_Dir => Fonts_Dir);
      --  Standard font aliases (Implementation note: Times-Roman,Italic and SymbolMT).
      for Name of Text_Array'[+"Times-Roman,Italic", +"SymbolMT", +"Symbol,Bold"] loop
         declare
            List     : DL.Display_List;
            Messages : Diag.Diagnostic_List;
            Result   : Status;
         begin
            Build (File ("BT /F1 10 Tf 20 30 Td (a) Tj ET", "/F1 5 0 R",
                         [Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /" & To_String (Name) & " >>")]),
                   List, Messages, Result, Font_Dir => Fonts_Dir);
            Assert (Result = Success and then Count (List, DC.Fill_Path) = 1,
                    To_String (Name) & " drawn with its standard substitute: " & Result'Image);
         end;
      end loop;
      --  A simple TrueType font without a cmap: the code is the glyph.
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td <01> Tj ET", TrueType_Objects (FB.No_Cmap)), Square),
              "no cmap: code 1 is glyph 1");
      --  A symbolic font through its (3,1) cmap by a glyph name.
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (A) Tj ET",
                                 TrueType_Objects (FB.CJK_Unicode, Flags => 4,
                                                   Encoding => "<< /Differences [65 /uni3042] >>")), Square),
              "symbolic: (3,1) by the glyph name's scalar");
      --  cmap formats 6 and 12 and format 4 through its glyph index array.
      for Maps in FB.Unicode_Trimmed .. FB.Unicode_Glyph_Array loop
         Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (A) Tj ET", TrueType_Objects (Maps)), Square),
                 Maps'Image & ": A is the square");
         Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (B) Tj ET", TrueType_Objects (Maps)),
                       (20.0, 30.0, 25.0, 35.0)), Maps'Image & ": B is the triangle");
         Check ("BT /F1 10 Tf 20 30 Td (E) Tj ET", TrueType_Objects (Maps), Unsupported_Feature, Diag.No_Code,
                Maps'Image & ": E has no glyph");
      end loop;
      --  The Unicode of a CIDFontType2 glyph from its program's format 12 cmap, beyond the BMP.
      declare
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
         Target   : Pdflib.Text.Extracted_Text;
      begin
         Build (File ("BT /F1 10 Tf 20 30 Td <00010003> Tj ET", "/F1 5 0 R",
                      CID_TrueType_Objects (FB.Unicode_Groups)), List, Messages, Result);
         Assert (Result = Success, "format 12 CIDFontType2: " & Result'Image);
         Pdflib.Text.Extract (List, Target, Messages, Result);
         Assert (Result = Success and then Pdflib.Text.Text (Target) = "A" & Wide_Wide_Character'Val (16#1_F600#),
                 "format 12 inverse: " & Result'Image & " " & Pdflib.Text.UTF_8 (Target));
      end;
      --  Composite fonts: DescendantFonts, the CIDFont and its maps and metrics.
      Check (Show, [Obj (5, "<< /Type /Font /Subtype /Type0 /BaseFont /TestCID /Encoding /Identity-H"
                         & " /DescendantFonts 8 0 R >>"), CID (2), CID (3), CID (4)],
             Invalid_Document, Diag.Font_Invalid, "DescendantFonts not an array");
      Check (Show, [Obj (5, "<< /Type /Font /Subtype /Type0 /BaseFont /TestCID /Encoding /Identity-H"
                         & " /DescendantFonts [7] >>")],
             Invalid_Document, Diag.Font_Invalid, "descendant not a dictionary");
      Check (Show, CID_Font ("", Kind => "/CIDFontType3"), Invalid_Document, Diag.Font_Invalid,
             "unknown CIDFont subtype");
      Check (Show, CID_Font ("/DW2 [880 (x)]"), Invalid_Document, Diag.Font_Invalid, "malformed DW2");
      Check (Show, CID_Font ("/W 7"), Invalid_Document, Diag.Font_Invalid, "W not an array");
      Check (Show, CID_Font ("/W [(x) [500]]"), Invalid_Document, Diag.Font_Invalid, "W: a CID expected");
      Check (Show, CID_Font ("/W [100 [(x)]]"), Invalid_Document, Diag.Font_Invalid, "W: a width expected");
      Check (Show, CID_Font ("/W [100 200 (x)]"), Invalid_Document, Diag.Font_Invalid, "W range: a width expected");
      Check (Show, CID_Font ("/W [200 100 500]"), Invalid_Document, Diag.Font_Invalid, "W range reversed");
      Check (Show, [CID (1), CID (2), Obj (6, "<< /Type /FontDescriptor /FontName /TestCID /Flags 4"
                                          & Descriptor_Tail & " /FontFile 7 0 R >>"),
                    Str (7, "/Length1 0", FB.Type1)],
             Unsupported_Feature, Diag.Font_Unsupported, "a Type 1 program in a CIDFont is not drawn");
      Check ("BT /F1 10 Tf 20 30 Td <0001> Tj ET",
             CID_TrueType_Objects (FB.No_Cmap, "9 0 R", [Str (9, "", "abc")]), Invalid_Document, Diag.Font_Invalid,
             "CIDToGIDMap stream of odd length");
      Check ("BT /F1 10 Tf 20 30 Td <0001> Tj ET", CID_TrueType_Objects (FB.No_Cmap, "/Other"), Invalid_Document,
             Diag.Font_Invalid, "CIDToGIDMap neither stream nor Identity");
      --  Embedded encoding CMaps: a predefined parent, an embedded one, empty, neither.
      Assert (Near (Fill_Bounds (Show, CID_Objects ("9 0 R", Extra_Objects =>
                                   [Str (9, "/Type /CMap /UseCMap /Identity-H",
                                         "1 begincodespacerange <0000> <FFFF> endcodespacerange"
                                         & " 1 begincidchar <0001> 200 endcidchar")])), Square),
              "usecmap Identity-H: unmapped codes are their CIDs");
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td <0001> Tj ET", CID_Objects ("9 0 R", Extra_Objects =>
                                   [Str (9, "/Type /CMap /UseCMap /Identity-H",
                                         "1 begincodespacerange <0000> <FFFF> endcodespacerange"
                                         & " 1 begincidchar <0001> 200 endcidchar")])), (20.0, 30.0, 25.0, 35.0)),
              "the embedded map's own entry wins");
      Check (Show, CID_Objects ("9 0 R", Extra_Objects => [Str (9, "/Type /CMap /UseCMap 10 0 R", "x"),
                                                           Str (10, "/Type /CMap", "x")]),
             Unsupported_Feature, Diag.CMap_Invalid, "an embedded parent CMap");
      Check (Show, CID_Objects ("9 0 R", Extra_Objects => [Str (9, "/Type /CMap", "")]), Invalid_Document,
             Diag.CMap_Invalid, "an empty CMap stream");
      Check (Show, CID_Objects ("7"), Invalid_Document, Diag.CMap_Invalid, "Encoding neither name nor stream");
      --  A damaged object behind any font key fails the font in strict mode: each dictionary below with
      --  Key's value (added when absent) the damaged object 20.
      declare
         function Damage (Pairs : Text_Array; Key : String) return String is
            Text  : Unbounded_String := To_Unbounded_String ("<<");
            Found : Boolean := False;
         begin
            for P of Pairs loop
               if Index (P, "/" & Key & " ") = 1 then
                  Append (Text, " /" & Key & " 20 0 R");
                  Found := True;
               else
                  Append (Text, " " & P);
               end if;
            end loop;
            return To_String (Text) & (if Found then "" else " /" & Key & " 20 0 R") & " >>";
         end Damage;

         function Join (Pairs : Text_Array; Tail : String) return String is
            Text : Unbounded_String := To_Unbounded_String ("<<");
         begin
            for P of Pairs loop
               Append (Text, " " & P);
            end loop;
            return To_String (Text) & " " & Tail & " >>";
         end Join;

         Simple     : constant Text_Array :=
           [+"/Type /Font", +"/Subtype /TrueType", +"/BaseFont /TestTT", +"/FirstChar 32", +"/LastChar 97",
            +("/Widths " & Widths), +"/Encoding /WinAnsiEncoding", +"/FontDescriptor 6 0 R"];
         Descriptor : constant Text_Array :=
           [+"/Type /FontDescriptor", +"/FontName /TestTT", +"/Flags 32", +"/FontBBox [0 0 1300 500]",
            +"/Ascent 800", +"/Descent -200", +"/FontFile2 7 0 R"];
         Type0      : constant Text_Array :=
           [+"/Type /Font", +"/Subtype /Type0", +"/BaseFont /TestCT", +"/Encoding /Identity-H",
            +"/DescendantFonts [8 0 R]"];
         Descendant : constant Text_Array :=
           [+"/Type /Font", +"/Subtype /CIDFontType2", +"/BaseFont /TestCT",
            +"/CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >>", +"/FontDescriptor 6 0 R",
            +"/CIDToGIDMap /Identity", +"/W [1 [700 600 1300 500 250]]"];
         CID_Show   : constant String := "BT /F1 10 Tf 20 30 Td <0001> Tj ET";
      begin
         for Key of Text_Array'[+"Subtype", +"BaseFont", +"FontDescriptor", +"Encoding", +"Widths", +"FirstChar",
                                +"ToUnicode"]
         loop
            Check ("BT /F1 10 Tf (A) Tj ET", [Obj (5, Damage (Simple, To_String (Key))), TT (2), TT (3), Damaged],
                   Invalid_Document, Diag.No_Code, "damaged /" & To_String (Key));
         end loop;
         for Key of Text_Array'[+"Flags", +"Ascent", +"Descent", +"FontFile2", +"MissingWidth"] loop
            Check ("BT /F1 10 Tf (A) Tj ET", [TT (1), Obj (6, Damage (Descriptor, To_String (Key))), TT (3), Damaged],
                   Invalid_Document, Diag.No_Code, "damaged descriptor /" & To_String (Key));
         end loop;
         for Key of Text_Array'[+"Encoding", +"DescendantFonts", +"ToUnicode"] loop
            Check (CID_Show, [Obj (5, Damage (Type0, To_String (Key))), CT (2), CT (3), CT (4), Damaged],
                   Invalid_Document, Diag.No_Code, "damaged Type0 /" & To_String (Key));
         end loop;
         for Key of Text_Array'[+"Subtype", +"CIDSystemInfo", +"FontDescriptor", +"CIDToGIDMap", +"DW", +"DW2", +"W",
                                +"W2"]
         loop
            Check (CID_Show, [CT (1), Obj (8, Damage (Descendant, To_String (Key))), CT (3), CT (4), Damaged],
                   Invalid_Document, Diag.No_Code, "damaged CIDFont /" & To_String (Key));
         end loop;
         --  Elements of arrays.
         Check ("BT /F1 10 Tf (A) Tj ET",
                [Obj (5, "<< /Type /Font /Subtype /TrueType /BaseFont /TestTT /FirstChar 65 /Widths [20 0 R]"
                      & " /Encoding /WinAnsiEncoding /FontDescriptor 6 0 R >>"), TT (2), TT (3), Damaged],
                Invalid_Document, Diag.No_Code, "damaged Widths element");
         for W of Text_Array'[+"/W [1 [20 0 R]]", +"/W [1 2 20 0 R]", +"/W2 [1 [20 0 R 0 880]]"] loop
            Check (CID_Show, [CT (1), Obj (8, Join (Descendant (1 .. 6), To_String (W))), CT (3), CT (4),
                              Obj (20, "1000")],
                   Success, Diag.No_Code, "a whole " & To_String (W));
            Check (CID_Show, [CT (1), Obj (8, Join (Descendant (1 .. 6), To_String (W))), CT (3), CT (4), Damaged],
                   Invalid_Document, Diag.No_Code, "damaged " & To_String (W));
         end loop;
         --  Embedded data that does not decode.
         Check ("BT /F1 10 Tf (A) Tj ET", [TT (1), TT (2), Str (7, "/Filter /FlateDecode", "not deflate data")],
                Invalid_Document, Diag.No_Code, "FontFile2 that does not inflate");
         Check (CID_Show, CID_TrueType_Objects (FB.Unicode_And_Mac, "9 0 R",
                                                [Str (9, "/Filter /FlateDecode", "not deflate data")]),
                Invalid_Document, Diag.No_Code, "CIDToGIDMap that does not inflate");
         Check (Show, CID_Objects ("9 0 R", Extra_Objects => [Str (9, "/Type /CMap /Filter /FlateDecode", "garbage")]),
                Invalid_Document, Diag.No_Code, "an encoding CMap that does not inflate");
         declare
            T1 : constant Extra_List := Type1_Objects;
         begin
            Check ("BT /F1 10 Tf (A) Tj ET", [T1 (1), T1 (2), Str (7, "/Length1 20 0 R", FB.Type1), Damaged],
                   Invalid_Document, Diag.No_Code, "damaged Length1");
            Check ("BT /F1 10 Tf (A) Tj ET", [T1 (1), T1 (2), Str (7, "/Filter /FlateDecode", "not deflate data")],
                   Invalid_Document, Diag.No_Code, "FontFile that does not inflate");
         end;
      end;
      Check ("BT /F1 10 Tf (A) Tj ET",
             [Obj (5, "<< /Type /Font /Subtype /TrueType /BaseFont /Unknown /FontDescriptor 6 0 R >>"),
              Obj (6, "<< /Type /FontDescriptor /FontName /Unknown /Flags 32 /FontWeight 20 0 R >>"), Damaged],
             Invalid_Document, Diag.No_Code, "damaged FontWeight of a substituted font", Font_Dir => Fonts_Dir);
      Check ("BT /F1 10 Tf (a) Tj ET", Type3 ("/Resources 20 0 R") & Damaged, Invalid_Document, Diag.No_Code,
             "damaged Type3 /Resources");
      Check ("BT /F1 10 Tf (a) Tj ET", Type3 ("", Matrix => "[20 0 R 0 0 0.001 0 0]") & Damaged, Invalid_Document,
             Diag.No_Code, "damaged FontMatrix element");
      Check ("BT /F1 10 Tf (a) Tj ET", Type3 ("", Box => "20 0 R") & Damaged, Invalid_Document, Diag.No_Code,
             "damaged Type3 /FontBBox");
      Check ("BT /F1 10 Tf (A) Tj ET", With_Encoding ("<< /BaseEncoding 20 0 R >>") & Damaged, Invalid_Document,
             Diag.No_Code, "damaged BaseEncoding");
      Check ("BT /F1 10 Tf (A) Tj ET", With_Encoding ("<< /Differences 20 0 R >>") & Damaged, Invalid_Document,
             Diag.No_Code, "damaged Differences");
      Check (Show, CID_Objects ("9 0 R", Extra_Objects => [Str (9, "/Type /CMap /UseCMap 20 0 R", "x"), Damaged]),
             Invalid_Document, Diag.No_Code, "damaged UseCMap");
      --  Limits: W entries count against CMap_Entries; a program without a cmap gains one within Font_Bytes.
      declare
         Five  : constant Limits.Limit_Profile := (Limits.Default_Profile with delta CMap_Entries => 4);
         Tight : constant Limits.Limit_Profile :=
           (Limits.Default_Profile with delta Font_Bytes => Byte_Count (FB.TrueType (FB.No_Cmap)'Length + 64));
      begin
         Check ("BT /F1 10 Tf 20 30 Td <0001> Tj ET", CT, Resource_Limit_Exceeded, Diag.Limit_Exceeded,
                "W entries over CMap_Entries", Profile => Five);
         Check ("BT /F1 10 Tf 20 30 Td <0001> Tj ET", CID_TrueType_Objects (FB.No_Cmap), Resource_Limit_Exceeded,
                Diag.Limit_Exceeded, "an added cmap over Font_Bytes", Profile => Tight);
      end;
      --  A program cmap that cannot be inverted (format 6, or more codes than CMap_Entries) gives no text.
      declare
         Exact : constant Limits.Limit_Profile := (Limits.Default_Profile with delta CMap_Entries => 5);

         function Text_Of (Objects : Extra_List; Profile : Limits.Limit_Profile := Limits.Default_Profile)
                           return Wide_Wide_String
         is
            List     : DL.Display_List;
            Messages : Diag.Diagnostic_List;
            Result   : Status;
            Target   : Pdflib.Text.Extracted_Text;
         begin
            Build (File ("BT /F1 10 Tf 20 30 Td <0001> Tj ET", "/F1 5 0 R", Objects), List, Messages, Result,
                   Profile => Profile);
            Assert (Result = Success, "inverse build: " & Result'Image);
            Pdflib.Text.Extract (List, Target, Messages, Result);
            return Pdflib.Text.Text (Target);
         end Text_Of;
      begin
         Assert (Text_Of (CID_TrueType_Objects (FB.Unicode_Glyph_Array)) = "A", "format 4 glyph array inverted");
         Assert (Text_Of (CID_TrueType_Objects (FB.Unicode_Glyph_Array), Exact) /= "A", "inverse over CMap_Entries");
         Assert (Text_Of (CID_TrueType_Objects (FB.Unicode_Trimmed)) /= "A", "format 6 is not inverted");
      end;
      Assert (Failures = Null_Unbounded_String, "unexpected outcomes" & To_String (Failures));
   end Malformed_Dictionaries;

   ---------------------------------------------------------------------------
   --  P08-02: CMap syntax and lookups, parsed directly

   procedure CMap_Syntax (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Space : constant String := "1 begincodespacerange <00> <FF> endcodespacerange ";

      --  Parses Text (as a ToUnicode map when Text_Map) into Map.
      procedure Parse (Text : String; Map : out CMaps.CMap; Result : out Status; Text_Map : Boolean := False;
                       Invalid : out Boolean)
      is
         Env : Internal.Test_Support.Environment;
         Empty : CMaps.CMap;
      begin
         Internal.Test_Support.Start (Env);
         Map := Empty;
         CMaps.Parse (Env.Op, Internal.Test_Support.To_Bytes (Text), Map, Result, Text_Map => Text_Map);
         Invalid := Diag.Contains (Env.Op.Messages.all, Diag.CMap_Invalid);
      end Parse;

      procedure Parse (Text : String; Map : out CMaps.CMap; Result : out Status; Text_Map : Boolean := False) is
         Invalid : Boolean;
      begin
         Parse (Text, Map, Result, Text_Map, Invalid);
      end Parse;

      --  Text fails as a malformed document, with CMap_Invalid unless the lexer rejects it first.
      procedure Reject (Text : String; Text_Map : Boolean := False; Lexical : Boolean := False) is
         Map     : CMaps.CMap;
         Result  : Status;
         Invalid : Boolean;
      begin
         Parse (Text, Map, Result, Text_Map, Invalid);
         Assert (Result = Invalid_Document and then (Lexical or else Invalid),
                 "accepted: " & Text & " (" & Result'Image & ")");
      end Reject;

      Map    : CMaps.CMap;
      Result : Status;
      CID    : Natural;
      Units  : CMaps.Unit_Array;
      N      : Natural;
   begin
      --  Malformed entries, each a CMap_Invalid failure.
      Reject (Space & "1 begincidchar <20> /x endcidchar");                   --  CID not an integer
      Reject (Space & "1 begincidchar <20> -1 endcidchar");                   --  negative CID
      Reject ("1 begincodespacerange <0080> <0100> endcodespacerange");        --  a byte range reversed
      Reject ("1 beginbfchar <01> <00> endbfchar", Text_Map => True);          --  odd destination
      Reject ("1 beginbfchar <01> <" & [1 .. 68 => '0'] & "> endbfchar", Text_Map => True);   --  too many units
      Reject ("1 beginbfrange <0000> <0100> [<0041>] endbfrange", Text_Map => True);          --  array too long
      Reject ("1 beginbfrange <00> <01> [<0041> 5] endbfrange", Text_Map => True);
      Reject ("1 beginbfrange <00> <00> [<0041> <0042>] endbfrange", Text_Map => True);       --  no ]
      Reject ("1 beginbfchar <01> 5 endbfchar", Text_Map => True);
      Reject ("5 usecmap");
      Reject ("/WMode 0 def");                                                  --  no code space
      Reject ("1 begincodespacerange <0g> <FF> endcodespacerange", Lexical => True);   --  lexical errors
      Reject (Space & "1 begincidchar <20> <zz> endcidchar", Lexical => True);
      Reject (Space & "1 begincidchar <20> 1 <zz>", Lexical => True);
      --  notdef ranges: the CID of an unmapped code.
      Parse (Space & "1 beginnotdefrange <00> <1F> 1 endnotdefrange 1 begincidrange <20> <7F> 100 endcidrange",
             Map, Result);
      Assert (Result = Success and then CMaps.Code_Space_Count (Map) = 1, "notdef map: " & Result'Image);
      Assert (CMaps.Lookup_CID (Map, 16#21#, 1, CID) and then CID = 101, "cidrange");
      Assert (not CMaps.Lookup_CID (Map, 16#10#, 1, CID) and then CID = 1, "notdefrange gives its CID");
      Assert (not CMaps.Lookup_CID (Map, 16#90#, 1, CID) and then CID = 0, "neither: CID 0");
      --  A bfrange whose last unit would pass U+FFFF maps nothing there.
      Parse ("1 beginbfrange <00> <02> <FFFE> endbfrange", Map, Result, Text_Map => True);
      Assert (Result = Success and then CMaps.Code_Space_Count (Map) = 0,
              "text map without code space: " & Result'Image & CMaps.Code_Space_Count (Map)'Image);
      CMaps.Lookup_Unicode (Map, 1, 1, Units, N);
      Assert (N = 1 and then Units (1) = 16#FFFF#, "bfrange to U+FFFF");
      CMaps.Lookup_Unicode (Map, 2, 1, Units, N);
      Assert (N = 0, "bfrange past U+FFFF");
      --  Values counted in ranges, listed destinations included, bounded by Limit.
      Parse ("1 beginbfchar <05> <3044> endbfchar 1 beginbfrange <00> <02> [<3042> <00410042> <30A2>] endbfrange",
             Map, Result, Text_Map => True);
      Assert (Result = Success, "listed bfrange: " & Result'Image);
      Assert (CMaps.Count_Values (Map, [(16#3040#, 16#309F#)], 100) = 2, "hiragana values:"
              & CMaps.Count_Values (Map, [(16#3040#, 16#309F#)], 100)'Image);
      Assert (CMaps.Count_Values (Map, [(16#3040#, 16#309F#), (16#30A0#, 16#30FF#)], 100) = 3, "two ranges");
      Assert (CMaps.Count_Values (Map, [(16#3040#, 16#30FF#)], 2) < 3, "bounded by Limit");
   end CMap_Syntax;

   ---------------------------------------------------------------------------
   --  P08-05: sbix pictures of other kinds

   procedure Sbix_Pictures (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Show : constant String := "BT /F1 10 Tf 20 30 Td (A) Tj ET";

      --  The colour of the glyph's middle pixel when Picture (of graphic type Tag) is glyph 1's.
      function Middle (Tag, Picture : String) return R.Pixel_Value is
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
         S        : R.Surface;
      begin
         Build (File (Show, "/F1 5 0 R", Sbix_Objects (Tag, Picture)), List, Messages, Result);
         Assert (Result = Success and then Count (List, DC.Draw_Image) = 1, Tag & " picture: " & Result'Image);
         R.Render (List, 72.0, S, Messages, Result, (Samples => R.Aliased_1x1, others => <>));
         Assert (Result = Success, Tag & " render: " & Result'Image);
         return R.Pixel (S, 23, 99 - 32);
      end Middle;

      Grey : constant R.Pixel_Value := Middle ("jpg ", FB.JPEG (5, 5, [1 .. 25 => Character'Val (0)], Components => 1));
      CMYK : constant R.Pixel_Value :=
        Middle ("jpg ", FB.JPEG (5, 5, [for I in 1 .. 100 => Character'Val (if I mod 4 in 2 | 3 then 255 else 0)],
                                 Components => 4));
      Red  : constant String := [for I in 1 .. 75 => Character'Val (if I mod 3 = 1 then 255 else 0)];
   begin
      --  A grey JPEG is drawn grey; a CMYK one as DeviceCMYK: magenta and yellow make red.
      Assert (Grey.R < 30 and then Grey.G < 30 and then Grey.B < 30,
              "grey JPEG:" & Grey.R'Image & Grey.G'Image & Grey.B'Image);
      Assert (CMYK.R > 220 and then CMYK.G < 40 and then CMYK.B < 40,
              "CMYK JPEG:" & CMYK.R'Image & CMYK.G'Image & CMYK.B'Image);
      --  A TIFF compression imagelib lacks is unsupported: the glyph is missing, never drawn in part.
      Assert (Build_Status (Show, Sbix_Objects ("tiff", FB.TIFF (5, 5, Red, Compression => 9)),
                            Expect => Diag.Glyph_Missing) = Unsupported_Feature, "an unsupported TIFF compression");
   end Sbix_Pictures;

   procedure PNG_Edges (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      package TS renames Pdflib.Internal.Test_Support;
      package Images renames Pdflib.Internal.Images;
      use type Images.Image_Access;

      function U16 (V : Natural) return String is [Character'Val (V / 256 mod 256), Character'Val (V mod 256)];
      function U32 (V : Natural) return String is (U16 (V / 65_536) & U16 (V mod 65_536));

      Image : Images.Image_Access;

      function Decode (File : String) return Status is
         Env      : TS.Environment;
         Result   : Status;
         Reserved : Byte_Count;
      begin
         TS.Start (Env);
         Pdflib.Internal.PNG.Decode (Env.Op, TS.To_Bytes (File), Image, Reserved, Result);
         Env.Op.Release_Work (Reserved);
         return Result;
      end Decode;

      Ramp_8  : constant FB.Sample_Array := [for I in 1 .. 12 => I * 20];
      Ramp_16 : constant FB.Sample_Array := [for I in 1 .. 12 => I * 5_000];
      Good    : constant String := FB.PNG (4, 3, 2, 8, [for I in 1 .. 36 => I]);
   begin
      --  A grey colour key at 8 and 16 bits makes exactly the matching samples transparent.
      Assert (Decode (FB.PNG (4, 3, 0, 8, Ramp_8, Transparency => U16 (60))) = Success, "grey key 8");
      for I in 1 .. 12 loop
         Assert (Natural (Image.Alpha (I)) = (if Ramp_8 (I) = 60 then 0 else 255), "grey key 8, alpha" & I'Image);
      end loop;
      Images.Free (Image);
      Assert (Decode (FB.PNG (4, 3, 0, 16, Ramp_16, Transparency => U16 (25_000), Interlaced => True)) = Success,
              "grey key 16");
      for I in 1 .. 12 loop
         Assert (Natural (Image.Alpha (I)) = (if Ramp_16 (I) = 25_000 then 0 else 255), "grey key 16, alpha" & I'Image);
      end loop;
      Images.Free (Image);
      --  Malformed transparency and colour types.
      Assert (Decode (FB.PNG (4, 3, 3, 8, [for I in 1 .. 12 => 0], Palette => "abc", Transparency => "xy"))
              = Invalid_Document, "tRNS longer than the palette");
      Assert (Decode (FB.PNG (4, 3, 0, 8, Ramp_8, Transparency => "abcd")) = Invalid_Document, "grey tRNS of 4 bytes");
      Assert (Decode (FB.PNG (4, 3, 2, 8, [for I in 1 .. 36 => I], Transparency => "abcd")) = Invalid_Document,
              "RGB tRNS of 4 bytes");
      for Colour_Type of FB.Sample_Array'[1, 5, 7] loop
         Assert (Decode (Good (1 .. 8) & FB.PNG_Chunk ("IHDR", U32 (4) & U32 (3) & [Character'Val (8),
                         Character'Val (Colour_Type), Character'Val (0), Character'Val (0), Character'Val (0)])
                         & Good (34 .. Good'Last)) = Invalid_Document, "colour type" & Colour_Type'Image);
      end loop;
      Assert (Image = null, "no image after a failure");
   end PNG_Edges;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Programs_And_Bounds'Access,
                        "P08-01 bounded memory programs, no document paths; TrueType composite, CFF raw and CID");
      Register_Routine (T, Encodings_And_Maps'Access,
                        "P08-02 simple encodings, Differences, cmap rules, variable CMaps, Identity-V, W/W2");
      Register_Routine (T, Render_Fonts'Access,
                        "P08-03 embedded TrueType and CFF, standard substitutes, missing glyph and unknown map");
      Register_Routine (T, Type3_Limits'Access,
                        "P08-03 Type3 procedure operands, d1 box and glyph space limits, form nesting, bad data");
      Register_Routine (T, Type3_Glyphs'Access,
                        "P08-03 Type3 glyph procedures: d0 and d1, matrices, resources, malformed procedures, limits");
      Register_Routine (T, Bitmap_Glyphs'Access,
                        "P08-03 bitmap-only programs: EBDT, CBDT and sbix glyphs as images, ink, missing, damaged");
      Register_Routine (T, PNG_Images'Access,
                        "P08-05 PNG colour glyphs: every colour type and depth, filters, Adam7, malformed, limits");
      Register_Routine (T, PNG_Edges'Access, "P08-05 PNG grey keys at 8 and 16 bits, malformed tRNS, colour types");
      Register_Routine (T, Text_State'Access,
                        "P08-04 text positioning and show operators, spacing, scale, rise, rotation, modes 0-7");
      Register_Routine (T, Hostile'Access,
                        "P08-05 hostile fonts and CMaps, limits, no partial glyphs, expected glyph shape");
      Register_Routine (T, Malformed_Dictionaries'Access,
                        "P08-05 malformed font dictionaries, encodings, metrics and CMaps; cmap formats 6, 12, 4");
      Register_Routine (T, CMap_Syntax'Access,
                        "P08-02 CMap syntax errors, notdef ranges, bfrange limits, counted text map values");
      Register_Routine (T, Sbix_Pictures'Access,
                        "P08-05 sbix pictures: grey and CMYK JPEG, an unsupported TIFF compression");
   end Register_Tests;

end Pdflib.Testing.Test_Fonts;
