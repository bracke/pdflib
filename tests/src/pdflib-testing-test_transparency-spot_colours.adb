separate (Pdflib.Testing.Test_Transparency)
procedure Spot_Colours (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   S : R.Surface;

   --  Tint 0 is white, tint 1 red, in DeviceRGB.
   Red_Tint  : constant String := "<< /FunctionType 2 /Domain [0 1] /C0 [1 1 1] /C1 [1 0 0] /N 1 >>";
   Separation : constant String := "[/Separation /Spot /DeviceRGB " & Red_Tint & "]";

   function Swatch (Space, Values : String; Objects : Extra_List := No_Extra) return Byte_Array is
     (File ("/CS0 cs " & Values & " sc 0 0 1 1 re f", 1, 1, "/ColorSpace << /CS0 " & Space & " >>", Objects));

   --  Paints the page red, then fills it again in Space: what stays red was not marked.
   function Over_Red (Space, Content : String; Resources : String := ""; Objects : Extra_List := No_Extra)
                      return Byte_Array is
     (File ("1 0 0 rg 0 0 1 1 re f /CS0 cs /CS0 CS " & Content, 1, 1,
            "/ColorSpace << /CS0 " & Space & " >> " & Resources, Objects));

   --  A sampled function of two inputs, 2 x 2 samples, three outputs: the
   --  corners (0,0) white, (1,0) red, (0,1) blue and (1,1) black.
   Two_Inputs : constant Extra :=
     Str ("/FunctionType 0 /Domain [0 1 0 1] /Range [0 1 0 1 0 1] /Size [2 2] /BitsPerSample 8",
          [Character'Val (255), Character'Val (255), Character'Val (255),
           Character'Val (255), Character'Val (0), Character'Val (0),
           Character'Val (0), Character'Val (0), Character'Val (255),
           Character'Val (0), Character'Val (0), Character'Val (0)]);
begin
   --  Separation through a type 2 function to DeviceRGB.
   Draw (Swatch (Separation, "1"), S, "separation 1");
   Check_Pixel (S, 0, 0, 255, 0, 0, 0, "Separation tint 1 is the alternate's red");
   Draw (Swatch (Separation, "0.5"), S, "separation 0.5");
   Check_Pixel (S, 0, 0, 255, 128, 128, 1, "Separation tint 0.5");
   Draw (Swatch (Separation, "7"), S, "separation clamped");
   Check_Pixel (S, 0, 0, 255, 0, 0, 0, "tints are clamped to [0, 1]");
   Draw (File ("/CS0 cs 0 0 1 1 re f", 1, 1, "/ColorSpace << /CS0 " & Separation & " >>"), S, "initial");
   Check_Pixel (S, 0, 0, 255, 0, 0, 0, "the initial colour is tint 1");
   Assert (Flags_Of (Swatch (Separation, "1")) (Diagnostics.Approximate_Colour),
           "spot colours shown through the alternate are flagged, never silent");
   --  Other alternates, a sampled tint transform and a stitching one.
   Draw (Swatch ("[/Separation /Black /DeviceCMYK << /FunctionType 2 /Domain [0 1] /C0 [0 0 0 0]"
                 & " /C1 [0 0 0 1] /N 1 >>]", "1"), S, "cmyk");
   Check_Grey (S, 0, 0, 0, 0, "CMYK alternate");
   Draw (Swatch ("[/Separation /Grey [/Lab << /WhitePoint [0.9505 1 1.089] >>] << /FunctionType 2"
                 & " /Domain [0 1] /C0 [100 0 0] /C1 [50 0 0] /N 1 >>]", "1"), S, "lab");
   Check_Grey (S, 0, 0, 119, 1, "Lab alternate (L* 50)");
   Draw (Swatch ("[/Separation /Spot /DeviceGray 5 0 R]", "0.25",
                 [Str ("/FunctionType 0 /Domain [0 1] /Range [0 1] /Size [2] /BitsPerSample 8",
                       Character'Val (255) & Character'Val (0))]), S, "sampled");
   Check_Grey (S, 0, 0, 191, 1, "a sampled tint transform interpolates");
   Draw (Swatch ("[/Separation /Spot /DeviceGray << /FunctionType 3 /Domain [0 1] /Bounds [0.5]"
                 & " /Encode [0 1 0 1] /Functions [<< /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [1] /N 1 >>"
                 & " << /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [0] /N 1 >>] >>]", "0.75"), S, "stitching");
   Check_Grey (S, 0, 0, 0, 0, "a stitching tint transform");
   Draw (Swatch ("[/Separation /All /DeviceGray << /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >>]", "1"),
         S, "all");
   Check_Grey (S, 0, 0, 0, 0, "/All through its tint transform");

   --  DeviceN: several tints through one sampled function, with and without attributes.
   Draw (Swatch ("[/DeviceN [/Spot /Cyan] /DeviceRGB 5 0 R]", "1 0", [Two_Inputs]), S, "devicen corner");
   Check_Pixel (S, 0, 0, 255, 0, 0, 0, "DeviceN first tint");
   Draw (Swatch ("[/DeviceN [/Spot /Cyan] /DeviceRGB 5 0 R]", "0 1", [Two_Inputs]), S, "devicen corner 2");
   Check_Pixel (S, 0, 0, 0, 0, 255, 0, "DeviceN second tint");
   Draw (Swatch ("[/DeviceN [/Spot /Cyan] /DeviceRGB 5 0 R << /Subtype /NChannel >>]", "0.5 0.5",
                 [Two_Inputs]), S, "devicen middle");
   Check_Pixel (S, 0, 0, 128, 64, 128, 1, "DeviceN bilinear between the four corners");
   --  Indexed over Separation, an image and a shading in Separation.
   Draw (Swatch ("[/Indexed " & Separation & " 1 <00FF>]", "1"), S, "indexed");
   Check_Pixel (S, 0, 0, 255, 0, 0, 0, "Indexed over Separation");
   Draw (File ("q 1 0 0 1 0 0 cm /Im Do Q", 1, 1, "/XObject << /Im 5 0 R >>",
               [Str ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace "
                     & Separation, [1 => Character'Val (255)])]), S, "image");
   Check_Pixel (S, 0, 0, 255, 0, 0, 0, "a Separation image");
   Draw (File ("/Sh sh", 1, 1, "/Shading << /Sh << /ShadingType 2 /ColorSpace " & Separation
               & " /Coords [0 0 1 0] /Function << /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [1] /N 1 >> >> >>"),
         S, "shading");
   Check_Pixel (S, 0, 0, 255, 0, 0, 0, "a Separation shading");

   --  /None never marks: paths, text-free images, stencils and shadings leave the red.
   declare
      None : constant String :=
        "[/Separation /None /DeviceGray << /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >>]";
   begin
      Draw (Over_Red (None, "1 sc 0 0 1 1 re f"), S, "none fill");
      Check_Pixel (S, 0, 0, 255, 0, 0, 0, "/None fill marks nothing");
      Draw (Over_Red (None, "1 SC 4 w 0 0 1 1 re S"), S, "none stroke");
      Check_Pixel (S, 0, 0, 255, 0, 0, 0, "/None stroke marks nothing");
      Draw (Over_Red (None, "0 g 4 w 0 0 1 1 re B"), S, "none fill and stroke");
      Check_Pixel (S, 0, 0, 0, 0, 0, 0, "only the /None side is left out");
      Draw (Over_Red (None, "1 sc q 1 0 0 1 0 0 cm BI /W 1 /H 1 /IM true /D [1 0] ID " & Character'Val (255)
                      & " EI Q"), S, "none stencil");
      Check_Pixel (S, 0, 0, 255, 0, 0, 0, "a stencil in /None marks nothing");
      Draw (Over_Red (None, "q 1 0 0 1 0 0 cm /Im Do Q", "/XObject << /Im 5 0 R >>",
                      [Str ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace "
                            & None, [1 => Character'Val (255)])]), S, "none image");
      Check_Pixel (S, 0, 0, 255, 0, 0, 0, "an image in /None marks nothing");
      Draw (Over_Red (None, "/Sh sh", "/Shading << /Sh << /ShadingType 2 /ColorSpace " & None
                      & " /Coords [0 0 1 0] /Function << /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [1] /N 1 >>"
                      & " /Background [1] >> >>"), S, "none shading");
      Check_Pixel (S, 0, 0, 255, 0, 0, 0, "a shading in /None marks nothing");
      Draw (Over_Red ("[/DeviceN [/None /None] /DeviceRGB 5 0 R]", "1 1 sc 0 0 1 1 re f", Objects =>
                        [Two_Inputs]), S, "devicen none");
      Check_Pixel (S, 0, 0, 255, 0, 0, 0, "DeviceN of only /None marks nothing");
      Assert (not Flags_Of (Over_Red (None, "1 sc 0 0 1 1 re f")) (Diagnostics.Approximate_Colour),
              "/None is not an approximation");
   end;

   --  An indirect tint transform is parsed once, however often its space is selected.
   declare
      Repeated : Unbounded_String;
      Tight    : Limits.Limit_Profile := Limits.Default_Profile;
      Sampled  : constant Extra :=
        Str ("/FunctionType 0 /Domain [0 1] /Range [0 1] /Size [4096] /BitsPerSample 8",
             [1 .. 4096 => Character'Val (7)]);
   begin
      for K in 1 .. 400 loop
         Append (Repeated, "/CS0 cs 1 sc ");
      end loop;
      Tight.Document_Live_Bytes := 4_000_000;   --  400 copies of 4096 samples would need over 13 MB
      Tight.Cache_Bytes := 1_000_000;
      Tight.Memory_Source_Bytes := 1_000_000;
      Draw (File (To_String (Repeated) & "0 0 1 1 re f", 1, 1,
                  "/ColorSpace << /CS0 [/Separation /Spot /DeviceGray 5 0 R] >>", [Sampled]),
            S, "parsed once", Profile => Tight);
   end;

   --  What is refused.
   Expect_Failure (Swatch ("[/Separation /Spot /DeviceGray << /FunctionType 4 /Domain [0 1] /Range [0 1]"
                           & " /Length 5 >>]", "1"), Unsupported_Feature, Diagnostics.Function_Invalid,
                   "a PostScript tint transform is never run");
   Expect_Failure (Swatch ("[/DeviceN [/A /B /C /D /E /F /G /H /I] /DeviceGray 5 0 R]", "1 1 1 1 1 1 1 1 1",
                           [Two_Inputs]), Unsupported_Feature, Diagnostics.Colour_Space_Unsupported,
                   "more than eight colorants");
   Expect_Failure (Swatch ("[/Separation /Spot [/Indexed /DeviceRGB 0 <000000>] " & Red_Tint & "]", "1"),
                   Invalid_Document, Diagnostics.Resource_Invalid, "an Indexed alternate");
   Expect_Failure (Swatch ("[/Separation /Spot " & Separation & " " & Red_Tint & "]", "1"),
                   Invalid_Document, Diagnostics.Resource_Invalid, "a Separation alternate");
   Expect_Failure (Swatch ("[/Separation /Spot /DeviceGray " & Red_Tint & "]", "1"), Invalid_Document,
                   Diagnostics.Function_Invalid, "three outputs for a one-component alternate");
   Expect_Failure (Swatch ("[/Separation (Spot) /DeviceGray " & Red_Tint & "]", "1"), Invalid_Document,
                   Diagnostics.Resource_Invalid, "a colorant name that is not a name");
   Expect_Failure (Swatch ("[/DeviceN [] /DeviceGray " & Red_Tint & "]", "1"), Invalid_Document,
                   Diagnostics.Resource_Invalid, "no colorants");
   Expect_Failure (Swatch ("[/DeviceN [/A /B] /DeviceRGB 5 0 R 7]", "1 1", [Two_Inputs]), Invalid_Document,
                   Diagnostics.Resource_Invalid, "attributes that are not a dictionary");
   Expect_Failure (Swatch ("[/Separation /Spot /DeviceRGB]", "1"), Invalid_Document,
                   Diagnostics.Resource_Invalid, "no tint transform");
   Expect_Failure (File ("/Separation cs 1 sc 0 0 1 1 re f", 1, 1), Invalid_Document,
                   Diagnostics.Resource_Invalid, "Separation without parameters");
   Expect_Failure (Swatch (Separation, "1 1"), Invalid_Document, Diagnostics.Operator_Operands_Invalid,
                   "two operands for one tint");
   Expect_Failure (File ("/G Do", 1, 1, "/XObject << /G 5 0 R >>",
                         [Str ("/Type /XObject /Subtype /Form /BBox [0 0 1 1] /Group << /S /Transparency /CS "
                               & Separation & " >>", "0 0 1 1 re f")]),
                   Invalid_Document, Diagnostics.Resource_Invalid, "a group cannot blend in Separation");
end Spot_Colours;
