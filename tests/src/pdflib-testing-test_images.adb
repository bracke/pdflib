with AUnit.Assertions;
with Jpeglib.Encoding;
with Jpeglib.Errors;
with Jpeglib.Images;
with Jpeglib.Results;
with Jpeglib.Streams;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Internal.CCITT;
with Pdflib.Limits;
with Pdflib.Rendering;
with Pdflib.Testing.Writer;
with Zlib;

package body Pdflib.Testing.Test_Images is
   use AUnit.Assertions;
   use type Pdflib.Rendering.Pixel_Value;
   use type Pdflib.Display_Commands.Command_Kind;
   use type Pdflib.Display_Lists.Image_Info;
   use type Zlib.Status_Code;

   package DL renames Pdflib.Display_Lists;
   package R renames Pdflib.Rendering;
   package JE renames Jpeglib.Encoding;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P10 raster images and scanned documents");
   end Name;

   ------------------------------------------------------------------
   --  Helpers
   ------------------------------------------------------------------

   type Natural_Array is array (Positive range <>) of Natural;

   function Bin (Values : Natural_Array) return String is
      Text : String (1 .. Values'Length);
   begin
      for K in Values'Range loop
         Text (K - Values'First + 1) := Character'Val (Values (K));
      end loop;
      return Text;
   end Bin;

   --  zlib stream of Data (fixed Huffman), produced by the zlib crate.
   function Flate (Data : String) return String is
      Input  : Zlib.Byte_Array (0 .. Data'Length - 1);
      Status : Zlib.Status_Code;
   begin
      for K in Data'Range loop
         Input (K - Data'First) := Zlib.Byte (Character'Pos (Data (K)));
      end loop;
      declare
         Output : constant Zlib.Byte_Array := Zlib.Deflate_Fixed (Input, Status);
         Text   : String (1 .. Output'Length);
      begin
         Assert (Status = Zlib.Ok, "deflate");
         for K in Output'Range loop
            Text (K - Output'First + 1) := Character'Val (Natural (Output (K)));
         end loop;
         return Text;
      end;
   end Flate;

   function Hex (Data : String) return String is
      Digits_Text : constant String := "0123456789ABCDEF";
      Text        : String (1 .. 2 * Data'Length);
   begin
      for K in Data'Range loop
         Text (2 * (K - Data'First) + 1) := Digits_Text (Character'Pos (Data (K)) / 16 + 1);
         Text (2 * (K - Data'First) + 2) := Digits_Text (Character'Pos (Data (K)) mod 16 + 1);
      end loop;
      return Text;
   end Hex;

   --  One page (Width x Height points) whose resources name the image
   --  XObject /Im (object 5) and, optionally, a second stream (object 6).
   function Page_File
     (Content    : String;
      Width      : Positive;
      Height     : Positive;
      Image_Dict : String := "";
      Image_Data : String := "";
      Other_Dict : String := "";
      Other_Data : String := "";
      Extra_Resources : String := "") return Byte_Array
   is
      W : Writer.Writer;
      Has_Other : constant Boolean := Other_Dict /= "";
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0" & Width'Image & Height'Image & "]"
                & " /Resources << " & (if Image_Dict /= "" then "/XObject << /Im 5 0 R >> " else "")
                & Extra_Resources & " >> /Contents 4 0 R >>");
      W.Stream (4, "", Content);
      if Image_Dict /= "" then
         W.Stream (5, "/Type /XObject /Subtype /Image " & Image_Dict, Image_Data);
      else
         W.Object (5, "null");
      end if;
      if Has_Other then
         W.Stream (6, Other_Dict, Other_Data);
      else
         W.Object (6, "null");
      end if;
      W.Classic_Xref ("<< /Size 7 /Root 1 0 R >>");
      return W.Bytes;
   end Page_File;

   --  Builds page 1 of File; returns the build status.
   procedure Build
     (File     : Byte_Array;
      List     : in out DL.Display_List;
      Messages : in out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Mode     : DL.Build_Mode := DL.Strict;
      Profile  : Limits.Limit_Profile := Limits.Default_Profile)
   is
      Doc : Documents.Document;
   begin
      Documents.Open_Memory (Doc, File, Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
      DL.Build (List, Doc, 1, Messages, Result, Mode);
   end Build;

   --  Builds and renders File at 72 dpi; asserts both succeed.
   procedure Draw (File : Byte_Array; Target : in out R.Surface; Label : String) is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (File, List, Messages, Result);
      Assert (Result = Success, Label & " build: " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
      R.Render (List, 72.0, Target, Messages, Result);
      Assert (Result = Success, Label & " render: " & Result'Image);
   end Draw;

   --  Image W x H painted over the whole page.
   function Image_Page
     (Width, Height : Positive;
      Dict          : String;
      Data          : String;
      Prefix        : String := "";
      Other_Dict    : String := "";
      Other_Data    : String := "") return Byte_Array
   is (Page_File (Prefix & " q" & Width'Image & " 0 0" & Height'Image & " 0 0 cm /Im Do Q", Width, Height,
                  "/Width" & Width'Image & " /Height" & Height'Image & " " & Dict, Data, Other_Dict, Other_Data));

   --  Expects building File to fail with Expected and diagnostic Id.
   procedure Expect_Failure
     (File     : Byte_Array;
      Expected : Status;
      Id       : Diagnostics.Code;
      Label    : String;
      Profile  : Limits.Limit_Profile := Limits.Default_Profile)
   is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (File, List, Messages, Result, Profile => Profile);
      Assert (Result = Expected, Label & ": " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
      Assert (Messages.Contains (Id),
              Label & ": diagnostic " & Id'Image & ", got " & Messages.Primary_Failure.Id'Image);
      Assert (not DL.Is_Built (List), Label & ": no list");
   end Expect_Failure;

   function Near (Actual, Expected : Natural; Tolerance : Natural) return Boolean is
     (abs (Actual - Expected) <= Tolerance);

   procedure Check_Pixel
     (S : R.Surface; X, Y : Natural; Red, Green, Blue : Natural; Tolerance : Natural; Label : String)
   is
      P : constant R.Pixel_Value := R.Pixel (S, X, Y);
   begin
      Assert (Near (Natural (P.R), Red, Tolerance) and then Near (Natural (P.G), Green, Tolerance)
              and then Near (Natural (P.B), Blue, Tolerance),
              Label & " pixel" & X'Image & Y'Image & " =" & P.R'Image & P.G'Image & P.B'Image
              & " expected" & Red'Image & Green'Image & Blue'Image);
   end Check_Pixel;

   function Grey (S : R.Surface; X, Y : Natural) return Natural is (Natural (R.Pixel (S, X, Y).R));

   ------------------------------------------------------------------
   --  JPEG fixtures, encoded at test time by jpeglib from known pixels
   ------------------------------------------------------------------

   --  16 x 16 image made of four flat 8 x 8 quadrants (top-left, top-right,
   --  bottom-left, bottom-right), N bytes per pixel.
   type Quadrants is array (1 .. 4, 1 .. 4) of Natural;

   function JPEG
     (Format : Jpeglib.Images.Pixel_Format;
      N      : Positive;
      Values : Quadrants;
      Options : JE.Options) return String
   is
      Size    : constant := 16;
      Input   : aliased Jpeglib.Streams.Byte_Array := [1 .. Size * Size * N => 0];
      Storage : aliased Jpeglib.Streams.Byte_Array := [1 .. 65_536 => 0];
      Target  : aliased Jpeglib.Streams.Fixed_Buffer_Destination;
      Coder   : JE.Encoder;
      Outcome : Jpeglib.Results.Result;
   begin
      for Y in 0 .. Size - 1 loop
         for X in 0 .. Size - 1 loop
            declare
               Q : constant Positive := (if Y < 8 then 1 else 3) + (if X < 8 then 0 else 1);
            begin
               for K in 1 .. N loop
                  Input (1 + (Y * Size + X) * N + K - 1) := Jpeglib.Byte (Values (Q, K));
               end loop;
            end;
         end loop;
      end loop;
      Jpeglib.Streams.Open (Target, Storage'Unchecked_Access);
      JE.Initialize (Coder, Target'Access, Options);
      Outcome := JE.Encode_Image
        (Coder, (Descriptor => (Width => Size, Height => Size, Format => Format,
                                Stride => Jpeglib.Row_Stride (Size * N),
                                Accessible_Bytes => Jpeglib.Byte_Count (Size * Size * N)),
                 Storage => Input'Unchecked_Access));
      Assert (Jpeglib.Results.Succeeded (Outcome),
              "jpeg encode: " & Jpeglib.Errors.Error_Code'Image (Outcome.First_Error.Code));
      declare
         Last : constant Natural := Natural (Jpeglib.Streams.Offset (Target));
         Text : String (1 .. Last);
      begin
         for K in 1 .. Last loop
            Text (K) := Character'Val (Natural (Storage (K)));
         end loop;
         return Text;
      end;
   end JPEG;

   Baseline    : constant JE.Options := (Quality => 100, Subsampling => JE.Subsampling_444, others => <>);
   Progressive : constant JE.Options :=
     (Quality => 100, Subsampling => JE.Subsampling_444, Progressive => JE.Balanced_Progressive, others => <>);

   Gray_Values : constant Quadrants := [[40, 0, 0, 0], [120, 0, 0, 0], [200, 0, 0, 0], [250, 0, 0, 0]];
   RGB_Values  : constant Quadrants :=
     [[200, 30, 30, 0], [30, 200, 30, 0], [30, 30, 200, 0], [240, 240, 240, 0]];
   CMYK_Values : constant Quadrants :=
     [[0, 0, 0, 0], [255, 0, 0, 0], [0, 128, 0, 64], [0, 0, 255, 128]];

   --  Quadrant centers in device pixels of a 16 x 16 page.
   procedure Check_Quadrants
     (S : R.Surface; Expected : Quadrants; Tolerance : Natural; Label : String; CMYK : Boolean := False)
   is
      Centers : constant array (1 .. 4, 1 .. 2) of Natural := [[3, 3], [12, 3], [3, 12], [12, 12]];
   begin
      for Q in 1 .. 4 loop
         if CMYK then
            declare
               function Channel (C : Natural) return Natural is
                 (Natural (Long_Float'Rounding
                    ((1.0 - Long_Float (C) / 255.0) * (1.0 - Long_Float (Expected (Q, 4)) / 255.0) * 255.0)));
            begin
               Check_Pixel (S, Centers (Q, 1), Centers (Q, 2), Channel (Expected (Q, 1)), Channel (Expected (Q, 2)),
                            Channel (Expected (Q, 3)), Tolerance, Label);
            end;
         else
            declare
               Gray : constant Boolean := Expected (Q, 2) = 0 and then Expected (Q, 3) = 0;
            begin
               Check_Pixel (S, Centers (Q, 1), Centers (Q, 2), Expected (Q, 1),
                            (if Gray then Expected (Q, 1) else Expected (Q, 2)),
                            (if Gray then Expected (Q, 1) else Expected (Q, 3)), Tolerance, Label);
            end;
         end if;
      end loop;
   end Check_Quadrants;

   ------------------------------------------------------------------

   procedure JPEG_Images (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : R.Surface;
      Gray_Data : constant String := JPEG (Jpeglib.Images.Gray_8, 1, Gray_Values, Baseline);
      RGB_Data  : constant String := JPEG (Jpeglib.Images.RGB_24, 3, RGB_Values, Baseline);
   begin
      --  The references are the encoder's input pixels (independent of the decoder).
      Draw (Image_Page (16, 16, "/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /DCTDecode", Gray_Data), S,
            "gray");
      Check_Quadrants (S, Gray_Values, 2, "gray baseline");
      Draw (Image_Page (16, 16, "/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /DCTDecode",
                        JPEG (Jpeglib.Images.Gray_8, 1, Gray_Values, Progressive)), S, "gray progressive");
      Check_Quadrants (S, Gray_Values, 2, "gray progressive");
      Draw (Image_Page (16, 16, "/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode", RGB_Data), S, "rgb");
      Check_Quadrants (S, RGB_Values, 4, "rgb baseline");
      Draw (Image_Page (16, 16, "/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode",
                        JPEG (Jpeglib.Images.RGB_24, 3, RGB_Values, Progressive)), S, "rgb progressive");
      Check_Quadrants (S, RGB_Values, 4, "rgb progressive");
      --  An array filter with a null DecodeParms entry.
      Draw (Image_Page (16, 16, "/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter [/DCTDecode] /DecodeParms [null]",
                        RGB_Data), S, "rgb array");
      Check_Quadrants (S, RGB_Values, 4, "rgb array filter");
      --  CMYK (no Adobe transform): naive conversion, flagged approximate.
      declare
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build (Image_Page (16, 16, "/ColorSpace /DeviceCMYK /BitsPerComponent 8 /Filter /DCTDecode",
                            JPEG (Jpeglib.Images.CMYK_32, 4, CMYK_Values, Baseline)), List, Messages, Result);
         Assert (Result = Success, "cmyk build " & Result'Image);
         Assert (Messages.Flags (Diagnostics.Approximate_Colour), "cmyk approximate flag");
         R.Render (List, 72.0, S, Messages, Result);
         Assert (Result = Success, "cmyk render");
         Check_Quadrants (S, CMYK_Values, 4, "cmyk", CMYK => True);
      end;
      --  ColorTransform 0 keeps the encoded YCbCr values: (200, 30, 30) is
      --  Y 81, Cb 99, Cr 213 by the JFIF equations.
      Draw (Image_Page (16, 16, "/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode"
                        & " /DecodeParms << /ColorTransform 0 >>", RGB_Data), S, "transform 0");
      Check_Pixel (S, 3, 3, 81, 99, 213, 4, "ColorTransform 0");
      Expect_Failure (Image_Page (16, 16, "/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode"
                                  & " /DecodeParms << /ColorTransform 2 >>", RGB_Data),
                      Invalid_Document, Diagnostics.Filter_Parameters_Invalid, "ColorTransform domain");
      --  Dictionary/codec mismatches are errors, never cropped or padded.
      Expect_Failure (Image_Page (15, 16, "/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode", RGB_Data),
                      Invalid_Document, Diagnostics.Image_Invalid, "width mismatch");
      Expect_Failure (Image_Page (16, 17, "/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode", RGB_Data),
                      Invalid_Document, Diagnostics.Image_Invalid, "height mismatch");
      Expect_Failure (Image_Page (16, 16, "/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode", Gray_Data),
                      Invalid_Document, Diagnostics.Image_Invalid, "component mismatch");
      Expect_Failure (Image_Page (16, 16, "/ColorSpace /DeviceGray /BitsPerComponent 4 /Filter /DCTDecode", Gray_Data),
                      Invalid_Document, Diagnostics.Image_Invalid, "bits mismatch");
      Expect_Failure (Image_Page (16, 16, "/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /DCTDecode",
                                  Gray_Data (1 .. Gray_Data'Length / 2)),
                      Invalid_Document, Diagnostics.Filter_Data_Corrupt, "truncated JPEG");
   end JPEG_Images;

   ------------------------------------------------------------------

   --  An 8 x 2 CCITT image; both rows are white, white, four black, white, white.
   function Fax (Parms : String; Data : String; Rows : Positive := 2) return Byte_Array is
     (Image_Page (8, Rows, "/ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /CCITTFaxDecode /DecodeParms << "
                  & Parms & " >>", Data));

   procedure Check_Fax (S : R.Surface; Label : String; Inverted : Boolean := False) is
   begin
      for Y in 0 .. 1 loop
         for X in 0 .. 7 loop
            Assert ((Grey (S, X, Y) = 0) = ((X in 2 .. 5) /= Inverted), Label & " pixel" & X'Image & Y'Image);
         end loop;
      end loop;
   end Check_Fax;

   procedure CCITT_Images (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : R.Surface;
      --  Hand-encoded with the T.4/T.6 tables:
      --  row 1 (2-D): H 001, white 2 = 0111, black 4 = 011, V0 1; row 2: V0 V0 V0 = 111; EOFB.
      G4 : constant String := Bin ([16#2E#, 16#FC#, 16#00#, 16#40#, 16#04#]);
      --  1-D rows 0111 011 0111, unaligned and byte aligned.
      G3_1D       : constant String := Bin ([16#76#, 16#EE#, 16#DC#]);
      G3_1D_Align : constant String := Bin ([16#76#, 16#E0#, 16#76#, 16#E0#]);
      --  K 2: tag 1 + 1-D row, tag 0 + 2-D row (V0 V0 V0).
      G3_2D : constant String := Bin ([16#BB#, 16#77#]);
      --  1-D with EOL (000000000001) before each row, then RTC (6 EOLs).
      G3_EOL : constant String :=
        Bin ([16#00#, 16#17#, 16#6E#, 16#00#, 16#2E#, 16#DC#, 16#00#, 16#40#, 16#04#, 16#00#, 16#40#, 16#04#,
              16#00#, 16#40#, 16#04#]);
   begin
      Assert (Pdflib.Internal.CCITT.Tables_Are_Prefix_Free, "code tables are prefix free");
      Draw (Fax ("/K -1 /Columns 8 /Rows 2", G4), S, "G4");
      Check_Fax (S, "G4");
      Draw (Fax ("/K -1 /Columns 8", G4), S, "G4 no rows");
      Check_Fax (S, "G4 without Rows");
      Draw (Fax ("/K -1 /Columns 8 /Rows 2 /EndOfBlock false", G4 (1 .. 2)), S, "G4 no EOFB");
      Check_Fax (S, "G4 without EOFB");
      Draw (Fax ("/K -1 /Columns 8 /BlackIs1 true", G4), S, "BlackIs1");
      Check_Fax (S, "BlackIs1", Inverted => True);
      Draw (Fax ("/K 0 /Columns 8 /Rows 2", G3_1D), S, "G3 1-D");
      Check_Fax (S, "G3 1-D");
      Draw (Fax ("/K 0 /Columns 8 /Rows 2 /EncodedByteAlign true", G3_1D_Align), S, "G3 aligned");
      Check_Fax (S, "G3 byte aligned");
      Draw (Fax ("/K 2 /Columns 8 /Rows 2", G3_2D), S, "G3 2-D");
      Check_Fax (S, "G3 mixed 1-D/2-D");
      Draw (Fax ("/K 0 /Columns 8 /EndOfLine true", G3_EOL), S, "G3 EOL");
      Check_Fax (S, "G3 EOL and RTC");
      --  Mismatches and corruption: bounded failures.
      Expect_Failure (Fax ("/K -1 /Columns 9", G4), Invalid_Document, Diagnostics.Image_Invalid, "Columns mismatch");
      Expect_Failure (Fax ("/K -1 /Columns 8 /Rows 3", G4), Invalid_Document, Diagnostics.Image_Invalid,
                      "Rows mismatch");
      Expect_Failure (Fax ("/K -1 /Columns 8", G4 (1 .. 1)), Invalid_Document, Diagnostics.Filter_Data_Corrupt,
                      "truncated rows");
      Expect_Failure (Fax ("/K 0 /Columns 8", Bin ([16#00#, 16#00#, 16#00#, 16#00#])), Invalid_Document,
                      Diagnostics.Filter_Data_Corrupt, "invalid Huffman code");
      Expect_Failure (Fax ("/K 0 /Columns 8", Bin ([16#0C#, 16#00#])), Invalid_Document,
                      Diagnostics.Filter_Data_Corrupt, "run past the row");
      Expect_Failure (Fax ("/K -1 /Columns 8", Bin ([16#01#, 16#00#, 16#00#])), Invalid_Document,
                      Diagnostics.Filter_Data_Corrupt, "bad reference mode");
      Expect_Failure (Fax ("/K -1 /Columns 8", G4 & Bin ([16#FF#, 16#FF#])), Invalid_Document,
                      Diagnostics.Filter_Trailing_Data, "trailing data");
      Expect_Failure (Fax ("/K -1 /Columns 8 /EndOfLine 3", G4), Invalid_Document,
                      Diagnostics.Filter_Parameters_Invalid, "parameter types");
      --  1 MiB of V0 codes for an 8 x 2 image: rejected as trailing data, bounded.
      Expect_Failure (Fax ("/K -1 /Columns 8", [1 .. 1_048_576 => Character'Val (16#FF#)]), Invalid_Document,
                      Diagnostics.Filter_Trailing_Data, "long data");
   end CCITT_Images;

   ------------------------------------------------------------------

   procedure Sampled_Images (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : R.Surface;

      procedure Row (Bits : Positive; Width : Positive; Data : String; Expected : Natural_Array; Label : String;
                     Extra : String := "")
      is
      begin
         Draw (Image_Page (Width, 1, "/ColorSpace /DeviceGray /BitsPerComponent" & Bits'Image
                           & " /Filter /FlateDecode " & Extra, Flate (Data)), S, Label);
         for X in 0 .. Width - 1 loop
            Assert (Grey (S, X, 0) = Expected (Expected'First + X),
                    Label & " sample" & X'Image & " =" & Grey (S, X, 0)'Image);
         end loop;
      end Row;
   begin
      Row (1, 8, Bin ([2#1011_0010#]), [255, 0, 255, 255, 0, 0, 255, 0], "1-bit");
      Row (2, 4, Bin ([2#0001_1011#]), [0, 85, 170, 255], "2-bit");
      Row (4, 3, Bin ([16#0F#, 16#70#]), [0, 255, 119], "4-bit");
      Row (8, 4, Bin ([0, 85, 170, 255]), [0, 85, 170, 255], "8-bit");
      Row (16, 3, Bin ([0, 0, 255, 255, 128, 0]), [0, 255, 128], "16-bit");
      --  Rows are byte aligned: two 3-sample 2-bit rows.
      Draw (Image_Page (3, 2, "/ColorSpace /DeviceGray /BitsPerComponent 2 /Filter /FlateDecode",
                        Flate (Bin ([2#0001_1000#, 2#1110_0100#]))), S, "row padding");
      Assert (Grey (S, 0, 0) = 0 and then Grey (S, 2, 0) = 170 and then Grey (S, 0, 1) = 255
              and then Grey (S, 2, 1) = 85, "row padding samples");
      --  Decode reversal and a non-unit range.
      Row (8, 4, Bin ([0, 85, 170, 255]), [255, 170, 85, 0], "decode reversal", "/Decode [1 0]");
      Row (8, 2, Bin ([0, 255]), [64, 128], "decode range", "/Decode [0.25 0.5]");
      --  PNG Up predictor rows and TIFF predictor 2.
      Draw (Image_Page (4, 2, "/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode"
                        & " /DecodeParms << /Predictor 12 /Colors 1 /Columns 4 >>",
                        Flate (Bin ([2, 0, 85, 170, 255, 2, 0, 0, 0, 0]))), S, "png predictor");
      for X in 0 .. 3 loop
         Assert (Grey (S, X, 0) = X * 85 and then Grey (S, X, 1) = X * 85, "png up predictor" & X'Image);
      end loop;
      Row (8, 4, Bin ([10, 10, 10, 10]), [10, 20, 30, 40], "tiff predictor",
           "/DecodeParms << /Predictor 2 /Colors 1 /Columns 4 >>");
      --  RGB and Indexed.
      Draw (Image_Page (2, 1, "/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode",
                        Flate (Bin ([255, 0, 0, 0, 0, 255]))), S, "rgb");
      Check_Pixel (S, 0, 0, 255, 0, 0, 0, "rgb");
      Check_Pixel (S, 1, 0, 0, 0, 255, 0, "rgb");
      Draw (Image_Page (3, 1, "/ColorSpace [/Indexed /DeviceRGB 2 <FF000000FF000000FF>] /BitsPerComponent 8"
                        & " /Filter /FlateDecode", Flate (Bin ([2, 0, 1]))), S, "indexed");
      Check_Pixel (S, 0, 0, 0, 0, 255, 0, "indexed");
      Check_Pixel (S, 1, 0, 255, 0, 0, 0, "indexed");
      Check_Pixel (S, 2, 0, 0, 255, 0, 0, "indexed");
      Draw (Image_Page (4, 1, "/ColorSpace [/Indexed /DeviceGray 3 <00405080>] /BitsPerComponent 2"
                        & " /Filter /FlateDecode /Decode [3 0]", Flate (Bin ([2#0001_1011#]))), S, "indexed decode");
      Assert (Grey (S, 0, 0) = 16#80# and then Grey (S, 3, 0) = 0, "indexed decode reversal");
      Expect_Failure (Image_Page (2, 1, "/ColorSpace [/Indexed /DeviceRGB 2 <FF0000>] /BitsPerComponent 8",
                                  Bin ([0, 1])), Invalid_Document, Diagnostics.Resource_Invalid, "short lookup");
      --  Stencil masks paint the fill colour where the sample selects.
      Draw (Image_Page (8, 1, "/ImageMask true", Bin ([2#0000_1111#]), "1 0 0 rg"), S, "stencil");
      for X in 0 .. 7 loop
         Check_Pixel (S, X, 0, 255, (if X < 4 then 0 else 255), (if X < 4 then 0 else 255), 0, "stencil");
      end loop;
      Draw (Image_Page (8, 1, "/ImageMask true /Decode [1 0]", Bin ([2#0000_1111#]), "1 0 0 rg"), S, "stencil rev");
      for X in 0 .. 7 loop
         Check_Pixel (S, X, 0, 255, (if X >= 4 then 0 else 255), (if X >= 4 then 0 else 255), 0, "stencil decode");
      end loop;
      Expect_Failure (Image_Page (8, 1, "/ImageMask true /BitsPerComponent 8", Bin ([0, 0, 0, 0, 0, 0, 0, 0])),
                      Invalid_Document, Diagnostics.Image_Invalid, "stencil depth");
      Expect_Failure (Image_Page (8, 1, "/ImageMask true /ColorSpace /DeviceGray", Bin ([0])),
                      Invalid_Document, Diagnostics.Image_Invalid, "stencil colour space");
      --  Colour-key masking compares the samples before Decode.
      Row (8, 4, Bin ([10, 20, 30, 40]), [245, 255, 255, 215], "colour key", "/Decode [1 0] /Mask [15 35]");
      --  Explicit stencil mask stream (object 6), at its own resolution.
      Draw (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8 /Mask 6 0 R", Bin ([0, 0]), "",
                        "/Type /XObject /Subtype /Image /Width 4 /Height 1 /ImageMask true", Bin ([2#0011_0000#])),
            S, "mask stream");
      Assert (Grey (S, 0, 0) = 0 and then Grey (S, 1, 0) = 255, "explicit mask");
      --  Soft mask with Matte un-premultiplies the colour.
      Draw (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8 /SMask 6 0 R", Bin ([64, 0]), "",
                        "/Type /XObject /Subtype /Image /Width 2 /Height 1 /ColorSpace /DeviceGray"
                        & " /BitsPerComponent 8 /Matte [0]", Bin ([128, 0])), S, "smask");
      --  Colour 64/255 over alpha 128/255 un-premultiplies to 127.5/255;
      --  composited over white: 0.5 * 127.5 + 0.5 * 255 = 191.
      Assert (Near (Grey (S, 0, 0), 191, 1) and then Grey (S, 1, 0) = 255, "smask matte" & Grey (S, 0, 0)'Image);
      Expect_Failure (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8 /SMask 6 0 R", Bin ([0, 0]), "",
                                  "/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray"
                                  & " /BitsPerComponent 8 /Matte [0]", Bin ([0])),
                      Invalid_Document, Diagnostics.Image_Invalid, "matte size mismatch");
      Expect_Failure (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8 /SMask 6 0 R", Bin ([0, 0]), "",
                                  "/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceRGB"
                                  & " /BitsPerComponent 8", Bin ([0, 0, 0])),
                      Invalid_Document, Diagnostics.Image_Invalid, "smask colour space");
      --  Header validation.
      Expect_Failure (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 3", Bin ([0])),
                      Invalid_Document, Diagnostics.Image_Invalid, "bits per component");
      Expect_Failure (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8 /Decode [0 1 0 1]", Bin ([0, 0])),
                      Invalid_Document, Diagnostics.Image_Invalid, "decode length");
      Expect_Failure (Image_Page (2, 1, "/BitsPerComponent 8", Bin ([0, 0])), Invalid_Document,
                      Diagnostics.Image_Invalid, "missing colour space");
   end Sampled_Images;

   ------------------------------------------------------------------

   procedure Inline_Images (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : R.Surface;
      --  The image covers the top row; the operator after EI fills the bottom row blue.
      function Inline (Head : String; Data : String; Tail : String := " EI") return Byte_Array is
        (Page_File ("q 4 0 0 1 0 1 cm BI " & Head & " ID " & Data & Tail & " Q 0 0 1 rg 0 0 4 1 re f", 4, 2,
                    Extra_Resources => "/ColorSpace << /CS0 /DeviceRGB >>"));

      procedure Check (File : Byte_Array; Expected : Natural_Array; Label : String) is
      begin
         Draw (File, S, Label);
         for X in 0 .. 3 loop
            Assert (Grey (S, X, 0) = Expected (Expected'First + X), Label & " sample" & X'Image & Grey (S, X, 0)'Image);
            Check_Pixel (S, X, 1, 0, 0, 255, 0, Label & " following operator");
         end loop;
      end Check;
   begin
      Check (Inline ("/W 4 /H 1 /BPC 8 /CS /G", Bin ([0, 85, 170, 255])), [0, 85, 170, 255], "unfiltered");
      --  Unfiltered data is delimited by its exact length: EI-like bytes inside are data.
      Check (Inline ("/W 4 /H 1 /BPC 8 /CS /G", " EI "), [32, 69, 73, 32], "EI-like payload");
      Check (Inline ("/Width 4 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray /Decode [1 0]",
                     Bin ([0, 85, 170, 255])), [255, 170, 85, 0], "full keys");
      --  Filtered data: the first EI candidate whose data decodes exactly wins;
      --  a candidate inside the compressed bytes is skipped.
      Check (Inline ("/W 4 /H 1 /BPC 8 /CS /G /F /Fl", Flate (" EI ")), [32, 69, 73, 32], "filtered EI-like");
      Check (Inline ("/W 4 /H 1 /BPC 8 /CS /G /F [/AHx /Fl]", Hex (Flate (Bin ([1, 2, 3, 4]))) & ">"), [1, 2, 3, 4],
             "chained filters");
      Check (Inline ("/W 4 /H 1 /BPC 8 /CS /G /F /AHx /DP null", "00 55 AA FF>"), [0, 85, 170, 255], "hex");
      --  Inline colour spaces: a resource name and an abbreviated Indexed array.
      Draw (Inline ("/W 4 /H 1 /BPC 8 /CS /CS0", Bin ([255, 0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0])), S, "named space");
      Check_Pixel (S, 0, 0, 255, 0, 0, 0, "named inline space");
      Draw (Inline ("/W 4 /H 1 /BPC 8 /CS [/I /RGB 1 <FF000000FF00>]", Bin ([0, 1, 1, 0])), S, "indexed inline");
      Check_Pixel (S, 1, 0, 0, 255, 0, 0, "inline indexed");
      Draw (Inline ("/W 4 /H 1 /IM true", Bin ([2#0101_0000#])), S, "inline stencil");
      Assert (Grey (S, 0, 0) = 0 and then Grey (S, 1, 0) = 255, "inline stencil");
      --  Rejections: the bytes after a bad image are never read as operators.
      Expect_Failure (Inline ("/W 4 /H 1 /BPC 8 /CS /G", Bin ([0, 85])), Invalid_Document, Diagnostics.Image_Invalid,
                      "short unfiltered data");
      Expect_Failure (Inline ("/W 4 /H 1 /BPC 8 /CS /G", Bin ([0, 85, 170, 255]), " Q"), Invalid_Document,
                      Diagnostics.Image_Invalid, "missing EI");
      Expect_Failure (Inline ("/W 4 /H 1 /BPC 8 /CS /G /F /Fl", Flate (Bin ([1, 2, 3]))), Invalid_Document,
                      Diagnostics.Image_Invalid, "no candidate decodes exactly");
      Expect_Failure (Inline ("/W 4 /H 1 /BPC 8 /CS /G /F /Fl", Flate (Bin ([1, 2, 3, 4]))(1 .. 6)), Invalid_Document,
                      Diagnostics.Image_Invalid, "truncated filtered data");
      Expect_Failure (Inline ("/W 4 /H 1 /BPC 8 /CS /G /W 5", Bin ([0, 0, 0, 0])), Invalid_Document,
                      Diagnostics.Image_Invalid, "duplicate key");
      Expect_Failure (Inline ("/W 4 /H 1 /BPC 8 /CS /G 7", Bin ([0, 0, 0, 0])), Invalid_Document,
                      Diagnostics.Image_Invalid, "operand in dictionary");
      Expect_Failure (Page_File ("BI /W 1 /H 1 /BPC 8 /CS /G ID", 4, 2), Invalid_Document,
                      Diagnostics.Image_Invalid, "ID at end of content");
      Expect_Failure (Page_File ("q EI Q", 4, 2), Invalid_Document, Diagnostics.Image_Invalid, "EI alone");
      --  A failing candidate's diagnostics do not leak into a successful build.
      declare
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build (Inline ("/W 4 /H 1 /BPC 8 /CS /G /F /Fl", Flate (" EI ")), List, Messages, Result);
         Assert (Result = Success and then not Messages.Has_Error, "candidate diagnostics discarded");
         Assert (DL.Element (List, 1).Kind = Pdflib.Display_Commands.Draw_Image, "draw image command");
      end;
   end Inline_Images;

   ------------------------------------------------------------------

   procedure Limits_And_Painting (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : R.Surface;
   begin
      --  Dimensions are validated before any sample is decoded.
      Expect_Failure (Page_File ("/Im Do", 1, 1, "/Width 40000 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8",
                                 ""),
                      Resource_Limit_Exceeded, Diagnostics.Limit_Exceeded, "oversized width");
      Expect_Failure (Page_File ("/Im Do", 1, 1, "/Width 30000 /Height 30000 /ColorSpace /DeviceGray"
                                 & " /BitsPerComponent 8", ""),
                      Resource_Limit_Exceeded, Diagnostics.Limit_Exceeded, "oversized pixels");
      Expect_Failure (Page_File ("/Im Do", 1, 1, "/Width 0 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8", ""),
                      Invalid_Document, Diagnostics.Image_Invalid, "zero width");
      --  Decoded sample counts must match exactly.
      Expect_Failure (Image_Page (4, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8", Bin ([1, 2, 3])),
                      Invalid_Document, Diagnostics.Image_Invalid, "short samples");
      Expect_Failure (Image_Page (4, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8", Bin ([1, 2, 3, 4, 5])),
                      Invalid_Document, Diagnostics.Image_Invalid, "long samples");
      --  A compression bomb stops at the decoded-stream budget.
      declare
         Profile : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         Profile.Decoded_Stream_Bytes := 65_536;
         Expect_Failure (Image_Page (4, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode",
                                     Flate ([1 .. 1_048_576 => Character'Val (0)])),
                         Resource_Limit_Exceeded, Diagnostics.Limit_Exceeded, "bomb", Profile);
         Profile := Limits.Default_Profile;
         Profile.Image_Decoded_Bytes := 1_000;
         Expect_Failure (Image_Page (100, 100, "/ColorSpace /DeviceGray /BitsPerComponent 8", ""),
                         Resource_Limit_Exceeded, Diagnostics.Limit_Exceeded, "image byte budget", Profile);
      end;
      --  JPX and JBIG2: visible failures, and omitted with a flag in Best_Effort.
      Expect_Failure (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /JPXDecode", "xx"),
                      Unsupported_Feature, Diagnostics.Filter_Unsupported, "JPX");
      Expect_Failure (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /JBIG2Decode", "xx"),
                      Unsupported_Feature, Diagnostics.Filter_Unsupported, "JBIG2");
      declare
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /JPXDecode", "xx"), List,
                Messages, Result, DL.Best_Effort);
         Assert (Result = Incomplete_Rendering and then DL.Is_Built (List) and then not DL.Is_Complete (List),
                 "JPX best effort " & Result'Image);
         Assert (Messages.Flags (Diagnostics.Unsupported_Visible_Content), "JPX flag");
         Assert (not Messages.Has_Error and then Messages.Contains (Diagnostics.Filter_Unsupported),
                 "JPX downgraded to a warning");
         R.Render (List, 72.0, S, Messages, Result);
         Assert (Result = Incomplete_Rendering, "JPX incomplete rendering");
      end;
      --  An image drawn twice is decoded once and stored once.
      declare
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build (Page_File ("q 2 0 0 1 0 0 cm /Im Do Q q 2 0 0 1 2 0 cm /Im Do Q", 4, 1,
                           "/Width 2 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8", Bin ([0, 255])),
                List, Messages, Result);
         Assert (Result = Success and then DL.Length (List) = 2, "two draws");
         Assert (DL.Element (List, 1).Image = 1 and then DL.Element (List, 2).Image = 1, "shared image");
         Assert (DL.Image_Count (List) = 1, "one stored image");
         Assert (DL.Image (List, 1) = (Width => 2, Height => 1, Stencil => False, Has_Alpha => False,
                                       Interpolate => False), "image info");
         R.Render (List, 72.0, S, Messages, Result);
         Assert (Grey (S, 0, 0) = 0 and then Grey (S, 1, 0) = 255 and then Grey (S, 2, 0) = 0
                 and then Grey (S, 3, 0) = 255, "two placements");
      end;
      --  Rotated, clipped image: identical in tiles and in the whole render;
      --  interpolated images too.
      for Smooth in Boolean loop
         declare
            List     : DL.Display_List;
            Messages : Diagnostics.Diagnostic_List;
            Result   : Status;
            Data     : String (1 .. 64);
            Whole    : R.Surface;
            Page     : R.Pixel_Rectangle;
         begin
            for K in Data'Range loop
               Data (K) := Character'Val ((K * 37) mod 256);
            end loop;
            Build (Page_File ("q 10 10 60 50 re W n 40 30 -30 40 45 15 cm /Im Do Q", 100, 100,
                              "/Width 8 /Height 8 /ColorSpace /DeviceGray /BitsPerComponent 8 /Interpolate "
                              & (if Smooth then "true" else "false"), Data), List, Messages, Result);
            Assert (Result = Success, "rotated build");
            declare
               Device : constant Geometry.Matrix := R.Page_Transform (List, 97.0);
            begin
               R.Page_Region (List, 97.0, Page, Result);
               R.Render_Tile (List, Device, Page, Whole, Messages, Result);
               Assert (Result = Success, "whole");
               --  Clip: nothing outside the clip rectangle is painted.
               Assert (R.Pixel (Whole, 5, 5) = (255, 255, 255, 255), "outside clip");
               declare
                  Painted : Natural := 0;
               begin
                  for Y in 0 .. Page.Height - 1 loop
                     for X in 0 .. Page.Width - 1 loop
                        if R.Pixel (Whole, X, Y) /= (255, 255, 255, 255) then
                           Painted := Painted + 1;
                        end if;
                     end loop;
                  end loop;
                  Assert (Painted > 1_000, "rotated image painted" & Painted'Image);
               end;
               declare
                  Y : Natural := 0;
               begin
                  while Y < Page.Height loop
                     declare
                        X : Natural := 0;
                        H : constant Positive := Natural'Min (13, Page.Height - Y);
                     begin
                        while X < Page.Width loop
                           declare
                              W    : constant Positive := Natural'Min (17, Page.Width - X);
                              Tile : R.Surface;
                           begin
                              R.Render_Tile (List, Device, (X, Y, W, H), Tile, Messages, Result);
                              Assert (Result = Success, "tile");
                              for TY in 0 .. H - 1 loop
                                 for TX in 0 .. W - 1 loop
                                    Assert (R.Pixel (Tile, TX, TY) = R.Pixel (Whole, X + TX, Y + TY),
                                            "tile pixel" & Natural'(X + TX)'Image & Natural'(Y + TY)'Image);
                                 end loop;
                              end loop;
                           end;
                           X := X + 17;
                        end loop;
                     end;
                     Y := Y + 13;
                  end loop;
               end;
            end;
         end;
      end loop;
   end Limits_And_Painting;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, JPEG_Images'Access,
                        "P10-01 gray/RGB/CMYK JPEG baseline and progressive, ColorTransform, mismatches");
      Register_Routine (T, CCITT_Images'Access,
                        "P10-02 CCITT K modes, byte align, rows, end of block, BlackIs1, corruption bounded");
      Register_Routine (T, Sampled_Images'Access,
                        "P10-03 1/2/4/8/16-bit Flate images, predictors, Decode, Indexed, stencil and key masks");
      Register_Routine (T, Inline_Images'Access,
                        "P10-04 inline images, EI-like payloads, chained filters, ambiguous and truncated data");
      Register_Routine (T, Limits_And_Painting'Access,
                        "P10-05 oversize, sample mismatch, bomb budget, transform and clip, tiles, JPX/JBIG2");
   end Register_Tests;

end Pdflib.Testing.Test_Images;
