separate (Pdflib.Testing.Test_Images)
procedure JPX_Images (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   S : R.Surface;

   --  Every pixel of the page against interleaved 8-bit oracle samples.
   procedure Compare
     (Width, Height : Positive; Oracle : String; Channels : Positive; Tolerance : Natural; Label : String)
   is
   begin
      Assert (Oracle'Length = Width * Height * Channels, Label & ": oracle size");
      for Y in 0 .. Height - 1 loop
         for X in 0 .. Width - 1 loop
            declare
               P : constant Natural := (Y * Width + X) * Channels;
               V : constant Natural := At_Byte (Oracle, P);
            begin
               if Channels = 1 then
                  Check_Pixel (S, X, Y, V, V, V, Tolerance, Label);
               else
                  Check_Pixel (S, X, Y, V, At_Byte (Oracle, P + 1), At_Byte (Oracle, P + 2), Tolerance, Label);
               end if;
            end;
         end loop;
      end loop;
   end Compare;

   procedure Draw_JPX (Width, Height : Positive; Dict, Data : String; Label : String) is
   begin
      Draw (Image_Page (Width, Height, "/Filter /JPXDecode " & Dict, Data), S, Label);
   end Draw_JPX;

   function Flags_Of (Width, Height : Positive; Dict, Data : String) return Diagnostics.Quality_Flags is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Image_Page (Width, Height, "/Filter /JPXDecode " & Dict, Data), List, Messages, Result);
      Assert (Result = Success, "flags build " & Result'Image);
      return Messages.Flags;
   end Flags_Of;

   Gray     : constant String := JPX_Fixture ("pillow-gray-53-lrcp.j2k");
   Gray_Ref : constant String := JPX_Fixture ("pillow-gray-53-lrcp.oracle.gray");
   Tiles    : constant String := JPX_Fixture ("pillow-rgb-53-rpcl-tiles.j2k");
   RGB_Jp2  : constant String := JPX_Fixture ("ffmpeg-rgb-53-cprl-tiles.jp2");
   RGB_Ref  : constant String := JPX_Fixture ("ffmpeg-rgb-53-cprl-tiles.oracle.rgb");
   RGBA     : constant String := JPX_Fixture ("pillow-rgba-alpha-53.jp2");
   RGBA_Ref : constant String := JPX_Fixture ("pillow-rgba-alpha-53.oracle.rgba");

   --  A cdef that associates channel 1 with blue and channel 3 with red swaps them.
   procedure Cdef_Order is
   begin
      --  A cdef that associates channel 1 with blue and channel 3 with red swaps them.
      declare
         Swapped : String := RGBA;
         Def     : Natural := 0;
         Colour  : String (1 .. 48 * 32 * 3);
      begin
         for K in Swapped'First .. Swapped'Last - 3 loop
            if Swapped (K .. K + 3) = "cdef" then
               Def := K + 4;   --  N (2 bytes), then (channel, type, association) entries of 2 bytes each
            end if;
         end loop;
         Assert (Def /= 0 and then Swapped (Def + 6 .. Def + 7) = [Character'Val (0), Character'Val (1)]
                 and then Swapped (Def + 18 .. Def + 19) = [Character'Val (0), Character'Val (3)], "cdef layout");
         Swapped (Def + 7) := Character'Val (3);
         Swapped (Def + 19) := Character'Val (1);
         for K in 0 .. 48 * 32 - 1 loop
            Colour (K * 3 + 1) := RGBA_Ref (RGBA_Ref'First + K * 4 + 2);
            Colour (K * 3 + 2) := RGBA_Ref (RGBA_Ref'First + K * 4 + 1);
            Colour (K * 3 + 3) := RGBA_Ref (RGBA_Ref'First + K * 4);
         end loop;
         Draw_JPX (48, 32, "", Swapped, "cdef order");
         Compare (48, 32, Colour, 3, 0, "colour channels follow the cdef association");
      end;
   end Cdef_Order;

   --  SMaskInData 1 and 2: the soft mask over a white page, plain and premultiplied.
   procedure Soft_Mask_Modes is
   begin
      for Mode in 1 .. 2 loop
         declare
            Blended : String (1 .. 48 * 32 * 3);
         begin
            for K in 0 .. 48 * 32 - 1 loop
               declare
                  A : constant Long_Float := Long_Float (At_Byte (RGBA_Ref, K * 4 + 3)) / 255.0;
               begin
                  for C in 0 .. 2 loop
                     declare
                        V : Long_Float := Long_Float (At_Byte (RGBA_Ref, K * 4 + C)) / 255.0;
                     begin
                        if Mode = 2 and then A > 0.0 then
                           V := Long_Float'Min (1.0, V / A);   --  un-premultiplied against black
                        end if;
                        Blended (K * 3 + C + 1) :=
                          Character'Val (Natural (Long_Float'Rounding ((V * A + (1.0 - A)) * 255.0)));
                     end;
                  end loop;
               end;
            end loop;
            Draw (Image_Page (48, 32, "/Filter /JPXDecode /SMaskInData" & Mode'Image, RGBA,
                              Prefix => "1 g 0 0 48 32 re f"), S, "rgba mask");
            Compare (48, 32, Blended, 3, 2, "SMaskInData" & Mode'Image);
         end;
      end loop;
   end Soft_Mask_Modes;
begin
   --  Raw codestreams without a colour specification: the space follows the channel count.
   Draw_JPX (60, 42, "", Gray, "gray j2k");
   Compare (60, 42, Gray_Ref, 1, 0, "gray 5/3 LRCP");
   Draw_JPX (60, 42, "/ColorSpace /DeviceGray /BitsPerComponent 8", Gray, "gray j2k with ColorSpace");
   Compare (60, 42, Gray_Ref, 1, 0, "gray with /ColorSpace and an ignored BitsPerComponent");
   Draw_JPX (60, 42, "/Decode [1 0]", Gray, "gray with Decode");
   Compare (60, 42, Gray_Ref, 1, 0, "Decode is ignored for JPXDecode");
   Draw_JPX (60, 42, "", Tiles, "tiles");
   Compare (60, 42, JPX_Fixture ("pillow-rgb-53-rpcl-tiles.oracle.rgb"), 3, 0, "RGB, tiles, offsets, precincts");
   --  JP2: enumerated sRGB, 9/7 with layers, a palette, 16-bit gray, sYCC.
   Draw_JPX (48, 32, "", RGB_Jp2, "rgb jp2");
   Compare (48, 32, RGB_Ref, 3, 0, "sRGB 5/3 CPRL tiles");
   --  The same file branded JPX (brand and compatibility list "jpx "): read under the JPX rules.
   declare
      JPX_File : String := RGB_Jp2;
   begin
      Assert (JPX_File (21 .. 24) = "jp2 " and then JPX_File (29 .. 32) = "jp2 ", "the fixture's ftyp");
      JPX_File (21 .. 24) := "jpx ";
      JPX_File (29 .. 32) := "jpx ";
      Draw_JPX (48, 32, "", JPX_File, "jpx brand");
      Compare (48, 32, RGB_Ref, 3, 0, "a JPX-branded file");
   end;
   Draw_JPX (60, 42, "", JPX_Fixture ("pillow-rgb-97-pcrl-layers.jp2"), "9/7");
   Compare (60, 42, JPX_Fixture ("pillow-rgb-97-pcrl-layers.oracle.rgb"), 3, 1, "9/7 PCRL layers");
   Draw_JPX (48, 32, "", JPX_Fixture ("ffmpeg-pal8.jp2"), "palette");
   Compare (48, 32, JPX_Fixture ("ffmpeg-pal8.oracle.rgb"), 3, 0, "pclr/cmap palette");
   declare
      Ref  : constant String := JPX_Fixture ("ffmpeg-gray16-97.oracle.gray16le");
      Gray8 : String (1 .. 48 * 32);
   begin
      for K in Gray8'Range loop
         Gray8 (K) := Character'Val (Natural (Long_Float'Rounding
           (Long_Float (At_Byte (Ref, 2 * (K - 1)) + 256 * At_Byte (Ref, 2 * (K - 1) + 1)) / 65_535.0 * 255.0)));
      end loop;
      Draw_JPX (48, 32, "", JPX_Fixture ("ffmpeg-gray16-97.jp2"), "gray16");
      Compare (48, 32, Gray8, 1, 1, "16-bit gray 9/7");
   end;
   declare
      Ref : constant String := JPX_Fixture ("ffmpeg-yuv420-53-sop-eph.oracle.yuv");
      Out_RGB : String (1 .. 48 * 32 * 3);
      function Clip (V : Long_Float) return Natural is
        (Natural (Long_Float'Rounding (Long_Float'Max (0.0, Long_Float'Min (1.0, V)) * 255.0)));
   begin
      for Y in 0 .. 31 loop
         for X in 0 .. 47 loop
            declare
               L  : constant Long_Float := Long_Float (At_Byte (Ref, Y * 48 + X)) / 255.0;
               C  : constant Natural := (Y / 2) * 24 + X / 2;
               Cb : constant Long_Float := Long_Float (At_Byte (Ref, 48 * 32 + C)) / 255.0 - 0.5;
               Cr : constant Long_Float := Long_Float (At_Byte (Ref, 48 * 32 + 24 * 16 + C)) / 255.0 - 0.5;
               P  : constant Positive := (Y * 48 + X) * 3 + 1;
            begin
               Out_RGB (P) := Character'Val (Clip (L + 1.402 * Cr));
               Out_RGB (P + 1) := Character'Val (Clip (L - 0.344_136 * Cb - 0.714_136 * Cr));
               Out_RGB (P + 2) := Character'Val (Clip (L + 1.772 * Cb));
            end;
         end loop;
      end loop;
      Draw_JPX (48, 32, "", JPX_Fixture ("ffmpeg-yuv420-53-sop-eph.jp2"), "sYCC");
      Compare (48, 32, Out_RGB, 3, 1, "sYCC 4:2:0, SOP/EPH, converted to RGB");
   end;
   --  Opacity (a cdef opacity channel rising from 0 to 1 across the image): ignored by default and with
   --  SMaskInData 0; the soft mask over a white page with 1; premultiplied with 2.
   Draw_JPX (48, 32, "", RGBA, "rgba");
   declare
      Colour : String (1 .. 48 * 32 * 3);
   begin
      for K in 0 .. 48 * 32 - 1 loop
         Colour (K * 3 + 1 .. K * 3 + 3) := RGBA (RGBA'First .. RGBA'First - 1) & RGBA_Ref
           (RGBA_Ref'First + K * 4 .. RGBA_Ref'First + K * 4 + 2);
      end loop;
      Compare (48, 32, Colour, 3, 0, "opacity channel ignored without SMaskInData");
      Draw_JPX (48, 32, "/SMaskInData 0", RGBA, "rgba 0");
      Compare (48, 32, Colour, 3, 0, "opacity channel ignored with SMaskInData 0");
   end;
   Cdef_Order;
   Soft_Mask_Modes;
   --  An embedded ICC profile is applied: D50 sRGB colorants with the sRGB curve reproduce the samples.
   Draw_JPX (48, 32, "", With_Profile (RGB_Jp2, ICC_Builder.RGB_Matrix (ICC_Builder.Parametric)), "icc");
   Compare (48, 32, RGB_Ref, 3, 2, "JP2 ICC profile");
   declare
      Flags : constant Diagnostics.Quality_Flags :=
        Flags_Of (48, 32, "", With_Profile (RGB_Jp2, ICC_Builder.RGB_Matrix (ICC_Builder.Parametric)));
   begin
      Assert (not Flags (Diagnostics.ICC_Profile_Not_Applied) and then not Flags (Diagnostics.Approximate_Colour),
              "an applied JP2 profile is not flagged");
   end;
   declare
      Flags : constant Diagnostics.Quality_Flags :=
        Flags_Of (48, 32, "", With_Profile (RGB_Jp2, ICC_Builder.RGB_Matrix (Fault => ICC_Builder.Truncated)));
   begin
      Assert (Flags (Diagnostics.ICC_Profile_Not_Applied), "a broken JP2 profile falls back, flagged");
   end;
   Draw_JPX (48, 32, "", With_Profile (RGB_Jp2, ICC_Builder.RGB_Matrix (Fault => ICC_Builder.Truncated)),
             "broken icc");
   Compare (48, 32, RGB_Ref, 3, 0, "broken profile: samples drawn as DeviceRGB");
   --  /ColorSpace overrides the data's specification; disagreeing counts are errors.
   Draw_JPX (48, 32, "/ColorSpace /DeviceRGB", With_Profile (RGB_Jp2, ICC_Builder.RGB_Matrix (Fault =>
             ICC_Builder.Truncated)), "ColorSpace override");
   Compare (48, 32, RGB_Ref, 3, 0, "/ColorSpace overrides the JP2 colour specification");
   Expect_Failure (Image_Page (60, 42, "/Filter /JPXDecode /ColorSpace /DeviceRGB", Gray),
                   Invalid_Document, Diagnostics.Image_Invalid, "ColorSpace/channel mismatch");
   Expect_Failure (Image_Page (59, 42, "/Filter /JPXDecode", Gray),
                   Invalid_Document, Diagnostics.Image_Invalid, "width mismatch");
   Expect_Failure (Image_Page (60, 42, "/Filter /JPXDecode /SMaskInData 3", Gray),
                   Invalid_Document, Diagnostics.Image_Invalid, "SMaskInData domain");
   Expect_Failure (Image_Page (60, 42, "/Filter /JPXDecode", Gray (Gray'First .. Gray'First + 200)),
                   Invalid_Document, Diagnostics.Filter_Data_Corrupt, "truncated codestream");
   --  Limits are checked before decoding.
   declare
      Profile : Limits.Limit_Profile := Limits.Default_Profile;
   begin
      Profile.Image_Pixels := 2_519;   --  60 x 42 - 1
      Expect_Failure (Image_Page (60, 42, "/Filter /JPXDecode", Gray), Resource_Limit_Exceeded,
                      Diagnostics.Limit_Exceeded, "pixel limit", Profile);
      Profile := Limits.Default_Profile;
      Profile.Image_Decoded_Bytes := 100;
      Expect_Failure (Image_Page (60, 42, "/Filter /JPXDecode", Gray), Resource_Limit_Exceeded,
                      Diagnostics.Limit_Exceeded, "decoded byte limit", Profile);
   end;
end JPX_Images;
