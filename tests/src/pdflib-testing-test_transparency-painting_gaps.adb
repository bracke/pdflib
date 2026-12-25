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
begin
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
