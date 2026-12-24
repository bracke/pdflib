separate (Pdflib.Testing.Test_Transparency)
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
