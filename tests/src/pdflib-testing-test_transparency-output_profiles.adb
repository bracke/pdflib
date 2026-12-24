separate (Pdflib.Testing.Test_Transparency)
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
