separate (Pdflib.Testing.Test_Annotation_Text)
procedure Missing_Kinds (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);

   --  A blue 10 x 10 form XObject (object 20) and a green 1 x 1 image (object 21).
   Icon   : constant FF.Extra :=
     FF.Str (20, "/Type /XObject /Subtype /Form /BBox [0 0 10 10]", "0 0 1 rg 0 0 10 10 re f");
   Poster : constant FF.Extra :=
     FF.Str (21, "/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8",
             Character'Val (0) & Character'Val (255) & Character'Val (0));
   Button : constant String := "/Subtype /Widget /FT /Btn /Ff 65536 /T (b) /Rect [10 10 90 50]";
   DA     : constant String := " /DA (/Helv 12 Tf 0 0 0 rg)";

   --  The leftmost and rightmost columns with a red pixel in canonical rows Y1 .. Y2.
   procedure Red_Extent (Y1, Y2 : Natural; Left, Right : out Natural) is
   begin
      Left := 199;
      Right := 0;
      for X in 0 .. 199 loop
         if Count (X, Y1, X, Y2, Red) > 0 then
            Left := Natural'Min (Left, X);
            Right := Natural'Max (Right, X);
         end if;
      end loop;
   end Red_Extent;

   --  A ToUnicode CMap of two-byte codes (object 9).
   function Two_Byte_Map (Pairs : String; Count : Positive) return FF.Extra is
     (FF.Str (9, "", "/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CMapName /D38 def /CMapType 2 def"
              & " 1 begincodespacerange <0000> <FFFF> endcodespacerange" & Count'Image & " beginbfchar " & Pairs
              & " endbfchar endcmap CMapName currentdict /CMap defineresource pop end end"));

   Left, Right : Natural;
begin
   --  D38-01: Redact before it is applied (ISO 32000-2 12.5.6.23): the outline of its quadrilaterals, or
   --  of Rect, in /C, red without it, as MuPDF marks it.
   Draw (One ("/Subtype /Redact /Rect [10 10 90 50] /BS << /W 2 >>"), "redact");
   Check (10, 30, Red, "Rect outlined in red");
   Check (50, 30, White, "inside left as it is");
   Draw (One ("/Subtype /Redact /Rect [10 10 90 50] /BS << /W 2 >> /C [0 0 1]"
              & " /QuadPoints [20 40 80 40 20 20 80 20]"), "redact quads");
   Check (20, 30, Blue, "the quadrilateral's left edge in /C");
   Check (11, 30, White, "Rect not outlined when there are quadrilaterals");
   Blank (One ("/Subtype /Redact /Rect [10 10 90 50] /C []"), "a transparent Redact");
   Expect (One ("/Subtype /Redact /Rect [10 10 90 50] /QuadPoints [1 2 3]"), Success, Diagnostics.Object_Malformed,
           "malformed quadrilaterals");

   --  D38-02: push-button icons placed by /IF and arranged with the caption by /TP (Table 192); the inner box
   --  is 12 .. 88 by 12 .. 48 (no border, 2 points of padding).
   Draw (One (Button & DA & " /MK << /I 20 0 R /TP 1 >>", Extra => [1 => Icon]), "icon only");
   Check (50, 30, Blue, "proportional and centred: 32 .. 68");
   Check (25, 30, White, "proportional: not stretched");
   Draw (One (Button & DA & " /MK << /I 20 0 R /TP 1 /IF << /S /A >> >>", Extra => [1 => Icon]), "anamorphic");
   Check (15, 30, Blue, "anamorphic: the whole box");
   Draw (One (Button & DA & " /MK << /I 20 0 R /TP 1 /IF << /SW /N /A [0 0] >> >>", Extra => [1 => Icon]),
         "never scaled");
   Check (15, 15, Blue, "unscaled at the lower left");
   Check (25, 25, White, "10 points wide");
   Draw (One (Button & DA & " /MK << /I 20 0 R /TP 1 /IF << /SW /B >> >>", Extra => [1 => Icon]), "only bigger");
   Check (50, 30, Blue, "SW B: a smaller icon keeps its size, centred");
   Check (42, 30, White, "SW B: 45 .. 55");
   Draw (One (Button & DA & " /MK << /I 20 0 R /TP 1 /IF << /FB true /S /A >> >>", Extra => [1 => Icon]),
         "fit bounds");
   Check (10, 30, Blue, "FB: the annotation's whole Rect");
   Draw (One (Button & DA & " /MK << /I 20 0 R /CA (OK) /TP 2 >>", Extra => [1 => Icon]), "caption below");
   Assert (Has ("OK"), "the caption is drawn and extracted");
   Assert (Count (12, 28, 88, 48, Blue) > 0 and then Count (12, 12, 88, 24, Blue) = 0, "the icon above the caption");
   Draw (One (Button & DA & " /MK << /I 20 0 R /CA (OK) /TP 5 >>", Extra => [1 => Icon]), "caption left");
   Assert (Count (12, 12, 30, 48, Blue) = 0 and then Count (40, 12, 88, 48, Blue) > 0, "the icon right of the caption");
   Draw (One (Button & DA & " /MK << /I 20 0 R /CA (OK) /TP 0 >>", Extra => [1 => Icon]), "caption only");
   Assert (Has ("OK") and then Count (12, 12, 88, 48, Blue) = 0, "TP 0: no icon");
   Draw (One (Button & DA & " /MK << /I 20 0 R /CA (OK) /TP 6 >>", Extra => [1 => Icon]), "overlaid");
   Assert (Has ("OK") and then Count (32, 12, 68, 48, Blue) > 0, "TP 6: caption over the icon");
   Expect (One (Button & DA & " /MK << /I 21 0 R /TP 1 /IF << /A [0.5] >> >>", Extra => [1 => Poster]), Success,
           Diagnostics.Object_Malformed, "a malformed /A");

   --  Screen annotations: /MK background and icon; Movie annotations: the /Poster image.
   Draw (One ("/Subtype /Screen /Rect [10 10 90 50] /MK << /BG [1 0 0] /I 20 0 R >>", Extra => [1 => Icon]),
         "screen");
   Check (15, 30, Red, "the /MK background");
   Check (50, 30, Blue, "the icon");
   Draw (One ("/Subtype /Movie /Rect [10 10 90 50] /Movie << /F (m.mov) /Poster 21 0 R >>", Extra => [1 => Poster]),
         "movie poster");
   Check (50, 30, Green, "the poster, proportional in Rect: 30 .. 70");
   Check (15, 30, White, "beside the poster");
   Expect (One ("/Subtype /Movie /Rect [10 10 90 50] /Movie << /F (m.mov) /Poster true >>"), Unsupported_Feature,
           Diagnostics.Annotation_Appearance_Missing, "a poster from the movie file");
   Expect (One ("/Subtype /Movie /Rect [10 10 90 50] /Movie << /F (m.mov) >>"), Unsupported_Feature,
           Diagnostics.Annotation_Appearance_Missing, "a movie without a poster");

   --  D38-03: a text field value held in a text stream (7.9.3), also as UTF-16.
   Draw (One ("/Subtype /Widget /FT /Tx /T (t) /Rect [10 40 190 60] /V 20 0 R" & DA,
              Extra => [1 => FF.Str (20, "", "text")]), "stream value");
   Assert (Has ("text"), "the stream's text is drawn");
   Draw (One ("/Subtype /Widget /FT /Tx /T (t) /Rect [10 40 190 60] /V 20 0 R" & DA,
              Extra => [1 => FF.Str (20, "", Character'Val (254) & Character'Val (255) & Character'Val (0) & "h"
                                    & Character'Val (0) & "i")]), "UTF-16 stream value");
   Assert (Has ("hi"), "a UTF-16 text stream");

   --  D38-04: Type0 and Type3 /DR fonts. A Type0 font over the CID-keyed test font (glyphs for CIDs 1, 100,
   --  200, 300, 400 under Identity-H): A maps from code 2, which has no glyph, and from code 100, which has.
   Draw (One ("/Subtype /FreeText /Rect [10 10 190 90] /BS << /W 0 >> /DA (/F0 40 Tf 0 0 0 rg) /Contents (A)",
              Form => "<< /DR << /Font << /F0 5 0 R >> >> >>",
              Extra => FF.CID_Objects ("/Identity-H /ToUnicode 9 0 R", Extra_Objects =>
                                         [1 => Two_Byte_Map ("<0002> <0041> <0064> <0041> <00C8> <0042>", 3)])),
         "Type0 /DR font");
   Assert (Has ("A") and then not Notes.Flags (Diagnostics.Font_Substituted), "drawn in the Type0 font");
   Assert (Ink (10, 10, 190, 90) > 0, "with the code whose glyph the font has");
   Draw (One ("/Subtype /FreeText /Rect [10 10 190 90] /BS << /W 0 >> /DA (/F0 12 Tf 0 0 0 rg) /Contents (AB)",
              Form => "<< /DR << /Font << /F0 5 0 R >> >> >>", Extra => FF.CID_Objects ("/Identity-V")),
         "vertical Type0");
   Assert (Notes.Contains (Diagnostics.Font_Invalid) and then Has ("AB"),
           "a vertical /DR font: the standard 14 font its name suggests");
   --  A Type3 font whose glyph space is 500 units per em (FontMatrix 0.002): A and B are 20-point squares,
   --  right aligned (Q 2), so the layout needs their widths in text space.
   Draw (One ("/Subtype /FreeText /Rect [10 10 190 90] /BS << /W 0 >> /DA (/T3 20 Tf 1 0 0 rg) /Contents (AB) /Q 2",
              Form => "<< /DR << /Font << /T3 5 0 R >> >> >>",
              Extra => [FF.Obj (5, "<< /Type /Font /Subtype /Type3 /FontBBox [0 0 500 500] /FontMatrix [0.002 0 0"
                                & " 0.002 0 0] /CharProcs << /A 6 0 R /B 6 0 R >> /Encoding << /Differences [65 /A"
                                & " /B] >> /FirstChar 65 /LastChar 66 /Widths [500 500] /Resources << >> >>"),
                        FF.Str (6, "", "500 0 d0 0 0 500 500 re f")]), "Type3 /DR font");
   Assert (Has ("AB"), "the Type3 font's text");
   Red_Extent (60, 88, Left, Right);
   Assert (Right >= Left and then Right - Left in 37 .. 41 and then Right in 180 .. 189,
           "two 20-point glyphs ending at the right: widths scaled by the font matrix" & Left'Image & Right'Image);
end Missing_Kinds;
