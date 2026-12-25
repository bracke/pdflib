separate (Pdflib.Testing.Test_Transparency)
procedure Painting_Gaps (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   S : R.Surface;

   --  Blue at half opacity over red with the blend mode Mode: Normal gives
   --  127 0 128, Multiply 127 0 0.
   function Blend_Page (Mode : String) return Byte_Array is
     (File ("1 0 0 rg 0 0 1 1 re f /G gs 0 0 1 rg 0 0 1 1 re f", 1, 1,
            "/ExtGState << /G << /ca 0.5 /BM " & Mode & " >> >>"));

   procedure Expect_Normal (Mode : String; Warned : Boolean) is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Blend_Page (Mode), List, Messages, Result);
      Assert (Result = Success and then DL.Is_Complete (List), Mode & ": complete");
      Assert (Messages.Contains (Diagnostics.Resource_Invalid) = Warned, Mode & ": warning");
      Assert (not Messages.Flags (Diagnostics.Unsupported_Visible_Content), Mode & ": not unsupported");
      Draw (Blend_Page (Mode), S, Mode);
      Check_Pixel (S, 0, 0, 127, 0, 128, 1, Mode & ": painted with Normal");
   end Expect_Normal;
   --  A 30 x 10 page: red, then a solid blue shading pattern with the
   --  ExtGState State painted by Content.
   function Pattern_Page (State : String; Content : String := "/Pattern cs /P scn 0 0 30 10 re f")
                          return Byte_Array is
     (File ("1 0 0 rg 0 0 30 10 re f " & Content, 30, 10, "/Pattern << /P 5 0 R >>",
            [Obj ("<< /PatternType 2 /Shading << /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 30 0]"
                  & " /Function << /FunctionType 2 /Domain [0 1] /C0 [0 0 1] /C1 [0 0 1] /N 1 >>"
                  & " /Extend [true true] >> /ExtGState << " & State & " >> >>")]));
   --  A 40 x 40 page: yellow, then an 8 x 8 checkerboard stencil mask over the
   --  page painted with the pattern Pattern (object 5).
   function Stencil_Page (Pattern : Extra) return Byte_Array is
      Rows : String (1 .. 8);
   begin
      for R in Rows'Range loop
         Rows (R) := Character'Val (if R mod 2 = 1 then 2#1010_1010# else 2#0101_0101#);
      end loop;
      return File ("1 1 0 rg 0 0 40 40 re f /Pattern cs /P scn q 40 0 0 40 0 0 cm BI /W 8 /H 8 /IM true"
                   & " /D [1 0] ID " & Rows & " EI Q", 40, 40, "/Pattern << /P 5 0 R >>", [Pattern]);
   end Stencil_Page;

   Red_To_Blue : constant Extra :=
     Obj ("<< /PatternType 2 /Shading << /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 40 0] /Function"
          & " << /FunctionType 2 /Domain [0 1] /C0 [1 0 0] /C1 [0 0 1] /N 1 >> >> >>");
   Stripes : constant Extra :=
     Str ("/PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 4 4] /XStep 4 /YStep 4 /Resources << >>",
          "0 1 0 rg 0 0 2 4 re f");
begin
   --  D37-04: a stencil mask painted with a pattern (ISO 32000-2 8.9.6.2) paints
   --  the pattern where the mask marks; compared with Ghostscript, MuPDF, Poppler.
   Draw (Stencil_Page (Red_To_Blue), S, "stencil shading");
   Check_Pixel (S, 2, 2, 239, 0, 16, 1, "shading in a marked cell");
   Check_Pixel (S, 7, 2, 255, 255, 0, 0, "unmarked cell keeps the backdrop");
   Check_Pixel (S, 22, 2, 112, 0, 143, 1, "shading across the page");
   Check_Pixel (S, 37, 37, 16, 0, 239, 1, "shading at the far end");
   Draw (Stencil_Page (Stripes), S, "stencil tiling");
   Check_Pixel (S, 37, 37, 0, 255, 0, 0, "tiling stripe in a marked cell");
   Check_Pixel (S, 36, 37, 0, 255, 0, 0, "tiling stripe");
   Check_Pixel (S, 38, 37, 255, 255, 0, 0, "between stripes: backdrop");
   Check_Pixel (S, 32, 37, 255, 255, 0, 0, "unmarked cell");
   Draw (Stencil_Page (Obj ("<< /PatternType 2 /Shading << /ShadingType 2 /ColorSpace /DeviceRGB"
                            & " /Coords [0 0 40 0] /Function << /FunctionType 2 /Domain [0 1] /C0 [0 0 1]"
                            & " /C1 [0 0 1] /N 1 >> >> /ExtGState << /ca 0.5 >> >>")), S, "stencil state");
   Check_Pixel (S, 2, 2, 128, 128, 128, 1, "the pattern's ExtGState applies to the stencil");

   --  D37-03: a shading pattern's ExtGState is in effect while it paints
   --  (ISO 32000-2 8.7.4.2 Table 76); Ghostscript, MuPDF and Poppler ignore it.
   Draw (Pattern_Page ("/ca 0.5"), S, "pattern ca");
   Check_Pixel (S, 15, 5, 128, 0, 128, 1, "pattern ca: half opacity");
   Draw (Pattern_Page ("/ca 0.5 /BM /Multiply"), S, "pattern BM");
   Check_Pixel (S, 15, 5, 128, 0, 0, 1, "pattern BM: multiply");
   Draw (Pattern_Page ("/CA 0.5"), S, "pattern CA");
   Check_Pixel (S, 15, 5, 0, 0, 255, 0, "a fill ignores the stroke opacity");
   Draw (Pattern_Page ("/CA 0.5 /LW 20", "/Pattern CS /P SCN 4 w 0 5 m 30 5 l S"), S, "pattern stroke");
   Check_Pixel (S, 15, 5, 128, 0, 128, 1, "stroke CA: half opacity");
   Check_Pixel (S, 15, 1, 255, 0, 0, 0, "LW of the pattern state does not change the shape");
   Draw (Pattern_Page ("/ca 0.5", "/Pattern cs /P scn 0 0 30 10 re f 0 1 0 rg 0 0 10 10 re f"), S, "after");
   Check_Pixel (S, 5, 5, 0, 255, 0, 0, "the pattern state ends with the paint");
   Draw (Pattern_Page ("/ca 0.5", "q /Pattern cs /P scn Q 0 0 30 10 re f"), S, "restored colour");
   Check_Pixel (S, 15, 5, 255, 0, 0, 0, "Q restores the red fill, opaque, without the pattern state");

   --  D37-02: unknown blend modes are Normal (ISO 32000-2 8.4.5 Table 57, 11.3.5).
   Expect_Normal ("/Bogus", Warned => True);
   Expect_Normal ("[/Bogus /Other]", Warned => False);
   Draw (Blend_Page ("[/Bogus /Multiply]"), S, "array");
   Check_Pixel (S, 0, 0, 127, 0, 0, 1, "first recognised mode of an array");
end Painting_Gaps;
