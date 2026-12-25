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
   --  A 20 x 10 overprinting page (its right half keeps cyan, magenta and
   --  yellow under OPM 1) whose left half is RGB 0.2 0.4 0.6 painted with the
   --  ExtGState entries Black: on the plates c, m, y = 0.8, 0.6, 0.4 and k 0.4.
   function Black_Page (Black : String) return Byte_Array is
     (File ("/G gs 0.2 0.4 0.6 rg 0 0 10 10 re f 0 0 0 0.5 k 10 0 10 10 re f", 20, 10,
            "/ExtGState << /G << /OP true /op true /OPM 1 " & Black & " >> >>"));

   --  A 20 x 10 page in the page group Group: red, then on its left half
   --  CMYK black at the ExtGState entries State.
   function Group_Page (Group : String; State : String := "/ca 0.5";
                        Paint : String := "0 0 0 1 k") return Byte_Array is
     (File ("1 0 0 rg 0 0 20 10 re f /G gs " & Paint & " 0 0 10 10 re f", 20, 10,
            "/ExtGState << /G << " & State & " >> >>", Page => Group));

   CMYK_Group : constant String := "/Group << /S /Transparency /CS /DeviceCMYK >>";

   --  Draws Data and tells whether the render flagged Approximate_Colour.
   function Approximate (Data : Byte_Array; Label : String; Options : R.Render_Options := R.Default_Options)
     return Boolean is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Data, List, Messages, Result);
      Assert (Result = Success, Label & " build: " & Result'Image);
      R.Render (List, 72.0, S, Messages, Result, Options);
      Assert (Result = Success, Label & " render: " & Result'Image);
      return Messages.Flags (Diagnostics.Approximate_Colour);
   end Approximate;

   Identity : constant String := "<< /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 1 >>";
   Half     : constant String := "<< /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [0.5] /N 1 >>";
   No_Overprint : R.Render_Options := R.Default_Options;
begin
   No_Overprint.Simulate_Overprint := False;
   --  D37-06: a DeviceCMYK page group is the page's blending space (ISO
   --  32000-2 11.4.7): black at half opacity over red blends to C 0, M 0.5,
   --  Y 0.5, K 0.5, shown (1 - c) (1 - k); blended in RGB it is 128 0 0.
   --  Ghostscript and MuPDF blend in CMYK too.
   Draw (Group_Page (CMYK_Group), S, "CMYK group");
   Check_Pixel (S, 5, 5, 128, 64, 64, 1, "CMYK page group: blended in CMYK");
   Check_Pixel (S, 15, 5, 255, 0, 0, 1, "CMYK page group: red elsewhere");
   Draw (Group_Page ("/Group << /S /Transparency /CS /DeviceRGB >>"), S, "RGB group");
   Check_Pixel (S, 5, 5, 128, 0, 0, 1, "RGB page group: blended in RGB");
   Draw (Group_Page (""), S, "no group");
   Check_Pixel (S, 5, 5, 128, 0, 0, 1, "no page group: blended in RGB");
   Draw (Group_Page ("/Group << /S /Transparency /CS [/ICCBased 5 0 R] >>"), S, "bad ICC group");
   Check_Pixel (S, 5, 5, 128, 0, 0, 1, "an unresolvable page group space: blended in RGB");
   Assert (not Approximate (Group_Page (CMYK_Group, "/ca 1", "0 0 1 rg"), "opaque CMYK group"),
           "an opaque RGB page in a CMYK group keeps the RGB path: no approximation");
   Check_Pixel (S, 5, 5, 0, 0, 255, 1, "opaque CMYK group: blue");
   Assert (Approximate (Group_Page (CMYK_Group, "/ca 0.5", "0 0 1 rg"), "transparent CMYK group"),
           "a transparent page in a CMYK group is shown from the plates: flagged");
   Check_Pixel (S, 5, 5, 128, 0, 128, 1, "transparent CMYK group: blue over red, linear in CMYK");
   --  On a CMYK page group without the overprint simulation, inks knock out:
   --  magenta overprinting (op, OPM 1) red's M 1 Y 1 shows magenta, not red.
   Draw (Group_Page (CMYK_Group, "/ca 0.5 /op true /OPM 1", "0 1 0 0 k"), S, "overprint", No_Overprint);
   Check_Pixel (S, 5, 5, 255, 0, 128, 1, "no simulation: magenta knocks out half the yellow");
   Draw (Group_Page (CMYK_Group, "/ca 0.5 /op true /OPM 1", "0 1 0 0 k"), S, "overprint simulated");
   Check_Pixel (S, 5, 5, 255, 0, 0, 1, "simulated: yellow kept, magenta unchanged");

   --  D37-05: black generation and undercolour removal (ISO 32000-2 10.4.2.4)
   --  where RGB is converted to CMYK, on the plates; equal to Ghostscript's
   --  separations with -dUseFastColor. RGB of the plates: (1 - c) (1 - k).
   Draw (Black_Page (""), S, "device default");
   Check_Pixel (S, 5, 5, 51, 102, 153, 1, "default: no black generation, no removal");
   Draw (Black_Page ("/BG " & Identity & " /UCR " & Half), S, "BG and UCR");
   Check_Pixel (S, 5, 5, 61, 92, 122, 1, "BG k, UCR k / 2");
   Draw (Black_Page ("/BG " & Identity & " /UCR " & Identity), S, "full removal");
   Check_Pixel (S, 5, 5, 92, 122, 153, 1, "BG k, UCR k");
   Draw (Black_Page ("/BG " & Identity & " /BG2 /Default /UCR " & Half), S, "BG2 Default");
   Check_Pixel (S, 5, 5, 102, 153, 204, 1, "BG2 /Default wins over BG: no black, removal k / 2");
   Draw (Black_Page ("/UCR << /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [-1] /N 1 >>"), S, "negative UCR");
   Check_Pixel (S, 5, 5, 0, 0, 51, 1, "negative removal adds colourant, clipped at 1");
   Draw (File ("/G gs 0.2 0.4 0.6 rg 0 0 10 10 re f", 10, 10, "/ExtGState << /G << /BG " & Identity
               & " /UCR " & Identity & " >> >>"), S, "RGB page");
   Check_Pixel (S, 5, 5, 51, 102, 153, 1, "without plates no conversion to CMYK: BG and UCR unused");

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
