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

   procedure Encodings_And_Maps (T : in out AUnit.Test_Cases.Test_Case'Class) is separate;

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

   procedure Type3_Glyphs (T : in out AUnit.Test_Cases.Test_Case'Class) is separate;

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

   procedure Bitmap_Glyphs (T : in out AUnit.Test_Cases.Test_Case'Class) is separate;

   ---------------------------------------------------------------------------
   --  P08-05: PNG decoding of colour glyphs

   procedure PNG_Images (T : in out AUnit.Test_Cases.Test_Case'Class) is separate;

   ---------------------------------------------------------------------------
   --  P08-05: malformed dictionaries and unusual programs

   procedure Malformed_Dictionaries (T : in out AUnit.Test_Cases.Test_Case'Class) is separate;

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

   --  D68: a font's style from its descriptor, its name, and a glyph's run.
   procedure Font_Styles (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure Check (Flags : Natural; Bold, Italic, Serif, Fixed : Boolean; Label : String) is
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
         Text     : Pdflib.Text.Extracted_Text;
      begin
         Build (File ("BT /F1 12 Tf 20 30 Td (A) Tj ET", "/F1 5 0 R", TrueType_Objects (Flags => Flags)), List,
                Messages, Result);
         Assert (Result = Success, Label & ": build " & Result'Image);
         Assert (DL.Font_Count (List) = 1, Label & ": one font, not" & DL.Font_Count (List)'Image);
         Assert (DL.Font_Name (List, 1) = "TestTT", Label & ": name " & DL.Font_Name (List, 1));
         declare
            S : constant DL.Font_Style := DL.Style (List, 1);
         begin
            Assert (S.Bold = Bold and then S.Italic = Italic and then S.Serif = Serif and then S.Fixed_Pitch = Fixed,
                    Label & ": style");
         end;
         Pdflib.Text.Extract (List, Text, Messages, Result);
         Assert (Result = Success and then Pdflib.Text.Cluster_Count (Text) = 1, Label & ": extracted");
         declare
            C   : constant Pdflib.Text.Text_Cluster := Pdflib.Text.Cluster (Text, 1);
            Run : DC.Command;
         begin
            Assert (C.Font = 1 and then C.Run in 1 .. DL.Length (List), Label & ": the glyph's run");
            Run := DL.Element (List, C.Run);
            Assert (Run.Kind = DC.Text_Run and then Run.Text.Size = 12.0 and then DL.Name (List, Run.Text.Font) = "F1",
                    Label & ": the run's font and size");
         end;
      end Check;
   begin
      Check (32, False, False, False, False, "symbolic");
      Check (32 + 2 + 64 + 262_144, True, True, True, False, "serif, italic, force bold");
      Check (1 + 32, False, False, False, True, "fixed pitch");
   end Font_Styles;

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
      Register_Routine (T, Font_Styles'Access,
                        "D68-01 font styles from descriptor flags, names without subset prefix, a glyph's run");
      Register_Routine (T, Sbix_Pictures'Access,
                        "P08-05 sbix pictures: grey and CMYK JPEG, an unsupported TIFF compression");
   end Register_Tests;

end Pdflib.Testing.Test_Fonts;
