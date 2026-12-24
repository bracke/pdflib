separate (Pdflib.Testing.Test_Images)
procedure Image_Edges (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   Gray_8   : constant String := "/ColorSpace /DeviceGray /BitsPerComponent 8 ";
   Two      : constant String := Bin ([0, 255]);
   Mask_8   : constant String := "/Type /XObject /Subtype /Image /Width 2 /Height 1 " & Gray_8;
   RGB_Jp2  : constant String := JPX_Fixture ("ffmpeg-rgb-53-cprl-tiles.jp2");
   Gray_J2k : constant String := JPX_Fixture ("pillow-gray-53-lrcp.j2k");
   S        : R.Surface;

   function Status_Of (File : Byte_Array; Profile : Limits.Limit_Profile := Limits.Default_Profile)
                       return Status
   is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (File, List, Messages, Result, Profile => Profile);
      Assert (DL.Is_Built (List) = (Result = Success), "a list exactly when the build succeeds");
      return Result;
   end Status_Of;

   procedure Expect (Got : Status; Wanted : Status; Label : String) is
   begin
      Assert (Got = Wanted, Label & ": " & Got'Image);
   end Expect;

   --  A 2 x 1 gray image with Dict, whose object 7 does not resolve.
   function Broken (Dict : String; Other_Dict : String := "") return Status is
     (Status_Of (Image_Page (2, 1, Dict, Two, Other_Dict => Other_Dict, Other_Data => Two, Broken => True)));

   function Invalid (Dict : String; Other_Dict : String := ""; Data : String := Two) return Boolean is
     (Status_Of (Image_Page (2, 1, Dict, Data, Other_Dict => Other_Dict, Other_Data => Two)) = Invalid_Document);

   --  The JP2 file with its enumerated colour space replaced by Value.
   function With_Enumeration (Value : Natural) return String is
      Result : String := RGB_Jp2;
   begin
      for K in Result'First .. Result'Last - 3 loop
         if Result (K .. K + 3) = "colr" then
            Result (K + 7 .. K + 10) := [Character'Val (0), Character'Val (0), Character'Val (0),
                                         Character'Val (Value)];
            return Result;
         end if;
      end loop;
      raise Program_Error with "no colr box";
   end With_Enumeration;

   function Palette return String is
      Text : String (1 .. 768);
   begin
      for K in 0 .. 255 loop
         Text (3 * K + 1 .. 3 * K + 3) := [Character'Val (K), Character'Val (0), Character'Val (255 - K)];
      end loop;
      return Text;
   end Palette;
begin
   --  Entries that do not resolve fail the image.
   Assert (Status_Of (Page_File (" q 2 0 0 1 0 0 cm /Im Do Q", 2, 1, "/Width 7 0 R /Height 1 " & Gray_8, Two,
                                 Broken => True)) = Invalid_Document, "broken Width");
   Assert (Broken (Gray_8 & "/ImageMask 7 0 R") = Invalid_Document, "broken ImageMask");
   Assert (Broken (Gray_8 & "/Interpolate 7 0 R") = Invalid_Document, "broken Interpolate");
   Assert (Broken (Gray_8 & "/Filter 7 0 R") = Invalid_Document, "broken Filter");
   Assert (Broken (Gray_8 & "/Filter [7 0 R]") = Invalid_Document, "broken last filter");
   Assert (Broken ("/ColorSpace /DeviceGray /BitsPerComponent 7 0 R") = Invalid_Document, "broken BPC");
   Assert (Broken (Gray_8 & "/Decode 7 0 R") = Invalid_Document, "broken Decode");
   Assert (Broken (Gray_8 & "/DecodeParms 7 0 R") = Invalid_Document, "broken DecodeParms");
   Assert (Broken (Gray_8 & "/SMask 7 0 R") = Invalid_Document, "broken SMask");
   Assert (Broken (Gray_8 & "/SMask 6 0 R", Mask_8 & "/Matte 7 0 R") = Invalid_Document, "broken Matte");
   Assert (Status_Of (Image_Page (48, 32, "/Filter /JPXDecode /SMaskInData 7 0 R", RGB_Jp2, Broken => True))
           = Invalid_Document, "broken SMaskInData");
   --  Malformed entries.
   Assert (Invalid (Gray_8 & "/ImageMask 1"), "ImageMask not a boolean");
   Assert (Invalid (Gray_8 & "/Interpolate 1"), "Interpolate not a boolean");
   Assert (Invalid (Gray_8 & "/Decode [0 (x)]"), "Decode not numbers");
   Assert (Invalid ("/ImageMask true /Decode [0 2]", Data => Bin ([0])), "stencil Decode not [0 1] or [1 0]");
   Assert (Invalid (Gray_8 & "/SMask 6 0 R", Mask_8 & "/Matte [(x)]"), "Matte not numbers");
   Assert (Invalid (Gray_8 & "/Mask [0]"), "colour key Mask of the wrong length");
   Assert (Invalid (Gray_8 & "/Mask [0 (x)]"), "colour key Mask not integers");
   Assert (Invalid (Gray_8 & "/Mask 6 0 R", Mask_8), "a stencil Mask that is not a stencil");
   declare
      Got : constant Status :=
        Status_Of (Image_Page (2, 1, Gray_8 & "/SMask 6 0 R", Two, Mask_8 & "/Filter /FlateDecode", Two));
   begin
      Assert (Got = Invalid_Document, "undecodable soft mask: " & Got'Image);
   end;
   Expect (Status_Of (Image_Page (2, 1, Gray_8 & "/OC << /Type /OCG /Name (L) >>", Two)), Success,
           "an image with optional content");
   Assert (Status_Of (Page_File ("q 1 0 0 1 0 0 cm BI /W 1 /H 1 /CS /G /BPC 8 /F /JPXDecode ID x EI Q", 1, 1))
           /= Success, "JPXDecode in an inline image");
   --  Codec data that is empty, or too short to hold a header.
   Expect_Failure (Image_Page (2, 1, Gray_8 & "/Filter /DCTDecode", ""), Invalid_Document,
                   Diagnostics.Filter_Data_Corrupt, "empty DCT data");
   Expect_Failure (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /JBIG2Decode", ""),
                   Invalid_Document, Diagnostics.Filter_Data_Corrupt, "empty JBIG2 data");
   Expect_Failure (Image_Page (2, 1, "/Filter /JPXDecode", ""), Invalid_Document, Diagnostics.Filter_Data_Corrupt,
                   "empty JPX data");
   Expect_Failure (Image_Page (2, 1, "/Filter /JPXDecode", "x"), Invalid_Document, Diagnostics.Filter_Data_Corrupt,
                   "one byte of JPX data");
   --  JPEG 2000 colour: a stencil needs one channel; enumerated spaces must match the channels.
   Expect_Failure (Image_Page (48, 32, "/ImageMask true /Filter /JPXDecode", RGB_Jp2), Invalid_Document,
                   Diagnostics.Image_Invalid, "three-channel JPX stencil");
   Expect_Failure (Image_Page (48, 32, "/Filter /JPXDecode", With_Enumeration (12)), Invalid_Document,
                   Diagnostics.Image_Invalid, "CMYK enumeration over three channels");
   Expect (Status_Of (Image_Page (48, 32, "/Filter /JPXDecode", With_Enumeration (99))), Success,
           "an unknown enumeration is drawn by channel count");
   Expect (Status_Of (Image_Page (48, 32, "/Filter /JPXDecode",
                                  With_Profile (RGB_Jp2, ICC_Builder.RGB_Matrix (Fault => ICC_Builder.Device_Link))))
           , Success, "an unsupported embedded profile falls back");
   Expect_Failure (Image_Page (48, 32, "/Filter /JPXDecode", With_Profile (RGB_Jp2, ICC_Builder.RGB_Lut8)),
                   Resource_Limit_Exceeded, Diagnostics.Limit_Exceeded, "embedded profile over Function_Samples",
                   (Limits.Default_Profile with delta Function_Samples => 64));
   --  An Indexed space takes the raw JPEG 2000 samples as indices.
   Draw (Image_Page (60, 42, "/Filter /JPXDecode /ColorSpace [/Indexed /DeviceRGB 255 <" & Hex (Palette) & ">]",
                     Gray_J2k), S, "indexed JPX");
   declare
      Oracle : constant String := JPX_Fixture ("pillow-gray-53-lrcp.oracle.gray");
   begin
      Check_Pixel (S, 0, 0, At_Byte (Oracle, 0), 0, 255 - At_Byte (Oracle, 0), 0, "indexed JPX");
      Check_Pixel (S, 30, 20, At_Byte (Oracle, 20 * 60 + 30), 0, 255 - At_Byte (Oracle, 20 * 60 + 30), 0,
                   "indexed JPX");
   end;
   Expect_Failure (Image_Page (48, 32, "/Filter /JPXDecode /ColorSpace [/Indexed /DeviceRGB 255 <"
                               & Hex (Palette) & ">]", RGB_Jp2), Invalid_Document, Diagnostics.Image_Invalid,
                   "an Indexed space over three channels");
   --  Codec dimensions over the limits, with a dictionary within them.
   Expect_Failure (Image_Page (10, 10, "/Filter /JPXDecode", RGB_Jp2), Resource_Limit_Exceeded,
                   Diagnostics.Limit_Exceeded, "JPX wider than Image_Width",
                   (Limits.Default_Profile with delta Image_Width => 40));
   Expect_Failure (Image_Page (10, 10, "/ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /JBIG2Decode",
                               JBIG2_Fixture ("generic-arith-template-0.jb2")), Resource_Limit_Exceeded,
                   Diagnostics.Limit_Exceeded, "JBIG2 page wider than Image_Width",
                   (Limits.Default_Profile with delta Image_Width => 40));
   Expect_Failure (Image_Page (48, 32, "/Filter /JPXDecode", RGB_Jp2), Resource_Limit_Exceeded,
                   Diagnostics.Limit_Exceeded, "JPX data over the work limit",
                   (Limits.Default_Profile with delta Operation_Work_Bytes => 2_500));
   Expect_Failure (Image_Page (64, 64, Gray_8, [1 .. 4_096 => 'a']), Resource_Limit_Exceeded,
                   Diagnostics.Limit_Exceeded, "image planes over the work limit",
                   (Limits.Default_Profile with delta Operation_Work_Bytes => 3_000));
   --  CCITT: default parameters, EndOfLine, Columns and the extension and vertical-left modes.
   Draw (Image_Page (1728, 1, "/ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /CCITTFaxDecode",
                     Bin ([16#4D#, 16#9A#, 16#80#])), S, "CCITT defaults");
   Assert (Grey (S, 0, 0) = 255 and then Grey (S, 1727, 0) = 255, "a white 1728-pixel row");
   Expect_Failure (Image_Page (1728, 1, "/ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /CCITTFaxDecode"
                               & " /DecodeParms << /EndOfLine true >>", Bin ([16#4D#, 16#9A#, 16#80#])),
                   Invalid_Document, Diagnostics.Filter_Data_Corrupt, "a row without its EOL");
   Assert (Status_Of (Fax ("/K -1 /Columns 0", Bin ([16#50#]), Rows => 1)) = Invalid_Document, "Columns 0");
   Expect_Failure (Fax ("/K -1 /Columns 8", Bin ([16#02#, 0]), Rows => 1), Invalid_Document,
                   Diagnostics.Filter_Data_Corrupt, "uncompressed mode");
   Draw (Fax ("/K -1 /Columns 8", Bin ([16#50#]), Rows => 1), S, "VL1");
   for X in 0 .. 7 loop
      Assert ((Grey (S, X, 0) = 0) = (X = 7), "VL1 pixel" & X'Image);
   end loop;
   Draw (Fax ("/K -1 /Columns 8", Bin ([16#0A#]), Rows => 1), S, "VL2");
   for X in 0 .. 7 loop
      Assert ((Grey (S, X, 0) = 0) = (X >= 6), "VL2 pixel" & X'Image);
   end loop;
end Image_Edges;
