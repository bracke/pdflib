with Ada.Strings.Unbounded;
with AUnit.Assertions;
with Jpeglib.Encoding;
with Jpeglib.Errors;
with Jpeglib.Images;
with Jpeglib.JPEG2000;
with Jpeglib.Results;
with Jpeglib.Streams;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Internal.CCITT;
with Pdflib.Internal.JPX;
with Pdflib.Internal.Test_Support;
with Pdflib.Limits;
with Pdflib.Pages;
with Pdflib.Rendering;
with Pdflib.Testing.Codec_Seeds;
with Pdflib.Testing.ICC_Builder;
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
      Extra_Resources : String := "";
      Broken     : Boolean := False) return Byte_Array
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
      if Broken then
         W.Object (7, "<< /A");   --  malformed: references to it do not resolve
      end if;
      W.Classic_Xref ("<< /Size" & (if Broken then " 8" else " 7") & " /Root 1 0 R >>");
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
      Other_Data    : String := "";
      Broken        : Boolean := False) return Byte_Array
   is (Page_File (Prefix & " q" & Width'Image & " 0 0" & Height'Image & " 0 0 cm /Im Do Q", Width, Height,
                  "/Width" & Width'Image & " /Height" & Height'Image & " " & Dict, Data, Other_Dict, Other_Data,
                  Broken => Broken));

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
      --  An image over the pixel limit is a limit, refused from its dictionary before the decoder runs.
      --  (The DCT adapter's own mapping of jpeglib's limit errors is reached by sbix JPEG glyphs, which
      --  have no dictionary: P08-03 "JPEG pixel limit".)
      declare
         Small : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         Small.Image_Pixels := 255;
         Expect_Failure (Image_Page (16, 16, "/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /DCTDecode",
                                     Gray_Data),
                         Resource_Limit_Exceeded, Diagnostics.Limit_Exceeded, "JPEG over the pixel limit", Small);
      end;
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
      --  Corrupt JPX data; JBIG2 and Crypt: visible failures, and omitted with a flag in Best_Effort.
      Expect_Failure (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /JPXDecode", "xx"),
                      Invalid_Document, Diagnostics.Filter_Data_Corrupt, "corrupt JPX");
      Expect_Failure (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /JBIG2Decode", "xx"),
                      Invalid_Document, Diagnostics.Filter_Data_Corrupt, "corrupt JBIG2");
      declare
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /Crypt", "xx"), List,
                Messages, Result, DL.Best_Effort);
         Assert (Result = Incomplete_Rendering and then DL.Is_Built (List) and then not DL.Is_Complete (List),
                 "unsupported image filter, best effort " & Result'Image);
         Assert (Messages.Flags (Diagnostics.Unsupported_Visible_Content), "unsupported image flag");
         Assert (not Messages.Has_Error and then Messages.Contains (Diagnostics.Filter_Unsupported),
                 "unsupported image downgraded to a warning");
         R.Render (List, 72.0, S, Messages, Result);
         Assert (Result = Incomplete_Rendering, "unsupported image: incomplete rendering");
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


   ------------------------------------------------------------------
   --  JPXDecode (SPECIFICATION D19)
   ------------------------------------------------------------------

   function JPX_Fixture (Name : String) return String is
     (Pdflib.Internal.Test_Support.To_String
        (Pdflib.Internal.Test_Support.Read_File (Pdflib.Internal.Test_Support.Fixture_Dir & "/jpx/" & Name)));

   function At_Byte (Data : String; Index : Natural) return Natural is
     (Character'Pos (Data (Data'First + Index)));

   --  A JP2 file whose colr box is replaced by an ICC (method 2) box holding Profile.
   function With_Profile (File : String; Profile : String) return String is
      function Find (Tag : String) return Natural is
      begin
         for K in File'First .. File'Last - 3 loop
            if File (K .. K + 3) = Tag then
               return K;
            end if;
         end loop;
         raise Program_Error with "no " & Tag;
      end Find;
      function U32 (At_Index : Positive) return Natural is
        (Character'Pos (File (At_Index)) * 2 ** 24 + Character'Pos (File (At_Index + 1)) * 2 ** 16
         + Character'Pos (File (At_Index + 2)) * 2 ** 8 + Character'Pos (File (At_Index + 3)));
      function Be32 (Value : Natural) return String is
        ([Character'Val (Value / 2 ** 24 mod 256), Character'Val (Value / 2 ** 16 mod 256),
          Character'Val (Value / 2 ** 8 mod 256), Character'Val (Value mod 256)]);
      Header  : constant Positive := Find ("jp2h") - 4;
      Colour  : constant Positive := Find ("colr") - 4;
      Old_Box : constant Natural := U32 (Colour);
      New_Box : constant String := Be32 (11 + Profile'Length) & "colr" & Character'Val (2) & Character'Val (0)
                                   & Character'Val (0) & Profile;
      Grown   : constant Natural := U32 (Header) + New_Box'Length - Old_Box;
   begin
      return File (File'First .. Header - 1) & Be32 (Grown) & File (Header + 4 .. Colour - 1) & New_Box
        & File (Colour + Old_Box .. File'Last);
   end With_Profile;

   --  JPEG 2000 memory is operation work (SPECIFICATION D27): the compressed copy, the stored planes
   --  (2 bytes per sample of a channel of at most 16 bits) and jpeglib's working memory, exactly.
   procedure JPX_Memory (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use type Jpeglib.Byte_Count;
      package J2K renames Jpeglib.JPEG2000;

      File : constant Byte_Array :=
        Pdflib.Internal.Test_Support.Read_File (Pdflib.Internal.Test_Support.Fixture_Dir
                                                & "/jpx/ffmpeg-rgb-53-cprl-tiles.jp2");

      --  jpeglib's own statement of the working memory, at Reduce levels discarded.
      function Need (Reduce : Natural) return Byte_Count is
         Data  : Jpeglib.Streams.Byte_Array (1 .. File'Length);
         Opts  : J2K.Options;
         Bytes : Jpeglib.Byte_Count;
         R     : Jpeglib.Results.Result;
      begin
         for K in File'Range loop
            Data (K - File'First + 1) := Jpeglib.Byte (File (K));
         end loop;
         Opts.Reduce := Reduce;
         J2K.Working_Bytes_Needed (Data, Opts, Bytes, R);
         Assert (Jpeglib.Results.Succeeded (R), "Working_Bytes_Needed");
         return Byte_Count (Bytes);
      end Need;

      --  Work bounds the operation; Held bytes, when positive, are first reserved elsewhere in a session of
      --  Work + Held - Short bytes, so that the session, not the operation, is the bound.
      function Decode
        (Work : Byte_Count; Min_Width : Natural := 0; Held : Byte_Count := 0; Short : Byte_Count := 0) return Status
      is
         Env    : Pdflib.Internal.Test_Support.Environment;
         P      : Limits.Limit_Profile := Limits.Default_Profile;
         Item   : Pdflib.Internal.JPX.Decoded;
         Result : Status;
      begin
         P.Operation_Work_Bytes := Work;
         if Held > 0 then
            P.Total_Live_Bytes := Work + Held - Short;
            P.Document_Live_Bytes := Held;
            P.Cache_Bytes := 1;
            P.Memory_Source_Bytes := 1;
         end if;
         Pdflib.Internal.Test_Support.Start (Env, P);
         if Held > 0 then
            Env.Pool.Reserve (Held, Result);
            Assert (Result = Success, "held bytes");
         end if;
         Pdflib.Internal.JPX.Decode (Env.Op, File, Want_Alpha => False, Raw_Index => False, Item => Item,
                                     Result => Result, Min_Width => Min_Width, Min_Height => Min_Width);
         --  Only the decoded samples Item holds stay reserved.
         Assert (Work - Env.Op.Work_Remaining
                 = (if Result = Success then Byte_Count (Item.Width * Item.Height * 3) else 0),
                 "reservations released:" & Byte_Count'Image (Work - Env.Op.Work_Remaining) & " " & Result'Image);
         return Result;
      end Decode;

      Full    : constant Byte_Count := File'Length + 48 * 32 * 3 * 2 + Need (0);
      Reduced : constant Byte_Count := File'Length + 24 * 16 * 3 * 2 + Need (1);
   begin
      Assert (Decode (Full) = Success, "exactly the compressed copy, the planes and jpeglib's need");
      Assert (Decode (Full - 1) = Resource_Limit_Exceeded, "one byte less");
      --  Before D27 jpeglib's working memory was not counted: its need alone was enough.
      Assert (Decode (Need (0) + 48 * 32 * 3 * 2) = Resource_Limit_Exceeded, "the compressed copy is counted");
      Assert (Decode (File'Length + Need (0)) = Resource_Limit_Exceeded, "the planes are counted");
      --  jpeglib's working memory is reserved in the session too, not only capped per operation.
      Assert (Decode (Full, Held => 100_000) = Success, "session total: exact");
      Assert (Decode (Full, Held => 100_000, Short => 1) = Resource_Limit_Exceeded, "session total: one byte less");
      --  A reduced decode needs only its own levels.
      Assert (Reduced < Full, "reduced needs less");
      Assert (Decode (Reduced, Min_Width => 16) = Success, "reduced: exact");
      Assert (Decode (Reduced - 1, Min_Width => 16) = Resource_Limit_Exceeded, "reduced: one byte less");
   end JPX_Memory;

   --  Display_Lists.Build's Image_Resolution: JPEG 2000 images decoded at reduced resolution levels.
   procedure JPX_Reduced (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Gray    : constant String := JPX_Fixture ("pillow-gray-53-lrcp.j2k");
      RGB_Jp2 : constant String := JPX_Fixture ("ffmpeg-rgb-53-cprl-tiles.jp2");

      procedure Build_At
        (File : Byte_Array; Resolution : Long_Float; List : in out DL.Display_List; Label : String)
      is
         Doc      : Documents.Document;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Documents.Open_Memory (Doc, File, Limits.Default_Profile, Result);
         Assert (Result = Success, Label & " open: " & Result'Image);
         DL.Build (List, Doc, 1, Messages, Result, Image_Resolution => Resolution);
         Assert (Result = Success, Label & " build: " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
      end Build_At;

      --  The page rendered at Resolution pixels per point against interleaved 8-bit oracle samples.
      procedure Expect
        (File : Byte_Array; Resolution : Long_Float; Width, Height : Positive; Oracle : String;
         Channels : Positive; Label : String)
      is
         List     : DL.Display_List;
         S        : R.Surface;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build_At (File, Resolution, List, Label);
         Assert (DL.Image_Count (List) = 1, Label & ": one image");
         Assert (DL.Image (List, 1).Width = Width and then DL.Image (List, 1).Height = Height,
                 Label & ": decoded" & DL.Image (List, 1).Width'Image & " x" & DL.Image (List, 1).Height'Image);
         R.Render (List, 72.0 * Resolution, S, Messages, Result);
         Assert (Result = Success and then R.Width (S) = Width and then R.Height (S) = Height, Label & ": render");
         Assert (Oracle'Length = Width * Height * Channels, Label & ": oracle size");
         for Y in 0 .. Height - 1 loop
            for X in 0 .. Width - 1 loop
               declare
                  P : constant Natural := (Y * Width + X) * Channels;
                  V : constant Natural := At_Byte (Oracle, P);
               begin
                  if Channels = 1 then
                     Check_Pixel (S, X, Y, V, V, V, 0, Label);
                  else
                     Check_Pixel (S, X, Y, V, At_Byte (Oracle, P + 1), At_Byte (Oracle, P + 2), 0, Label);
                  end if;
               end;
            end loop;
         end loop;
      end Expect;

      function Size_At (File : Byte_Array; Resolution : Long_Float; Image : Positive := 1) return String is
         List : DL.Display_List;
      begin
         Build_At (File, Resolution, List, "size");
         return DL.Image (List, Image).Width'Image & DL.Image (List, Image).Height'Image;
      end Size_At;

      Gray_Page : constant Byte_Array := Image_Page (60, 42, "/Filter /JPXDecode", Gray);
      RGB_Page  : constant Byte_Array := Image_Page (48, 32, "/Filter /JPXDecode", RGB_Jp2);
   begin
      --  Half the samples are needed: one level is discarded. The references are OpenJPEG's (Pillow reduce).
      Expect (Gray_Page, 0.5, 30, 21, JPX_Fixture ("pillow-gray-53-lrcp.reduce1.oracle.gray"), 1, "gray, reduce 1");
      Expect (RGB_Page, 0.5, 24, 16, JPX_Fixture ("ffmpeg-rgb-53-cprl-tiles.reduce1.oracle.rgb"), 3,
              "sRGB jp2, reduce 1");
      Expect (RGB_Page, 0.25, 12, 8, JPX_Fixture ("ffmpeg-rgb-53-cprl-tiles.reduce2.oracle.rgb"), 3,
              "sRGB jp2, reduce 2");
      --  Never fewer samples than pixels: 0.3 needs 18 x 12.6 of 60 x 42, so one level (30 x 21), not two.
      Assert (Size_At (Gray_Page, 0.3) = " 30 21", "0.3 keeps 30 x 21:" & Size_At (Gray_Page, 0.3));
      --  0.25 needs 15 x 10.5, rounded up to 11 rows, more than the 10.5 two levels down guarantee: one level.
      Assert (Size_At (Gray_Page, 0.25) = " 30 21", "0.25 keeps one level:" & Size_At (Gray_Page, 0.25));
      Assert (Size_At (Gray_Page, 0.2) = " 15 11", "0.2 discards two levels:" & Size_At (Gray_Page, 0.2));
      --  The codestream has two decomposition levels (COD), so no request goes below 15 x 11.
      Assert (Size_At (Gray_Page, 0.01) = " 15 11", "0.01 stops at the levels there are:" & Size_At (Gray_Page, 0.01));
      --  At or above full size, and by default, the image is decoded in full.
      Assert (Size_At (Gray_Page, 1.0) = " 60 42", "1.0 decodes in full");
      Assert (Size_At (Gray_Page, 0.0) = " 60 42", "0 decodes in full");
      --  An image with a soft mask keeps its grid (a /Matte mask must match it).
      Assert (Size_At (Image_Page (60, 42, "/Filter /JPXDecode /SMask 6 0 R", Gray, "",
                                   "/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray"
                                   & " /BitsPerComponent 8", [1 => Character'Val (255)]), 0.25) = " 60 42",
              "an image with /SMask is decoded in full");
      --  Other images are never reduced.
      Assert (Size_At (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8", "ab"), 0.01) = " 2 1",
              "a raw image is unchanged");
      --  Each axis decides on its own: squeezed in one direction only, the other still needs every sample.
      declare
         function One_Axis (Content : String) return String is
            List : DL.Display_List;
         begin
            Build_At (Page_File (Content, 60, 42, "/Width 60 /Height 42 /Filter /JPXDecode", Gray), 1.0, List,
                      "one axis");
            return DL.Image (List, 1).Width'Image & DL.Image (List, 1).Height'Image;
         end One_Axis;
      begin
         Assert (One_Axis (" q 15 0 0 42 0 0 cm /Im Do Q") = " 60 42", "narrow: the height needs every row");
         Assert (One_Axis (" q 60 0 0 10 0 0 cm /Im Do Q") = " 60 42", "flat: the width needs every column");
         Assert (One_Axis (" q 15 0 0 10 0 0 cm /Im Do Q") = " 15 11", "small in both: two levels");
         --  Rotated by 90 degrees the image's width runs along the page's y axis.
         Assert (One_Axis (" q 0 15 -10 0 10 0 cm /Im Do Q") = " 15 11", "rotated, small in both");
         Assert (One_Axis (" q 0 60 -10 0 10 0 cm /Im Do Q") = " 60 42", "rotated, long along the width");
      end;
      --  One image drawn small and large: one decode for each size.
      declare
         File : constant Byte_Array :=
           Page_File (" q 60 0 0 42 0 0 cm /Im Do Q q 15 0 0 10.5 0 0 cm /Im Do Q", 60, 42,
                      "/Width 60 /Height 42 /Filter /JPXDecode", Gray);
         List : DL.Display_List;
      begin
         Build_At (File, 0.5, List, "two sizes");
         Assert (DL.Image_Count (List) = 2, "two decodes:" & DL.Image_Count (List)'Image);
         Assert (DL.Image (List, 1).Width = 30 and then DL.Image (List, 2).Width = 15, "sizes per use");
         Build_At (File, 0.0, List, "two sizes, in full");
         Assert (DL.Image_Count (List) = 1, "in full: decoded once");
      end;
      --  The thumbnail's own scale.
      declare
         Doc        : Documents.Document;
         Page       : Pdflib.Pages.Page_Descriptor;
         Messages   : Diagnostics.Diagnostic_List;
         Result     : Status;
         List       : DL.Display_List;
         Thumb      : R.Surface;
      begin
         Documents.Open_Memory (Doc, Gray_Page, Limits.Default_Profile, Result);
         Pdflib.Pages.Get (Doc, 1, Page, Messages, Result);
         Assert (R.Thumbnail_Resolution (Page, 30, 30) = 0.5, "thumbnail scale");
         DL.Build (List, Doc, 1, Messages, Result, Image_Resolution => R.Thumbnail_Resolution (Page, 30, 30));
         Assert (DL.Image (List, 1).Width = 30, "thumbnail list decodes 30 x 21");
         R.Thumbnail (List, 30, 30, Thumb, Messages, Result);
         Assert (Result = Success and then R.Width (Thumb) = 30 and then R.Height (Thumb) = 21, "thumbnail");
         --  Invalid resolutions.
         DL.Build (List, Doc, 1, Messages, Result, Image_Resolution => -1.0);
         Assert (Result = Invalid_Argument, "negative resolution");
      end;
   end JPX_Reduced;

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


   ------------------------------------------------------------------
   --  JBIG2Decode (SPECIFICATION D19)
   ------------------------------------------------------------------

   function JBIG2_Fixture (Name : String) return String is
     (Pdflib.Internal.Test_Support.To_String
        (Pdflib.Internal.Test_Support.Read_File (Pdflib.Internal.Test_Support.Fixture_Dir & "/jbig2/" & Name)));

   procedure JBIG2_Images (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : R.Surface;

      type Case_Item is record
         Name          : access constant String;
         Width, Height : Positive;
         Globals       : Boolean;
      end record;

      Generic_Arith : aliased constant String := "generic-arith-template-0";
      MMR           : aliased constant String := "generic-mmr-pass_black";
      Unknown       : aliased constant String := "generic-unknown_length-arith";
      Refinement    : aliased constant String := "refinement-page_origin-template-0";
      Text          : aliased constant String := "text-arith-corner-0";
      Symbols       : aliased constant String := "symbols-arith-template-0";
      Huffman       : aliased constant String := "text-huffman-variant-0";
      Halftone      : aliased constant String := "halftone-variant-2";
      Extended      : aliased constant String := "generic-extended-at";

      Cases : constant array (Positive range <>) of Case_Item :=
        [(Generic_Arith'Access, 44, 27, False), (MMR'Access, 23, 6, False), (Unknown'Access, 40, 19, False),
         (Refinement'Access, 40, 26, False), (Text'Access, 60, 30, True), (Symbols'Access, 110, 30, True),
         (Huffman'Access, 80, 34, True), (Halftone'Access, 60, 50, False), (Extended'Access, 52, 25, False)];

      --  Whether the expected page (1 = black, rows packed MSB first) is black at (X, Y).
      function Black (Expected : String; Width, X, Y : Natural) return Boolean is
        ((Character'Pos (Expected (Expected'First + Y * ((Width + 7) / 8) + X / 8)) / 2 ** (7 - X mod 8)) mod 2 = 1);

      function Page_Of (C : Case_Item; Dict : String; Prefix : String := "") return Byte_Array is
        (Image_Page (C.Width, C.Height, "/Filter /JBIG2Decode " & Dict
                     & (if C.Globals then " /DecodeParms << /JBIG2Globals 6 0 R >>" else ""),
                     JBIG2_Fixture (C.Name.all & ".jb2"), Prefix => Prefix,
                     Other_Dict => (if C.Globals then "/Comment (JBIG2 globals)" else ""),
                     Other_Data => (if C.Globals then JBIG2_Fixture (C.Name.all & ".globals") else "")));
   begin
      --  Every page, every pixel, against the page the T.88 test encoder coded
      --  (Poppler and MuPDF decode the same streams to it).
      for C of Cases loop
         declare
            Expected : constant String := JBIG2_Fixture (C.Name.all & ".expected");
            Blacks   : Natural := 0;
         begin
            Assert (Expected'Length = (C.Width + 7) / 8 * C.Height, C.Name.all & ": expected size");
            Draw (Page_Of (C, "/ColorSpace /DeviceGray /BitsPerComponent 1"), S, C.Name.all);
            for Y in 0 .. C.Height - 1 loop
               for X in 0 .. C.Width - 1 loop
                  declare
                     V : constant Natural := (if Black (Expected, C.Width, X, Y) then 0 else 255);
                  begin
                     Blacks := Blacks + (if V = 0 then 1 else 0);
                     Check_Pixel (S, X, Y, V, V, V, 0, C.Name.all);
                  end;
               end loop;
            end loop;
            Assert (Blacks > 0 and then Blacks < C.Width * C.Height, C.Name.all & ": both colours occur");
         end;
      end loop;
      --  An image mask paints the black pixels in the fill colour; Decode [1 0] inverts a gray image.
      declare
         C        : constant Case_Item := Cases (5);
         Expected : constant String := JBIG2_Fixture (C.Name.all & ".expected");
      begin
         Draw (Page_Of (C, "/ImageMask true", Prefix => "1 0 0 rg"), S, "mask");
         for Y in 0 .. C.Height - 1 loop
            for X in 0 .. C.Width - 1 loop
               if Black (Expected, C.Width, X, Y) then
                  Check_Pixel (S, X, Y, 255, 0, 0, 0, "mask paints black pixels");
               else
                  Check_Pixel (S, X, Y, 255, 255, 255, 0, "mask leaves white pixels");
               end if;
            end loop;
         end loop;
         Draw (Page_Of (C, "/ColorSpace /DeviceGray /BitsPerComponent 1 /Decode [1 0]"), S, "decode");
         for Y in 0 .. C.Height - 1 loop
            for X in 0 .. C.Width - 1 loop
               declare
                  V : constant Natural := (if Black (Expected, C.Width, X, Y) then 255 else 0);
               begin
                  Check_Pixel (S, X, Y, V, V, V, 0, "Decode [1 0]");
               end;
            end loop;
         end loop;
      end;
      --  Failures.
      declare
         C       : constant Case_Item := Cases (5);
         G       : constant Case_Item := Cases (1);
         Data    : constant String := JBIG2_Fixture (G.Name.all & ".jb2");
         Profile : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         Expect_Failure (Image_Page (C.Width, C.Height, "/Filter /JBIG2Decode /ColorSpace /DeviceGray"
                                     & " /BitsPerComponent 1", JBIG2_Fixture (C.Name.all & ".jb2")),
                         Invalid_Document, Diagnostics.Filter_Data_Corrupt, "symbols in missing globals");
         Expect_Failure (Image_Page (C.Width, C.Height, "/Filter /JBIG2Decode /ColorSpace /DeviceGray"
                                     & " /BitsPerComponent 1 /DecodeParms << /JBIG2Globals 3 >>",
                                     JBIG2_Fixture (C.Name.all & ".jb2")),
                         Invalid_Document, Diagnostics.Filter_Parameters_Invalid, "globals not a stream");
         Expect_Failure (Image_Page (G.Width, G.Height, "/Filter /JBIG2Decode /ColorSpace /DeviceGray"
                                     & " /BitsPerComponent 8", Data),
                         Invalid_Document, Diagnostics.Image_Invalid, "8 bits per component");
         Expect_Failure (Image_Page (G.Width + 1, G.Height, "/Filter /JBIG2Decode /ColorSpace /DeviceGray"
                                     & " /BitsPerComponent 1", Data),
                         Invalid_Document, Diagnostics.Image_Invalid, "width mismatch");
         Expect_Failure (Image_Page (G.Width, G.Height, "/Filter /JBIG2Decode /ColorSpace /DeviceGray"
                                     & " /BitsPerComponent 1", Data (Data'First .. Data'First + 40)),
                         Invalid_Document, Diagnostics.Filter_Data_Corrupt, "truncated stream");
         Profile.Image_Pixels := 1_187;   --  44 x 27 - 1
         Expect_Failure (Image_Page (G.Width, G.Height, "/Filter /JBIG2Decode /ColorSpace /DeviceGray"
                                     & " /BitsPerComponent 1", Data),
                         Resource_Limit_Exceeded, Diagnostics.Limit_Exceeded, "pixel limit", Profile);
      end;
   end JBIG2_Images;


   --  The hexadecimal copies in Codec_Seeds equal their fixtures.
   --  Header, mask, codec and limit paths of image XObjects (SPECIFICATION D19).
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

   procedure Frozen_Codec_Seeds (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      function Hex_Of (Data : String) return String is
         Digits_Text : constant String := "0123456789ABCDEF";
         Text        : String (1 .. 2 * Data'Length);
      begin
         for K in Data'Range loop
            Text (2 * (K - Data'First) + 1) := Digits_Text (Character'Pos (Data (K)) / 16 + 1);
            Text (2 * (K - Data'First) + 2) := Digits_Text (Character'Pos (Data (K)) mod 16 + 1);
         end loop;
         return Text;
      end Hex_Of;
   begin
      Assert (Hex_Of (JPX_Fixture ("pillow-rgb-97-pcrl-layers.jp2")) = Codec_Seeds.JP2_RGB, "JP2 seed");
      Assert (Hex_Of (JBIG2_Fixture ("text-arith-corner-0.jb2")) = Codec_Seeds.JBIG2_Text, "JBIG2 seed");
      Assert (Hex_Of (JBIG2_Fixture ("text-arith-corner-0.globals")) = Codec_Seeds.JBIG2_Globals, "globals seed");
   end Frozen_Codec_Seeds;

   --  Inline image dictionaries and data extents at the edges: operands
   --  before BI, keyword and reference values, the key limit, ID without its
   --  white space, EI before a delimiter, images that need a later feature
   --  and more EI candidates than are tried.
   procedure Inline_Image_Edges (T : in out AUnit.Test_Cases.Test_Case'Class) is
      use Ada.Strings.Unbounded;
      pragma Unreferenced (T);
      Gray : constant String := "/W 4 /H 1 /BPC 8 /CS /G";
      Data : constant String := Bin ([0, 85, 170, 255]);
      Many : Unbounded_String;
      Keys : Unbounded_String;
      S    : R.Surface;
   begin
      Expect_Failure (Page_File ("1 BI " & Gray & " ID " & Data & " EI", 4, 2), Invalid_Document,
                      Diagnostics.Operator_Operands_Invalid, "operand before BI");
      Expect_Failure (Page_File ("BI /W foo ID " & Data & " EI", 4, 2), Invalid_Document,
                      Diagnostics.Image_Invalid, "keyword value");
      Expect_Failure (Page_File ("BI /W", 4, 2), Invalid_Document, Diagnostics.Image_Invalid, "value at the end");
      Expect_Failure (Page_File ("BI /W 1 0 R /H 1 ID " & Data & " EI", 4, 2), Invalid_Document,
                      Diagnostics.Image_Invalid, "reference value");
      Expect_Failure (Page_File ("BI " & Gray & " ID<00> EI", 4, 2), Invalid_Document,
                      Diagnostics.Image_Invalid, "no white space after ID");
      for K in 1 .. 65 loop
         Append (Keys, "/K" & Writer.Img (Long_Long_Integer (K)) & " 1 ");
      end loop;
      Expect_Failure (Page_File ("BI " & To_String (Keys) & "ID " & Data & " EI", 4, 2), Resource_Limit_Exceeded,
                      Diagnostics.Limit_Exceeded, "65 keys");
      --  EI may be followed directly by a delimiter.
      Draw (Page_File ("q 4 0 0 1 0 1 cm BI " & Gray & " ID " & Data & " EI/T MP Q", 4, 2), S, "EI before /");
      Assert (Grey (S, 1, 0) = 85, "image before a delimiter drawn");
      --  An inline image with /OC needs a later phase: Strict fails, Best_Effort
      --  omits it and continues after EI, for unfiltered and filtered data.
      for Filtered in Boolean loop
         declare
            Head : constant String := Gray & " /OC /X" & (if Filtered then " /F /AHx" else "");
            Body_Text : constant String := (if Filtered then "00 55 AA FF>" else Data);
            File : constant Byte_Array :=
              Page_File ("q 4 0 0 1 0 1 cm BI " & Head & " ID " & Body_Text & " EI Q 0 0 1 rg 0 0 4 1 re f", 4, 2);
            List     : DL.Display_List;
            Messages : Diagnostics.Diagnostic_List;
            Result   : Status;
         begin
            Expect_Failure (File, Unsupported_Feature, Diagnostics.Feature_Unsupported, "inline /OC");
            Build (File, List, Messages, Result, DL.Best_Effort);
            if Filtered then
               --  A filtered extent stays unproven: never read further as operators.
               Assert (Result = Unsupported_Feature, "filtered inline /OC in Best_Effort: " & Result'Image);
            else
               Assert (Result = Incomplete_Rendering and then DL.Length (List) = 1
                       and then DL.Element (List, 1).Kind = Pdflib.Display_Commands.Fill_Path,
                       "inline /OC omitted in Best_Effort: " & Result'Image);
            end if;
         end;
      end loop;
      --  At most 32 EI candidates are tried.
      for K in 1 .. 33 loop
         Append (Many, "zz EI ");
      end loop;
      Expect_Failure (Page_File ("BI " & Gray & " /F /AHx ID " & To_String (Many) & "00>", 4, 2), Invalid_Document,
                      Diagnostics.Image_Invalid, "too many candidates");
   end Inline_Image_Edges;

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
      Register_Routine (T, Inline_Image_Edges'Access,
                        "P10-04 inline image operands, keyword and reference values, key limit, EI candidates");
      Register_Routine (T, Limits_And_Painting'Access,
                        "P10-05 oversize, sample mismatch, bomb budget, transform and clip, tiles, JPX/JBIG2");
      Register_Routine (T, JPX_Memory'Access,
                        "P10-05 JPXDecode memory: compressed copy, planes and jpeglib work are operation work");
      Register_Routine (T, JPX_Reduced'Access,
                        "P10-05 JPXDecode at reduced resolution levels for Image_Resolution and thumbnails");
      Register_Routine (T, JPX_Images'Access,
                        "P10-05 JPXDecode: codestreams and JP2, palettes, sYCC, 16-bit, SMaskInData, ICC, limits");
      Register_Routine (T, JBIG2_Images'Access,
                        "P10-05 JBIG2Decode: generic, MMR, refinement, text, symbols, halftone, globals, masks");
      Register_Routine (T, Image_Edges'Access,
                        "P10-05 unresolved and malformed image entries, empty codec data, JPX colour, limits, CCITT");
      Register_Routine (T, Frozen_Codec_Seeds'Access, "P10-05 frozen codec seeds");
   end Register_Tests;

end Pdflib.Testing.Test_Images;
