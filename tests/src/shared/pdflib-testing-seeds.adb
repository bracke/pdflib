with Ada.Unchecked_Deallocation;
with Jpeglib.Encoding;
with Jpeglib.Images;
with Jpeglib.Results;
with Jpeglib.Streams;
with Pdflib.Testing.Codec_Seeds;
with Pdflib.Testing.Encryptor;
with Pdflib.Testing.Fixtures;
with Pdflib.Testing.Font_Builder;
with Pdflib.Testing.ICC_Builder;
with Pdflib.Testing.Writer;
with Zlib;

package body Pdflib.Testing.Seeds is

   use type Interfaces.Unsigned_64;
   use type Zlib.Status_Code;

   package FB renames Pdflib.Testing.Font_Builder;

   function U (Text : String) return Unbounded_String renames To_Unbounded_String;

   function Img (Value : Integer) return String is
      S : constant String := Integer'Image (Value);
   begin
      return (if Value < 0 then S else S (S'First + 1 .. S'Last));
   end Img;

   ---------------------------------------------------------------------------
   --  Encoders for seed streams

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
         if Status /= Zlib.Ok then
            raise Program_Error with "seed deflate";
         end if;
         for K in Output'Range loop
            Text (K - Output'First + 1) := Character'Val (Natural (Output (K)));
         end loop;
         return Text;
      end;
   end Flate;

   function Hex (Data : String) return String is
      Digits_Text : constant String := "0123456789ABCDEF";
      Result      : Unbounded_String;
   begin
      for C of Data loop
         Append (Result, Digits_Text (Character'Pos (C) / 16 + 1));
         Append (Result, Digits_Text (Character'Pos (C) mod 16 + 1));
      end loop;
      return To_String (Result) & ">";
   end Hex;

   function ASCII85 (Data : String) return String is
      Result : Unbounded_String;
      K      : Positive := Data'First;
   begin
      while K <= Data'Last loop
         declare
            N     : constant Natural := Natural'Min (4, Data'Last - K + 1);
            Value : Interfaces.Unsigned_64 := 0;
            Group : String (1 .. 5);
         begin
            for J in 0 .. 3 loop
               Value := Value * 256
                 + (if J < N then Interfaces.Unsigned_64 (Character'Pos (Data (K + J))) else 0);
            end loop;
            if N = 4 and then Value = 0 then
               Append (Result, 'z');
            else
               for J in reverse Group'Range loop
                  Group (J) := Character'Val (33 + Natural (Value mod 85));
                  Value := Value / 85;
               end loop;
               Append (Result, Group (1 .. N + 1));
            end if;
            K := K + N;
         end;
      end loop;
      return To_String (Result) & "~>";
   end ASCII85;

   function Run_Length (Data : String) return String is
      Result : Unbounded_String;
      K      : Positive := Data'First;
   begin
      while K <= Data'Last loop
         declare
            N : constant Natural := Natural'Min (128, Data'Last - K + 1);
         begin
            Append (Result, Character'Val (N - 1));
            Append (Result, Data (K .. K + N - 1));
            K := K + N;
         end;
      end loop;
      return To_String (Result) & Character'Val (128);
   end Run_Length;

   function Bytes (Count : Natural; Start : Natural := 7) return String is
      Result : String (1 .. Count);
      Value  : Natural := Start;
   begin
      for C of Result loop
         Value := (Value * 1_103 + 4_721) mod 65_521;
         C := Character'Val (Value mod 256);
      end loop;
      return Result;
   end Bytes;

   function JPEG (Size : Positive) return String is
      Input   : aliased Jpeglib.Streams.Byte_Array := [1 .. Size * Size * 3 => 0];
      procedure Free is new Ada.Unchecked_Deallocation
        (Jpeglib.Streams.Byte_Array, Jpeglib.Streams.Byte_Array_Access);
      Storage : Jpeglib.Streams.Byte_Array_Access := new Jpeglib.Streams.Byte_Array (1 .. Size * Size * 4 + 4_096);
      Target  : aliased Jpeglib.Streams.Fixed_Buffer_Destination;
      Coder   : Jpeglib.Encoding.Encoder;
      Outcome : Jpeglib.Results.Result;
   begin
      for K in Input'Range loop
         Input (K) := Jpeglib.Byte ((K * 37) mod 256);
      end loop;
      Jpeglib.Streams.Open (Target, Storage);
      Jpeglib.Encoding.Initialize (Coder, Target'Access, (Quality => 75, others => <>));
      Outcome := Jpeglib.Encoding.Encode_Image
        (Coder, (Descriptor => (Width => Jpeglib.Image_Width (Size), Height => Jpeglib.Image_Height (Size),
                                Format => Jpeglib.Images.RGB_24, Stride => Jpeglib.Row_Stride (Size * 3),
                                Accessible_Bytes => Jpeglib.Byte_Count (Input'Length)),
                 Storage => Input'Unchecked_Access));
      if not Jpeglib.Results.Succeeded (Outcome) then
         Free (Storage);
         raise Program_Error with "seed JPEG";
      end if;
      declare
         Last   : constant Natural := Natural (Jpeglib.Streams.Offset (Target));
         Result : String (1 .. Last);
      begin
         for K in Result'Range loop
            Result (K) := Character'Val (Natural (Storage (K)));
         end loop;
         Free (Storage);
         return Result;
      end;
   end JPEG;

   function Widths return String is
      Result : Unbounded_String := U ("[250");
   begin
      for Code in 33 .. 97 loop
         Append (Result, (case Code is
                             when 65 => " 700", when 66 => " 600", when 67 => " 1300", when 68 => " 500",
                             when 97 => " 200", when others => " 0"));
      end loop;
      return To_String (Result) & "]";
   end Widths;

   ---------------------------------------------------------------------------
   --  Seeds

   procedure Add (Item : in out Model; Number : Positive; Text : String) is
   begin
      Item.Objects.Append (Object_Item'(Number => Number, Dict => U (Text), others => <>));
   end Add;

   procedure Add_Stream (Item : in out Model; Number : Positive; Dict : String; Data : String;
                         Binary : Boolean := False) is
   begin
      Item.Objects.Append (Object_Item'(Number => Number, Dict => U (Dict), Data => U (Data), Is_Stream => True,
                                        Binary => Binary));
   end Add_Stream;

   --  Catalog 1, pages 2, page 3 with Resources and content 4.
   function Page (Resources : String; Content : String; Page_Extra : String := ""; Catalog_Extra : String := "")
                  return Model
   is
      Item : Model;
   begin
      Add (Item, 1, "<< /Type /Catalog /Pages 2 0 R" & Catalog_Extra & " >>");
      Add (Item, 2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 200] >>");
      Add (Item, 3, "<< /Type /Page /Parent 2 0 R /Resources << " & Resources & " >> /Contents 4 0 R"
           & Page_Extra & " >>");
      Add_Stream (Item, 4, "", Content);
      return Item;
   end Page;

   Descriptor_Tail : constant String :=
     " /FontBBox [0 0 1300 500] /ItalicAngle 0 /Ascent 800 /Descent -200 /CapHeight 500 /StemV 80";

   function Graphics return Model is
      Item : Model := Page
        ("/ExtGState << /GS1 << /LW 2 /CA 0.5 /ca 0.7 /BM /Multiply /D [[3 2] 1] /LC 1 /LJ 2 /ML 4 >> >>"
         & " /ColorSpace << /CS1 [/ICCBased 5 0 R] /CS2 [/Indexed /DeviceRGB 1 <FF000000FF00>]"
         & " /CS3 [/Separation /Spot /DeviceCMYK 6 0 R] /CS4 [/DeviceN [/A /B] /DeviceRGB 7 0 R"
         & " << /Subtype /NChannel >>]"
         & " /CS7 [/Separation /None /DeviceGray << /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >>]"
         & " /CS8 [/Indexed [/Separation /Spot /DeviceCMYK 6 0 R] 1 <00FF>] /CS9 [/ICCBased 8 0 R]"
         & " /CS10 [/ICCBased 9 0 R]"
         & " /CS5 [/Lab << /WhitePoint [0.95 1 1.09] /Range [-100 100 -100 100] >>]"
         & " /CS6 [/CalRGB << /WhitePoint [0.95 1 1.09] /Gamma [2.2 2.2 2.2] >>] >>",
         "q 1 0 0 1 10 10 cm 2 w 1 J 1 j [4 2] 0 d 0.2 0.4 0.6 RG 1 0 0 rg 10 10 m 50 10 l 60 40 70 50 80 10 c"
         & " 90 20 100 30 v 110 40 120 50 y h B Q q /GS1 gs 0.5 g 20 20 50 50 re f* 0 0 0 1 k 30 30 40 40 re W n"
         & " 1 0 0 0 K 0 0 100 100 re S 5 5 m 5 5 l S 0 w 1 1 m 199 199 l s Q /CS1 cs 0.1 0.2 0.3 sc"
         & " 5 5 10 10 re f /CS2 cs 1 sc 15 5 10 10 re f 25 5 10 10 re b"
         & " 35 5 10 10 re b* /CS5 cs 50 10 -10 sc 45 5 10 10 re F /CS6 cs 0.3 0.3 0.3 sc 55 5 10 10 re B*"
         & " /DeviceGray CS 0.5 SC 0 0 m 10 0 l 10 10 l W* n 1 i /Perceptual ri 10 M"
         & " /CS3 cs 0.5 sc 65 5 10 10 re f /CS4 CS 0.2 0.7 SC 75 5 10 10 re S /CS7 cs 1 sc 85 5 10 10 re f"
         & " /CS8 cs 1 sc 95 5 10 10 re f /CS9 cs 0.1 0.2 0.3 0.4 sc 105 5 10 10 re f /CS10 cs 0.6 sc"
         & " 115 5 10 10 re f"
         & " BX /Unknown op EX /Tag MP /Tag << /K 1 >> DP");
   begin
      Add_Stream (Item, 5, "/N 3 /Alternate /DeviceRGB", ICC_Builder.RGB_Matrix (ICC_Builder.Parametric),
                  Binary => True);
      Add (Item, 6, "<< /FunctionType 2 /Domain [0 1] /C0 [0 0 0 0] /C1 [1 0.5 0 0] /N 1 >>");
      Add_Stream (Item, 7, "/FunctionType 0 /Domain [0 1 0 1] /Range [0 1 0 1 0 1] /Size [2 2] /BitsPerSample 8",
                  Bytes (12), Binary => True);
      Add_Stream (Item, 8, "/N 4", ICC_Builder.CMYK_AtoB (Grid => 3), Binary => True);
      Add_Stream (Item, 9, "/N 1 /Alternate /DeviceGray", ICC_Builder.Gray (ICC_Builder.Quarter), Binary => True);
      return Item;
   end Graphics;

   function Shadings return Model is
      Item : Model := Page
        ("/Shading << /Sh1 << /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 200 0] /Function 5 0 R"
         & " /Extend [true true] >> /Sh2 << /ShadingType 3 /ColorSpace /DeviceRGB /Coords [100 100 0 100 100 80]"
         & " /Function 6 0 R >> /Sh3 << /ShadingType 1 /ColorSpace /DeviceRGB /Domain [0 1 0 1]"
         & " /Matrix [100 0 0 100 0 0] /Function 7 0 R >> /Sh4 8 0 R >>"
         & " /Pattern << /P1 9 0 R /P2 << /PatternType 2 /Shading << /ShadingType 2 /ColorSpace /DeviceGray"
         & " /Coords [0 0 0 200] /Function << /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 2 >> >> >>"
         & " /P3 10 0 R >> /ColorSpace << /PCS [/Pattern /DeviceRGB] >>",
         "/Sh1 sh q 0 0 50 50 re W n /Sh2 sh Q q 50 0 50 50 re W n /Sh1 sh Q"
         & " /Pattern cs /P1 scn 60 60 40 40 re f /P2 scn 0 60 40 40 re f"
         & " /PCS cs 0.2 0.4 0.6 /P3 scn 110 60 40 40 re f");
   begin
      Add (Item, 5, "<< /FunctionType 2 /Domain [0 1] /C0 [1 0 0] /C1 [0 0 1] /N 1 >>");
      Add (Item, 6, "<< /FunctionType 3 /Domain [0 1] /Functions [5 0 R 5 0 R] /Bounds [0.5] /Encode [0 1 1 0] >>");
      Add_Stream (Item, 7, "/FunctionType 0 /Domain [0 1 0 1] /Range [0 1 0 1 0 1] /Size [2 2] /BitsPerSample 8"
                  & " /Order 1", Bytes (12), Binary => True);
      Add_Stream (Item, 8, "/ShadingType 4 /ColorSpace /DeviceRGB /BitsPerCoordinate 8 /BitsPerComponent 8"
                  & " /BitsPerFlag 8 /Decode [0 200 0 200 0 1 0 1 0 1]",
                  Character'Val (0) & Character'Val (10) & Character'Val (10) & Bytes (3, 1)
                  & Character'Val (0) & Character'Val (150) & Character'Val (20) & Bytes (3, 2)
                  & Character'Val (0) & Character'Val (80) & Character'Val (150) & Bytes (3, 3), Binary => True);
      Add_Stream (Item, 9, "/PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 10 10] /XStep 10 /YStep 10"
                  & " /Resources << >> /Matrix [1 0 0 1 3 3]", "1 0 0 rg 0 0 5 5 re f 0 0 1 rg 5 5 5 5 re f");
      Add_Stream (Item, 10, "/PatternType 1 /PaintType 2 /TilingType 2 /BBox [0 0 8 8] /XStep 8 /YStep 8"
                  & " /Resources << >>", "0 0 4 4 re f");
      return Item;
   end Shadings;

   function Transparency return Model is
      Item : Model := Page
        ("/XObject << /Fm1 5 0 R /Fm2 7 0 R >> /ExtGState << /GS2 << /SMask << /S /Luminosity /G 6 0 R"
         & " /BC [0] /TR /Identity >> >> /GS3 << /SMask << /S /Alpha /G 6 0 R >> /BM /Screen >>"
         & " /GS4 << /SMask /None /BM [/Overlay /Normal] /AIS true /TK false >> >>",
         "q /GS2 gs /Fm1 Do Q q /GS3 gs /Fm1 Do Q q /GS4 gs 1 0 0 1 50 50 cm /Fm2 Do Q"
         & " q /GS3 gs 0 1 0 rg 10 10 180 180 re f Q");
   begin
      Add_Stream (Item, 5, "/Type /XObject /Subtype /Form /BBox [0 0 100 100] /Group << /S /Transparency /I true"
                  & " /K false /CS /DeviceRGB >> /Resources << /ExtGState << /G << /ca 0.5 /BM /Darken >> >> >>",
                  "/G gs 1 0 0 rg 10 10 60 60 re f 0 0 1 rg 30 30 60 60 re f");
      Add_Stream (Item, 6, "/Type /XObject /Subtype /Form /BBox [0 0 200 200] /Group << /S /Transparency"
                  & " /CS /DeviceGray >>", "0.8 g 0 0 100 200 re f 0.2 g 100 0 100 200 re f");
      Add_Stream (Item, 7, "/Type /XObject /Subtype /Form /BBox [0 0 50 50] /Matrix [1 0 0 1 0 0]"
                  & " /Group << /S /Transparency /K true >> /Resources << /XObject << /Inner 5 0 R >> >>",
                  "/Inner Do 0.5 0.5 0.5 rg 0 0 25 25 re f");
      return Item;
   end Transparency;

   --  The bytes of a hexadecimal string (Codec_Seeds).
   function Unhex (Text : String) return String is
      function Nibble (C : Character) return Natural is
        (if C in '0' .. '9' then Character'Pos (C) - Character'Pos ('0')
         else Character'Pos (C) - Character'Pos ('A') + 10);
      Data : String (1 .. Text'Length / 2);
   begin
      for K in Data'Range loop
         Data (K) := Character'Val
           (16 * Nibble (Text (Text'First + 2 * K - 2)) + Nibble (Text (Text'First + 2 * K - 1)));
      end loop;
      return Data;
   end Unhex;

   function Images return Model is
      RGB  : constant String := Bytes (8 * 8 * 3);
      Rows : Unbounded_String;
      Item : Model := Page
        ("/XObject << /Im1 5 0 R /Im2 6 0 R /Im3 7 0 R /Im4 8 0 R /Im5 9 0 R /Im6 10 0 R /Im7 11 0 R"
         & " /Im8 12 0 R /Im9 15 0 R /Im10 16 0 R >>",
         "q 20 0 0 20 0 0 cm /Im1 Do Q q 20 0 0 20 20 0 cm /Im2 Do Q q 1 0 0 rg 20 0 0 20 40 0 cm /Im3 Do Q"
         & " q 20 0 0 20 60 0 cm /Im4 Do Q q 20 0 0 20 80 0 cm /Im5 Do Q q 20 0 0 20 100 0 cm /Im6 Do Q"
         & " q 20 0 0 20 120 0 cm /Im7 Do Q q 20 0 0 -20 140 20 cm /Im8 Do Q"
         & " q 30 0 0 21 0 70 cm /Im9 Do Q q 1 0 0 rg 30 0 0 15 40 70 cm /Im10 Do Q"
         & " q 10 0 0 10 0 50 cm BI /W 2 /H 2 /CS /G /BPC 8 /I true ID "
         & Character'Val (0) & Character'Val (255) & Character'Val (255) & Character'Val (0) & " EI Q"
         & " q 10 0 0 10 20 50 cm BI /W 4 /H 1 /IM true /D [1 0] /F /AHx ID F0> EI Q");
   begin
      for Row in 0 .. 7 loop
         Append (Rows, Character'Val (Row mod 5) & RGB (Row * 24 + 1 .. Row * 24 + 24));
      end loop;
      Add_Stream (Item, 5, "/Type /XObject /Subtype /Image /Width 8 /Height 8 /ColorSpace /DeviceRGB"
                  & " /BitsPerComponent 8 /Filter /FlateDecode /DecodeParms << /Predictor 15 /Colors 3"
                  & " /Columns 8 >> /Interpolate true", Flate (To_String (Rows)), Binary => True);
      Add_Stream (Item, 6, "/Type /XObject /Subtype /Image /Width 4 /Height 4 /ColorSpace /DeviceGray"
                  & " /BitsPerComponent 8 /Filter /ASCIIHexDecode /Decode [1 0]", Hex (Bytes (16)));
      Add_Stream (Item, 7, "/Type /XObject /Subtype /Image /Width 8 /Height 8 /ImageMask true"
                  & " /Filter /ASCII85Decode", ASCII85 (Bytes (8)));
      Add_Stream (Item, 8, "/Type /XObject /Subtype /Image /Width 4 /Height 4 /ColorSpace /DeviceCMYK"
                  & " /BitsPerComponent 8 /Filter /RunLengthDecode", Run_Length (Bytes (64)), Binary => True);
      Add_Stream (Item, 9, "/Type /XObject /Subtype /Image /Width 8 /Height 8 /ColorSpace /DeviceRGB"
                  & " /BitsPerComponent 8 /Filter /DCTDecode", JPEG (8), Binary => True);
      Add_Stream (Item, 10, "/Type /XObject /Subtype /Image /Width 8 /Height 8 /ColorSpace /DeviceGray"
                  & " /BitsPerComponent 1 /Filter /CCITTFaxDecode /DecodeParms << /K -1 /Columns 8 /Rows 8"
                  & " /BlackIs1 false >>", Character'Val (255) & Character'Val (0) & Character'Val (16)
                  & Character'Val (1), Binary => True);
      Add_Stream (Item, 11, "/Type /XObject /Subtype /Image /Width 4 /Height 4"
                  & " /ColorSpace [/Indexed /DeviceRGB 3 <FF0000 00FF00 0000FF FFFFFF>] /BitsPerComponent 2"
                  & " /SMask 13 0 R /Mask [0 1]", Bytes (4), Binary => True);
      Add_Stream (Item, 12, "/Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB"
                  & " /BitsPerComponent 16 /Mask 14 0 R /Filter [/ASCIIHexDecode /FlateDecode]",
                  Hex (Flate (Bytes (24))));
      Add_Stream (Item, 13, "/Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceGray"
                  & " /BitsPerComponent 8", Bytes (4, 3), Binary => True);
      Add_Stream (Item, 14, "/Type /XObject /Subtype /Image /Width 2 /Height 2 /ImageMask true",
                  Character'Val (16#40#) & Character'Val (16#80#), Binary => True);
      Add_Stream (Item, 15, "/Type /XObject /Subtype /Image /Width 60 /Height 42 /Filter /JPXDecode"
                  & " /SMaskInData 1", Unhex (Codec_Seeds.JP2_RGB), Binary => True);
      Add_Stream (Item, 16, "/Type /XObject /Subtype /Image /Width 60 /Height 30 /ImageMask true"
                  & " /Filter /JBIG2Decode /DecodeParms << /JBIG2Globals 17 0 R >>",
                  Unhex (Codec_Seeds.JBIG2_Text), Binary => True);
      Add_Stream (Item, 17, "/Comment (JBIG2 globals)", Unhex (Codec_Seeds.JBIG2_Globals), Binary => True);
      return Item;
   end Images;

   function Fonts return Model is
      Item : Model := Page
        ("/Font << /F1 5 0 R /F2 8 0 R /F3 11 0 R /F4 15 0 R /F5 17 0 R /F6 18 0 R /F7 21 0 R /F8 23 0 R /F9 26 0 R"
         & " /F10 29 0 R /F11 32 0 R /F12 35 0 R >>",
         "BT /F1 12 Tf 10 150 Td 1 Tc 2 Tw 110 Tz 14 TL 1 Ts (ABC) Tj T* [(A) -200 (B) 50 (D)] TJ (D) '"
         & " 1 2 (A) "" /F2 10 Tf 10 120 Td (AB) Tj /F3 10 Tf 0 -12 Td <0001006400C8012C> Tj"
         & " /F4 10 Tf 1 0 0 1 10 90 Tm (a) Tj /F5 10 Tf 3 Tr 0 -12 TD (Hello) Tj /F1 10 Tf 7 Tr (A) Tj 0 Tr"
         & " /Span << /ActualText (fi) >> BDC /F6 10 Tf (AB) Tj EMC /F7 10 Tf 2 Tr (BA) Tj 4 Tr (C) Tj ET"
         & " BT /F1 8 Tf 0.5 0 0 0.5 100 20 Tm 1 Tr (ABCD) Tj 5 Tr (AB) Tj 6 Tr (CD) Tj 0 Tr ET"
         & " BT /F8 9 Tf 10 30 Td (ABCa ) Tj ET BT /F9 9 Tf 10 40 Td (ABC) Tj ET"
         & " BT /F10 9 Tf 10 50 Td (AB) Tj ET BT /F11 9 Tf 10 60 Td (AAB) Tj ET BT /F12 9 Tf 10 70 Td (A) Tj ET");
   begin
      Add (Item, 5, "<< /Type /Font /Subtype /TrueType /BaseFont /TestTT /FirstChar 32 /LastChar 97 /Widths "
           & Widths & " /Encoding /WinAnsiEncoding /FontDescriptor 6 0 R /ToUnicode 20 0 R >>");
      Add (Item, 6, "<< /Type /FontDescriptor /FontName /TestTT /Flags 32" & Descriptor_Tail
           & " /FontFile2 7 0 R >>");
      Add_Stream (Item, 7, "", FB.TrueType, Binary => True);
      Add (Item, 8, "<< /Type /Font /Subtype /Type1 /BaseFont /TestCFF /FirstChar 32 /LastChar 97 /Widths "
           & Widths & " /Encoding << /Type /Encoding /BaseEncoding /StandardEncoding /Differences [65 /A /B] >>"
           & " /FontDescriptor 9 0 R >>");
      Add (Item, 9, "<< /Type /FontDescriptor /FontName /TestCFF /Flags 4" & Descriptor_Tail
           & " /FontFile3 10 0 R >>");
      Add_Stream (Item, 10, "/Subtype /Type1C", FB.Name_Keyed_CFF, Binary => True);
      Add (Item, 11, "<< /Type /Font /Subtype /Type0 /BaseFont /TestCID /Encoding /Identity-H"
           & " /DescendantFonts [12 0 R] >>");
      Add (Item, 12, "<< /Type /Font /Subtype /CIDFontType0 /BaseFont /TestCID /CIDSystemInfo << /Registry (Adobe)"
           & " /Ordering (Identity) /Supplement 0 >> /FontDescriptor 13 0 R /DW 1000"
           & " /W [1 [700] 100 [600] 200 300 500] >>");
      Add (Item, 13, "<< /Type /FontDescriptor /FontName /TestCID /Flags 4" & Descriptor_Tail
           & " /FontFile3 14 0 R >>");
      Add_Stream (Item, 14, "/Subtype /CIDFontType0C", FB.CID_Keyed_CFF, Binary => True);
      Add (Item, 15, "<< /Type /Font /Subtype /Type3 /FontBBox [0 0 1000 1000] /FontMatrix [0.001 0 0 0.001 0 0]"
           & " /CharProcs << /a 16 0 R >> /Encoding << /Type /Encoding /Differences [97 /a] >> /FirstChar 97"
           & " /LastChar 97 /Widths [1000] /Resources << >> >>");
      Add_Stream (Item, 16, "", "1000 0 0 0 1000 1000 d1 0 0 1000 1000 re f");
      Add (Item, 17, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>");
      Add (Item, 18, "<< /Type /Font /Subtype /Type1 /BaseFont /TestOT /FirstChar 32 /LastChar 97 /Widths "
           & Widths & " /FontDescriptor 19 0 R >>");
      Add (Item, 19, "<< /Type /FontDescriptor /FontName /TestOT /Flags 4" & Descriptor_Tail
           & " /FontFile3 22 0 R >>");
      Add_Stream (Item, 20, "", "/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CMapName /T def"
                  & " 1 begincodespacerange <00> <FF> endcodespacerange 2 beginbfchar <41> <0041> <42> <00660069>"
                  & " endbfchar 1 beginbfrange <43> <44> <0043> endbfrange endcmap CMapName currentdict"
                  & " /CMap defineresource pop end end");
      Add (Item, 21, "<< /Type /Font /Subtype /Type0 /BaseFont /TestCT /Encoding /Identity-V"
           & " /DescendantFonts [<< /Type /Font /Subtype /CIDFontType2 /BaseFont /TestCT /CIDSystemInfo"
           & " << /Registry (Adobe) /Ordering (Japan1) /Supplement 2 >> /FontDescriptor 6 0 R /CIDToGIDMap"
           & " /Identity /DW2 [880 -1000] /W2 [1 [-1000 300 880]] >>] >>");
      Add_Stream (Item, 22, "/Subtype /OpenType", FB.OpenType (FB.Name_Keyed_CFF), Binary => True);
      Add (Item, 23, "<< /Type /Font /Subtype /Type1 /BaseFont /TestT1 /FirstChar 32 /LastChar 97 /Widths "
           & Widths & " /FontDescriptor 24 0 R >>");
      Add (Item, 24, "<< /Type /FontDescriptor /FontName /TestT1 /Flags 4" & Descriptor_Tail
           & " /FontFile 25 0 R >>");
      Add_Stream (Item, 25, "/Length1" & FB.Type1_Clear_Length'Image & " /Length2 0 /Length3 0", FB.Type1,
                  Binary => True);
      Add (Item, 26, "<< /Type /Font /Subtype /TrueType /BaseFont /TestOT2 /FirstChar 32 /LastChar 97 /Widths "
           & Widths & " /Encoding /WinAnsiEncoding /FontDescriptor 27 0 R >>");
      Add (Item, 27, "<< /Type /FontDescriptor /FontName /TestOT2 /Flags 32" & Descriptor_Tail
           & " /FontFile3 28 0 R >>");
      Add_Stream (Item, 28, "/Subtype /OpenType", FB.OpenType_CFF2 (FB.CFF2), Binary => True);
      --  Bitmap-only programs: EBDT, CBDT and sbix.
      for K in FB.Bitmap_Kind loop
         declare
            First : constant Positive := 29 + 3 * FB.Bitmap_Kind'Pos (K);
            Name  : constant String := "/TestBitmap" & Img (First);
         begin
            Add (Item, First, "<< /Type /Font /Subtype /TrueType /BaseFont " & Name & " /FirstChar 32 /LastChar 97"
                 & " /Widths " & Widths & " /Encoding /WinAnsiEncoding /FontDescriptor " & Img (First + 1) & " 0 R >>");
            Add (Item, First + 1, "<< /Type /FontDescriptor /FontName " & Name & " /Flags 32" & Descriptor_Tail
                 & " /FontFile2 " & Img (First + 2) & " 0 R >>");
            Add_Stream (Item, First + 2, "", FB.Bitmap_Font (K), Binary => True);
         end;
      end loop;
      return Item;
   end Fonts;

   function Document_Features return Model is
      Item : Model;
   begin
      Add (Item, 1, "<< /Type /Catalog /Pages 2 0 R /Outlines 10 0 R /Names << /Dests 13 0 R"
           & " /JavaScript << /Names [(js) << /S /JavaScript /JS (app.alert(1)) >>] >>"
           & " /EmbeddedFiles << /Names [(f) << /Type /Filespec /F (x.txt) >>] >> >>"
           & " /PageLabels << /Nums [0 << /S /r /P (p-) >> 1 << /S /A /St 3 >>] >>"
           & " /AcroForm << /Fields [20 0 R 23 0 R 24 0 R] /DA (/Helv 0 Tf 0 g) /NeedAppearances true"
           & " /DR << /Font << /Helv << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> >> /Q 1 >>"
           & " /OCProperties << /OCGs [30 0 R 31 0 R] /D << /BaseState /ON /OFF [31 0 R] /Order [30 0 R]"
           & " /AS [<< /Event /View /OCGs [30 0 R] /Category [/View] >>] >> >>"
           & " /OpenAction << /S /JavaScript /JS (1) >> /Dests << /Old [3 0 R /Fit] >> >>");
      Add (Item, 2, "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 3 /MediaBox [0 0 200 200]"
           & " /Resources << /Properties << /L1 30 0 R /L2 31 0 R /M1 32 0 R >> >> >>");
      Add (Item, 3, "<< /Type /Page /Parent 2 0 R /Contents 5 0 R /Annots [40 0 R 41 0 R 42 0 R 43 0 R 21 0 R"
           & " 45 0 R 46 0 R 47 0 R 48 0 R 49 0 R 60 0 R 61 0 R 62 0 R 63 0 R 64 0 R 65 0 R 66 0 R 67 0 R"
           & " 68 0 R 69 0 R 70 0 R 71 0 R]"
           & " /CropBox [10 10 190 190] /Rotate 90 /UserUnit 2 >>");
      Add (Item, 4, "<< /Type /Pages /Parent 2 0 R /Kids [6 0 R 7 0 R] /Count 2 /Rotate 180 >>");
      Add_Stream (Item, 5, "", "/OC /L1 BDC 0 0 10 10 re f EMC /OC /L2 BDC 20 0 10 10 re f EMC"
                  & " /OC /M1 BDC 40 0 10 10 re f EMC /Artifact BMC 60 0 10 10 re f EMC");
      Add (Item, 6, "<< /Type /Page /Parent 4 0 R /Contents [8 0 R 9 0 R] /MediaBox [0 0 300 100] >>");
      Add (Item, 7, "<< /Type /Page /Parent 4 0 R /MediaBox [0 0 100 300] /BleedBox [0 0 50 50] >>");
      Add_Stream (Item, 8, "", "0 0 1 rg 0 0 50");
      Add_Stream (Item, 9, "", " 50 re f");
      Add (Item, 10, "<< /Type /Outlines /First 11 0 R /Last 12 0 R /Count 2 >>");
      Add (Item, 11, "<< /Title (One) /Parent 10 0 R /Next 12 0 R /Dest [3 0 R /XYZ 0 100 2] /C [1 0 0] /F 3 >>");
      Add (Item, 12, "<< /Title <FEFF00540077006F> /Parent 10 0 R /Prev 11 0 R /A << /S /GoTo /D (chap) >>"
           & " /First 14 0 R /Last 14 0 R /Count -1 >>");
      Add (Item, 13, "<< /Kids [15 0 R] >>");
      Add (Item, 14, "<< /Title (Deep) /Parent 12 0 R /A << /S /URI /URI (https://example.org) >> >>");
      Add (Item, 15, "<< /Limits [(a) (z)] /Names [(chap) [6 0 R /FitH 50] (end) << /D [7 0 R /FitR 0 0 1 1] >>] >>");
      Add (Item, 20, "<< /FT /Tx /T (name) /V (value) /Ff 4096 /Kids [21 0 R] /MaxLen 10 >>");
      Add (Item, 21, "<< /Type /Annot /Subtype /Widget /Parent 20 0 R /Rect [10 150 100 170] /AP << /N 22 0 R >>"
           & " /MK << /BG [1 1 0] >> /F 4 >>");
      Add_Stream (Item, 22, "/Type /XObject /Subtype /Form /BBox [0 0 90 20] /Matrix [1 0 0 1 0 0]",
                  "0 0 1 rg 0 0 90 20 re f /Tx BMC EMC");
      Add (Item, 23, "<< /FT /Btn /T (check) /V /On /Ff 0 /Kids [<< /Type /Annot /Subtype /Widget /Rect [0 0 5 5]"
           & " /AS /On /AP << /N << /On 22 0 R /Off 22 0 R >> /D << /On 22 0 R >> >> >>] >>");
      Add (Item, 24, "<< /FT /Ch /T (pick) /Opt [(a) [(b) (B)]] /V [(a) (b)] /Ff 2228224 /I [0 1] >>");
      Add (Item, 30, "<< /Type /OCG /Name (Layer1) /Usage << /View << /ViewState /ON >> >> >>");
      Add (Item, 31, "<< /Type /OCG /Name (Layer2) /Intent [/View /Design] >>");
      Add (Item, 32, "<< /Type /OCMD /OCGs [30 0 R 31 0 R] /P /AnyOff >>");
      Add (Item, 40, "<< /Type /Annot /Subtype /Link /Rect [10 10 50 30] /A << /S /URI /URI (http://a.b/c) >>"
           & " /QuadPoints [10 10 50 10 50 30 10 30] /Border [0 0 1] >>");
      Add (Item, 41, "<< /Type /Annot /Subtype /Link /Rect [60 10 90 30] /Dest (chap) /H /P >>");
      Add (Item, 42, "<< /Type /Annot /Subtype /Text /Rect [100 100 120 120] /Contents (Note) /Popup 44 0 R"
           & " /Open true /OC 31 0 R >>");
      Add (Item, 43, "<< /Type /Annot /Subtype /FreeText /Rect [0 100 60 140] /DA (/Helv 12 Tf) /Contents (Hi)"
           & " /F 2 /AA << /E << /S /Launch /F (calc) >> >> >>");
      Add (Item, 44, "<< /Type /Annot /Subtype /Popup /Rect [120 120 180 180] /Parent 42 0 R >>");
      --  Appearances drawn from the annotations' entries (SPECIFICATION D18).
      Add (Item, 45, "<< /Type /Annot /Subtype /Link /Rect [10 40 50 60] /Dest (chap) /C [1 0 0]"
           & " /BS << /W 2 /S /D /D [3 2] >> >>");
      Add (Item, 46, "<< /Type /Annot /Subtype /Square /Rect [60 40 100 80] /C [0 0 1] /IC [1 1 0] /RD [2 2 2 2]"
           & " /Border [0 0 3] /CA 0.5 /F 4 >>");
      Add (Item, 47, "<< /Type /Annot /Subtype /Line /Rect [0 0 200 200] /L [10 90 150 120] /LE [/ClosedArrow /Diamond]"
           & " /IC [0 1 0] /LL 10 /LLE 4 /LLO 2 /F 4 >>");
      Add (Item, 48, "<< /Type /Annot /Subtype /Ink /Rect [0 0 200 200] /InkList [[10 10 20 30 40 10] [50 50]]"
           & " /BS << /W 3 >> /C [0.2] /F 4 >>");
      Add (Item, 49, "<< /Type /Annot /Subtype /Highlight /Rect [0 0 200 200] /F 4"
           & " /QuadPoints [10 140 90 140 10 120 90 120 20 110 80 110 20 100 80 100] /C [1 1 0] >>");
      Add (Item, 60, "<< /Type /Annot /Subtype /Squiggly /Rect [0 0 200 200] /F 4"
           & " /QuadPoints [100 140 190 140 100 120 190 120] /C [0 0 0 1] >>");
      Add (Item, 61, "<< /Type /Annot /Subtype /Polygon /Rect [0 0 200 200] /F 4 /Vertices [120 10 190 10 150 60]"
           & " /IC [0.5 0.5 0.5] /LE [/Butt /Slash] >>");
      Add (Item, 62, "<< /Type /Annot /Subtype /Widget /FT /Btn /T (box) /AS /Off /Rect [150 150 170 170] /F 4"
           & " /MK << /BG [1 1 1] /BC [0 0 0] >> /BS << /W 1 /S /B >> >>");
      --  Text, icons, stamps and field values drawn from entries (SPECIFICATION D21).
      Add (Item, 63, "<< /Type /Annot /Subtype /FreeText /Rect [20 20 120 60] /F 4 /DA (/Helv 0 Tf 1 0 0 rg)"
           & " /IT /FreeTextCallout /CL [5 5 15 15 20 30] /LE /OpenArrow /C [1 1 0.8] /Q 2 /RD [1 1 1 1]"
           & " /RC (<body><p>Rich &amp; <b>bold</b></p><p>two</p></body>) /BS << /W 1 >> >>");
      Add (Item, 64, "<< /Type /Annot /Subtype /Stamp /Rect [120 20 190 50] /Name /NotForPublicRelease /F 4 >>");
      Add (Item, 65, "<< /Type /Annot /Subtype /Caret /Rect [5 60 15 72] /RD [1 1 1 1] /C [0 0 1] /F 4 >>");
      Add (Item, 66, "<< /Type /Annot /Subtype /FileAttachment /Rect [150 60 160 70] /Name /Graph /F 4 >>");
      Add (Item, 67, "<< /Type /Annot /Subtype /Line /Rect [0 0 200 200] /L [20 180 180 170] /Cap true /CP /Top"
           & " /CO [5 2] /Contents <FEFF0043263A> /DA (/TiRo 8 Tf 0 0 1 rg) /F 4 >>");
      Add (Item, 68, "<< /Type /Annot /Subtype /Widget /FT /Tx /T (comb) /Ff 16777216 /MaxLen 4 /V (1234)"
           & " /Rect [20 80 100 95] /DA (/Cour 0 Tf 0 g) /MK << /BG [0.9] /BC [0 0 1] >> /F 4 >>");
      Add (Item, 69, "<< /Type /Annot /Subtype /Widget /FT /Ch /T (list) /Opt [(a) [(b) (Bee)] (c)] /TI 1 /V (b)"
           & " /Rect [110 80 190 110] /DA (/Helv 9 Tf 0 0 1 rg) /F 4 >>");
      Add (Item, 70, "<< /Type /Annot /Subtype /Widget /FT /Btn /Ff 32768 /T (radio) /AS /On /Rect [20 100 32 112]"
           & " /MK << /BC [0 0 0] /CA (u) >> /DA (/ZaDb 0 Tf 0 g) /F 4 >>");
      Add (Item, 71, "<< /Type /Annot /Subtype /Widget /FT /Btn /Ff 65536 /T (push) /Rect [40 100 100 115]"
           & " /MK << /CA (Press) /BG [0.8 0.8 0.8] >> /DA (/HeBo 10 Tf 0 g) /F 4 >>");
      Add (Item, 50, "<< /Title (Smoke) /Author <FEFF00C5> /CreationDate (D:20240102030405+01'00') /ModDate (D:2024)"
           & " /Trapped /True >>");
      Item.Trailer_Extra := U (" /Info 50 0 R /ID [<00112233> <44556677>]");
      return Item;
   end Document_Features;

   --  Nested forms, recursion and resource cycles.
   function Recursion return Model is
      Item : Model := Page
        ("/XObject << /A 5 0 R >> /Pattern << /P 6 0 R >> /ColorSpace << /CS3 [/Separation /Spot /DeviceCMYK"
         & " << /FunctionType 2 /Domain [0 1] /C0 [0 0 0 0] /C1 [1 0.5 0 0] /N 1 >>] /CS4 [/DeviceN [/A /B]"
         & " /DeviceRGB << /FunctionType 2 /Domain [0 1] /C0 [0 0 0] /C1 [1 0 0] /N 1 >>] >> /Shading << /Sh3"
         & " << /ShadingType 1 /ColorSpace /DeviceRGB /Domain [0 1 0 1] /Function << /FunctionType 2 /Domain"
         & " [0 1] /C0 [0 0 0] /C1 [1 1 1] /N 1 >> >> >>",
         "/CS3 cs 0.5 scn 0 0 5 5 re f /CS4 cs 0.2 0.8 scn 5 0 5 5 re f /Sh3 sh"
         & " q /A Do Q /Pattern cs /P scn 0 0 100 100 re f");
   begin
      Add_Stream (Item, 5, "/Type /XObject /Subtype /Form /BBox [0 0 100 100]"
                  & " /Resources << /XObject << /B 7 0 R >> >>",
                  "0.5 0 0 0.5 10 10 cm /B Do");
      Add_Stream (Item, 6, "/PatternType 1 /PaintType 1 /TilingType 3 /BBox [0 0 20 20] /XStep 20 /YStep 20"
                  & " /Resources << /Pattern << /Q 6 0 R >> >>", "/Pattern cs /Q scn 0 0 10 10 re f");
      Add_Stream (Item, 7, "/Type /XObject /Subtype /Form /BBox [0 0 100 100]"
                  & " /Resources << /XObject << /A 5 0 R >> >>",
                  "/A Do 0 0 1 rg 0 0 10 10 re f");
      return Item;
   end Recursion;

   --  An encrypted page with an empty user password, so the harness opens
   --  it: an encrypted content stream drawing text and a filled square, an
   --  encrypted image, an /Info title string and, for crypt-filter
   --  revisions, a /Crypt /Identity stream and unencrypted metadata.
   function Encrypted (Settings : Encryptor.Config) return Model is
      package Enc renames Pdflib.Testing.Encryptor;
      ID      : constant String := "seed-document-id";
      E       : constant Enc.Encryption := Enc.Make (Settings, "", "owner", ID);
      Content : constant String := "BT /F1 18 Tf 10 150 Td (Encrypted) Tj ET 1 0 0 rg 10 10 50 50 re f"
        & " q 40 0 0 40 100 20 cm /Im Do Q /Ex Do";
      Pixels  : constant String := Bytes (12);
      Item    : Model;
   begin
      Add (Item, 1, "<< /Type /Catalog /Pages 2 0 R /Metadata 7 0 R >>");
      Add (Item, 2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 200] >>");
      Add (Item, 3, "<< /Type /Page /Parent 2 0 R /Resources << /Font << /F1 5 0 R >>"
           & " /XObject << /Im 6 0 R /Ex 10 0 R >> >> /Contents 4 0 R >>");
      Add_Stream (Item, 4, "", Enc.Encrypt (E, Settings.Streams, 4, Content), Binary => True);
      Add (Item, 5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>");
      Add_Stream (Item, 6, "/Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB"
                  & " /BitsPerComponent 8", Enc.Encrypt (E, Settings.Streams, 6, Pixels), Binary => True);
      Add_Stream (Item, 7, "/Type /Metadata /Subtype /XML",
                  (if Settings.Encrypt_Metadata then Enc.Encrypt (E, Settings.Streams, 7, "<x:xmpmeta/>")
                   else "<x:xmpmeta/>"), Binary => True);
      Add (Item, 8, "<< /Title " & Enc.Literal (E, 8, "Seed title") & " /Author " & Enc.Literal (E, 8, "pdflib")
           & " >>");
      Add (Item, 9, Enc.Dictionary (E));
      if Settings.Version >= 4 then
         Add_Stream (Item, 10, "/Type /XObject /Subtype /Form /BBox [0 0 200 200] /Filter /Crypt"
                     & " /DecodeParms << /Name /Identity >>", "0 0 1 rg 150 150 20 20 re f");
      else
         Add_Stream (Item, 10, "/Type /XObject /Subtype /Form /BBox [0 0 200 200]",
                     Enc.Encrypt (E, Settings.Streams, 10, "0 0 1 rg 150 150 20 20 re f"), Binary => True);
      end if;
      Item.Trailer_Extra := U (" /Info 8 0 R /Encrypt 9 0 R /ID [" & Enc.Hex (ID) & " " & Enc.Hex (ID) & "]");
      return Item;
   end Encrypted;

   function Seed (Index : Positive) return Model is
     (case Index is
         when 1 => Graphics,
         when 2 => Shadings,
         when 3 => Transparency,
         when 4 => Images,
         when 5 => Fonts,
         when 6 => Document_Features,
         when 7 => Recursion,
         when 8 => Encrypted ((Version => 2, Revision => 3, Key_Bytes => 16, Strings => Encryptor.RC4,
                               Streams => Encryptor.RC4, others => <>)),
         when others => Encrypted ((Version => 5, Revision => 6, Key_Bytes => 32, Strings => Encryptor.AESV3,
                                    Streams => Encryptor.AESV3, Encrypt_Metadata => False, others => <>)));

   function Emit (Item : Model) return String is
      W    : Writer.Writer;
      Size : Natural := 0;
   begin
      W.Header;
      for O of Item.Objects loop
         if O.Is_Stream then
            W.Stream (O.Number, To_String (O.Dict), To_String (O.Data));
         else
            W.Object (O.Number, To_String (O.Dict));
         end if;
         Size := Natural'Max (Size, O.Number);
      end loop;
      W.Classic_Xref ("<< /Size" & Natural'Image (Size + 1) & " /Root 1 0 R" & To_String (Item.Trailer_Extra) & " >>");
      return W.Text;
   end Emit;

   function Raw_Count return Positive is (Fixtures.Fixture_Id'Pos (Fixtures.Fixture_Id'Last) + 1);

   function Raw_Seed (Index : Positive) return String is (Fixtures.Build (Fixtures.Fixture_Id'Val (Index - 1)));

   ---------------------------------------------------------------------------
   --  Generator

   procedure Reset (G : in out Generator; Seed : Interfaces.Unsigned_64) is
   begin
      G.State := (if Seed = 0 then 16#9E37_79B9_7F4A_7C15# else Seed);
   end Reset;

   function Next (G : in out Generator) return Interfaces.Unsigned_64 is
      use Interfaces;
      X : Unsigned_64 := G.State;
   begin
      X := X xor Shift_Right (X, 12);
      X := X xor Shift_Left (X, 25);
      X := X xor Shift_Right (X, 27);
      G.State := X;
      return X * 16#2545_F491_4F6C_DD1D#;
   end Next;

   function Below (G : in out Generator; Limit : Positive) return Natural is
     (Natural (Interfaces.Shift_Right (Next (G), 16) mod Interfaces.Unsigned_64 (Limit)));

   --  Space-separated word lists.
   Numbers : constant String :=
     "0 -1 1 -0 0.0001 99999999 2147483647 2147483648 -2147483649 4294967296 1e10 "
     & "340282350000000000000000000000000000000 99999999999999999999 1.5 -32768 65535 65536 "
     & "1000000 -1000000 .5 -. + 1.0.0 3 2 255 256 8 16 0.5";

   Names : constant String :=
     "/Length /Filter /FlateDecode /ASCIIHexDecode /ASCII85Decode /LZWDecode /RunLengthDecode "
     & "/CCITTFaxDecode /DCTDecode /JPXDecode /JBIG2Decode /Crypt /DecodeParms /Predictor "
     & "/BitsPerComponent /Columns /Type /Page /Pages /Kids /Parent /Count /Resources /MediaBox "
     & "/Contents /Font /XObject /Pattern /Shading /ExtGState /ColorSpace /Subtype /Form /Image "
     & "/Width /Height /ImageMask /SMask /Mask /Decode /Group /BBox /Matrix /Function /Domain "
     & "/Range /Size /FontFile2 /FontFile3 /Encoding /Differences /ToUnicode /DescendantFonts /W "
     & "/Annots /AP /Rect /Dest /URI /Next /First /Prev /Root /Names /Indexed /ICCBased /DeviceN "
     & "/Separation /Lab /DeviceRGB /DeviceGray /DeviceCMYK /Identity-H /Identity-V /Type3 "
     & "/TrueType /Type0 /OC /OCMD /Luminosity /Transparency /K /I /S /N /QuadPoints /InkList /Vertices "
     & "/LE /IC /BS /Border /MK /BG /BC /LL /LLE /LLO /RD /CA";

   Operators : constant String :=
     "q Q cm w J j M d ri i gs m l c v y h re S s f F f* B B* b b* n W W* BT ET Tc Tw Tz TL Tf "
     & "Tr Ts Td TD Tm T* Tj TJ ' "" d0 d1 CS cs SC SCN sc scn G g RG rg K k sh Do MP DP BMC BDC "
     & "EMC BX EX BI ID EI R obj endobj stream endstream xref trailer startxref null true false";

   Max_Size : constant := 131_072;

   function Pick (G : in out Generator; List : String) return String is
      Count : Positive := 1;
   begin
      for C of List loop
         if C = ' ' then
            Count := Count + 1;
         end if;
      end loop;
      declare
         Wanted : constant Natural := Below (G, Count);
         Seen   : Natural := 0;
         First  : Positive := List'First;
      begin
         for K in List'Range loop
            if List (K) = ' ' then
               if Seen = Wanted then
                  return List (First .. K - 1);
               end if;
               Seen := Seen + 1;
               First := K + 1;
            end if;
         end loop;
         return List (First .. List'Last);
      end;
   end Pick;

   function Is_Delimiter (C : Character) return Boolean is
     (C in ' ' | ASCII.LF | ASCII.CR | ASCII.HT | '(' | ')' | '<' | '>' | '[' | ']' | '{' | '}' | '/' | '%');

   --  The start of a random token (after a delimiter), or Text'First.
   function Token_Start (G : in out Generator; Text : String) return Positive is
      K : Positive := Text'First + Below (G, Text'Length);
   begin
      while K > Text'First and then not Is_Delimiter (Text (K - 1)) loop
         K := K - 1;
      end loop;
      return K;
   end Token_Start;

   function Token_End (Text : String; From : Positive) return Natural is
      K : Natural := From;
   begin
      if Text (K) = '/' then
         K := K + 1;
      end if;
      while K <= Text'Last and then not Is_Delimiter (Text (K)) loop
         K := K + 1;
      end loop;
      return Natural'Max (From, K - 1);
   end Token_End;

   --  Head, Tok repeated 1 to 60 times with a space after each, then Tail.
   function Repeat_Token (G : in out Generator; Head, Tok, Tail : String) return String is
      Times  : constant Positive := 1 + Below (G, 60);
      Result : Unbounded_String := U (Head);
   begin
      for K in 1 .. Times loop
         Append (Result, Tok & " ");
      end loop;
      return To_String (Result) & Tail;
   end Repeat_Token;

   --  Head, up to 6 numbers and an operator, then Rest.
   function Insert_Operands (G : in out Generator; Head, Rest : String) return String is
      Operands : Unbounded_String;
   begin
      for K in 1 .. Below (G, 7) loop
         Append (Operands, Pick (G, Numbers) & " ");
      end loop;
      return Head & To_String (Operands) & Pick (G, Operators) & " " & Rest;
   end Insert_Operands;

   --  Head, 1 to 400 openings of one kind, then Rest.
   function Nest (G : in out Generator; Head, Rest : String) return String is
      Depth : constant Positive := 1 + Below (G, 400);
      Open  : constant String := (case Below (G, 4) is when 0 => "[", when 1 => "<<", when 2 => "q ",
                                     when others => "BT ");
      Result : Unbounded_String := U (Head);
   begin
      for K in 1 .. Depth loop
         Append (Result, Open);
      end loop;
      return To_String (Result) & Rest;
   end Nest;

   --  Text with its token S .. E swapped with a random later token, or Text unchanged.
   function Swap_Tokens (G : in out Generator; Text : String; S : Positive; E : Natural) return String is
      S2 : constant Positive := Token_Start (G, Text);
      E2 : constant Natural := Token_End (Text, S2);
   begin
      if S2 > E then
         return Text (Text'First .. S - 1) & Text (S2 .. E2) & Text (E + 1 .. S2 - 1) & Text (S .. E)
           & Text (E2 + 1 .. Text'Last);
      else
         return Text;
      end if;
   end Swap_Tokens;

   --  A random unbalanced delimiter.
   function Stray_Delimiter (G : in out Generator) return String is
   begin
      return (case Below (G, 5) is
                 when 0 => "(", when 1 => ")", when 2 => "<", when 3 => ">>",
                 when others => "]");
   end Stray_Delimiter;

   function Mutate_Text (G : in out Generator; Text : String) return String is
   begin
      if Text'Length = 0 then
         return Pick (G, Operators);
      end if;
      declare
         S : constant Positive := Token_Start (G, Text);
         E : constant Natural := Token_End (Text, S);
         Head : constant String := Text (Text'First .. S - 1);
         Tail : constant String := Text (E + 1 .. Text'Last);
         Tok  : constant String := Text (S .. E);
      begin
         case Below (G, 12) is
            when 0 | 1 => return Head & Pick (G, Numbers) & Tail;
            when 2 => return Head & Pick (G, Names) & Tail;
            when 3 => return Head & Tail;
            when 4 => return Repeat_Token (G, Head, Tok, Tail);
            when 5 => return Insert_Operands (G, Head, Text (S .. Text'Last));
            when 6 => return Nest (G, Head, Text (S .. Text'Last));
            when 7 =>
               --  Swap with another token.
               return Swap_Tokens (G, Text, S, E);
            when 8 => return Head & Img (1 + Below (G, 60)) & " 0 R " & Tail;
            when 9 => return Head & Stray_Delimiter (G) & Tail;
            when 10 => return Head & Pick (G, Operators) & Tail;
            when others => return Text (Text'First .. S - 1);   --  truncate
         end case;
      end;
   end Mutate_Text;

   --  Text with its byte K set to 0, 255, 128 or a random value.
   function Special_Byte (G : in out Generator; Text : String; K : Positive) return String is
      Copy : String := Text;
   begin
      Copy (K) := Character'Val (case Below (G, 4) is when 0 => 0, when 1 => 255, when 2 => 128,
                                    when others => Below (G, 256));
      return Copy;
   end Special_Byte;

   --  Text with the run from K of up to 64 bytes repeated 1 to 16 more times.
   function Repeat_Run (G : in out Generator; Text : String; K : Positive) return String is
      Last : constant Natural := Natural'Min (Text'Last, K + Below (G, 64));
      Times : constant Positive := 1 + Below (G, 16);
      Result : Unbounded_String := U (Text (Text'First .. Last));
   begin
      for J in 1 .. Times loop
         Append (Result, Text (K .. Last));
      end loop;
      return To_String (Result) & Text (Last + 1 .. Text'Last);
   end Repeat_Run;

   --  Text with 1 to 8 random bytes overwritten by random values.
   function Scatter (G : in out Generator; Text : String) return String is
      Copy : String := Text;
   begin
      for J in 0 .. Below (G, 8) loop
         declare
            P : constant Positive := Copy'First + Below (G, Copy'Length);
         begin
            Copy (P) := Character'Val (Below (G, 256));
         end;
      end loop;
      return Copy;
   end Scatter;

   function Mutate_Bytes (G : in out Generator; Text : String) return String is
   begin
      if Text'Length = 0 then
         return Bytes (1 + Below (G, 16), Below (G, 1000));
      end if;
      declare
         K : constant Positive := Text'First + Below (G, Text'Length);
      begin
         case Below (G, 8) is
            when 0 | 1 =>
               declare
                  Copy : String := Text;
               begin
                  Copy (K) := Character'Val ((Character'Pos (Copy (K)) + 2 ** Below (G, 8)) mod 256);
                  return Copy;
               end;
            when 2 => return Special_Byte (G, Text, K);
            when 3 => return Text (Text'First .. K - 1) & Bytes (1 + Below (G, 32), Below (G, 1000))
                 & Text (K .. Text'Last);
            when 4 => return Text (Text'First .. K - 1)
                 & Text (Natural'Min (Text'Last + 1, K + 1 + Below (G, 64)) .. Text'Last);
            when 5 => return Text (Text'First .. K - 1);
            when 6 => return Repeat_Run (G, Text, K);
            when others => return Scatter (G, Text);
         end case;
      end;
   end Mutate_Bytes;

   --  Three in four mutations spare the catalog and page tree (objects 1
   --  to 3), so most inputs open and reach content, fonts and images.
   function Target (G : in out Generator; Item : Model) return Positive is
      Count : constant Positive := Natural (Item.Objects.Length);
      Index : Positive := 1 + Below (G, Count);
   begin
      if Below (G, 4) /= 0 then
         for Tries in 1 .. 8 loop
            exit when Item.Objects (Index).Number > 3;
            Index := 1 + Below (G, Count);
         end loop;
      end if;
      return Index;
   end Target;

   procedure Mutate_Model (G : in out Generator; Item : in out Model) is
      Index : constant Positive := Target (G, Item);
      O     : Object_Item := Item.Objects (Index);
   begin
      case Below (G, 10) is
         when 0 .. 2 => O.Dict := U (Mutate_Text (G, To_String (O.Dict)));
         when 3 .. 6 =>
            if O.Is_Stream then
               O.Data := U ((if O.Binary then Mutate_Bytes (G, To_String (O.Data))
                             else Mutate_Text (G, To_String (O.Data))));
            else
               O.Dict := U (Mutate_Text (G, To_String (O.Dict)));
            end if;
         when 7 =>
            if Natural (Item.Objects.Length) > 2 then
               Item.Objects.Delete (Index);
               return;
            end if;
         when 8 =>
            --  Another object's body under this number.
            declare
               Other : constant Object_Item := Item.Objects (1 + Below (G, Natural (Item.Objects.Length)));
            begin
               O := (Other with delta Number => O.Number);
            end;
         when others =>
            O.Is_Stream := not O.Is_Stream;
            if O.Is_Stream then
               O.Dict := U ("/Filter /FlateDecode");
               O.Data := U (Flate (To_String (O.Data) & "q 1 0 0 1 0 0 cm Q"));
               O.Binary := True;
            else
               O.Dict := U ("<< " & To_String (O.Dict) & " >>");
            end if;
      end case;
      Item.Objects.Replace_Element (Index, O);
   end Mutate_Model;

   function Mutant (G : in out Generator) return String is
      Kind : constant Natural := Below (G, 10);
   begin
      if Kind = 0 then
         declare
            Text : Unbounded_String := U (Raw_Seed (1 + Below (G, Raw_Count)));
         begin
            for K in 0 .. Below (G, 4) loop
               Text := U (Mutate_Bytes (G, To_String (Text)));
            end loop;
            return To_String (Text);
         end;
      end if;
      declare
         Item : Model := Seed (1 + Below (G, Model_Count));
      begin
         for K in 0 .. Below (G, 4) loop
            Mutate_Model (G, Item);
         end loop;
         declare
            Text : Unbounded_String := U (Emit (Item));
         begin
            if Below (G, 8) = 0 then
               for K in 0 .. Below (G, 3) loop
                  Text := U (Mutate_Bytes (G, To_String (Text)));
               end loop;
            end if;
            if Length (Text) > Max_Size then
               return Slice (Text, 1, Max_Size);
            end if;
            return To_String (Text);
         end;
      end;
   end Mutant;

end Pdflib.Testing.Seeds;
