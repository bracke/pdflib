separate (Pdflib.Testing.Test_Transparency)
procedure Functions_Shadings_Patterns (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   S : R.Surface;

   function Ramp_At (X : Natural) return Natural is (Natural (R.Pixel (S, X, 0).R));
begin
   --  Exponential: t = (x + 0.5) / 100.
   Draw (Ramp (Linear), S, "linear");
   Check_Grey (S, 0, 0, 1, 1, "linear start");
   Check_Grey (S, 49, 0, 126, 1, "linear middle");
   Check_Grey (S, 99, 0, 254, 1, "linear end");
   Draw (Ramp ("<< /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 2 >>"), S, "square");
   Check_Grey (S, 49, 0, 63, 1, "N 2 at t 0.495");
   --  Sampled (type 0): samples 0, 255, 0 interpolated linearly.
   Draw (Ramp ("5 0 R", Objects => [Str ("/FunctionType 0 /Domain [0 1] /Range [0 1] /Size [3]"
                                      & " /BitsPerSample 8", Character'Val (0) & Character'Val (255)
                                      & Character'Val (0))]), S, "sampled");
   Check_Grey (S, 25, 0, 130, 1, "sampled at e 0.51");
   Check_Grey (S, 50, 0, 252, 1, "sampled at e 1.01");
   Check_Grey (S, 99, 0, 3, 1, "sampled at e 1.99");
   --  Sampled with Encode and Decode reversed.
   Draw (Ramp ("5 0 R", Objects => [Str ("/FunctionType 0 /Domain [0 1] /Range [0 1] /Size [2]"
                                      & " /BitsPerSample 8 /Decode [1 0]",
                                      Character'Val (0) & Character'Val (255))]),
         S, "sampled decode");
   Check_Grey (S, 0, 0, 254, 1, "sampled Decode reversal");
   --  Stitching with a discontinuity at the bound: f1 rises to 0.5, f2 starts at 1.
   Draw (Ramp ("<< /FunctionType 3 /Domain [0 1] /Bounds [0.5] /Encode [0 1 0 1] /Functions ["
               & "<< /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [0.5] /N 1 >>"
               & " << /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >>] >>", "[0.5 0 100.5 0]"), S, "stitch");
   Check_Grey (S, 49, 0, 125, 1, "stitching below the bound");
   Check_Grey (S, 50, 0, 255, 0, "stitching at the bound uses the second function");
   Check_Grey (S, 75, 0, 128, 1, "stitching second interval");
   --  Axial Extend.
   Draw (Ramp (Linear, "[25 0 75 0]"), S, "no extend");
   Assert (Ramp_At (10) = 255 and then Ramp_At (90) = 255, "unextended axial paints nothing outside");
   Draw (Ramp (Linear, "[25 0 75 0]", "/Extend [true true]"), S, "extend");
   Assert (Ramp_At (10) = 0 and then Ramp_At (90) = 255, "extended axial uses the end colours");
   Check_Grey (S, 50, 0, 130, 1, "axial interior");
   --  Radial: concentric circles from white (center) to black (radius 50).
   declare
      Radial : constant String :=
        "<< /ShadingType 3 /ColorSpace /DeviceGray /Coords [50 50 0 50 50 50] /Function"
        & " << /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >>";
   begin
      Draw (File ("/Sh sh", 100, 100, "/Shading << /Sh " & Radial & " >> >>"), S, "radial");
      Check_Grey (S, 75, 50, 125, 1, "radial at distance 25.5");
      Check_Grey (S, 0, 0, 255, 0, "outside the circles unpainted");
      Draw (File ("/Sh sh", 100, 100, "/Shading << /Sh " & Radial & " /Extend [false true] >> >>"), S,
            "radial extend");
      Check_Grey (S, 0, 0, 0, 0, "radial extended beyond the outer circle");
   end;
   --  sh respects the clip and the shading BBox.
   Draw (File ("0 0 50 1 re W n /Sh sh", 100, 1, "/Shading << /Sh << /ShadingType 2 /ColorSpace /DeviceGray"
               & " /Coords [0 0 100 0] /Function " & Linear & " >> >>"), S, "clip");
   Assert (Ramp_At (70) = 255 and then Ramp_At (20) < 255, "sh clipped");
   Draw (File ("/Sh sh", 100, 1, "/Shading << /Sh << /ShadingType 2 /ColorSpace /DeviceGray /BBox [0 0 30 1]"
               & " /Coords [0 0 100 0] /Function " & Linear & " >> >>"), S, "bbox");
   Assert (Ramp_At (50) = 255 and then Ramp_At (20) < 255, "shading BBox");
   --  Function validation: Type 4 is never run; bad domains and orders are explicit.
   Expect_Failure (Ramp ("5 0 R", Objects => [Str ("/FunctionType 4 /Domain [0 1] /Range [0 1]", "{ }")]),
                   Unsupported_Feature, Diagnostics.Function_Invalid, "Type 4");
   Expect_Failure (Ramp ("5 0 R", Objects => [Str ("/FunctionType 0 /Domain [0 1] /Range [0 1] /Size [2]"
                                                & " /BitsPerSample 8 /Order 3", "ab")]),
                   Unsupported_Feature, Diagnostics.Function_Invalid, "cubic sampled");
   Expect_Failure (Ramp ("<< /FunctionType 2 /Domain [1 0] /C0 [0] /C1 [1] /N 1 >>"), Invalid_Document,
                   Diagnostics.Function_Invalid, "reversed domain");
   Expect_Failure (Ramp ("<< /FunctionType 2 /Domain [-1 1] /C0 [0] /C1 [1] /N 0.5 >>"), Invalid_Document,
                   Diagnostics.Function_Invalid, "fractional exponent of negative input");
   Expect_Failure (Ramp ("<< /FunctionType 3 /Domain [0 1] /Bounds [0.7 0.3] /Encode [0 1 0 1 0 1] /Functions ["
                         & Linear & " " & Linear & " " & Linear & "] >>"),
                   Invalid_Document, Diagnostics.Function_Invalid, "unordered bounds");
   Expect_Failure (Ramp ("<< /FunctionType 2 /Domain [0 1] /C0 [0 0 0] /C1 [1 1 1] /N 1 >>"), Invalid_Document,
                   Diagnostics.Function_Invalid, "output count mismatch");
   Expect_Failure (Ramp ("5 0 R", Objects => [Str ("/FunctionType 0 /Domain [0 1] /Range [0 1] /Size [4]"
                                                & " /BitsPerSample 8", "ab")]),
                   Invalid_Document, Diagnostics.Function_Invalid, "short sample table");

   --  Tiling patterns on a 40 x 40 page: 10-unit cells with a red 5 x 5 square.
   declare
      Cell : constant String := "/PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 10 10] /XStep 10 /YStep 10"
        & " /Resources << >>";
      Res  : constant String := "/Pattern << /P1 5 0 R >>";
   begin
      Draw (File ("/Pattern cs /P1 scn 0 0 40 40 re f", 40, 40, Res, [Str (Cell, "1 0 0 rg 0 0 5 5 re f")]), S,
            "tiling");
      Check_Pixel (S, 2, 37, 255, 0, 0, 0, "cell (0, 0)");
      Check_Pixel (S, 7, 37, 255, 255, 255, 0, "outside the square");
      Check_Pixel (S, 12, 37, 255, 0, 0, 0, "cell (1, 0)");
      Check_Pixel (S, 2, 32, 255, 255, 255, 0, "above the square");
      Check_Pixel (S, 2, 27, 255, 0, 0, 0, "cell (0, 1)");
      --  Pattern matrix scales the cells.
      Draw (File ("/Pattern cs /P1 scn 0 0 40 40 re f", 40, 40, Res,
                  [Str (Cell & " /Matrix [2 0 0 2 0 0]", "1 0 0 rg 0 0 5 5 re f")]), S, "matrix");
      Check_Pixel (S, 7, 37, 255, 0, 0, 0, "scaled square");
      Check_Pixel (S, 12, 37, 255, 255, 255, 0, "scaled gap");
      --  Cell content is clipped to the BBox.
      Draw (File ("/Pattern cs /P1 scn 0 0 40 40 re f", 40, 40, Res,
                  [Str ("/PatternType 1 /PaintType 1 /TilingType 2 /BBox [0 0 5 5] /XStep 10 /YStep 10"
                        & " /Resources << >>", "0 0 1 rg 0 0 20 20 re f")]), S, "bbox clip");
      Check_Pixel (S, 2, 37, 0, 0, 255, 0, "inside the cell box");
      Check_Pixel (S, 7, 37, 255, 255, 255, 0, "cell content clipped to BBox");
      --  The painted shape and the clip bound the pattern.
      Draw (File ("5 5 10 10 re W n /Pattern cs /P1 scn 0 0 40 40 re f", 40, 40, Res,
                  [Str (Cell, "1 0 0 rg 0 0 5 5 re f")]), S, "clipped");
      Check_Pixel (S, 2, 37, 255, 255, 255, 0, "outside the clip");
      Check_Pixel (S, 12, 27, 255, 0, 0, 0, "inside the clip");
      Draw (File ("/Pattern CS /P1 SCN 4 w 0 2 m 40 2 l S", 40, 40, Res, [Str (Cell, "1 0 0 rg 0 0 5 5 re f")]),
            S, "stroke");
      Check_Pixel (S, 2, 37, 255, 0, 0, 0, "stroked with a pattern");
      Check_Pixel (S, 2, 27, 255, 255, 255, 0, "outside the stroke");
      --  Uncoloured patterns take the colour from scn.
      Draw (File ("/CSP cs 0 0 1 /P1 scn 0 0 40 40 re f", 40, 40,
                  Res & " /ColorSpace << /CSP [/Pattern /DeviceRGB] >>",
                  [Str ("/PatternType 1 /PaintType 2 /TilingType 1 /BBox [0 0 10 10] /XStep 10 /YStep 10"
                        & " /Resources << >>", "0 0 5 5 re f")]), S, "uncoloured");
      Check_Pixel (S, 2, 37, 0, 0, 255, 0, "uncoloured in the scn colour");
      Expect_Failure (File ("/CSP cs 0 0 1 /P1 scn 0 0 40 40 re f", 40, 40,
                            Res & " /ColorSpace << /CSP [/Pattern /DeviceRGB] >>",
                            [Str ("/PatternType 1 /PaintType 2 /TilingType 1 /BBox [0 0 10 10] /XStep 10 /YStep 10"
                                  & " /Resources << >>", "1 0 0 rg 0 0 5 5 re f")]),
                      Invalid_Document, Diagnostics.Pattern_Invalid, "colour operator in uncoloured cell");
      Expect_Failure (File ("/Pattern cs /P1 scn 0 0 40 40 re f", 40, 40, Res,
                            [Str ("/PatternType 1 /PaintType 2 /TilingType 1 /BBox [0 0 10 10] /XStep 10 /YStep 10"
                                  & " /Resources << >>", "0 0 5 5 re f")]),
                      Invalid_Document, Diagnostics.Pattern_Invalid, "uncoloured without base space");
      Expect_Failure (File ("/Pattern cs /P1 scn 0 0 40 40 re f", 40, 40, Res,
                            [Str ("/PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 10 10] /XStep 0 /YStep 10"
                                  & " /Resources << >>", "")]),
                      Invalid_Document, Diagnostics.Pattern_Invalid, "zero step");
      Expect_Failure (File ("0 0 1 rg 0 0 1 1 re f /P1 scn", 40, 40, Res, [Str (Cell, "")]),
                      Invalid_Document, Diagnostics.Operator_Operands_Invalid, "scn name outside Pattern space");
      --  Without scn, the initial Pattern colour paints nothing.
      Draw (File ("/Pattern cs 0 0 40 40 re f", 40, 40, Res, [Str (Cell, "")]), S, "initial pattern");
      Check_Pixel (S, 2, 37, 255, 255, 255, 0, "initial pattern colour");
      --  Shading patterns, with Background outside the shading.
      Draw (File ("/Pattern cs /P2 scn 0 0 40 40 re f", 40, 40, "/Pattern << /P2 << /PatternType 2 /Shading"
                  & " << /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 20 0] /Background [0 0 1] /Function"
                  & " << /FunctionType 2 /Domain [0 1] /C0 [0 0 0] /C1 [1 0 0] /N 1 >> >> >> >>"), S, "shaded");
      Check_Pixel (S, 9, 20, 121, 0, 0, 1, "shading pattern interior");
      Check_Pixel (S, 30, 20, 0, 0, 255, 0, "shading pattern Background");
   end;
end Functions_Shadings_Patterns;
