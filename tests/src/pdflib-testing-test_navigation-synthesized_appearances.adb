separate (Pdflib.Testing.Test_Navigation)
procedure Synthesized_Appearances (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   Surface : R.Surface;

   --  A 100 x 100 page with the annotation Dict (object 4).
   function One (Dict : String; Rotate : String := "") return Byte_Array is
     (File (Item_List'[1 => O ("<< /Type /Catalog /Pages 2 0 R >>"),
             2 => O ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
             3 => O ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] " & Rotate & " /Annots [4 0 R] >>"),
             4 => O ("<< /Type /Annot /F 4 " & Dict & " >>")]));

   procedure Show (Dict : String; Label : String; Rotate : String := "") is
   begin
      Draw (One (Dict, Rotate), Surface, Label);
   end Show;

   procedure Check (X, Y : Natural; Expected : Character; Label : String) is
      Got : constant Character := At_Point (Surface, X, Y);
   begin
      Assert (Got = Expected, Label & " at" & X'Image & Y'Image & ": " & Got & ", expected " & Expected);
   end Check;

   --  Pixels of exactly black in the canonical rows Low .. High.
   function Black_Between (Low, High : Natural) return Natural is
      Count : Natural := 0;
   begin
      for Y in Low .. High loop
         for X in 0 .. 99 loop
            if At_Point (Surface, X, Y) = 'k' then
               Count := Count + 1;
            end if;
         end loop;
      end loop;
      return Count;
   end Black_Between;

   procedure Nothing_Drawn (Dict : String; Label : String) is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (One (Dict), List, Messages, Result);
      Assert (Result = Success, Label & ": " & Result'Image);
      Show (Dict, Label);
      for Y in 0 .. 99 loop
         for X in 0 .. 99 loop
            Assert (At_Point (Surface, X, Y) = 'w', Label & ": nothing is drawn");
         end loop;
      end loop;
   end Nothing_Drawn;
begin
   --  Square and Circle: IC fills, C strokes inside the rectangle, RD shrinks it.
   Show ("/Subtype /Square /Rect [10 10 40 40] /C [1 0 0] /IC [0 0 1] /BS << /W 4 >>", "square");
   Check (25, 25, 'b', "square interior");
   Check (11, 25, 'r', "square border inside Rect");
   Check (5, 25, 'w', "square outside");
   Show ("/Subtype /Square /Rect [10 10 90 90] /IC [0 0 1] /C [] /RD [20 20 20 20]", "square RD");
   Check (50, 50, 'b', "RD interior");
   Check (20, 50, 'w', "RD removes the margin");
   Show ("/Subtype /Circle /Rect [10 10 90 90] /IC [0 1 0] /C []", "circle");
   Check (50, 50, 'g', "circle centre");
   Check (12, 12, 'w', "circle leaves the corner");
   Check (11, 50, 'g', "circle reaches the side");
   --  Line, with a closed arrow filled by IC, and leader lines.
   Show ("/Subtype /Line /Rect [0 0 100 100] /L [10 50 90 50] /BS << /W 4 >> /C [0 0 0]"
         & " /LE [/None /ClosedArrow] /IC [1 0 0]", "line");
   Check (40, 50, 'k', "line");
   Check (70, 56, 'r', "arrow filled with IC");
   Check (95, 50, 'w', "nothing beyond the tip");
   Show ("/Subtype /Line /Rect [0 0 100 100] /L [10 20 90 20] /LL 40 /LLE 10 /BS << /W 4 >>", "leader");
   Check (50, 60, 'k', "a positive LL moves a rightward line up");
   Check (50, 20, 'w', "the original position is empty");
   Check (10, 66, 'k', "the leader line reaches LL + LLE");
   Assert (Black_Between (0, 15) = 0 and then Black_Between (73, 99) = 0, "leader lines span 20 to 70");
   Show ("/Subtype /Line /Rect [0 0 100 100] /L [10 80 90 80] /LL -40 /LLE 10 /BS << /W 4 >>", "leader down");
   Check (50, 40, 'k', "a negative LL moves it down");
   Check (50, 80, 'w', "the original position is empty");
   Check (10, 34, 'k', "the leader line reaches LL - LLE");
   --  Polygon fills, PolyLine only strokes.
   Show ("/Subtype /Polygon /Rect [0 0 100 100] /Vertices [10 10 90 10 50 90] /IC [0 1 0] /C []", "polygon");
   Check (50, 40, 'g', "polygon interior");
   Check (12, 80, 'w', "polygon outside");
   Show ("/Subtype /PolyLine /Rect [0 0 100 100] /Vertices [10 10 90 10 50 90] /IC [0 1 0]"
         & " /BS << /W 4 >>", "polyline");
   Check (50, 40, 'w', "a polyline is not filled");
   Check (50, 10, 'k', "polyline stroke, black by default");
   --  Ink.
   Show ("/Subtype /Ink /Rect [0 0 100 100] /InkList [[10 50 90 50] [50 50]] /C [0 0 1] /BS << /W 6 >>",
         "ink");
   Check (30, 50, 'b', "ink path");
   Check (30, 60, 'w', "ink width");
   --  Text markup over QuadPoints (upper left, upper right, lower left, lower right).
   Show ("/Subtype /Highlight /Rect [0 0 100 100] /QuadPoints [10 80 90 80 10 10 90 10] /C [0 0 1]",
         "highlight");
   Check (50, 50, 'b', "highlight fills the quad");
   Check (50, 90, 'w', "highlight stays in the quad");
   declare
      Overlap : constant Byte_Array :=
        Annotated_Page ("4 0 R 5 0 R",
                        [4 => O ("<< /Type /Annot /F 4 /Subtype /Highlight /Rect [0 0 100 100]"
                                 & " /QuadPoints [10 80 90 80 10 10 90 10] /C [1 1 0] >>"),
                         5 => O ("<< /Type /Annot /F 4 /Subtype /Highlight /Rect [0 0 100 100]"
                                 & " /QuadPoints [10 80 90 80 10 10 90 10] /C [0 1 1] >>")]);
   begin
      Draw (Overlap, Surface, "overlapping highlights");
      Check (50, 50, 'g', "highlights multiply (yellow over cyan is green)");
   end;
   Show ("/Subtype /Underline /Rect [0 0 100 100] /QuadPoints [10 80 90 80 10 10 90 10]", "underline");
   Check (50, 15, 'k', "underline near the bottom edge");
   Check (50, 45, 'w', "underline only");
   Show ("/Subtype /StrikeOut /Rect [0 0 100 100] /QuadPoints [10 80 90 80 10 10 90 10]", "strikeout");
   Check (50, 45, 'k', "strike-out through the middle");
   Check (50, 15, 'w', "strike-out only");
   Show ("/Subtype /Squiggly /Rect [0 0 100 100] /QuadPoints [10 80 90 80 10 10 90 10]", "squiggly");
   Assert (Black_Between (10, 30) > 0 and then Black_Between (35, 99) = 0, "squiggly along the bottom");
   --  Link borders: /Border or /BS with a non-empty /C; dashes; the underline style.
   Show ("/Subtype /Link /Rect [10 10 90 90] /Border [0 0 4] /C [1 0 0]", "link");
   Check (11, 50, 'r', "link border");
   Check (50, 50, 'w', "link interior");
   Show ("/Subtype /Link /Rect [10 10 90 90] /BS << /W 4 /S /U >> /C [0 0 1]", "link underline");
   Check (50, 11, 'b', "underline style: the bottom edge");
   Check (11, 50, 'w', "underline style: no sides");
   Show ("/Subtype /Link /Rect [10 10 90 90] /BS << /W 4 /S /D /D [10 10] >> /C [1 0 0]", "link dashed");
   Check (17, 12, 'r', "first dash");
   Check (27, 12, 'w', "first gap");
   Nothing_Drawn ("/Subtype /Link /Rect [10 10 90 90] /Border [0 0 4]", "link without /C");
   Nothing_Drawn ("/Subtype /Link /Rect [10 10 90 90] /Border [0 0 0] /C [1 0 0]", "link of width 0");
   --  Opacity.
   Show ("/Subtype /Square /Rect [10 10 90 90] /IC [0 0 0] /C [] /CA 0.5", "opacity");
   declare
      P : constant R.Pixel_Value := R.Pixel (Surface, 50, 50);
   begin
      Assert (Natural (P.R) in 127 .. 128 and then P.G = P.R and then P.B = P.R, "half-opaque black:" & P.R'Image);
   end;
   --  The page's rotation applies: the left strip becomes the top strip.
   Show ("/Subtype /Square /Rect [0 0 20 100] /IC [0 0 1] /C []", "rotated", Rotate => "/Rotate 90");
   Check (50, 95, 'b', "rotated with the page");
   Check (5, 50, 'w', "rotated: the left strip is empty");
   --  Widgets: background and border when the field shows nothing else.
   Show ("/Subtype /Widget /FT /Tx /T (a) /Rect [10 10 90 90] /MK << /BG [0 1 0] /BC [0 0 1] >>"
         & " /BS << /W 4 >>", "widget");
   Check (50, 50, 'g', "widget background");
   Check (11, 50, 'b', "widget border");
   Show ("/Subtype /Widget /FT /Btn /T (c) /AS /Off /Rect [10 10 90 90] /MK << /BG [0 1 0] >>", "check box off");
   Check (50, 50, 'g', "an unchecked box shows its background");
   Nothing_Drawn ("/Subtype /Widget /FT /Btn /Ff 65537 /T (pbs) /Rect [1 1 4 4]", "ocgx2's empty push button");
   --  Widgets that show a value and text annotations are drawn with fonts (SPECIFICATION D21): without a
   --  standard font directory Strict mode reports the font (Test_Annotation_Text draws them).
   Expect_Build (One ("/Subtype /Widget /FT /Tx /T (a) /V (Ann) /Rect [10 10 90 90]"), Unsupported_Feature,
                 Diagnostics.Font_Unsupported, "a text value needs a font");
   Expect_Build (One ("/Subtype /Widget /FT /Btn /T (c) /AS /Yes /Rect [10 10 90 90]"), Unsupported_Feature,
                 Diagnostics.Font_Unsupported, "a checked box needs ZapfDingbats");
   Expect_Build (One ("/Subtype /Widget /FT /Btn /Ff 65536 /T (b) /MK << /CA (OK) >> /Rect [10 10 90 90]"),
                 Unsupported_Feature, Diagnostics.Font_Unsupported, "a caption needs a font");
   Expect_Build (Annotated_Page ("4 0 R", [4 => O ("<< /Type /Annot /F 4 /Subtype /Widget /Parent 5 0 R"
                                                   & " /Rect [10 10 90 90] >>"),
                                           5 => O ("<< /FT /Tx /T (name) /V (Ann) /Kids [4 0 R] >>")]),
                 Unsupported_Feature, Diagnostics.Font_Unsupported, "an inherited text value");
   Expect_Build (One ("/Subtype /FreeText /Rect [10 10 90 90] /DA (/Helv 12 Tf) /Contents (x)"), Unsupported_Feature,
                 Diagnostics.Font_Unsupported, "FreeText needs a font");
   Expect_Build (One ("/Subtype /Widget /FT /Btn /Ff 65536 /T (b) /MK << /I << /Subtype /Form >> >>"
                      & " /Rect [10 10 90 90]"),
                 Unsupported_Feature, Diagnostics.Annotation_Appearance_Missing, "push-button icons are not drawn");
   --  Malformed entries draw nothing, with a warning; coordinates past the page magnitude are a limit.
   declare
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (One ("/Subtype /Line /Rect [0 0 100 100] /L [10 50 90]"), List, Messages, Result);
      Assert (Result = Success and then Messages.Contains (Diagnostics.Object_Malformed),
              "a malformed /L: nothing drawn, warned");
      Build (One ("/Subtype /Highlight /Rect [0 0 100 100] /QuadPoints [1 2 3 4 5 6 7]"), List, Messages, Result);
      Assert (Result = Success and then Messages.Contains (Diagnostics.Object_Malformed),
              "QuadPoints not in eights: nothing drawn, warned");
   end;
   Expect_Build (One ("/Subtype /Line /Rect [0 0 100 100] /L [10 50 1000000000000 50]"), Resource_Limit_Exceeded,
                 Diagnostics.Limit_Exceeded, "a coordinate beyond Page_Coordinate_Magnitude");
end Synthesized_Appearances;
