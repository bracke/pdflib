with Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Interfaces;
with AUnit.Assertions;
with Pdflib.Colour_Profiles;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Internal.ICC;
with Pdflib.Limits;
with Pdflib.Rendering;
with Pdflib.Testing.ICC_Builder;
with Pdflib.Testing.Seeds;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Transparency is
   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Pdflib.Rendering.Pixel_Value;
   use type Interfaces.Unsigned_8;

   package DL renames Pdflib.Display_Lists;
   package R renames Pdflib.Rendering;
   package Seeds renames Pdflib.Testing.Seeds;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P11 colour, functions, patterns and transparency");
   end Name;

   ------------------------------------------------------------------
   --  Helpers

   --  An extra object, numbered from 5 in list order.
   type Extra is record
      Dict   : Unbounded_String;
      Data   : Unbounded_String;
      Stream : Boolean := False;
   end record;

   type Extra_List is array (Positive range <>) of Extra;

   function Obj (Dict : String) return Extra is ((To_Unbounded_String (Dict), Null_Unbounded_String, False));

   function Str (Dict, Data : String) return Extra is
     ((To_Unbounded_String (Dict), To_Unbounded_String (Data), True));

   No_Extra : constant Extra_List (1 .. 0) := [others => <>];

   function File
     (Content   : String;
      Width     : Positive;
      Height    : Positive;
      Resources : String := "";
      Objects   : Extra_List := No_Extra) return Byte_Array
   is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0" & Width'Image & Height'Image & "]"
                & " /Resources << " & Resources & " >> /Contents 4 0 R >>");
      W.Stream (4, "", Content);
      for K in Objects'Range loop
         if Objects (K).Stream then
            W.Stream (5 + K - Objects'First, To_String (Objects (K).Dict), To_String (Objects (K).Data));
         else
            W.Object (5 + K - Objects'First, To_String (Objects (K).Dict));
         end if;
      end loop;
      W.Classic_Xref ("<< /Size" & Natural'Image (5 + Objects'Length) & " /Root 1 0 R >>");
      return W.Bytes;
   end File;

   procedure Build
     (Data     : Byte_Array;
      List     : in out DL.Display_List;
      Messages : in out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Mode     : DL.Build_Mode := DL.Strict;
      Profile  : Limits.Limit_Profile := Limits.Default_Profile)
   is
      Doc : Documents.Document;
   begin
      Documents.Open_Memory (Doc, Data, Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
      DL.Build (List, Doc, 1, Messages, Result, Mode);
   end Build;

   procedure Draw
     (Data    : Byte_Array;
      Target  : in out R.Surface;
      Label   : String;
      Options : R.Render_Options := R.Default_Options;
      Profile : Limits.Limit_Profile := Limits.Default_Profile)
   is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Data, List, Messages, Result, Profile => Profile);
      Assert (Result = Success, Label & " build: " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
      R.Render (List, 72.0, Target, Messages, Result, Options);
      Assert (Result = Success, Label & " render: " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
   end Draw;

   procedure Expect_Failure
     (Data     : Byte_Array;
      Expected : Status;
      Id       : Diagnostics.Code;
      Label    : String;
      Profile  : Limits.Limit_Profile := Limits.Default_Profile)
   is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Data, List, Messages, Result, Profile => Profile);
      Assert (Result = Expected, Label & ": " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
      Assert (Messages.Contains (Id),
              Label & ": diagnostic " & Id'Image & ", got " & Messages.Primary_Failure.Id'Image);
   end Expect_Failure;

   --  Builds successfully but rendering fails with Expected.
   procedure Expect_Render_Failure
     (Data : Byte_Array; Expected : Status; Label : String; Profile : Limits.Limit_Profile)
   is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      S        : R.Surface;
   begin
      Build (Data, List, Messages, Result, Profile => Profile);
      Assert (Result = Success, Label & " build: " & Result'Image);
      R.Render (List, 72.0, S, Messages, Result);
      Assert (Result = Expected, Label & ": " & Result'Image);
      Assert (R.Is_Empty (S), Label & ": no partial surface");
   end Expect_Render_Failure;

   procedure Check_Pixel
     (S : R.Surface; X, Y : Natural; Red, Green, Blue : Natural; Tolerance : Natural; Label : String)
   is
      P : constant R.Pixel_Value := R.Pixel (S, X, Y);
   begin
      Assert (abs (Natural (P.R) - Red) <= Tolerance and then abs (Natural (P.G) - Green) <= Tolerance
              and then abs (Natural (P.B) - Blue) <= Tolerance,
              Label & " pixel" & X'Image & Y'Image & " =" & P.R'Image & P.G'Image & P.B'Image
              & " expected" & Red'Image & Green'Image & Blue'Image);
   end Check_Pixel;

   procedure Check_Grey (S : R.Surface; X, Y : Natural; Value : Natural; Tolerance : Natural; Label : String) is
   begin
      Check_Pixel (S, X, Y, Value, Value, Value, Tolerance, Label);
   end Check_Grey;

   function Flags_Of (Data : Byte_Array) return Diagnostics.Quality_Flags is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Data, List, Messages, Result);
      Assert (Result = Success, "flags build: " & Result'Image);
      return Messages.Flags;
   end Flags_Of;

   ------------------------------------------------------------------
   --  P11-01 colour spaces

   procedure Colour_Spaces (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : R.Surface;

      --  A 1 x 1 page filled in colour space Space with operands Values.
      function Swatch (Space, Values : String; Extra_Resources : String := "") return Byte_Array is
        (File ("/CS0 cs " & Values & " sc 0 0 1 1 re f", 1, 1,
               "/ColorSpace << /CS0 " & Space & " " & Extra_Resources & " >>"));

      D65 : constant String := "/WhitePoint [0.9505 1 1.089]";
      D50 : constant String := "/WhitePoint [0.9642 1 0.8249]";
   begin
      --  Lab (CIE formulas; references computed from the standard equations):
      --  L* 50 is Y 0.1842, sRGB 119; L* 100 is white.
      Draw (Swatch ("[/Lab << " & D65 & " >>]", "50 0 0"), S, "lab 50");
      Check_Grey (S, 0, 0, 119, 1, "Lab L*50 D65");
      Draw (Swatch ("[/Lab << " & D65 & " >>]", "100 0 0"), S, "lab 100");
      Check_Grey (S, 0, 0, 255, 1, "Lab L*100");
      Draw (Swatch ("[/Lab << " & D50 & " >>]", "50 0 0"), S, "lab D50");
      Check_Grey (S, 0, 0, 119, 1, "Lab L*50 D50 (Bradford keeps neutrals neutral)");
      Draw (Swatch ("[/Lab << " & D65 & " /Range [-10 10 -10 10] >>]", "50 0 -100"), S, "lab range");
      Draw (Swatch ("[/Lab << " & D65 & " /Range [-10 10 -10 10] >>]", "50 0 -10"), S, "lab clamp ref");
      declare
         Clamped : constant R.Pixel_Value := R.Pixel (S, 0, 0);
         Other   : R.Surface;
      begin
         Draw (Swatch ("[/Lab << " & D65 & " /Range [-10 10 -10 10] >>]", "50 0 -100"), Other, "lab clamp");
         Assert (R.Pixel (Other, 0, 0) = Clamped, "Lab components clamped to Range");
         Assert (Clamped.B > Clamped.R, "b* negative is blue");
      end;
      --  CalGray: Y = A ** Gamma; gamma 2.2 at 0.5 is sRGB 128, gamma 1 is 188.
      Draw (Swatch ("[/CalGray << " & D65 & " /Gamma 2.2 >>]", "0.5"), S, "calgray");
      Check_Grey (S, 0, 0, 128, 1, "CalGray gamma 2.2");
      Draw (Swatch ("[/CalGray << " & D65 & " >>]", "0.5"), S, "calgray 1");
      Check_Grey (S, 0, 0, 188, 1, "CalGray gamma 1");
      --  CalRGB with the sRGB primaries and linear gamma: (1 0 0) is pure red.
      Draw (Swatch ("[/CalRGB << " & D65 & " /Matrix [0.4124 0.2126 0.0193 0.3576 0.7152 0.1192 0.1805 0.0722"
                    & " 0.9505] >>]", "1 0 0"), S, "calrgb");
      Check_Pixel (S, 0, 0, 255, 0, 0, 2, "CalRGB sRGB primaries");
      Draw (Swatch ("[/CalRGB << " & D65 & " /Matrix [0.4124 0.2126 0.0193 0.3576 0.7152 0.1192 0.1805 0.0722"
                    & " 0.9505] >>]", "0.5 0.5 0.5"), S, "calrgb grey");
      Check_Grey (S, 0, 0, 188, 1, "CalRGB linear grey");
      --  Indexed over Lab: the lookup bytes map onto the component ranges.
      Draw (Swatch ("[/Indexed [/Lab << " & D65 & " >>] 0 <808080>]", "0"), S, "indexed lab");
      Check_Grey (S, 0, 0, 119, 1, "Indexed Lab lookup");
      --  Lab image samples use the default Decode [0 100 amin amax bmin bmax].
      Draw (File ("q 1 0 0 1 0 0 cm /Im Do Q", 1, 1, "/XObject << /Im 5 0 R >>",
                  [Str ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace [/Lab << "
                        & D65 & " >>]", Character'Val (128) & Character'Val (128) & Character'Val (128))]),
            S, "lab image");
      Check_Grey (S, 0, 0, 119, 1, "Lab image default Decode");
      --  Default spaces override device colour operators and spaces.
      Draw (File ("0.5 g 0 0 1 1 re f", 1, 1, "/ColorSpace << /DefaultGray [/CalGray << " & D65 & " >>] >>"), S,
            "default gray");
      Check_Grey (S, 0, 0, 188, 1, "DefaultGray overrides g");
      Draw (File ("/DeviceGray cs 0.5 sc 0 0 1 1 re f", 1, 1,
                  "/ColorSpace << /DefaultGray [/CalGray << " & D65 & " >>] >>"), S, "default cs");
      Check_Grey (S, 0, 0, 188, 1, "DefaultGray overrides cs");
      Expect_Failure (File ("0.5 g 0 0 1 1 re f", 1, 1, "/ColorSpace << /DefaultGray /DeviceRGB >>"),
                      Invalid_Document, Diagnostics.Resource_Invalid, "default with other component count");
      Expect_Failure (File ("0.5 g 0 0 1 1 re f", 1, 1, "/ColorSpace << /DefaultGray /DefaultGray >>"),
                      Invalid_Document, Diagnostics.Object_Cycle, "default refers to itself");
      --  ICCBased: the alternate is used and the flags say the profile was not applied.
      declare
         Data : constant Byte_Array :=
           File ("/CS0 cs 1 0 0 sc 0 0 1 1 re f", 1, 1, "/ColorSpace << /CS0 [/ICCBased 5 0 R] >>",
                 [Str ("/N 3 /Alternate /DeviceRGB", "profile")]);
         F    : constant Diagnostics.Quality_Flags := Flags_Of (Data);
      begin
         Assert (F (Diagnostics.ICC_Profile_Not_Applied) and then F (Diagnostics.Approximate_Colour), "ICC flags");
         Draw (Data, S, "icc");
         Check_Pixel (S, 0, 0, 255, 0, 0, 0, "ICC alternate RGB");
      end;
      Expect_Failure (File ("/CS0 cs 0 0 1 1 re f", 1, 1, "/ColorSpace << /CS0 [/ICCBased 5 0 R] >>",
                            [Str ("/N 3 /Alternate /DeviceGray", "profile")]),
                      Invalid_Document, Diagnostics.Resource_Invalid, "ICC alternate component count");
      --  Parameter domains.
      Expect_Failure (Swatch ("[/CalGray << /WhitePoint [0.9 0.5 1] >>]", "0.5"), Invalid_Document,
                      Diagnostics.Resource_Invalid, "WhitePoint Y must be 1");
      Expect_Failure (Swatch ("[/CalGray << " & D65 & " /Gamma -1 >>]", "0.5"), Invalid_Document,
                      Diagnostics.Resource_Invalid, "negative gamma");
      Expect_Failure (Swatch ("[/Lab << " & D65 & " /Range [10 -10 0 0] >>]", "50 0 0"), Invalid_Document,
                      Diagnostics.Resource_Invalid, "reversed Lab range");
      Expect_Failure (Swatch ("[/CalRGB << " & D65 & " /Matrix [1 0 0] >>]", "0 0 0"), Invalid_Document,
                      Diagnostics.Resource_Invalid, "short CalRGB matrix");
   end Colour_Spaces;

   ------------------------------------------------------------------
   --  P11-01 Separation and DeviceN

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

   ------------------------------------------------------------------
   --  P11-01 ICC profiles

   procedure ICC_Profiles (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      package IB renames ICC_Builder;
      S : R.Surface;

      --  A 1 x 1 page filled in an ICCBased space of profile Profile (object 5).
      function Swatch (Profile : String; N : Positive; Values : String; Alternate : String := "") return Byte_Array is
        (File ("/CS0 cs " & Values & " sc 0 0 1 1 re f", 1, 1, "/ColorSpace << /CS0 [/ICCBased 5 0 R] >>",
               [Str ("/N" & N'Image & (if Alternate = "" then "" else " /Alternate " & Alternate), Profile)]));

      function Hex (Data : String) return String is
         Digits_Of : constant String := "0123456789ABCDEF";
         Result    : String (1 .. 2 * Data'Length);
      begin
         for K in Data'Range loop
            Result (2 * (K - Data'First) + 1) := Digits_Of (Character'Pos (Data (K)) / 16 + 1);
            Result (2 * (K - Data'First) + 2) := Digits_Of (Character'Pos (Data (K)) mod 16 + 1);
         end loop;
         return Result;
      end Hex;

      --  Builds Data and returns its messages; the build must succeed.
      function Notes (Data : Byte_Array) return Diagnostics.Diagnostic_List is
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build (Data, List, Messages, Result);
         Assert (Result = Success, "build: " & Result'Image);
         return Messages;
      end Notes;

      procedure Applied (Data : Byte_Array; Label : String) is
         Flags : constant Diagnostics.Quality_Flags := Flags_Of (Data);
      begin
         Assert (not Flags (Diagnostics.ICC_Profile_Not_Applied) and then not Flags (Diagnostics.Approximate_Colour),
                 Label & ": an applied profile is neither flagged nor approximate");
      end Applied;

      procedure Fallback (Data : Byte_Array; Warning : Diagnostics.Code; Label : String) is
         Flags : constant Diagnostics.Quality_Flags := Flags_Of (Data);
      begin
         Assert (Flags (Diagnostics.ICC_Profile_Not_Applied) and then Flags (Diagnostics.Approximate_Colour),
                 Label & ": the alternate is flagged");
         Assert (Notes (Data).Contains (Warning), Label & ": warning " & Warning'Image);
      end Fallback;

      --  The reader's connection-space colour, to 1e-4.
      procedure Check_XYZ
        (Profile : String; N : Positive; Values : Internal.ICC.Channel_Values; X, Y, Z : Long_Float; Label : String)
      is
         package ICC renames Internal.ICC;
         use type ICC.Outcome;
         Data   : Byte_Array (1 .. Profile'Length);
         Item   : ICC.Profile;
         Result : ICC.Outcome;
      begin
         for K in Data'Range loop
            Data (K) := Character'Pos (Profile (Profile'First + K - 1));
         end loop;
         ICC.Parse (Data, N, 1_000_000, Item, Result);
         Assert (Result = ICC.Usable, Label & ": " & Result'Image);
         declare
            Got : constant ICC.XYZ := ICC.To_XYZ (Item, Values);
         begin
            Assert (abs (Got (1) - X) < 1.0E-4 and then abs (Got (2) - Y) < 1.0E-4 and then abs (Got (3) - Z) < 1.0E-4,
                    Label & ":" & Got (1)'Image & Got (2)'Image & Got (3)'Image);
         end;
      end Check_XYZ;

      --  Y of L*, relative to D50.
      function Lab_Y (L : Long_Float) return Long_Float is (((L + 16.0) / 116.0) ** 3);
   begin
      --  Exact connection-space values of each profile kind.
      Check_XYZ (IB.RGB_Matrix, 3, [1.0, 0.0, 0.0, 0.0], 0.4361, 0.2225, 0.0139, "matrix: red is rXYZ");
      Check_XYZ (IB.RGB_Matrix (IB.Gamma_2), 3, [0.5, 0.5, 0.5, 0.0], 0.25 * 0.9643, 0.25 * 1.0, 0.25 * 0.8251,
                 "matrix: gamma 2 on the colorant sums");
      Check_XYZ (IB.Gray (IB.Quarter), 1, [0.75, 0.0, 0.0, 0.0], 0.9642 * 0.625, 0.625, 0.8249 * 0.625,
                 "gray: the table between 0.25 and 1");
      Check_XYZ (IB.CMYK_Lut16, 4, [0.0, 0.0, 0.0, 0.5], 0.9642 * Lab_Y (50.0), Lab_Y (50.0), 0.8249 * Lab_Y (50.0),
                 "lut16: version 2 Lab, L* 50 at 0x7F80");
      Check_XYZ (IB.CMYK_AtoB, 4, [0.0, 0.0, 0.0, 0.5], 0.9642 * 0.75, 0.75, 0.8249 * 0.75,
                 "lutAtoB: A curve, grid and matrix");
      Check_XYZ (IB.RGB_Lut8, 3, [0.25, 0.0, 0.0, 0.0], 0.9642 * Lab_Y (25.0), Lab_Y (25.0), 0.8249 * Lab_Y (25.0),
                 "lut8: version 4 Lab");

      --  Matrix/TRC RGB: the D50-adapted sRGB colorants give sRGB back; the curve decides the tone.
      Draw (Swatch (IB.RGB_Matrix, 3, "1 0 0"), S, "matrix red");
      Check_Pixel (S, 0, 0, 255, 0, 0, 2, "matrix/TRC red");
      Draw (Swatch (IB.RGB_Matrix, 3, "0.5 0.5 0.5"), S, "matrix linear");
      Check_Pixel (S, 0, 0, 188, 188, 188, 2, "identity TRC: linear 0.5 is sRGB 188");
      Draw (Swatch (IB.RGB_Matrix (IB.Gamma_2), 3, "0.5 0.5 0.5"), S, "gamma");
      Check_Pixel (S, 0, 0, 137, 137, 137, 2, "gamma 2 TRC: 0.25 linear");
      Draw (Swatch (IB.RGB_Matrix (IB.Quarter), 3, "0.5 0.5 0.5"), S, "table");
      Check_Pixel (S, 0, 0, 137, 137, 137, 2, "a sampled TRC interpolates its table");
      Draw (Swatch (IB.RGB_Matrix (IB.Parametric, Version => 4), 3, "0.5 0.5 0.5"), S, "para");
      Check_Pixel (S, 0, 0, 128, 128, 128, 2, "the sRGB parametric curve round-trips");
      Applied (Swatch (IB.RGB_Matrix, 3, "1 0 0"), "matrix");
      --  Gray, CMYK lookup tables (lut16 Lab, lutAtoB XYZ) and lut8.
      Draw (Swatch (IB.Gray, 1, "0.5"), S, "gray");
      Check_Grey (S, 0, 0, 188, 2, "gray TRC");
      Draw (Swatch (IB.CMYK_Lut16, 4, "1 1 1 0"), S, "lut16 white");
      Check_Grey (S, 0, 0, 255, 2, "lut16: L* 100 without K");
      Draw (Swatch (IB.CMYK_Lut16, 4, "0 0 0 0.5"), S, "lut16 half");
      Check_Grey (S, 0, 0, 119, 2, "lut16: legacy L* 50");
      Draw (Swatch (IB.CMYK_AtoB, 4, "0 0 0 0.5"), S, "mAB");
      Check_Grey (S, 0, 0, 225, 2, "lutAtoB: A curve, grid, matrix (Y 0.75)");
      Draw (Swatch (IB.CMYK_AtoB, 4, "1 0 0 0"), S, "mAB cyan");
      Check_Grey (S, 0, 0, 255, 2, "lutAtoB: this grid ignores C");
      Draw (Swatch (IB.RGB_Lut8, 3, "0.5 1 0"), S, "lut8");
      Check_Grey (S, 0, 0, 119, 2, "lut8: L* 50");
      Applied (Swatch (IB.CMYK_AtoB, 4, "0 0 0 1"), "mAB");
      Draw (File ("/CS0 cs 0 0 1 1 re f", 1, 1, "/ColorSpace << /CS0 [/ICCBased 5 0 R] >>",
                  [Str ("/N 4", IB.CMYK_Lut16)]), S, "initial");
      Check_Grey (S, 0, 0, 0, 2, "the initial colour is K 1");
      --  An image and a shading through the profile.
      Draw (File ("q 1 0 0 1 0 0 cm /Im Do Q", 1, 1, "/XObject << /Im 6 0 R >>",
                  [Str ("/N 3", IB.RGB_Matrix (IB.Gamma_2)),
                   Str ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8"
                        & " /ColorSpace [/ICCBased 5 0 R]", [1 .. 3 => Character'Val (128)])]), S, "image");
      Check_Pixel (S, 0, 0, 137, 137, 137, 2, "an ICC image");
      Draw (File ("/Sh sh", 1, 1, "/Shading << /Sh << /ShadingType 2 /ColorSpace [/ICCBased 5 0 R]"
                  & " /Coords [0 0 1 0] /Function << /FunctionType 2 /Domain [0 1] /C0 [0.5] /C1 [0.5] /N 1 >> >> >>",
                  [Str ("/N 1", IB.Gray)]), S, "shading");
      Check_Grey (S, 0, 0, 188, 2, "an ICC shading");
      --  A compressed profile stream.
      Draw (File ("/CS0 cs 0.5 sc 0 0 1 1 re f", 1, 1, "/ColorSpace << /CS0 [/ICCBased 5 0 R] >>",
                  [Str ("/N 1 /Filter /ASCIIHexDecode", Hex (IB.Gray) & ">")]), S, "filtered");
      Check_Grey (S, 0, 0, 188, 2, "a filtered profile stream");

      --  Profiles that cannot be used fall back to the alternate, flagged and warned.
      Fallback (Swatch (IB.RGB_Matrix (Fault => IB.Truncated), 3, "1 0 0", "/DeviceRGB"),
                Diagnostics.Resource_Invalid, "truncated");
      Draw (Swatch (IB.RGB_Matrix (Fault => IB.Truncated), 3, "0.5 0.5 0.5", "/DeviceRGB"), S, "truncated");
      Check_Pixel (S, 0, 0, 128, 128, 128, 1, "the alternate paints");
      Fallback (Swatch (IB.RGB_Matrix (Fault => IB.Bad_Offset), 3, "1 0 0"), Diagnostics.Resource_Invalid,
                "a tag past the end");
      Fallback (Swatch (IB.RGB_Matrix (Fault => IB.No_Signature), 3, "1 0 0"), Diagnostics.Resource_Invalid,
                "no signature");
      Fallback (Swatch (IB.RGB_Matrix, 1, "1"), Diagnostics.Resource_Invalid, "N does not match the profile");
      Fallback (Swatch (IB.RGB_Matrix (Fault => IB.Device_Link), 3, "1 0 0"), Diagnostics.Colour_Space_Unsupported,
                "a device link");
      Fallback (Swatch (IB.RGB_Matrix (Fault => IB.Lab_Data), 3, "1 0 0"), Diagnostics.Colour_Space_Unsupported,
                "Lab data");
      Fallback (Swatch ("", 3, "1 0 0"), Diagnostics.Resource_Invalid, "an empty profile");

      --  Limits: grid entries count against Function_Samples; a profile is read once per list.
      declare
         Tight    : Limits.Limit_Profile := Limits.Default_Profile;
         Repeated : Unbounded_String;
      begin
         Tight.Function_Samples := 40;   --  the 2-point CMYK grid has 48 entries
         Expect_Failure (Swatch (IB.CMYK_AtoB, 4, "0 0 0 1"), Resource_Limit_Exceeded, Diagnostics.Limit_Exceeded,
                         "an ICC grid over Function_Samples", Profile => Tight);
         for K in 1 .. 400 loop
            Append (Repeated, "/CS0 cs 0 0 0 1 sc ");
         end loop;
         Tight := Limits.Default_Profile;
         Tight.Document_Live_Bytes := 4_000_000;   --  400 copies of a 16-point grid would need over 600 MB
         Tight.Cache_Bytes := 1_000_000;
         Tight.Memory_Source_Bytes := 1_000_000;
         Draw (File (To_String (Repeated) & "0 0 1 1 re f", 1, 1, "/ColorSpace << /CS0 [/ICCBased 5 0 R] >>",
                     [Str ("/N 4", IB.CMYK_AtoB (Grid => 16))]), S, "read once", Profile => Tight);
         Check_Grey (S, 0, 0, 0, 2, "a 16-point grid at K 1");
      end;
   end ICC_Profiles;

   --  Parametric curves of every function type, a missing TRC tag and malformed curves and tables.
   procedure ICC_Curves (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      package IB renames ICC_Builder;
      package ICC renames Internal.ICC;
      use type ICC.Outcome;

      function Parsed (Profile : String; N : Positive; Item : out ICC.Profile) return ICC.Outcome is
         Data   : Byte_Array (1 .. Profile'Length);
         Result : ICC.Outcome;
      begin
         for K in Data'Range loop
            Data (K) := Character'Pos (Profile (Profile'First + K - 1));
         end loop;
         ICC.Parse (Data, N, 1_000_000, Item, Result);
         return Result;
      end Parsed;

      --  The gray profile's Y at Value is Expected (X and Z follow D50).
      procedure Check (Profile : String; Value : Long_Float; Expected : Long_Float; Label : String) is
         Item : ICC.Profile;
      begin
         Assert (Parsed (Profile, 1, Item) = ICC.Usable, Label & ": usable");
         declare
            Got : constant ICC.XYZ := ICC.To_XYZ (Item, [Value, 0.0, 0.0, 0.0]);
         begin
            Assert (abs (Got (2) - Expected) < 1.0E-4 and then abs (Got (1) - 0.9642 * Expected) < 1.0E-4,
                    Label & ":" & Got (1)'Image & Got (2)'Image);
         end;
      end Check;

      function Outcome_Of (Profile : String; N : Positive := 1) return ICC.Outcome is
         Item : ICC.Profile;
      begin
         return Parsed (Profile, N, Item);
      end Outcome_Of;

      Too_Many_Tags : String := IB.Gray;
   begin
      Check (IB.Gray_Parametric (0, [2.0]), 0.5, 0.25, "type 0: X ** g");
      Check (IB.Gray_Parametric (1, [1.0, 1.0, -0.25]), 0.75, 0.5, "type 1 above -b/a");
      Check (IB.Gray_Parametric (1, [1.0, 1.0, -0.25]), 0.125, 0.0, "type 1 below -b/a");
      Check (IB.Gray_Parametric (2, [1.0, 1.0, -0.25, 0.25]), 0.75, 0.75, "type 2 above -b/a");
      Check (IB.Gray_Parametric (2, [1.0, 1.0, -0.25, 0.25]), 0.125, 0.25, "type 2 below -b/a");
      Check (IB.Gray_Parametric (4, [1.0, 1.0, 0.0, 0.5, 0.5, 0.1, 0.05]), 0.75, 0.85, "type 4 above d");
      Check (IB.Gray_Parametric (4, [1.0, 1.0, 0.0, 0.5, 0.5, 0.1, 0.05]), 0.25, 0.175, "type 4 below d");
      Assert (Outcome_Of (IB.Gray_Parametric (5, [1.0])) = ICC.Malformed, "function type 5");
      Assert (Outcome_Of (IB.Gray_Parametric (1, [1.0, 0.0, 0.5])) = ICC.Malformed, "type 1 with a = 0");
      Assert (Outcome_Of (IB.RGB_Without_Blue_TRC, 3) = ICC.Unsupported, "a matrix profile without bTRC");
      Too_Many_Tags (Too_Many_Tags'First + 128 .. Too_Many_Tags'First + 131) :=
        [Character'Val (0), Character'Val (0), Character'Val (16#10#), Character'Val (0)];
      Assert (Outcome_Of (Too_Many_Tags) = ICC.Malformed, "more tags than the profile holds");
      --  Drawn: an unsupported profile falls back to the alternate, flagged.
      declare
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build (File ("/CS0 cs 1 0 0 sc 0 0 1 1 re f", 1, 1, "/ColorSpace << /CS0 [/ICCBased 5 0 R] >>",
                      [Str ("/N 3", IB.RGB_Without_Blue_TRC)]), List, Messages, Result);
         Assert (Result = Success and then Messages.Flags (Diagnostics.ICC_Profile_Not_Applied),
                 "unsupported profile: alternate, flagged: " & Result'Image);
      end;
   end ICC_Curves;

   --  P11-01 rendering intents

   procedure Rendering_Intents (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      package IB renames ICC_Builder;
      package ICC renames Internal.ICC;
      use type ICC.Outcome;
      use type ICC.Intent;
      S : R.Surface;

      --  Y of L*, relative to D50.
      function Lab_Y (L : Long_Float) return Long_Float is (((L + 16.0) / 116.0) ** 3);

      --  The reader's Y for gray 0.5 under Which.
      procedure Check_Y (Profile : String; Which : ICC.Intent; Y : Long_Float; Label : String) is
         Data   : Byte_Array (1 .. Profile'Length);
         Item   : ICC.Profile;
         Result : ICC.Outcome;
      begin
         for K in Data'Range loop
            Data (K) := Character'Pos (Profile (Profile'First + K - 1));
         end loop;
         ICC.Parse (Data, 1, 1_000_000, Item, Result);
         Assert (Result = ICC.Usable, Label & ": " & Result'Image);
         declare
            Got : constant ICC.XYZ := ICC.To_XYZ (Item, [0.5, 0.0, 0.0, 0.0], Which);
         begin
            Assert (abs (Got (2) - Y) < 1.0E-4, Label & ":" & Got (2)'Image);
            Assert (abs (Got (1) / Got (2) - 0.9642) < 1.0E-3 and then abs (Got (3) / Got (2) - 0.8249) < 1.0E-3,
                    Label & ": stays neutral");
         end;
      end Check_Y;

      Gray_Space : constant String :=
        "/ColorSpace << /CS0 [/ICCBased 5 0 R] /CS1 [/Indexed [/ICCBased 5 0 R] 0 <80>] >>";

      --  A 1 x 1 page drawing Content with the per-intent profile as /CS0 (object 5).
      function Page (Content : String; Extra : String := "") return Byte_Array is
        (File (Content, 1, 1, Gray_Space & Extra, [Str ("/N 1", IB.Gray_Intents)]));

      procedure Expect (Content : String; Grey : Natural; Label : String; Extra : String := "") is
      begin
         Draw (Page (Content, Extra), S, Label);
         Check_Grey (S, 0, 0, Grey, 2, Label);
      end Expect;

      Image_Dict : constant String :=
        "/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace [/ICCBased 5 0 R]";
   begin
      --  Each intent reads its own tag, with the ICC.1 fallbacks.
      Check_Y (IB.Gray_Intents, ICC.Perceptual, Lab_Y (25.0), "perceptual reads A2B0");
      Check_Y (IB.Gray_Intents, ICC.Relative_Colorimetric, Lab_Y (50.0), "relative reads A2B1");
      Check_Y (IB.Gray_Intents, ICC.Saturation, Lab_Y (75.0), "saturation reads A2B2");
      Check_Y (IB.Gray_Intents, ICC.Absolute_Colorimetric, 0.8 * Lab_Y (50.0), "absolute scales by the media white");
      Check_Y (IB.Gray_Intents ("0"), ICC.Relative_Colorimetric, Lab_Y (25.0), "no A2B1: A2B0");
      Check_Y (IB.Gray_Intents ("0"), ICC.Saturation, Lab_Y (25.0), "no A2B2: A2B0");
      Check_Y (IB.Gray_Intents ("0"), ICC.Absolute_Colorimetric, 0.8 * Lab_Y (25.0), "absolute from A2B0");
      Check_Y (IB.Gray_Intents ("01"), ICC.Saturation, Lab_Y (25.0), "no A2B2: A2B0 before A2B1");
      Check_Y (IB.Gray_Intents ("12"), ICC.Perceptual, Lab_Y (50.0), "no A2B0: A2B1");
      Check_Y (IB.Gray_Intents ("2"), ICC.Perceptual, Lab_Y (75.0), "only A2B2");
      Check_Y (IB.Gray_Intents ("2"), ICC.Relative_Colorimetric, Lab_Y (75.0), "only A2B2, colorimetric");
      Check_Y (IB.Gray_Intents (White => 1.0), ICC.Absolute_Colorimetric, Lab_Y (50.0),
               "a D50 media white: absolute equals relative");
      Assert (ICC.Intent_Of ("Perceptual") = ICC.Perceptual and then ICC.Intent_Of ("Saturation") = ICC.Saturation
              and then ICC.Intent_Of ("AbsoluteColorimetric") = ICC.Absolute_Colorimetric
              and then ICC.Intent_Of ("RelativeColorimetric") = ICC.Relative_Colorimetric
              and then ICC.Intent_Of ("Vivid") = ICC.Relative_Colorimetric, "intent names; unknown is relative");

      --  ri and /RI on painted colour (sRGB of Y: L* 25 is 59, 50 is 119, 75 is 185; absolute L* 50 is 107).
      Expect ("/CS0 cs 0.5 sc 0 0 1 1 re f", 119, "the default intent is relative colorimetric");
      Expect ("/Perceptual ri /CS0 cs 0.5 sc 0 0 1 1 re f", 59, "ri Perceptual");
      Expect ("/Saturation ri /CS0 cs 0.5 sc 0 0 1 1 re f", 185, "ri Saturation");
      Expect ("/AbsoluteColorimetric ri /CS0 cs 0.5 sc 0 0 1 1 re f", 107, "ri AbsoluteColorimetric");
      Expect ("/Vivid ri /CS0 cs 0.5 sc 0 0 1 1 re f", 119, "an unknown intent is relative colorimetric");
      Expect ("/CS0 cs 0.5 sc /Saturation ri 0 0 1 1 re f", 185, "the intent applies when the colour paints");
      Expect ("/CS0 cs 0 0 1 1 re f", 119, "the initial colour (each table is constant)");
      Expect ("/CS0 cs /Perceptual ri 0 0 1 1 re f", 59, "the initial colour converted again under the new intent");
      Expect ("/CS0 cs 0.5 sc q /Perceptual ri Q 0 0 1 1 re f", 119, "Q restores the intent and the colour");
      Expect ("/CS0 CS 0.5 SC /Saturation ri 2 w 0 0.5 m 1 0.5 l S", 185, "stroking colour too");
      Expect ("/GS0 gs /CS0 cs 0.5 sc 0 0 1 1 re f", 185, "ExtGState /RI",
              " /ExtGState << /GS0 << /RI /Saturation >> >>");
      Expect ("/CS1 cs 0 sc 0 0 1 1 re f", 119, "an Indexed space over the profile");
      Expect ("/CS1 cs 0 sc /Perceptual ri 0 0 1 1 re f", 59, "an Indexed colour converted again under the new intent");
      Expect ("/DeviceGray cs 0.5 sc /Perceptual ri 0 0 1 1 re f", 128, "device colour does not depend on the intent");

      --  Images: their own /Intent, else the graphics state's; one image under two intents.
      Draw (File ("q 1 0 0 1 0 0 cm /Im Do Q", 1, 1, "/XObject << /Im 6 0 R >>",
                  [Str ("/N 1", IB.Gray_Intents), Str (Image_Dict & " /Intent /Saturation", [Character'Val (128)])]),
            S, "image intent");
      Check_Grey (S, 0, 0, 185, 2, "an image's /Intent");
      Draw (File ("/Perceptual ri /Im Do", 1, 1, "/XObject << /Im 6 0 R >>",
                  [Str ("/N 1", IB.Gray_Intents), Str (Image_Dict, [Character'Val (128)])]), S, "image ri");
      Check_Grey (S, 0, 0, 59, 2, "an image under ri");
      Draw (File ("/Im Do /Saturation ri q 1 0 0 1 0 1 cm /Im Do Q", 1, 2,
                  "/XObject << /Im 6 0 R >>",
                  [Str ("/N 1", IB.Gray_Intents), Str (Image_Dict, [Character'Val (128)])]), S, "image twice");
      Check_Grey (S, 0, 1, 119, 2, "the image under the default intent");
      Check_Grey (S, 0, 0, 185, 2, "the same image under Saturation is decoded again");
      Draw (File ("/Perceptual ri BI /W 1 /H 1 /BPC 8 /CS /CS0 ID " & Character'Val (128) & " EI", 1, 1, Gray_Space,
                  [Str ("/N 1", IB.Gray_Intents)]), S, "inline");
      Check_Grey (S, 0, 0, 59, 2, "an inline image under ri");

      --  Shadings take the intent in force when they paint.
      Expect ("/Saturation ri /Sh sh", 185, "a shading under ri",
              " /Shading << /Sh << /ShadingType 2 /ColorSpace [/ICCBased 5 0 R] /Coords [0 0 1 0]"
              & " /Function << /FunctionType 2 /Domain [0 1] /C0 [0.5] /C1 [0.5] /N 1 >> >> >>");
   end Rendering_Intents;

   --  P11-01 output profiles

   procedure Output_Profiles (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      package IB renames ICC_Builder;
      package CP renames Colour_Profiles;
      use type CP.Rendering_Intent;
      S : R.Surface;

      function Bytes_Of (Text : String) return Byte_Array is
        [for K in 1 .. Text'Length => Character'Pos (Text (Text'First + K - 1))];

      function Loaded (Profile : String; Intent : CP.Rendering_Intent := CP.Relative_Colorimetric)
                       return CP.Output_Profile
      is
         Item   : CP.Output_Profile;
         Result : Status;
      begin
         CP.Load (Bytes_Of (Profile), Intent, Item, Result);
         Assert (Result = Success and then CP.Is_Set (Item), "load: " & Result'Image);
         Assert (CP.Intent (Item) = Intent, "the intent is kept");
         return Item;
      end Loaded;

      procedure Refused (Data : Byte_Array; Expected : Status; Label : String) is
         Item   : CP.Output_Profile;
         Result : Status;
      begin
         CP.Load (Data, CP.Relative_Colorimetric, Item, Result);
         Assert (Result = Expected, Label & ": " & Result'Image);
         Assert (not CP.Is_Set (Item), Label & ": no profile");
      end Refused;

      function With_Output (Item : CP.Output_Profile) return R.Render_Options is
        (R.Render_Options'(Output => Item, others => <>));

      --  Byte / 255 as a PDF number, to five decimals.
      function Fraction (Value : Natural) return String is
         Scaled : constant Natural := (Value * 100_000 + 127) / 255;
         Text   : constant String := Natural'Image (100_000 + Scaled mod 100_000);
      begin
         return Natural'Image (Scaled / 100_000) (2 .. Natural'Image (Scaled / 100_000)'Last) & "."
           & Text (3 .. Text'Last);
      end Fraction;

      --  A 1 x 1 page filled in DeviceGray Gray (an sRGB byte), rendered to Item.
      procedure Expect_Grey (Item : CP.Output_Profile; Gray : Natural; Grey : Natural; Label : String) is
      begin
         Draw (File (Fraction (Gray) & " g 0 0 1 1 re f", 1, 1, ""), S, Label,
               With_Output (Item));
         Check_Grey (S, 0, 0, Grey, 2, Label);
      end Expect_Grey;

      Linear : constant CP.Output_Profile := Loaded (IB.RGB_Matrix);
   begin
      --  Matrix/TRC output profiles invert their colorants and curves.
      Expect_Grey (Linear, 188, 128, "linear TRC: sRGB 188 is linear 0.5");
      Expect_Grey (Linear, 255, 255, "white stays white");
      Expect_Grey (Linear, 0, 0, "black stays black");
      Expect_Grey (Loaded (IB.RGB_Matrix (IB.Gamma_2)), 137, 128, "gamma 2 TRC: the square root of linear 0.25");
      declare
         SRGB : constant CP.Output_Profile := Loaded (IB.RGB_Matrix (IB.Parametric, Version => 4));
      begin
         Expect_Grey (SRGB, 128, 128, "an sRGB output profile gives the pixels back");
         Draw (File ("1 0 0 rg 0 0 1 1 re f", 1, 1, ""), S, "red", With_Output (SRGB));
         Check_Pixel (S, 0, 0, 255, 0, 0, 2, "sRGB red round-trips");
         Draw (File ("0.2 0.6 0.9 rg 0 0 1 1 re f", 1, 1, ""), S, "blue", With_Output (SRGB));
         Check_Pixel (S, 0, 0, 51, 153, 230, 2, "a saturated colour round-trips");
      end;

      --  lut16 B2A tags per intent, with the fallbacks, and absolute colorimetric.
      Expect_Grey (Loaded (IB.RGB_Output_Lut), 119, 127, "B2A1: L* 50");
      Expect_Grey (Loaded (IB.RGB_Output_Lut, CP.Perceptual), 119, 64, "B2A0 for perceptual");
      Expect_Grey (Loaded (IB.RGB_Output_Lut, CP.Saturation), 119, 64, "no B2A2: saturation uses B2A0");
      Expect_Grey (Loaded (IB.RGB_Output_Lut ("1"), CP.Perceptual), 119, 127, "no B2A0: perceptual uses B2A1");
      Expect_Grey (Loaded (IB.RGB_Output_Lut, CP.Absolute_Colorimetric), 119, 140,
                   "absolute colorimetric: back from the media white");
      Expect_Grey (Loaded (IB.RGB_Output_Lut, CP.Absolute_Colorimetric), 255, 255,
                   "absolute: paper white is past the media white");
      --  lutBtoA.
      Expect_Grey (Loaded (IB.RGB_BtoA), 188, 64, "lutBtoA: the encoded Y");
      Expect_Grey (Loaded (IB.RGB_BtoA), 0, 0, "lutBtoA: black");

      --  Alpha is kept: colour is converted unpremultiplied.
      Draw (File ("/GS0 gs 0.73725 g 0 0 1 1 re f", 1, 1, "/ExtGState << /GS0 << /ca 0.5 >> >>"), S, "alpha",
            R.Render_Options'(Background => R.Transparent, Output => Linear, others => <>));
      Assert (Natural (R.Pixel (S, 0, 0).A) in 127 .. 128, "alpha unchanged");
      Assert (Natural (R.Pixel (S, 0, 0).R) in 62 .. 66, "premultiplied device colour" & R.Pixel (S, 0, 0).R'Image);
      Draw (File ("", 1, 1, ""), S, "transparent", R.Render_Options'(Background => R.Transparent, Output => Linear,
                                                                    others => <>));
      Assert (R.Pixel (S, 0, 0) = (0, 0, 0, 0), "transparent pixels stay transparent");
      --  The background is sRGB and converted with the page; RGB8 too.
      Draw (File ("", 1, 1, ""), S, "background",
            R.Render_Options'(Format => R.RGB8, Background => R.Opaque_Colour, Background_Red => 188.0 / 255.0,
                              Background_Green => 188.0 / 255.0, Background_Blue => 188.0 / 255.0,
                              Output => Linear, others => <>));
      Check_Grey (S, 0, 0, 128, 2, "an sRGB background converted, RGB8");

      --  Tiles equal the whole render.
      declare
         Page     : constant Byte_Array :=
           File ("1 0 0 rg 0 0 1 2 re f 0 1 0 rg 1 0 1 2 re f 0.3 0.3 0.8 rg 2 0 1 1 re f", 3, 2, "");
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
         Whole    : R.Surface;
         Tile     : R.Surface;
         Options  : constant R.Render_Options := With_Output (Loaded (IB.RGB_Matrix (IB.Gamma_2)));
         Device   : Geometry.Matrix;
      begin
         Build (Page, List, Messages, Result);
         Assert (Result = Success, "tiles build");
         R.Render (List, 72.0, Whole, Messages, Result, Options);
         Assert (Result = Success, "whole render");
         Device := R.Page_Transform (List, 72.0);
         for X in 0 .. 2 loop
            for Y in 0 .. 1 loop
               R.Render_Tile (List, Device, (X, Y, 1, 1), Tile, Messages, Result, Options);
               Assert (Result = Success and then R.Pixel (Tile, 0, 0) = R.Pixel (Whole, X, Y),
                       "tile" & X'Image & Y'Image & " equals the whole render");
            end loop;
         end loop;
      end;

      --  Copies share the lattice; the default converts nothing.
      declare
         Options : R.Render_Options;
      begin
         declare
            Item : CP.Output_Profile := Loaded (IB.RGB_Matrix);
         begin
            Options.Output := Item;
            Item := CP.No_Profile;
         end;
         Draw (File ("0.73725 g 0 0 1 1 re f", 1, 1, ""), S, "copy", Options);
         Check_Grey (S, 0, 0, 128, 2, "a copy outlives the loaded handle");
         Assert (not CP.Is_Set (R.Default_Options.Output), "the default is sRGB");
         Draw (File ("0.73725 g 0 0 1 1 re f", 1, 1, ""), S, "default");
         Check_Grey (S, 0, 0, 188, 1, "without a profile the pixels stay sRGB");
         declare
            Red, Green, Blue : CP.Component := 0.25;
         begin
            CP.Convert (CP.No_Profile, Red, Green, Blue);
            Assert (Red = 0.25 and then Green = 0.25 and then Blue = 0.25, "No_Profile converts nothing");
            CP.Convert (Options.Output, Red, Green, Blue);
            Assert (abs (Red - 0.0508) < 0.003, "Convert:" & Red'Image);
         end;
      end;

      --  Profiles that cannot be used.
      Refused ([1 .. 0 => 0], Invalid_Argument, "empty");
      Refused (Bytes_Of (IB.RGB_Matrix (Fault => IB.Truncated)), Invalid_Argument, "truncated");
      Refused (Bytes_Of (IB.RGB_Matrix (Fault => IB.No_Signature)), Invalid_Argument, "no signature");
      Refused (Bytes_Of (IB.Gray), Unsupported_Feature, "a gray profile");
      Refused (Bytes_Of (IB.CMYK_Lut16), Unsupported_Feature, "a CMYK profile");
      Refused (Bytes_Of (IB.RGB_Matrix (Fault => IB.Device_Link)), Unsupported_Feature, "a device link");
      declare
         type Big_Access is access Byte_Array;
         procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Big_Access);
         Big : Big_Access := new Byte_Array'(1 .. 16 * 1_048_576 + 1 => 0);
      begin
         Refused (Big.all, Resource_Limit_Exceeded, "above 16 MiB");
         Free (Big);
      end;
   end Output_Profiles;

   ------------------------------------------------------------------
   --  P11-02 functions, shadings and patterns

   --  A 100 x 1 page painted by an axial DeviceGray shading with Function.
   function Ramp (Func : String; Coords : String := "[0 0 100 0]"; Extend : String := ""; Objects : Extra_List :=
                    No_Extra) return Byte_Array
   is (File ("/Sh sh", 100, 1, "/Shading << /Sh << /ShadingType 2 /ColorSpace /DeviceGray /Coords " & Coords
             & " " & Extend & " /Function " & Func & " >> >>", Objects));

   Linear : constant String := "<< /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 1 >>";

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

   ------------------------------------------------------------------
   --  P11-02 function-based and mesh shadings (SPECIFICATION D29)

   --  Mesh data, packed high-order bits first.
   type Bit_Writer is record
      Text  : Unbounded_String;
      Acc   : Natural := 0;
      Count : Natural := 0;
   end record;

   procedure Put (W : in out Bit_Writer; Value : Natural; Bits : Positive) is
   begin
      for B in reverse 0 .. Bits - 1 loop
         W.Acc := W.Acc * 2 + (Value / 2 ** B) mod 2;
         W.Count := W.Count + 1;
         if W.Count = 8 then
            Append (W.Text, Character'Val (W.Acc));
            W.Acc := 0;
            W.Count := 0;
         end if;
      end loop;
   end Put;

   procedure Align (W : in out Bit_Writer) is
   begin
      while W.Count /= 0 loop
         Put (W, 0, 1);
      end loop;
   end Align;

   function Data (W : Bit_Writer) return String is
      Copy : Bit_Writer := W;
   begin
      while Copy.Count /= 0 loop
         Put (Copy, 0, 1);
      end loop;
      return To_String (Copy.Text);
   end Data;

   type Real_List is array (Positive range <>) of Long_Float;

   No_Flag : constant Integer := -1;

   --  A vertex of 8-bit flag (unless No_Flag), 16-bit coordinates decoded
   --  over [0 200] and 8-bit values over [0 1].
   procedure Vertex (W : in out Bit_Writer; Flag : Integer; X, Y : Long_Float; Values : Real_List) is
   begin
      if Flag /= No_Flag then
         Put (W, Flag, 8);
      end if;
      Put (W, Natural (Long_Float'Rounding (X / 200.0 * 65_535.0)), 16);
      Put (W, Natural (Long_Float'Rounding (Y / 200.0 * 65_535.0)), 16);
      for V of Values loop
         Put (W, Natural (Long_Float'Rounding (V * 255.0)), 8);
      end loop;
   end Vertex;

   function Mesh_Page (Dict, Mesh : String; Content : String := "/Sh sh"; Resources : String := "") return Byte_Array
   is (File (Content, 200, 200, (if Resources = "" then "/Shading << /Sh 5 0 R >>" else Resources),
             [Str (Dict, Mesh)]));

   RGB_Mesh  : constant String :=
     " /ColorSpace /DeviceRGB /BitsPerCoordinate 16 /BitsPerComponent 8 /Decode [0 200 0 200 0 1 0 1 0 1]";
   T_Mesh    : constant String := " /BitsPerCoordinate 16 /BitsPerComponent 8 /Decode [0 200 0 200 0 1]";
   Red_Blue  : constant String := " /Function << /FunctionType 2 /Domain [0 1] /C0 [1 0 0] /C1 [0 0 1] /N 1 >>";

   --  Type 4 with edge flags 0, 1 and 2.
   function Gouraud return String is
      W : Bit_Writer;
   begin
      Vertex (W, 0, 10.0, 10.0, [1.0, 0.0, 0.0]);
      Vertex (W, 0, 190.0, 10.0, [0.0, 1.0, 0.0]);
      Vertex (W, 0, 100.0, 100.0, [0.0, 0.0, 1.0]);
      Vertex (W, 1, 190.0, 190.0, [1.0, 1.0, 0.0]);   --  (vb, vc, new)
      Vertex (W, 2, 100.0, 190.0, [0.0, 1.0, 1.0]);   --  (va, vc, new)
      return Data (W);
   end Gouraud;

   --  Type 6: a curved patch, then patches sharing edges (flags 2 and 1).
   function Coons return String is
      W : Bit_Writer;
      type Pair is array (1 .. 2) of Long_Float;
      type Pairs is array (Positive range <>) of Pair;

      procedure Patch (Flag : Natural; Points : Pairs; Colours : Real_List) is
      begin
         Put (W, Flag, 8);
         for P of Points loop
            Vertex (W, No_Flag, P (1), P (2), []);
         end loop;
         for C of Colours loop
            Put (W, Natural (C * 255.0), 8);
         end loop;
      end Patch;
   begin
      Patch (0, [[20.0, 20.0], [10.0, 50.0], [30.0, 80.0], [20.0, 100.0], [50.0, 110.0], [70.0, 90.0],
                 [100.0, 100.0], [110.0, 70.0], [90.0, 40.0], [100.0, 20.0], [70.0, 30.0], [50.0, 10.0]],
             [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 0.0]);
      Patch (2, [[130.0, 90.0], [150.0, 100.0], [180.0, 100.0], [190.0, 70.0], [170.0, 40.0], [190.0, 20.0],
                 [160.0, 10.0], [130.0, 25.0]], [1.0, 0.0, 1.0, 0.0, 1.0, 1.0]);
      Patch (1, [[170.0, 140.0], [190.0, 170.0], [160.0, 190.0], [130.0, 180.0], [110.0, 190.0], [80.0, 170.0],
                 [90.0, 140.0], [100.0, 120.0]], [1.0, 1.0, 1.0, 0.0, 0.0, 0.0]);
      return Data (W);
   end Coons;

   Coons_Dict : constant String := "/ShadingType 6 /BitsPerFlag 8" & RGB_Mesh;

   procedure Mesh_Shadings (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : R.Surface;
   begin
      --  Expected values are MuPDF 1.23.10's at interior pixels where Poppler 24.02
      --  agrees within 4 (pdflib within 2 of both).
      Draw (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & RGB_Mesh, Gouraud), S, "free-form");
      Check_Pixel (S, 130, 179, 69, 154, 31, 3, "type 4 first triangle");
      Check_Pixel (S, 120, 99, 30, 57, 197, 3, "type 4 flag 1 triangle");
      Check_Pixel (S, 170, 29, 173, 255, 54, 3, "type 4 flag 2 triangle");
      Check_Pixel (S, 60, 9, 255, 255, 255, 0, "type 4 outside the mesh");
      declare
         W : Bit_Writer;
      begin
         Vertex (W, 0, 20.0, 20.0, [0.0]);
         Vertex (W, 0, 180.0, 40.0, [1.0]);
         Vertex (W, 0, 60.0, 180.0, [0.5]);
         Draw (Mesh_Page ("/ShadingType 4 /ColorSpace /DeviceRGB /BitsPerFlag 8" & T_Mesh & Red_Blue, Data (W)), S,
               "free-form with Function");
         Check_Pixel (S, 152, 143, 35, 0, 219, 3, "type 4 t through the Function");
         Check_Pixel (S, 65, 143, 169, 0, 85, 3, "type 4 t through the Function, second point");
      end;
      --  Records that are not whole bytes: each vertex starts at a byte boundary (26 bits
      --  used of 32), as Poppler reads it; expected values are Poppler's (SPECIFICATION D29).
      declare
         W : Bit_Writer;
         type Row is array (1 .. 4) of Natural;
         Vertices : constant array (1 .. 4) of Row := [[0, 10, 10, 0], [0, 90, 10, 128], [0, 50, 90, 255],
                                                       [1, 90, 90, 60]];
      begin
         for V of Vertices loop
            Put (W, V (1), 2);
            Put (W, V (2), 8);
            Put (W, V (3), 8);
            Put (W, V (4), 8);
            Align (W);
         end loop;
         Draw (File ("/Sh sh", 100, 100, "/Shading << /Sh 5 0 R >>",
                     [Str ("/ShadingType 4 /ColorSpace /DeviceGray /BitsPerCoordinate 8 /BitsPerComponent 8"
                           & " /BitsPerFlag 2 /Decode [0 255 0 255 0 1]", Data (W))]), S, "byte boundaries");
         Check_Grey (S, 50, 50, 159, 2, "aligned vertices, first triangle");
         Check_Grey (S, 30, 80, 56, 2, "aligned vertices, first triangle low");
         Check_Grey (S, 80, 20, 114, 2, "aligned vertices, flag 1 triangle");
      end;
      --  Indexed vertex colours are looked up, then interpolated (as pdf.js does; Poppler
      --  interpolates the index, SPECIFICATION D29).
      declare
         W : Bit_Writer;
      begin
         Put (W, 0, 8);
         Vertex (W, No_Flag, 10.0, 10.0, []);
         Put (W, 0, 8);
         Put (W, 0, 8);
         Vertex (W, No_Flag, 190.0, 30.0, []);
         Put (W, 1, 8);
         Put (W, 0, 8);
         Vertex (W, No_Flag, 80.0, 190.0, []);
         Put (W, 2, 8);
         Draw (Mesh_Page ("/ShadingType 4 /ColorSpace [/Indexed /DeviceRGB 2 <FF0000 00FF00 0000FF>]"
                          & " /BitsPerCoordinate 16 /BitsPerComponent 8 /BitsPerFlag 8 /Decode [0 200 0 200 0 255]",
                          Data (W)), S, "indexed");
         Check_Pixel (S, 30, 180, 219, 25, 11, 3, "Indexed colours interpolated after lookup");
         Check_Pixel (S, 100, 120, 73, 94, 88, 3, "Indexed interior");
      end;
      --  Type 5 lattices: three rows of four vertices, the middle row shifted.
      declare
         W : Bit_Writer;
      begin
         for Row in 0 .. 2 loop
            for Column in 0 .. 3 loop
               Vertex (W, No_Flag, 10.0 + Long_Float (Column) * 60.0 + (if Row = 1 then 10.0 else 0.0),
                       10.0 + Long_Float (Row) * 90.0, [Long_Float ((Row * 4 + Column) mod 5) / 4.0]);
            end loop;
         end loop;
         Draw (Mesh_Page ("/ShadingType 5 /ColorSpace /DeviceGray /VerticesPerRow 4" & T_Mesh, Data (W)), S,
               "lattice");
         Check_Grey (S, 65, 143, 72, 3, "type 5 lower row");
         Check_Grey (S, 65, 28, 197, 3, "type 5 upper row");
         Check_Grey (S, 36, 120, 190, 3, "type 5 shifted vertex");
      end;
      declare
         W : Bit_Writer;
      begin
         for Row in 0 .. 1 loop
            for Column in 0 .. 2 loop
               Vertex (W, No_Flag, 10.0 + Long_Float (Column) * 90.0, 10.0 + Long_Float (Row) * 180.0,
                       [Long_Float (Column + Row) / 3.0]);
            end loop;
         end loop;
         Draw (Mesh_Page ("/ShadingType 5 /ColorSpace /DeviceRGB /VerticesPerRow 3" & T_Mesh
                          & " /Function << /FunctionType 2 /Domain [0 1] /C0 [0 1 0] /C1 [1 0 1] /N 2 >>",
                          Data (W)), S, "lattice with Function");
         Check_Pixel (S, 94, 166, 31, 223, 31, 3, "type 5 t through the Function");
         Check_Pixel (S, 181, 74, 184, 70, 184, 3, "type 5 t through the Function, second point");
      end;
      --  Type 6 with shared edges; (123, 143) is where both references are 9 off the
      --  exact Coons surface, which pdflib follows (colour of the surface point solved
      --  numerically: 157 140 144).
      Draw (Mesh_Page (Coons_Dict, Coons), S, "coons");
      Check_Pixel (S, 36, 120, 74, 164, 29, 4, "type 6 first patch");
      Check_Pixel (S, 152, 74, 237, 98, 178, 3, "type 6 flag 2 patch");
      Check_Pixel (S, 152, 166, 54, 145, 234, 3, "type 6 flag 1 patch");
      Check_Pixel (S, 123, 143, 157, 140, 144, 2, "type 6 exact surface");
      --  Type 7: a tensor-product patch with its own interior points.
      declare
         W : Bit_Writer;
         type Pair is array (1 .. 2) of Long_Float;
         Points : constant array (1 .. 16) of Pair :=
           [[20.0, 20.0], [60.0, 80.0], [20.0, 130.0], [20.0, 180.0], [80.0, 150.0], [130.0, 190.0],
            [180.0, 180.0], [170.0, 130.0], [150.0, 80.0], [180.0, 20.0], [130.0, 40.0], [80.0, 30.0],
            [100.0, 60.0], [20.0, 100.0], [180.0, 100.0], [100.0, 140.0]];
      begin
         Put (W, 0, 8);
         for P of Points loop
            Vertex (W, No_Flag, P (1), P (2), []);
         end loop;
         for C of Real_List'[1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0] loop
            Put (W, Natural (C * 255.0), 8);
         end loop;
         Draw (Mesh_Page ("/ShadingType 7 /BitsPerFlag 8" & RGB_Mesh, Data (W)), S, "tensor");
         Check_Pixel (S, 123, 28, 6, 97, 159, 3, "type 7 upper part");
         Check_Pixel (S, 94, 143, 213, 118, 112, 3, "type 7 lower part");
         Check_Pixel (S, 36, 97, 127, 127, 4, 3, "type 7 left part");
      end;
      --  Type 1: a 2 x 2 sampled RGB function over the Domain mapped by Matrix.
      declare
         Function_Based : constant Byte_Array :=
           File ("/Sh sh", 200, 200, "/Shading << /Sh << /ShadingType 1 /ColorSpace /DeviceRGB /Domain [0 1 0 1]"
                 & " /Matrix [150 0 30 150 10 20] /Function 5 0 R >> >>",
                 [Str ("/FunctionType 0 /Domain [0 1 0 1] /Range [0 1 0 1 0 1] /Size [2 2] /BitsPerSample 8",
                       Character'Val (0) & Character'Val (0) & Character'Val (0) & Character'Val (255)
                       & Character'Val (0) & Character'Val (0) & Character'Val (0) & Character'Val (255)
                       & Character'Val (0) & Character'Val (255) & Character'Val (255) & Character'Val (255))]);
      begin
         Draw (Function_Based, S, "function-based");
         Check_Pixel (S, 65, 120, 73, 102, 29, 3, "type 1 interior");
         Check_Pixel (S, 123, 143, 180, 62, 44, 3, "type 1 second point");
         Check_Pixel (S, 5, 194, 255, 255, 255, 0, "type 1 paints nothing outside its Domain");
      end;
      --  A mesh shading pattern fills the path, with Background where the mesh is not.
      Draw (Mesh_Page (Coons_Dict & " /Background [0.5 0.5 0.5]", Coons, "/Pattern cs /P scn 5 5 190 190 re f",
                       "/Pattern << /P << /PatternType 2 /Shading 5 0 R >> >>"), S, "mesh pattern");
      Check_Pixel (S, 36, 5, 128, 128, 128, 1, "mesh pattern Background");
      Check_Pixel (S, 152, 51, 221, 121, 180, 3, "mesh pattern interior");
      Check_Pixel (S, 2, 2, 255, 255, 255, 0, "outside the filled path");
      --  sh ignores Background and respects the clip and BBox.
      Draw (Mesh_Page (Coons_Dict & " /Background [0.5 0.5 0.5] /BBox [0 0 100 200]", Coons,
                       "0 0 140 200 re W n /Sh sh"), S, "mesh sh clip");
      Check_Pixel (S, 36, 5, 255, 255, 255, 0, "sh ignores Background");
      Check_Pixel (S, 36, 120, 74, 164, 29, 4, "inside clip and BBox");
      Check_Pixel (S, 123, 143, 255, 255, 255, 0, "outside the BBox");
      Check_Pixel (S, 152, 74, 255, 255, 255, 0, "outside the clip");
      --  Later triangles paint over earlier ones.
      declare
         W : Bit_Writer;
      begin
         Vertex (W, 0, 0.0, 0.0, [1.0, 0.0, 0.0]);
         Vertex (W, 0, 200.0, 0.0, [1.0, 0.0, 0.0]);
         Vertex (W, 0, 0.0, 200.0, [1.0, 0.0, 0.0]);
         Vertex (W, 0, 0.0, 0.0, [0.0, 0.0, 1.0]);
         Vertex (W, 0, 100.0, 0.0, [0.0, 0.0, 1.0]);
         Vertex (W, 0, 0.0, 100.0, [0.0, 0.0, 1.0]);
         Draw (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & RGB_Mesh, Data (W)), S, "order");
         Check_Pixel (S, 20, 180, 0, 0, 255, 0, "the later triangle on top");
         Check_Pixel (S, 60, 120, 255, 0, 0, 0, "the earlier triangle elsewhere");
      end;
      --  Antialiased mesh edges: a red rectangle of two triangles from x = 20 to 50.3
      --  and device y = 20.3 to 180. Pixel 50 holds the right edge at 0.3 of its
      --  width, row 20 the top edge at 0.3 of its height: the coverage is the share
      --  of the grid's samples left of (below) the edge; the shared diagonal leaves
      --  no seam at any grid.
      declare
         W : Bit_Writer;
         type Grid_Case is record
            Samples          : R.Antialiasing;
            Right, Top, Both : Natural;   --  green and blue at (50, 100), (30, 20), (50, 20)
         end record;
         Cases : constant array (1 .. 4) of Grid_Case :=
           [(R.Aliased_1x1, 255, 0, 255), (R.Grid_2x2, 128, 128, 191), (R.Grid_4x4, 191, 64, 207),
            (R.Grid_8x8, 191, 64, 207)];
         Seam  : Boolean;
      begin
         Vertex (W, 0, 20.0, 20.0, [1.0, 0.0, 0.0]);
         Vertex (W, 0, 50.3, 20.0, [1.0, 0.0, 0.0]);
         Vertex (W, 0, 50.3, 179.7, [1.0, 0.0, 0.0]);
         Vertex (W, 0, 20.0, 20.0, [1.0, 0.0, 0.0]);
         Vertex (W, 0, 50.3, 179.7, [1.0, 0.0, 0.0]);
         Vertex (W, 0, 20.0, 179.7, [1.0, 0.0, 0.0]);
         for G of Cases loop
            Draw (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & RGB_Mesh, Data (W)), S, "mesh edges " & G.Samples'Image,
                  Options => (R.Default_Options with delta Samples => G.Samples));
            Check_Pixel (S, 50, 100, 255, G.Right, G.Right, 1, "mesh right edge " & G.Samples'Image);
            Check_Pixel (S, 30, 20, 255, G.Top, G.Top, 1, "mesh top edge " & G.Samples'Image);
            Check_Pixel (S, 50, 20, 255, G.Both, G.Both, 1, "mesh corner " & G.Samples'Image);
            Check_Pixel (S, 51, 100, 255, 255, 255, 0, "outside the mesh " & G.Samples'Image);
            Seam := False;
            for Y in 21 .. 179 loop
               for X in 20 .. 49 loop
                  if R.Pixel (S, X, Y) /= (255, 0, 0, 255) then
                     Seam := True;
                  end if;
               end loop;
            end loop;
            Assert (not Seam, "no seam along the shared diagonal " & G.Samples'Image);
         end loop;
         --  A shading pattern blends the edge with its Background (0.25 red over blue).
         Draw (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8 /Background [0 0 1]" & RGB_Mesh, Data (W),
                          "/Pattern cs /P scn 0 0 200 200 re f",
                          "/Pattern << /P << /PatternType 2 /Shading 5 0 R >> >>"),
               S, "mesh edge over Background");
         Check_Pixel (S, 50, 100, 64, 0, 191, 1, "mesh edge over Background");
         Check_Pixel (S, 51, 100, 0, 0, 255, 0, "Background beyond the edge");
         Check_Pixel (S, 35, 100, 255, 0, 0, 0, "mesh inside");
      end;
      --  Type 1: the Domain's parallelogram is antialiased the same way.
      declare
         Red : constant String :=
           Character'Val (255) & Character'Val (0) & Character'Val (0) & Character'Val (255) & Character'Val (0)
           & Character'Val (0) & Character'Val (255) & Character'Val (0) & Character'Val (0) & Character'Val (255)
           & Character'Val (0) & Character'Val (0);
      begin
         Draw (File ("/Sh sh", 200, 200, "/Shading << /Sh << /ShadingType 1 /ColorSpace /DeviceRGB"
                     & " /Matrix [30.3 0 0 159.7 20 20] /Function 5 0 R >> >>",
                     [Str ("/FunctionType 0 /Domain [0 1 0 1] /Range [0 1 0 1 0 1] /Size [2 2] /BitsPerSample 8",
                           Red)]), S, "type 1 edges");
         Check_Pixel (S, 50, 100, 255, 191, 191, 1, "type 1 right edge");
         Check_Pixel (S, 30, 20, 255, 64, 64, 1, "type 1 top edge");
         Check_Pixel (S, 35, 100, 255, 0, 0, 0, "type 1 inside");
         Check_Pixel (S, 51, 100, 255, 255, 255, 0, "type 1 outside");
         Draw (File ("/Pattern cs /P scn 0 0 200 200 re f", 200, 200, "/Pattern << /P << /PatternType 2 /Shading"
                     & " << /ShadingType 1 /ColorSpace /DeviceRGB /Background [0 0 1] /Matrix [30.3 0 0 159.7 20 20]"
                     & " /Function 5 0 R >> >> >>",
                     [Str ("/FunctionType 0 /Domain [0 1 0 1] /Range [0 1 0 1 0 1] /Size [2 2] /BitsPerSample 8",
                           Red)]), S, "type 1 edges over Background");
         Check_Pixel (S, 50, 100, 64, 0, 191, 1, "type 1 edge over Background");
         Check_Pixel (S, 51, 100, 0, 0, 255, 0, "type 1 Background beyond the edge");
         Check_Pixel (S, 35, 100, 255, 0, 0, 0, "type 1 inside over Background");
      end;
      --  Adjacent patch pieces subdivided to different depths leave no holes or
      --  light seams: every pixel mostly surrounded by black is black.
      declare
         W : Bit_Writer;
         type Pair is array (1 .. 2) of Long_Float;
         type Pairs is array (Positive range <>) of Pair;
         Holes : Natural := 0;

         procedure Patch (Flag : Natural; Points : Pairs; Colours : Natural) is
         begin
            Put (W, Flag, 8);
            for P of Points loop
               Vertex (W, No_Flag, P (1), P (2), []);
            end loop;
            for K in 1 .. Colours loop
               Put (W, 0, 8);
            end loop;
         end Patch;
      begin
         Patch (0, [[20.3, 20.6], [10.0, 50.0], [30.0, 80.0], [20.2, 100.7], [50.0, 110.0], [70.0, 90.0],
                    [100.4, 100.1], [110.0, 70.0], [90.0, 40.0], [100.6, 20.3], [70.0, 30.0], [50.0, 10.0]], 12);
         Patch (2, [[130.0, 90.0], [150.0, 100.0], [180.0, 100.0], [190.5, 70.5], [170.0, 40.0], [190.0, 20.0],
                    [160.0, 10.0], [130.0, 25.0]], 6);
         Draw (Mesh_Page (Coons_Dict, Data (W)), S, "black patches");
         for Y in 2 .. 197 loop
            for X in 2 .. 197 loop
               if R.Pixel (S, X, Y).R /= 0 then
                  declare
                     Black : Natural := 0;
                  begin
                     for DY in -2 .. 2 loop
                        for DX in -2 .. 2 loop
                           if R.Pixel (S, X + DX, Y + DY).R = 0 then
                              Black := Black + 1;
                           end if;
                        end loop;
                     end loop;
                     if Black >= 20 then
                        Holes := Holes + 1;
                     end if;
                  end;
               end if;
            end loop;
         end loop;
         Assert (Holes = 0, "patch cracks:" & Holes'Image);
      end;
      --  Folded patches (SPECIFICATION D29): each patch is drawn as a uniform grid
      --  whose cells share their grid points, so a fold leaves no pinholes or crack
      --  lines, at any resolution and sample grid. Coordinates are decoded over
      --  [-400 600] so control points can lie far outside the page.
      declare
         type Pair is array (1 .. 2) of Long_Float;
         type Net is array (0 .. 3, 0 .. 3) of Pair;   --  p (i, j): i along u, j along v
         type Setting is record
            Resolution : Long_Float;
            Samples    : R.Antialiasing;
         end record;
         Wide : constant String :=
           " /ColorSpace /DeviceRGB /BitsPerCoordinate 16 /BitsPerComponent 8"
           & " /Decode [-400 600 -400 600 0 1 0 1 0 1]";
         Settings : constant array (1 .. 7) of Setting :=
           [(72.0, R.Aliased_1x1), (72.0, R.Grid_2x2), (72.0, R.Grid_4x4), (72.0, R.Grid_8x8),
            (150.0, R.Grid_2x2), (150.0, R.Grid_8x8), (300.0, R.Grid_4x4)];
         type Index_Pair is array (1 .. 2) of Natural;
         Boundary_Order : constant array (1 .. 12) of Index_Pair :=
           [[0, 0], [0, 1], [0, 2], [0, 3], [1, 3], [2, 3], [3, 3], [3, 2], [3, 1], [3, 0], [2, 0], [1, 0]];
         Interior_Order : constant array (1 .. 4) of Index_Pair := [[1, 1], [1, 2], [2, 2], [2, 1]];
         type Mesh_Fold is record
            Points : Net;
            Tensor : Boolean;
         end record;

         procedure Point (W : in out Bit_Writer; P : Pair) is
         begin
            Put (W, Natural (Long_Float'Rounding ((P (1) + 400.0) / 1000.0 * 65_535.0)), 16);
            Put (W, Natural (Long_Float'Rounding ((P (2) + 400.0) / 1000.0 * 65_535.0)), 16);
         end Point;

         --  Flag 0, the twelve boundary points in stream order, with Tensor the
         --  four interior ones, then the corner colours (RGB, 0 or 1 each).
         function Patch_Data (P : Net; Tensor : Boolean; Colours : Real_List) return String is
            W : Bit_Writer;
         begin
            Put (W, 0, 8);
            for Index of Boundary_Order loop
               Point (W, P (Index (1), Index (2)));
            end loop;
            if Tensor then
               for Index of Interior_Order loop
                  Point (W, P (Index (1), Index (2)));
               end loop;
            end if;
            for C of Colours loop
               Put (W, Natural (C * 255.0), 8);
            end loop;
            return Data (W);
         end Patch_Data;

         --  Non-black pixels mostly surrounded by black (pinholes, crack lines);
         --  Where names the first.
         function Cracks (S : R.Surface; Where : out Unbounded_String) return Natural is
            Count : Natural := 0;
         begin
            Where := Null_Unbounded_String;
            for Y in 2 .. R.Height (S) - 3 loop
               for X in 2 .. R.Width (S) - 3 loop
                  if R.Pixel (S, X, Y) /= (0, 0, 0, 255) then
                     declare
                        Black : Natural := 0;
                     begin
                        for DY in -2 .. 2 loop
                           for DX in -2 .. 2 loop
                              if R.Pixel (S, X + DX, Y + DY).R = 0 then
                                 Black := Black + 1;
                              end if;
                           end loop;
                        end loop;
                        if Black >= 20 then
                           if Count = 0 then
                              Where := To_Unbounded_String (X'Image & Y'Image & R.Pixel (S, X, Y).R'Image);
                           end if;
                           Count := Count + 1;
                        end if;
                     end;
                  end if;
               end loop;
            end loop;
            return Count;
         end Cracks;

         --  A Coons patch whose left and right edges rise above the top edge and
         --  come back (a flap covered twice, outside the outline's nonzero region),
         --  its top edge curved more than its bottom one, and a tensor patch whose
         --  interior points pull the surface far beyond its boundary.
         Flap : constant Net :=
           [[[20.0, 20.0], [10.0, 60.0], [30.0, 300.0], [20.0, 160.0]],
            [[73.0, 20.0], [0.0, 0.0], [0.0, 0.0], [260.0, 185.0]],
            [[126.0, 20.0], [0.0, 0.0], [0.0, 0.0], [-60.0, 135.0]],
            [[180.0, 20.0], [190.0, 60.0], [170.0, 280.0], [180.0, 160.0]]];
         Pulled : constant Net :=
           [[[20.0, 20.0], [20.0, 70.0], [20.0, 130.0], [20.0, 180.0]],
            [[70.0, 20.0], [420.0, -150.0], [380.0, 330.0], [70.0, 180.0]],
            [[130.0, 20.0], [-250.0, 60.0], [500.0, 190.0], [130.0, 180.0]],
            [[180.0, 20.0], [180.0, 70.0], [180.0, 130.0], [180.0, 180.0]]];
         Black : constant Real_List (1 .. 12) := [others => 0.0];
         Folds : constant array (1 .. 2) of Mesh_Fold := [(Flap, False), (Pulled, True)];
         S     : R.Surface;
      begin
         for Folded of Folds loop
            for Run of Settings loop
               declare
                  Label    : constant String :=
                    (if Folded.Tensor then "folded tensor" else "folded coons") & Run.Resolution'Image
                    & Run.Samples'Image;
                  List     : DL.Display_List;
                  Messages : Diagnostics.Diagnostic_List;
                  Result   : Status;
               begin
                  Build (File ("/Sh sh", 240, 240, "/Shading << /Sh 5 0 R >>",
                               [Str ("/ShadingType" & (if Folded.Tensor then " 7" else " 6") & " /BitsPerFlag 8"
                                     & Wide, Patch_Data (Folded.Points, Folded.Tensor, Black))]),
                         List, Messages, Result);
                  Assert (Result = Success, Label & " build");
                  R.Render (List, Run.Resolution, S, Messages, Result,
                            (R.Default_Options with delta Samples => Run.Samples));
                  Assert (Result = Success, Label & " render");
                  declare
                     Where : Unbounded_String;
                     Found : constant Natural := Cracks (S, Where);
                  begin
                     Assert (Found = 0, Label & " cracks:" & Found'Image & " first at" & To_String (Where));
                  end;
               end;
            end loop;
         end loop;
         --  Where a patch folds, the point with the larger v is painted over the
         --  others, and for equal v the one with the larger u (ISO 32000-2
         --  8.7.4.5.7). First a patch folded in v and sheared (its sheets meet at
         --  different u), red at v = 0 and blue at v = 1; then one folded in u, red
         --  at u = 0 and blue at u = 1. The expected parameter at a pixel centre is
         --  the largest root of the folding cubic (whose curve is the other
         --  coordinate's, solved by bisection), checked where it is stable within
         --  a pixel.
         declare
            type Control is array (0 .. 3) of Long_Float;
            Fold  : constant Control := [20.0, 260.0, -60.0, 180.0];
            Along : constant Control := [20.0, 370.0, 30.0, 380.0];   --  monotone, strongly curved
            Line  : constant Control := [20.0, 73.0 + 1.0 / 3.0, 126.0 + 2.0 / 3.0, 180.0];

            type Root_List is record
               Count : Natural := 0;
               T     : Real_List (1 .. 6) := [others => 0.0];
            end record;
            type Root_Table is array (Integer range <>) of Root_List;

            function Cubic (T : Long_Float) return Long_Float is
              ((1.0 - T) ** 3 * Fold (0) + 3.0 * T * (1.0 - T) ** 2 * Fold (1)
               + 3.0 * T ** 2 * (1.0 - T) * Fold (2) + T ** 3 * Fold (3));

            --  The parameters T in [0, 1] with Cubic (T) = Value, by bisection.
            function Roots (Value : Long_Float) return Root_List is
               Steps : constant := 2_000;
               List  : Root_List;
            begin
               for K in 0 .. Steps - 1 loop
                  declare
                     Low  : Long_Float := Long_Float (K) / Long_Float (Steps);
                     High : Long_Float := Long_Float (K + 1) / Long_Float (Steps);
                  begin
                     if (Cubic (Low) - Value) * (Cubic (High) - Value) <= 0.0 and then List.Count < 6 then
                        for Unused in 1 .. 40 loop
                           declare
                              Middle : constant Long_Float := (Low + High) / 2.0;
                           begin
                              if (Cubic (Low) - Value) * (Cubic (Middle) - Value) <= 0.0 then
                                 High := Middle;
                              else
                                 Low := Middle;
                              end if;
                           end;
                        end loop;
                        List.Count := List.Count + 1;
                        List.T (List.Count) := Low;
                     end if;
                  end;
               end loop;
               return List;
            end Roots;

            --  Folded in v: x = Along (u) + 40 v, y = Fold (v); folded in u:
            --  x = Fold (u), y = Line (v). Pixel centres along the folding axis
            --  are Index + 0.5; the largest root whose other coordinate Other
            --  lies on the patch (Along and Line are monotone), or -1.0.
            procedure Check_Order (Points : Net; Folded_V : Boolean; Label : String) is
               Colours  : constant Real_List :=
                 (if Folded_V then [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0]
                  else [1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0]);
               Wrong    : Natural := 0;
               Checked  : Natural := 0;
            begin
               Draw (File ("/Sh sh", 440, 220, "/Shading << /Sh 5 0 R >>",
                           [Str ("/ShadingType 6 /BitsPerFlag 8" & Wide, Patch_Data (Points, False, Colours))]),
                     S, Label);
               declare
                  Last  : constant Natural := (if Folded_V then R.Height (S) else R.Width (S));
                  Table : Root_Table (-1 .. Last);

                  function Expected (Index : Integer; Other : Long_Float) return Long_Float is
                     Best : Long_Float := -1.0;
                  begin
                     for K in 1 .. Table (Index).Count loop
                        declare
                           T : constant Long_Float := Table (Index).T (K);
                        begin
                           if (if Folded_V then Other - 40.0 * T in Along (0) .. Along (3)
                               else Other in Line (0) .. Line (3))
                           then
                              Best := Long_Float'Max (Best, T);
                           end if;
                        end;
                     end loop;
                     return Best;
                  end Expected;
               begin
                  for Index in Table'Range loop
                     Table (Index) := Roots (if Folded_V then 220.0 - (Long_Float (Index) + 0.5)
                                             else Long_Float (Index) + 0.5);
                  end loop;
                  for Y in 0 .. R.Height (S) - 1 loop
                     for X in 0 .. R.Width (S) - 1 loop
                        declare
                           CX     : constant Long_Float := Long_Float (X) + 0.5;
                           CY     : constant Long_Float := 220.0 - (Long_Float (Y) + 0.5);
                           Axis   : constant Integer := (if Folded_V then Y else X);
                           Other  : constant Long_Float := (if Folded_V then CX else CY);
                           T      : constant Long_Float := Expected (Axis, Other);
                           Stable : Boolean := T >= 0.0;
                        begin
                           for Offset in -1 .. 1 loop
                              Stable := Stable and then abs (Expected (Axis + Offset, Other) - T) < 0.02
                                and then abs (Expected (Axis, Other + Long_Float (Offset)) - T) < 0.02;
                           end loop;
                           if Stable then
                              Checked := Checked + 1;
                              if abs (Integer (R.Pixel (S, X, Y).R) - Integer (Long_Float'Rounding (255.0 * (1.0 - T))))
                                > 6
                                or else abs (Integer (R.Pixel (S, X, Y).B) - Integer (Long_Float'Rounding (255.0 * T)))
                                > 6
                              then
                                 Wrong := Wrong + 1;
                              end if;
                           end if;
                        end;
                     end loop;
                  end loop;
               end;
               Assert (Checked > 5_000, Label & " pixels checked:" & Checked'Image);
               Assert (Wrong = 0, Label & " pixels not showing the largest parameter:" & Wrong'Image);
            end Check_Order;

            Folded_In_V : Net;
            Folded_In_U : Net;
         begin
            for I in 0 .. 3 loop
               for J in 0 .. 3 loop
                  --  A Coons patch with these boundaries is exactly that surface.
                  Folded_In_V (I, J) := [Along (I) + 40.0 * Long_Float (J) / 3.0, Fold (J)];
                  Folded_In_U (I, J) := [Fold (I), Line (J)];
               end loop;
            end loop;
            Check_Order (Folded_In_V, True, "fold in v");
            Check_Order (Folded_In_U, False, "fold in u");
         end;
      end;
      --  Malformed and damaged data.
      declare
         Good   : constant String := Gouraud;
         Cut    : constant String := Good (Good'First .. Good'Last - 3);   --  the last vertex incomplete
         Bad_First : Bit_Writer;
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Expect_Failure (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & RGB_Mesh, Cut), Invalid_Document,
                         Diagnostics.Pattern_Invalid, "truncated mesh, Strict");
         Build (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & RGB_Mesh, Cut), List, Messages, Result,
                Mode => DL.Best_Effort);
         Assert (Result = Incomplete_Rendering, "truncated mesh, Best_Effort: " & Result'Image);
         Assert (Messages.Contains (Diagnostics.Pattern_Invalid), "truncated mesh warning");
         R.Render (List, 72.0, S, Messages, Result);
         Check_Pixel (S, 120, 99, 30, 57, 197, 3, "complete triangles drawn");
         Check_Pixel (S, 120, 19, 255, 255, 255, 0, "the incomplete triangle is not drawn");
         Expect_Failure (Mesh_Page (Coons_Dict, Coons (1 .. 60)), Invalid_Document, Diagnostics.Pattern_Invalid,
                         "truncated patch");
         Vertex (Bad_First, 1, 0.0, 0.0, [0.0, 0.0, 0.0]);
         Expect_Failure (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & RGB_Mesh, Data (Bad_First)), Invalid_Document,
                         Diagnostics.Pattern_Invalid, "first edge flag not 0");
         Expect_Failure (Mesh_Page ("/ShadingType 6 /BitsPerFlag 8" & RGB_Mesh, Data (Bad_First)), Invalid_Document,
                         Diagnostics.Pattern_Invalid, "first patch flag not 0");
         Expect_Failure (Mesh_Page ("/ShadingType 4 /BitsPerFlag 3" & RGB_Mesh, Good), Invalid_Document,
                         Diagnostics.Pattern_Invalid, "BitsPerFlag 3");
         Expect_Failure (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8 /ColorSpace /DeviceRGB /BitsPerCoordinate 7"
                                    & " /BitsPerComponent 8 /Decode [0 200 0 200 0 1 0 1 0 1]", Good),
                         Invalid_Document, Diagnostics.Pattern_Invalid, "BitsPerCoordinate 7");
         Expect_Failure (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8 /ColorSpace /DeviceRGB /BitsPerCoordinate 16"
                                    & " /BitsPerComponent 8 /Decode [0 200 0 200 0 1]", Good),
                         Invalid_Document, Diagnostics.Pattern_Invalid, "short Decode");
         Expect_Failure (Mesh_Page ("/ShadingType 5 /VerticesPerRow 1" & RGB_Mesh, Good), Invalid_Document,
                         Diagnostics.Pattern_Invalid, "VerticesPerRow 1");
         Expect_Failure (Mesh_Page ("/ShadingType 4 /ColorSpace [/Indexed /DeviceRGB 0 <000000>] /BitsPerFlag 8"
                                    & T_Mesh & Red_Blue, Good), Invalid_Document, Diagnostics.Pattern_Invalid,
                         "Indexed with a Function");
         Expect_Failure (File ("/Sh sh", 1, 1, "/Shading << /Sh << /ShadingType 4 /ColorSpace /DeviceGray >> >>"),
                         Invalid_Document, Diagnostics.Pattern_Invalid, "mesh shading without stream");
         Expect_Failure (File ("/Sh sh", 1, 1, "/Shading << /Sh << /ShadingType 1 /ColorSpace /DeviceGray /Function "
                               & Linear & " >> >>"), Invalid_Document, Diagnostics.Function_Invalid,
                         "type 1 with a one-input function");
         Expect_Failure (File ("/Sh sh", 1, 1, "/Shading << /Sh << /ShadingType 1 /ColorSpace /DeviceGray"
                               & " /Matrix [0 0 0 0 0 0] /Function " & Linear & " >> >>"), Invalid_Document,
                         Diagnostics.Pattern_Invalid, "type 1 singular Matrix");
      end;
      --  Tiles equal the whole render (the patch grids do not depend on the tile).
      declare
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build (Mesh_Page (Coons_Dict & " /Background [0.5 0.5 0.5]", Coons, "/Pattern cs /P scn 5 5 190 190 re f",
                           "/Pattern << /P << /PatternType 2 /Shading 5 0 R >> >>"), List, Messages, Result);
         declare
            Device : constant Geometry.Matrix := R.Page_Transform (List, 97.0);
            Whole  : R.Surface;
            Page   : R.Pixel_Rectangle;
            Y      : Natural := 0;
         begin
            R.Page_Region (List, 97.0, Page, Result);
            R.Render_Tile (List, Device, Page, Whole, Messages, Result);
            Assert (Result = Success, "whole mesh render " & Result'Image);
            while Y < Page.Height loop
               declare
                  X : Natural := 0;
                  H : constant Positive := Natural'Min (37, Page.Height - Y);
               begin
                  while X < Page.Width loop
                     declare
                        W    : constant Positive := Natural'Min (41, Page.Width - X);
                        Tile : R.Surface;
                     begin
                        R.Render_Tile (List, Device, (X, Y, W, H), Tile, Messages, Result);
                        Assert (Result = Success, "mesh tile");
                        for TY in 0 .. H - 1 loop
                           for TX in 0 .. W - 1 loop
                              Assert (R.Pixel (Tile, TX, TY) = R.Pixel (Whole, X + TX, Y + TY),
                                      "mesh tile pixel" & Natural'(X + TX)'Image & Natural'(Y + TY)'Image);
                           end loop;
                        end loop;
                     end;
                     X := X + 41;
                  end loop;
               end;
               Y := Y + 37;
            end loop;
         end;
      end;
      --  Shading_Pieces bounds the triangles and patch pieces of a render.
      declare
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
         Tight    : constant Limits.Limit_Profile := (Limits.Default_Profile with delta Shading_Pieces => 2);
      begin
         Build (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & RGB_Mesh, Gouraud), List, Messages, Result,
                Profile => Tight);
         Assert (Result = Success, "pieces build");
         R.Render (List, 72.0, S, Messages, Result);
         Assert (Result = Resource_Limit_Exceeded and then Messages.Contains (Diagnostics.Limit_Exceeded),
                 "three triangles over Shading_Pieces 2: " & Result'Image);
         Build (Mesh_Page (Coons_Dict, Coons), List, Messages, Result,
                Profile => (Limits.Default_Profile with delta Shading_Pieces => 50));
         R.Render (List, 72.0, S, Messages, Result);
         Assert (Result = Resource_Limit_Exceeded, "patch pieces over Shading_Pieces 50: " & Result'Image);
         Build (Mesh_Page (Coons_Dict, Coons), List, Messages, Result,
                Profile => (Limits.Default_Profile with delta Shading_Pieces => 50_000));
         R.Render (List, 72.0, S, Messages, Result);
         Assert (Result = Success, "patch pieces within Shading_Pieces 50 000: " & Result'Image);
         Assert (Limits.Validate ((Limits.Default_Profile with delta Shading_Pieces => 1_000_000_001))
                 = Invalid_Argument, "Shading_Pieces above its maximum");
      end;
   end Mesh_Shadings;

   ------------------------------------------------------------------
   --  P11-03 blend modes, groups and soft masks

   procedure Blend_And_Groups (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : R.Surface;
      --  Independent expected vectors for backdrop (0.8 0.4 0.2) and source
      --  (0.3 0.6 0.9): opaque, source alpha 0.5, and backdrop alpha 0.5
      --  over a transparent page (computed from the ISO 32000-2 formulas).
      type Triple is array (1 .. 3) of Natural;
      type Case_Row is record
         Mode    : Unbounded_String;
         Opaque  : Triple;
         Half    : Triple;
         Partial : Triple;
      end record;
      function Row (Mode : String; O, H, P : Triple) return Case_Row is ((To_Unbounded_String (Mode), O, H, P));
      Rows : constant array (Positive range <>) of Case_Row :=
        [Row ("Normal", [77, 153, 230], [140, 128, 140], [77, 153, 230]),
         Row ("Multiply", [61, 61, 46], [133, 82, 48], [69, 107, 138]),
         Row ("Screen", [219, 194, 235], [212, 148, 143], [148, 173, 232]),
         Row ("Overlay", [184, 122, 92], [194, 112, 71], [130, 138, 161]),
         Row ("Darken", [77, 102, 51], [140, 102, 51], [77, 128, 140]),
         Row ("Lighten", [204, 153, 230], [204, 128, 140], [140, 153, 230]),
         Row ("ColorDodge", [255, 255, 255], [230, 179, 153], [166, 204, 242]),
         Row ("ColorBurn", [85, 0, 28], [145, 51, 40], [81, 77, 129]),
         Row ("HardLight", [122, 133, 214], [163, 117, 133], [99, 143, 222]),
         Row ("SoftLight", [188, 114, 102], [196, 108, 76], [132, 133, 166]),
         Row ("Difference", [128, 51, 179], [166, 77, 115], [102, 102, 204]),
         Row ("Exclusion", [158, 133, 189], [181, 117, 120], [117, 143, 209])];
      Transparent : constant R.Render_Options := (Background => R.Transparent, others => <>);
   begin
      for Item of Rows loop
         declare
            Mode : constant String := To_String (Item.Mode);
            Res  : constant String := "/ExtGState << /B << /BM /" & Mode & " >> /H << /BM /" & Mode
              & " /ca 0.5 >> /Back << /ca 0.5 >> /One << /ca 1 /BM /" & Mode & " >> >>";
         begin
            Draw (File ("0.8 0.4 0.2 rg 0 0 1 1 re f /B gs 0.3 0.6 0.9 rg 0 0 1 1 re f", 1, 1, Res), S, Mode);
            Check_Pixel (S, 0, 0, Item.Opaque (1), Item.Opaque (2), Item.Opaque (3), 1, Mode & " opaque");
            Draw (File ("0.8 0.4 0.2 rg 0 0 1 1 re f /H gs 0.3 0.6 0.9 rg 0 0 1 1 re f", 1, 1, Res), S, Mode);
            Check_Pixel (S, 0, 0, Item.Half (1), Item.Half (2), Item.Half (3), 1, Mode & " source alpha 0.5");
            Draw (File ("/Back gs 0.8 0.4 0.2 rg 0 0 1 1 re f /One gs 0.3 0.6 0.9 rg 0 0 1 1 re f", 1, 1, Res), S,
                  Mode, Transparent);
            Check_Pixel (S, 0, 0, Item.Partial (1), Item.Partial (2), Item.Partial (3), 1, Mode & " backdrop alpha");
            Assert (R.Pixel (S, 0, 0).A = 255, Mode & " result alpha");
            --  Alpha zero leaves the backdrop untouched.
            Draw (File ("0.8 0.4 0.2 rg 0 0 1 1 re f /Z gs 0.3 0.6 0.9 rg 0 0 1 1 re f", 1, 1,
                        "/ExtGState << /Z << /BM /" & Mode & " /ca 0 >> >>"), S, Mode);
            Check_Pixel (S, 0, 0, 204, 102, 51, 0, Mode & " alpha zero");
         end;
      end loop;
      --  An array BM uses its first supported mode.
      Draw (File ("0.8 0.4 0.2 rg 0 0 1 1 re f /B gs 0.3 0.6 0.9 rg 0 0 1 1 re f", 1, 1,
                  "/ExtGState << /B << /BM [/Hue /Multiply] >> >>"), S, "array");
      Check_Pixel (S, 0, 0, 61, 61, 46, 1, "BM array falls back to Multiply");

      --  Groups on a 10 x 10 page over an opaque red backdrop.
      declare
         function Group_Page (Group : String; Content : String; Before : String := "") return Byte_Array is
           (File ("1 0 0 rg 0 0 10 10 re f " & Before & " /Fm Do", 10, 10,
                  "/XObject << /Fm 5 0 R >> /ExtGState << /H << /ca 0.5 >> /M << /BM /Multiply >> >>",
                  [Str ("/Type /XObject /Subtype /Form /BBox [0 0 10 10] /Group << /S /Transparency " & Group
                        & " >> /Resources << /ExtGState << /H << /ca 0.5 >> /M << /BM /Multiply >> >> >>",
                        Content)]));
      begin
         Draw (Group_Page ("/I true", "/M gs 0.5 g 0 0 10 10 re f"), S, "isolated");
         Check_Grey (S, 5, 5, 128, 1, "isolated: Multiply against a transparent backdrop");
         Draw (Group_Page ("/I false", "/M gs 0.5 g 0 0 10 10 re f"), S, "non-isolated");
         Check_Pixel (S, 5, 5, 128, 0, 0, 1, "non-isolated: Multiply against the page");
         Draw (Group_Page ("/I true", "0.5 g 0 0 10 10 re f", "/M gs"), S, "group mode");
         Check_Pixel (S, 5, 5, 128, 0, 0, 1, "group composited with the blend mode at Do");
         Draw (Group_Page ("/I true", "0 g 0 0 10 10 re f", "/H gs"), S, "group alpha");
         Check_Pixel (S, 5, 5, 128, 0, 0, 1, "group composited with the alpha at Do");
         Draw (Group_Page ("/I true", "/H gs 0 g 0 0 6 10 re f 4 0 6 10 re f"), S, "accumulate");
         Check_Pixel (S, 5, 5, 64, 0, 0, 1, "overlap accumulates");
         Check_Pixel (S, 1, 5, 128, 0, 0, 1, "single coat");
         Draw (Group_Page ("/I true /K true", "/H gs 0 g 0 0 6 10 re f 4 0 6 10 re f"), S, "knockout");
         Check_Pixel (S, 5, 5, 128, 0, 0, 1, "knockout: the later object replaces the earlier");
         Draw (Group_Page ("/I false /K true", "/H gs 0 g 0 0 6 10 re f 4 0 6 10 re f"), S, "knockout backdrop");
         Check_Pixel (S, 5, 5, 128, 0, 0, 1, "non-isolated knockout over the group backdrop");
         --  Alpha and mode are reset inside the group.
         Draw (Group_Page ("/I true", "0 g 0 0 10 10 re f", "/M gs"), S, "reset");
         Check_Pixel (S, 5, 5, 0, 0, 0, 1, "inside opaque, then Multiply");
      end;

      --  Soft masks: the mask group paints the left half white, the right black.
      declare
         function Masked (Mask : String; Group_Content : String; BBox : String := "[0 0 10 10]";
                          Content : String := "/SM gs 1 0 0 rg 0 0 10 10 re f") return Byte_Array is
           (File (Content, 10, 10, "/ExtGState << /SM << /SMask << " & Mask & " /G 5 0 R >> >> /None << /SMask"
                  & " /None >> >>",
                  [Str ("/Type /XObject /Subtype /Form /BBox " & BBox & " /Group << /S /Transparency /CS"
                        & " /DeviceGray >> /Resources << /ExtGState << /H << /ca 0.5 >> >> >>", Group_Content)]));
         Halves : constant String := "1 g 0 0 5 10 re f 0 g 5 0 5 10 re f";
      begin
         Draw (Masked ("/S /Luminosity", Halves), S, "luminosity");
         Check_Pixel (S, 2, 5, 255, 0, 0, 0, "luminosity 1 paints");
         Check_Pixel (S, 7, 5, 255, 255, 255, 0, "luminosity 0 masks out");
         Draw (Masked ("/S /Luminosity /TR << /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >>", Halves), S,
               "transfer");
         Check_Pixel (S, 2, 5, 255, 255, 255, 0, "transfer function inverts");
         Check_Pixel (S, 7, 5, 255, 0, 0, 0, "transfer function inverts");
         Draw (Masked ("/S /Luminosity", "1 g 0 0 5 10 re f", "[0 0 5 10]"), S, "bc default");
         Check_Pixel (S, 7, 5, 255, 255, 255, 0, "outside the group: BC black");
         Draw (Masked ("/S /Luminosity /BC [1]", "1 g 0 0 5 10 re f", "[0 0 5 10]"), S, "bc white");
         Check_Pixel (S, 7, 5, 255, 0, 0, 0, "outside the group: BC white");
         Draw (Masked ("/S /Alpha", "/H gs 0 g 0 0 10 10 re f"), S, "alpha mask");
         Check_Pixel (S, 5, 5, 255, 128, 128, 1, "alpha mask 0.5");
         Draw (Masked ("/S /Luminosity", Halves, Content => "q /SM gs Q 1 0 0 rg 0 0 10 10 re f"), S, "restore");
         Check_Pixel (S, 7, 5, 255, 0, 0, 0, "Q restores the mask");
         Draw (Masked ("/S /Luminosity", Halves, Content => "/SM gs /None gs 1 0 0 rg 0 0 10 10 re f"), S, "none");
         Check_Pixel (S, 7, 5, 255, 0, 0, 0, "SMask None");
         Expect_Failure (Masked ("/S /Bogus", Halves), Invalid_Document, Diagnostics.Resource_Invalid,
                         "mask subtype");
         Expect_Failure (Masked ("/S /Luminosity /BC [1 1 1]", Halves), Invalid_Document,
                         Diagnostics.Resource_Invalid, "BC component count");
      end;
   end Blend_And_Groups;

   ------------------------------------------------------------------
   --  P11-04 policies and bounds

   procedure Policies_And_Bounds (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Gs : constant String := "/G gs 0 0 1 1 re f";

      function State (Dict : String) return Byte_Array is
        (File (Gs, 1, 1, "/ExtGState << /G << " & Dict & " >> >>"));
   begin
      --  Visible-output features that are not simulated fail in Strict
      --  and make Best_Effort lists incomplete.
      Expect_Failure (State ("/OP true"), Unsupported_Feature, Diagnostics.Feature_Unsupported, "overprint");
      Expect_Failure (State ("/op true"), Unsupported_Feature, Diagnostics.Feature_Unsupported, "fill overprint");
      Expect_Failure (State ("/BM /Hue"), Unsupported_Feature, Diagnostics.Feature_Unsupported, "nonseparable");
      Expect_Failure (State ("/BM /Unknown"), Unsupported_Feature, Diagnostics.Feature_Unsupported, "unknown mode");
      Expect_Failure (State ("/TR << /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 2 >>"), Unsupported_Feature,
                      Diagnostics.Function_Invalid, "transfer function");
      Expect_Failure (State ("/HT << /HalftoneType 1 >>"), Unsupported_Feature, Diagnostics.Feature_Unsupported,
                      "halftone");
      declare
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build (State ("/OP true"), List, Messages, Result, DL.Best_Effort);
         Assert (Result = Incomplete_Rendering and then not DL.Is_Complete (List), "overprint best effort");
         Assert (Messages.Flags (Diagnostics.Unsupported_Visible_Content), "overprint flag");
      end;
      --  Neutral defaults are accepted.
      declare
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build (State ("/OP false /op false /OPM 1 /HT /Default /BG2 /Default /UCR2 /Default /TR /Identity"
                       & " /TR2 /Default /RI /Perceptual /FL 1 /SM 0.02 /SA true /TK true /AIS false /SMask /None"
                       & " /BM /Compatible"), List, Messages, Result);
         Assert (Result = Success and then DL.Is_Complete (List), "neutral defaults");
      end;
      Expect_Failure (File ("/Fm Do", 1, 1, "/XObject << /Fm 5 0 R >>",
                            [Str ("/Type /XObject /Subtype /Form /BBox [0 0 1 1] /Group << /S /Transparency"
                                  & " /CS [/Lab << /WhitePoint [0.9505 1 1.089] >>] >>", "0 0 1 1 re f")]),
                      Unsupported_Feature, Diagnostics.Colour_Space_Unsupported, "calibrated group space");
      Expect_Failure (State ("/OPM 3"), Invalid_Document, Diagnostics.Resource_Invalid, "OPM domain");
      Expect_Failure (State ("/AIS 1"), Invalid_Document, Diagnostics.Resource_Invalid, "AIS type");
      --  Type 4 in a soft-mask transfer.
      Expect_Failure (File ("/SM gs 0 0 1 1 re f", 1, 1, "/ExtGState << /SM << /SMask << /S /Luminosity /G 5 0 R"
                            & " /TR 6 0 R >> >> >>",
                            [Str ("/Type /XObject /Subtype /Form /BBox [0 0 1 1] /Group << /S /Transparency >>", ""),
                             Str ("/FunctionType 4 /Domain [0 1] /Range [0 1]", "{ }")]),
                      Unsupported_Feature, Diagnostics.Function_Invalid, "Type 4 transfer");
      --  Cycles: a stitching function containing itself, a pattern using
      --  itself, a soft-mask group using its own ExtGState.
      Expect_Failure (Ramp ("5 0 R", Objects => [Obj ("<< /FunctionType 3 /Domain [0 1] /Bounds [] /Encode [0 1]"
                                                   & " /Functions [5 0 R] >>")]),
                      Resource_Limit_Exceeded, Diagnostics.Limit_Exceeded, "cyclic function");
      Expect_Failure (File ("/Pattern cs /P1 scn 0 0 10 10 re f", 10, 10, "/Pattern << /P1 5 0 R >>",
                            [Str ("/PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 5 5] /XStep 5 /YStep 5"
                                  & " /Resources << /Pattern << /P1 5 0 R >> >>", "/Pattern cs /P1 scn 0 0 5 5 re f")]),
                      Invalid_Document, Diagnostics.Object_Cycle, "cyclic pattern");
      Expect_Failure (File ("/SM gs 0 0 1 1 re f", 1, 1, "/ExtGState << /SM << /SMask << /S /Alpha /G 5 0 R >> >> >>",
                            [Str ("/Type /XObject /Subtype /Form /BBox [0 0 1 1] /Group << /S /Transparency >>"
                                  & " /Resources << /ExtGState << /SM << /SMask << /S /Alpha /G 5 0 R >> >> >> >>",
                                  "/SM gs 0 0 1 1 re f")]),
                      Invalid_Document, Diagnostics.Object_Cycle, "cyclic soft mask");
      --  Bounded work: sample tables, tile counts and group depth.
      Expect_Failure (Ramp ("5 0 R", Objects => [Str ("/FunctionType 0 /Domain [0 1] /Range [0 1] /Size [5000000]"
                                                   & " /BitsPerSample 8", "")]),
                      Resource_Limit_Exceeded, Diagnostics.Limit_Exceeded, "sample table limit");
      Expect_Render_Failure
        (File ("/Pattern cs /P1 scn 0 0 40 40 re f", 40, 40, "/Pattern << /P1 5 0 R >>",
               [Str ("/PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 0.01 0.01] /XStep 0.01 /YStep 0.01"
                     & " /Resources << >>", "0 0 0.01 0.01 re f")]),
         Resource_Limit_Exceeded, "tile visits", Limits.Default_Profile);
      declare
         Profile : Limits.Limit_Profile := Limits.Default_Profile;
         Group   : constant String := "/Type /XObject /Subtype /Form /BBox [0 0 1 1] /Group << /S /Transparency >>";
      begin
         Profile.Transparency_Group_Depth := 1;
         Expect_Render_Failure
           (File ("/A Do", 1, 1, "/XObject << /A 5 0 R >>",
                  [Str (Group & " /Resources << /XObject << /B 6 0 R >> >>", "/B Do"), Str (Group, "0 0 1 1 re f")]),
            Resource_Limit_Exceeded, "group depth", Profile);
      end;
   end Policies_And_Bounds;

   ------------------------------------------------------------------
   --  P11-05 combined features, whole page against tiles

   procedure Combined (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Content : constant String :=
        "q 5 5 70 70 re W n /Sh sh Q"
        & " q /SM gs /Pattern cs /P1 scn 10 10 60 30 re f Q"
        & " q 0.6 0 0 0.6 20 40 cm /Fm Do Q"
        & " q 1 1 0 rg 30 0 0 30 50 50 cm /Mk Do Q"
        & " q /Mul gs 0 0 1 rg 40 20 30 50 re f Q";
      Resources : constant String :=
        "/Shading << /Sh << /ShadingType 3 /ColorSpace /DeviceRGB /Coords [40 40 0 40 40 40] /Extend [false true]"
        & " /Function << /FunctionType 2 /Domain [0 1] /C0 [1 1 1] /C1 [0 0.5 0] /N 1 >> >> >>"
        & " /Pattern << /P1 5 0 R >> /XObject << /Fm 6 0 R /Mk 7 0 R >>"
        & " /ExtGState << /SM << /SMask << /S /Luminosity /G 8 0 R >> >> /Mul << /BM /Multiply /ca 0.7 >> >>";
      Data : constant Byte_Array :=
        File (Content, 80, 80, Resources,
              [Str ("/PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 8 8] /XStep 8 /YStep 8 /Resources << >>",
                    "1 0 0 rg 0 0 4 4 re f 0 0 1 rg 4 4 4 4 re f"),
               Str ("/Type /XObject /Subtype /Form /BBox [0 0 50 50] /Group << /S /Transparency /K true"
                    & " /CS /DeviceCMYK >>"
                    & " /Resources << /ExtGState << /H << /ca 0.5 >> >> >>",
                    "/H gs 0 g 0 0 30 30 re f 20 20 30 30 re f"),
               Str ("/Type /XObject /Subtype /Image /Width 8 /Height 1 /ImageMask true", [1 => Character'Val (16#A5#)]),
               Str ("/Type /XObject /Subtype /Form /BBox [0 0 80 80] /Group << /S /Transparency /CS /DeviceGray >>"
                    & " /Resources << /Shading << /G << /ShadingType 2 /ColorSpace /DeviceGray /Coords [0 0 80 0]"
                    & " /Function << /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 1 >> >> >> >>", "/G sh")]);
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Data, List, Messages, Result);
      Assert (Result = Success and then DL.Is_Complete (List), "combined build " & Result'Image);
      for Samples in R.Antialiasing loop
         declare
            Device : constant Geometry.Matrix := R.Page_Transform (List, 97.0);
            Whole  : R.Surface;
            Page   : R.Pixel_Rectangle;
            Opts   : constant R.Render_Options := (Samples => Samples, others => <>);
            Y      : Natural := 0;
         begin
            R.Page_Region (List, 97.0, Page, Result);
            R.Render_Tile (List, Device, Page, Whole, Messages, Result, Opts);
            Assert (Result = Success, "whole " & Result'Image);
            while Y < Page.Height loop
               declare
                  X : Natural := 0;
                  H : constant Positive := Natural'Min (19, Page.Height - Y);
               begin
                  while X < Page.Width loop
                     declare
                        W    : constant Positive := Natural'Min (23, Page.Width - X);
                        Tile : R.Surface;
                     begin
                        R.Render_Tile (List, Device, (X, Y, W, H), Tile, Messages, Result, Opts);
                        Assert (Result = Success, "tile");
                        for TY in 0 .. H - 1 loop
                           for TX in 0 .. W - 1 loop
                              Assert (R.Pixel (Tile, TX, TY) = R.Pixel (Whole, X + TX, Y + TY),
                                      "tile pixel" & Natural'(X + TX)'Image & Natural'(Y + TY)'Image
                                      & " samples " & Samples'Image);
                           end loop;
                        end loop;
                     end;
                     X := X + 23;
                  end loop;
               end;
               Y := Y + 19;
            end loop;
         end;
      end loop;
      --  A CMYK group blends in RGB: flagged approximate.
      Assert (Flags_Of (Data) (Diagnostics.Approximate_Colour), "approximation flag for a non-RGB group space");
      --  Some content of each feature is visible.
      declare
         S : R.Surface;
      begin
         R.Render (List, 72.0, S, Messages, Result);
         Assert (Result = Success, "render");
         Assert (R.Pixel (S, 1, 1) = (255, 255, 255, 255), "outside the shading clip");
         Assert (R.Pixel (S, 40, 40) /= (255, 255, 255, 255), "radial centre painted");
      end;
   end Combined;

   --  P11-02 shading dictionaries and meshes at their edges: malformed and
   --  unresolvable entries, damaged mesh data (Strict fails, Best_Effort keeps
   --  the complete pieces), degenerate axes and radii, singular spaces, meshes
   --  off the page, degenerate triangles and edges through sample centres.
   procedure Shading_Edges (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S      : R.Surface;
      Grey_F : constant String := "<< /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 1 >>";
      RGB_F  : constant String := "<< /FunctionType 2 /Domain [0 1] /C0 [1 0 0] /C1 [0 0 1] /N 1 >>";
      Broken : constant Extra := Obj ("<< /Broken");

      function Page (Shading : String; Content : String := "/Sh sh") return Byte_Array is
        (File (Content, 20, 20, "/Shading << /Sh 5 0 R >> /Pattern << /P << /PatternType 2 /Shading 5 0 R >> >>",
               [Obj (Shading), Broken]));

      function Axial (Extra_Entries : String) return String is
        ("<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 20 0] /Function " & RGB_F & " " & Extra_Entries
         & " >>");

      procedure Invalid (Data : Byte_Array; Id : Diagnostics.Code; Label : String) is
      begin
         Expect_Failure (Data, Invalid_Document, Id, Label);
      end Invalid;

      Mal : constant Diagnostics.Code := Diagnostics.Object_Malformed;
      Pat : constant Diagnostics.Code := Diagnostics.Pattern_Invalid;

      --  Mesh streams whose data ends inside a vertex or patch, or between them.
      function Mesh (Kind : Positive; Data : String; Extra_Entries : String := "") return Byte_Array is
        (File ("/Sh sh", 200, 200, "/Shading << /Sh 5 0 R >>",
               [Str ("/ShadingType" & Kind'Image & Extra_Entries
                     & (if Kind = 5 then " /VerticesPerRow 2" else " /BitsPerFlag 8") & RGB_Mesh, Data)]));

      procedure Damaged (Data : Byte_Array; Label : String) is
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Expect_Failure (Data, Invalid_Document, Pat, Label);
         Build (Data, List, Messages, Result, DL.Best_Effort);
         Assert (Result = Incomplete_Rendering and then Messages.Contains (Pat), Label & " Best_Effort: "
                 & Result'Image);
      end Damaged;

      W1, W2, W3, W4, W5, W6 : Bit_Writer;
   begin
      Invalid (Page ("<< /ShadingType 6 0 R /ColorSpace /DeviceRGB >>"), Mal, "ShadingType unresolvable");
      Invalid (Page ("<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords 6 0 R /Function " & RGB_F & " >>"), Mal,
               "Coords unresolvable");
      Invalid (Page ("<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 /x 0] /Function " & RGB_F & " >>"), Pat,
               "Coords with a name");
      Invalid (Page ("<< /ShadingType 2 /ColorSpace 6 0 R /Coords [0 0 1 0] /Function " & RGB_F & " >>"), Mal,
               "ColorSpace unresolvable");
      Invalid (Page ("<< /ShadingType 3 /ColorSpace /DeviceRGB /Coords [0 0 -1 0 0 5] /Function " & RGB_F & " >>"),
               Pat, "negative radius");
      Invalid (Page (Axial ("/Extend 6 0 R")), Mal, "Extend unresolvable");
      Invalid (Page (Axial ("/BBox [0 0 1]")), Pat, "BBox of three numbers");
      Invalid (Page (Axial ("/Background [1]")), Pat, "Background of one component in RGB");
      Invalid (Page ("<< /ShadingType 1 /ColorSpace /DeviceRGB /Domain [1 0 0 1] /Function " & RGB_F & " >>"), Pat,
               "Domain decreasing");
      Invalid (Page ("<< /ShadingType 1 /ColorSpace /DeviceRGB /Matrix [1 0 0] /Function " & RGB_F & " >>"), Pat,
               "Matrix of three numbers");
      Invalid (Page ("<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 1 0] /Function [" & Grey_F
                     & " 6 0 R " & Grey_F & "] >>"), Mal, "Function array with an unresolvable member");
      Invalid (Page ("<< /ShadingType 4 /ColorSpace /DeviceRGB /BitsPerCoordinate 8 /BitsPerComponent 8"
                     & " /BitsPerFlag 8 /Decode [0 1 0 1 0 1 0 1 0 1] >>"), Pat, "mesh shading not a stream");
      Invalid (File ("/Sh sh", 20, 20, "/Shading << /Sh 5 0 R >>",
                     [Str ("/ShadingType 4 /ColorSpace /DeviceRGB /BitsPerCoordinate 6 0 R /BitsPerComponent 8"
                           & " /BitsPerFlag 8 /Decode [0 1 0 1 0 1 0 1 0 1]", ""), Broken]),
               Mal, "BitsPerCoordinate unresolvable");
      Invalid (Page ("<< /PatternType 2 >>", "/Pattern cs /P scn 0 0 1 1 re f"), Pat, "pattern without Shading");
      Expect_Failure (File ("/Pattern cs /P scn 0 0 1 1 re f", 20, 20,
                            "/Pattern << /P << /PatternType 2 /Shading 5 0 R >> >>", [Broken]),
                      Invalid_Document, Mal, "pattern Shading unresolvable");
      Expect_Failure (File ("/Sh sh", 200, 200, "/Shading << /Sh 5 0 R >>",
                            [Str ("/ShadingType 4 /BitsPerFlag 8 /Filter /FlateDecode" & RGB_Mesh, "garbage")]),
                      Invalid_Document, Diagnostics.Filter_Data_Corrupt, "undecodable mesh");
      --  Damaged mesh data.
      Put (W1, 0, 8);
      Put (W1, 100, 16);
      Damaged (Mesh (4, Data (W1)), "type 4 vertex cut inside its coordinates");
      Vertex (W2, 0, 10.0, 10.0, [1.0, 0.0, 0.0]);
      Damaged (Mesh (4, Data (W2)), "type 4 triangle of one vertex");
      Vertex (W3, No_Flag, 10.0, 10.0, [1.0, 0.0, 0.0]);
      Damaged (Mesh (5, Data (W3)), "type 5 row of one vertex");
      Put (W4, 100, 16);
      Damaged (Mesh (5, Data (W4)), "type 5 vertex cut inside its coordinates");
      Put (W5, 0, 8);
      for K in 1 .. 3 loop
         Vertex (W5, No_Flag, 10.0 * Long_Float (K), 10.0, []);
      end loop;
      Damaged (Mesh (6, Data (W5)), "type 6 patch of three points");
      Put (W6, 0, 8);
      for K in 1 .. 14 loop
         Vertex (W6, No_Flag, 10.0 * Long_Float (K), 10.0, []);
      end loop;
      Damaged (Mesh (7, Data (W6)), "type 7 patch cut inside its interior points");
      --  Truncated Flate mesh data: Best_Effort keeps the decoded triangles.
      declare
         Packed   : constant String := Seeds.Flate (Gouraud);
         Cut      : constant Byte_Array :=
           File ("/Sh sh", 200, 200, "/Shading << /Sh 5 0 R >>",
                 [Str ("/ShadingType 4 /BitsPerFlag 8 /Filter /FlateDecode" & RGB_Mesh,
                       Packed (Packed'First .. Packed'Last - 8))]);
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build (Cut, List, Messages, Result, DL.Best_Effort);
         Assert (Result = Incomplete_Rendering and then Messages.Contains (Diagnostics.Stream_Truncated_Kept),
                 "truncated mesh data kept: " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
      end;
      --  An Indexed mesh's Background is an index; of the wrong length it is invalid.
      declare
         Indexed : constant String := "/ShadingType 4 /ColorSpace [/Indexed /DeviceRGB 1 <FF0000 0000FF>]"
           & " /BitsPerCoordinate 16 /BitsPerComponent 8 /BitsPerFlag 8 /Decode [0 200 0 200 0 1]";
         Small : Bit_Writer;
      begin
         Vertex (Small, 0, 0.0, 0.0, [0.0]);
         Vertex (Small, 0, 10.0, 0.0, [0.0]);
         Vertex (Small, 0, 0.0, 10.0, [0.0]);
         Draw (Mesh_Page (Indexed & " /Background [1]", Data (Small), "/Pattern cs /P scn 0 0 200 200 re f",
                          "/Pattern << /P << /PatternType 2 /Shading 5 0 R >> >>"), S, "indexed Background");
         Check_Pixel (S, 100, 100, 0, 0, 255, 0, "Background entry 1 of the Indexed space");
         Expect_Failure (Mesh_Page (Indexed & " /Background [0 1]", Data (Small)), Invalid_Document, Pat,
                         "Indexed Background of two numbers");
      end;
      --  Degenerate geometry paints nothing; a radial pair whose quadratic is linear paints.
      Draw (Page ("<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords [5 5 5 5] /Extend [true true] /Function "
                  & RGB_F & " >>"), S, "degenerate axis");
      Check_Pixel (S, 10, 10, 255, 255, 255, 0, "a degenerate axis paints nothing");
      Draw (Page ("<< /ShadingType 3 /ColorSpace /DeviceRGB /Coords [0 10 0 10 10 10] /Function " & RGB_F
                  & " /Extend [true true] >>"), S, "linear radial");
      Check_Pixel (S, 15, 10, 57, 0, 198, 8, "touching circles: the linear root");
      declare
         Content : constant String := "1 0 0 0 0 0 cm /Sh sh";
      begin
         Draw (Page (Axial (""), Content), S, "singular axial");
         Check_Pixel (S, 10, 10, 255, 255, 255, 0, "a singular space paints no axial shading");
         Draw (File (Content, 20, 20, "/Shading << /Sh << /ShadingType 1 /ColorSpace /DeviceRGB /Function 5 0 R >> >>",
                     [Str ("/FunctionType 0 /Domain [0 1 0 1] /Range [0 1 0 1 0 1] /Size [2 2] /BitsPerSample 8",
                           [for K in 1 .. 12 => Character'Val (if K mod 3 = 1 then 255 else 0)])]), S,
               "singular function-based");
         Check_Pixel (S, 10, 10, 255, 255, 255, 0, "a singular space paints no function-based shading");
         Draw (Mesh_Page (Coons_Dict & " /BBox [0 0 200 200]", Coons, Content), S, "singular mesh");
         Check_Pixel (S, 36, 120, 255, 255, 255, 0, "a singular space paints no mesh");
      end;
      Draw (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & RGB_Mesh, Gouraud, "1 0 0 1 1000 1000 cm /Sh sh"), S,
            "mesh off the page");
      Check_Pixel (S, 130, 179, 255, 255, 255, 0, "a mesh off the page paints nothing");
      --  A zero-area triangle paints nothing; an edge through sample centres is exact.
      declare
         W : Bit_Writer;
         Half : constant String :=
           " /ColorSpace /DeviceRGB /BitsPerCoordinate 8 /BitsPerComponent 8 /Decode [0 127.5 0 127.5 0 1 0 1 0 1]";
         procedure Half_Vertex (X2, Y2 : Natural) is
         begin
            Put (W, 0, 8);
            Put (W, X2, 8);
            Put (W, Y2, 8);
            Put (W, 255, 8);
            Put (W, 0, 8);
            Put (W, 0, 8);
         end Half_Vertex;
      begin
         Half_Vertex (20, 20);
         Half_Vertex (100, 100);
         Half_Vertex (180, 180);
         Half_Vertex (20, 199);   --  y 99.5: device row 100's centre
         Half_Vertex (180, 199);
         Half_Vertex (100, 250);
         Draw (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & Half, Data (W)), S, "degenerate and exact edges");
         Check_Pixel (S, 50, 150, 255, 255, 255, 0, "a zero-area triangle paints nothing");
         Check_Pixel (S, 50, 99, 255, 0, 0, 0, "inside above the horizontal edge");
         Check_Pixel (S, 50, 101, 255, 255, 255, 0, "below the horizontal edge");
      end;
   end Shading_Edges;

   --  P11-03 separable blend modes at their clamps (ColorDodge of a black
   --  backdrop or white source, ColorBurn of a white backdrop or black source,
   --  Exclusion), one soft mask shared by two fills, a non-isolated group
   --  nested in another group.
   procedure Blend_Extremes (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : R.Surface;
      Group : constant String := "/Type /XObject /Subtype /Form /BBox [0 0 50 10] /Group << /S /Transparency >>";
   begin
      Draw (File ("q 0 g 0 0 10 10 re f /Dodge gs 0.5 g 0 0 10 10 re f Q"
                  & " q 0.5 g 10 0 10 10 re f /Dodge gs 1 g 10 0 10 10 re f Q"
                  & " q /Burn gs 0.5 g 20 0 10 10 re f Q"
                  & " q 0.5 g 30 0 10 10 re f /Burn gs 0 g 30 0 10 10 re f Q"
                  & " q 0.2 g 40 0 10 10 re f /Excl gs 0.6 g 40 0 10 10 re f Q", 50, 10,
                  "/ExtGState << /Dodge << /BM /ColorDodge >> /Burn << /BM /ColorBurn >>"
                  & " /Excl << /BM /Exclusion >> >>"),
            S, "blend clamps");
      Check_Grey (S, 5, 5, 0, 0, "ColorDodge of a black backdrop");
      Check_Grey (S, 15, 5, 255, 0, "ColorDodge of a white source");
      Check_Grey (S, 25, 5, 255, 0, "ColorBurn of a white backdrop");
      Check_Grey (S, 35, 5, 0, 0, "ColorBurn of a black source");
      Check_Grey (S, 45, 5, 143, 1, "Exclusion: 0.2 + 0.6 - 2 * 0.12");
      --  One soft mask, two fills: the second reuses the evaluated mask.
      Draw (File ("/SM gs 1 0 0 rg 0 0 10 10 re f 0 0 1 rg 20 0 10 10 re f", 50, 10,
                  "/ExtGState << /SM << /SMask << /S /Luminosity /G 5 0 R >> >> >>",
                  [Str (Group, "0.5 g 0 0 50 10 re f")]), S, "shared mask");
      Check_Pixel (S, 5, 5, 255, 128, 128, 2, "first fill through the mask");
      Check_Pixel (S, 25, 5, 128, 128, 255, 2, "second fill through the same mask");
      --  A non-isolated group inside a group starts from the enclosing group.
      Draw (File ("0 1 0 rg 0 0 50 10 re f /G1 Do", 50, 10, "/XObject << /G1 5 0 R >>",
                  [Str (Group & " /Resources << /XObject << /G2 6 0 R >> >>", "/G2 Do"),
                   Str (Group & " /Resources << /ExtGState << /M << /BM /Multiply >> >> >>",
                        "/M gs 1 0 0 rg 0 0 10 10 re f")]), S, "nested groups");
      Check_Pixel (S, 5, 5, 0, 0, 0, 0, "red multiplied onto the green backdrop");
      Check_Pixel (S, 25, 5, 0, 255, 0, 0, "backdrop elsewhere");
   end Blend_Extremes;

   --  P11-02 tiling patterns at their edges: negative steps, a singular
   --  pattern matrix, cells that never meet the painted area.
   procedure Tiling_Edges (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : R.Surface;
      function Tiled (Entries : String) return Byte_Array is
        (File ("/Pattern cs /P scn 0 0 20 20 re f", 20, 20, "/Pattern << /P 5 0 R >>",
               [Str ("/PatternType 1 /PaintType 1 /TilingType 1 " & Entries, "1 0 0 rg 0 0 5 5 re f")]));
   begin
      Draw (Tiled ("/BBox [0 0 5 5] /XStep -10 /YStep -10"), S, "negative steps");
      Check_Pixel (S, 2, 17, 255, 0, 0, 0, "cell at the origin");
      Check_Pixel (S, 12, 7, 255, 0, 0, 0, "cell one step away");
      Check_Pixel (S, 7, 17, 255, 255, 255, 0, "between cells");
      Draw (Tiled ("/BBox [0 0 5 5] /XStep 10 /YStep 10 /Matrix [0 0 0 0 0 0]"), S, "singular matrix");
      Check_Pixel (S, 2, 17, 255, 255, 255, 0, "a singular pattern matrix paints nothing");
      Draw (Tiled ("/BBox [100 100 105 105] /XStep 1000 /YStep 1000"), S, "cells outside");
      Check_Pixel (S, 2, 17, 255, 255, 255, 0, "no cell meets the area");
   end Tiling_Edges;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Colour_Spaces'Access,
                        "P11-01 Cal/Lab/Indexed/Default spaces, Decode, ICC flags, malformed spaces");
      Register_Routine (T, ICC_Profiles'Access,
                        "P11-01 ICCBased colour through matrix/TRC and lookup-table profiles, fallbacks, limits");
      Register_Routine (T, ICC_Curves'Access,
                        "P11-01 ICC parametric curve types 0-4, missing TRC tag, malformed curves and tag table");
      Register_Routine (T, Rendering_Intents'Access,
                        "P11-01 rendering intents: ri, /RI and image /Intent choose the profile's A2B0/A2B1/A2B2");
      Register_Routine (T, Output_Profiles'Access,
                        "P11-01 output profiles: B2A tags per intent, inverted matrix/TRC, alpha, tiles, refusals");
      Register_Routine (T, Spot_Colours'Access,
                        "P11-01 Separation and DeviceN through tint transforms, /None, images, shadings, limits");
      Register_Routine (T, Functions_Shadings_Patterns'Access,
                        "P11-02 functions 0/2/3, axial/radial Extend, tiling and shading patterns, clipping");
      Register_Routine (T, Mesh_Shadings'Access,
                        "P11-02 shading types 1 and 4-7: meshes, patches, flags, Function, Indexed, damage, pieces");
      Register_Routine (T, Shading_Edges'Access,
                        "P11-02 malformed shading entries, damaged meshes, degenerate axes, singular spaces, edges");
      Register_Routine (T, Blend_And_Groups'Access,
                        "P11-03 separable blend vectors, isolated/knockout groups, luminosity and alpha masks");
      Register_Routine (T, Blend_Extremes'Access,
                        "P11-03 ColorDodge/ColorBurn clamps, Exclusion, a shared soft mask, nested non-isolated "
                        & "groups");
      Register_Routine (T, Tiling_Edges'Access,
                        "P11-02 tiling patterns with negative steps, a singular matrix and cells outside the area");
      Register_Routine (T, Policies_And_Bounds'Access,
                        "P11-04 overprint/transfer/nonseparable policy, cycles, tile and group bounds");
      Register_Routine (T, Combined'Access,
                        "P11-05 masks, image mask, groups, patterns and clips combined; tiles equal whole");
   end Register_Tests;

end Pdflib.Testing.Test_Transparency;
