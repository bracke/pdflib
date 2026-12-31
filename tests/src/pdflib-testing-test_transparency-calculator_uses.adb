separate (Pdflib.Testing.Test_Transparency)
procedure Calculator_Uses (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   S : R.Surface;

   --  A calculator function of Inputs inputs in [0, 1] and Outputs outputs in [0, 1].
   function Calculator (Inputs, Outputs : Positive; Program : String) return Extra is
      Domain, Limits_Of : Unbounded_String;
   begin
      for K in 1 .. Inputs loop
         Append (Domain, "0 1 ");
      end loop;
      for K in 1 .. Outputs loop
         Append (Limits_Of, "0 1 ");
      end loop;
      return Str ("/FunctionType 4 /Domain [" & To_String (Domain) & "] /Range [" & To_String (Limits_Of) & "]",
                  Program);
   end Calculator;

   function Swatch (Space, Values : String; Func : Extra) return Byte_Array is
     (File ("/CS0 cs " & Values & " sc 0 0 1 1 re f", 1, 1, "/ColorSpace << /CS0 " & Space & " >>", [Func]));

   function Spot (Program : String) return Byte_Array is
     (Swatch ("[/Separation /Spot /DeviceRGB 5 0 R]", "0.6", Calculator (1, 3, Program)));
begin
   --  Tint transforms.
   Draw (Spot ("{ 1 exch sub dup 1 exch }"), S, "separation");
   Check_Pixel (S, 0, 0, 102, 255, 102, 1, "D66 Separation: 0.4, 1, 0.4");
   Draw (Swatch ("[/Separation /Black /DeviceCMYK 5 0 R]", "1",
                 Calculator (1, 4, "{dup 0 mul exch dup 0 mul exch dup 0 mul exch 1 mul }")), S, "printer black");
   Check_Grey (S, 0, 0, 0, 40, "D66 a printer's black ink is dark");
   Draw (Swatch ("[/DeviceN [/A /B] /DeviceRGB 5 0 R]", "0.2 0.8", Calculator (2, 3, "{ 2 copy add 2 div }")), S,
         "DeviceN");
   Check_Pixel (S, 0, 0, 51, 204, 128, 1, "D66 DeviceN of two colorants");
   --  An image in such a space: each sample through the formula.
   Draw (File ("2 0 0 1 0 0 cm /Im Do", 2, 1, "/XObject << /Im 6 0 R >>",
               [Calculator (1, 3, "{ 0.5 gt {1 0 0} {0 0 1} ifelse }"),
                Str ("/Type /XObject /Subtype /Image /Width 2 /Height 1 /BitsPerComponent 8"
                     & " /ColorSpace [/Separation /Spot /DeviceRGB 5 0 R]", Character'Val (0) & Character'Val (255))]),
         S, "image");
   Check_Pixel (S, 0, 0, 0, 0, 255, 0, "D66 image sample 0");
   Check_Pixel (S, 1, 0, 255, 0, 0, 0, "D66 image sample 255");

   --  Shadings: axial, and function-based with two inputs.
   Draw (Ramp ("5 0 R", Objects => [Calculator (1, 1, "{ 2 mul dup 1 gt { 2 exch sub } if }")]), S, "axial");
   Check_Grey (S, 25, 0, 130, 1, "D66 axial rising");
   Check_Grey (S, 75, 0, 125, 1, "D66 axial falling");
   Draw (File ("10 0 0 10 0 0 cm /Sh sh", 10, 10,
               "/Shading << /Sh << /ShadingType 1 /ColorSpace /DeviceGray /Function 5 0 R >> >>",
               [Calculator (2, 1, "{ mul }")]), S, "function-based");
   Check_Grey (S, 9, 0, 230, 1, "D66 type 1 at (0.95, 0.95)");
   Check_Grey (S, 9, 9, 12, 1, "D66 type 1 at (0.95, 0.05)");

   --  A stitching function of a calculator function.
   Draw (Ramp ("<< /FunctionType 3 /Domain [0 1] /Bounds [] /Encode [1 0] /Functions [5 0 R] >>",
               Objects => [Calculator (1, 1, "{ dup mul }")]), S, "stitched");
   Check_Grey (S, 49, 0, 65, 1, "D66 stitched at 0.505");

   --  A transfer function and a soft mask's.
   Draw (File ("/G gs 0.2 g 0 0 1 1 re f", 1, 1, "/ExtGState << /G << /TR 5 0 R >> >>",
               [Calculator (1, 1, "{ 1 exch sub }")]), S, "transfer");
   Check_Grey (S, 0, 0, 204, 1, "D66 transfer inverts");
   Draw (File ("/SM gs 0 g 0 0 1 1 re f", 1, 1,
               "/ExtGState << /SM << /SMask << /S /Luminosity /G 5 0 R /TR 6 0 R >> >> >>",
               [Str ("/Type /XObject /Subtype /Form /BBox [0 0 1 1] /Group << /S /Transparency /CS /DeviceGray >>",
                     "0.2 g 0 0 1 1 re f"),
                Calculator (1, 1, "{ 1 exch sub }")]), S, "soft mask");
   Check_Grey (S, 0, 0, 51, 1, "D66 soft mask of 0.8 over white");

   --  Refused: no program, one of another output count, one that is too long.
   Expect_Failure (Spot ("dup dup"), Invalid_Document, Diagnostics.Function_Invalid, "D66 no braces");
   Expect_Failure (Spot ("{ dup }"), Invalid_Document, Diagnostics.Function_Invalid, "D66 two results of three");
   Expect_Failure (Spot ("{ 1 {dup} loop }"), Invalid_Document, Diagnostics.Function_Invalid, "D66 a loop");
   declare
      Long : Unbounded_String := To_Unbounded_String ("{ dup dup ");
   begin
      for K in 1 .. 2_100 loop
         Append (Long, "dup pop ");
      end loop;
      Expect_Failure (Spot (To_String (Long) & "}"), Resource_Limit_Exceeded, Diagnostics.Limit_Exceeded,
                      "D66 too many steps");
   end;
   --  A fault away from the ends and the middle of the Domain gives zeros.
   Draw (Swatch ("[/Separation /Spot /DeviceRGB 5 0 R]", "0.25",
                 Calculator (1, 3, "{ dup 0.25 eq {pop} {dup dup} ifelse }")), S, "late fault");
   Check_Grey (S, 0, 0, 0, 0, "D66 a late fault is zeros");
end Calculator_Uses;
