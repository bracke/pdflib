with Ada.Streams;

with Imagelib;

with Pdflib.Diagnostics;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.DCT;
with Pdflib.Internal.Objects;
with Pdflib.Limits;

package body Pdflib.Internal.Glyph_Pictures is

   use type Imagelib.Outcome;

   --  Whether Width x Height is within the profile's image limits.
   function Within (Bounds : Pdflib.Limits.Limit_Profile; Width, Height : Natural) return Boolean is
     (Width > 0 and then Height > 0
      and then Long_Long_Integer (Width) <= Long_Long_Integer (Bounds.Image_Width)
      and then Long_Long_Integer (Height) <= Long_Long_Integer (Bounds.Image_Height)
      and then Long_Long_Integer (Width) * Long_Long_Integer (Height) <= Long_Long_Integer (Bounds.Image_Pixels));

   --  Reserves Planes bytes for an image's planes, failing with a limit.
   procedure Reserve (Op : in out Budgets.Operation; Planes : Byte_Count; Result : out Status) is
   begin
      Op.Reserve_Work (Planes, Result);
      if Result /= Success then
         Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
      end if;
   end Reserve;

   procedure Decode_Jpeg
     (Op       : in out Budgets.Operation;
      Data     : Byte_Array;
      Image    : out Images.Image_Access;
      Reserved : out Byte_Count;
      Result   : out Status)
   is
      Before     : constant Diagnostics.Diagnostic_List := Op.Messages.all;
      Samples    : Byte_Buffers.Owned;
      Width      : Natural;
      Height     : Natural;
      Components : Natural;
   begin
      Image := null;
      Reserved := 0;
      DCT.Decode (Op, Data, Objects.Null_Value, Samples, Width, Height, Components, Result);
      if Result in Invalid_Document | Unsupported_Feature then
         Op.Messages.all := Before;   --  reported by the caller as the font's
         return;
      elsif Result /= Success then
         return;
      end if;
      if Components not in 1 | 3 | 4 or else Samples.Length /= Width * Height * Components then
         Op.Messages.all := Before;
         Result := Invalid_Document;
         return;
      end if;
      Reserve (Op, Byte_Count (Width) * Byte_Count (Height) * 3, Result);
      if Result /= Success then
         return;
      end if;
      Reserved := Byte_Count (Width) * Byte_Count (Height) * 3;
      Image := new Images.Image'(Width => Width, Height => Height, Interpolate => True,
                                 Approximate => Components = 4, others => <>);
      Image.Colour := new Byte_Array (1 .. Width * Height * 3);
      declare
         S : constant Byte_Array_Access := Samples.Data;
      begin
         for P in 0 .. Width * Height - 1 loop
            case Components is
               when 1 =>
                  Image.Colour (3 * P + 1 .. 3 * P + 3) := [others => S (S'First + P)];
               when 3 =>
                  Image.Colour (3 * P + 1 .. 3 * P + 3) := S (S'First + 3 * P .. S'First + 3 * P + 2);
               when others =>
                  declare
                     K : constant Natural := Natural (S (S'First + 4 * P + 3));
                  begin
                     --  As DeviceCMYK: (1 - C) (1 - K) and so on, rounded.
                     for I in 0 .. 2 loop
                        Image.Colour (3 * P + 1 + I) :=
                          Byte (((255 - Natural (S (S'First + 4 * P + I))) * (255 - K) + 127) / 255);
                     end loop;
                  end;
            end case;
         end loop;
      end;
      Op.Charge (Byte_Count (Width) * Byte_Count (Height), Result);
      if Result /= Success then
         Images.Free (Image);
         Op.Release_Work (Reserved);
         Reserved := 0;
      end if;
   end Decode_Jpeg;

   --  The status of a TIFF decoding that did not give the expected image.
   procedure Fail_Decoding (Op : in out Budgets.Operation; Outcome : Imagelib.Outcome; Result : out Status) is
   begin
      case Outcome is
         when Imagelib.Unsupported =>
            Result := Unsupported_Feature;
         when Imagelib.Over_Limit | Imagelib.Out_Of_Memory =>
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         when others =>
            Result := Invalid_Document;
      end case;
   end Fail_Decoding;

   procedure Decode_Tiff
     (Op       : in out Budgets.Operation;
      Data     : Byte_Array;
      Image    : out Images.Image_Access;
      Reserved : out Byte_Count;
      Result   : out Status)
   is
      use type Imagelib.Format;
      Bounds  : constant Pdflib.Limits.Limit_Profile := Op.Profile;
      Bytes   : Ada.Streams.Stream_Element_Array (1 .. Ada.Streams.Stream_Element_Offset (Data'Length));
      Width   : Natural;
      Height  : Natural;
      Decoded : Imagelib.Image;
      Outcome : Imagelib.Outcome;
   begin
      Image := null;
      Reserved := 0;
      for I in Data'Range loop
         Bytes (Ada.Streams.Stream_Element_Offset (I - Data'First + 1)) := Ada.Streams.Stream_Element (Data (I));
      end loop;
      --  Only a TIFF file goes to imagelib, which would decode any format it knows (SVG among them).
      if Imagelib.Detect (Bytes) /= Imagelib.TIFF
        or else not Imagelib.Extent (Bytes, Width, Height, Orient => True)
      then
         Result := Invalid_Document;
         return;
      end if;
      if not Within (Bounds, Width, Height) then
         Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      --  imagelib's RGBA, then this image's planes (RGB and alpha).
      Reserve (Op, 8 * Byte_Count (Width) * Byte_Count (Height), Result);
      if Result /= Success then
         return;
      end if;
      Reserved := 8 * Byte_Count (Width) * Byte_Count (Height);
      Op.Charge (Byte_Count (Data'Length) + Byte_Count (Width) * Byte_Count (Height), Result);
      if Result /= Success then
         Op.Release_Work (Reserved);
         Reserved := 0;
         return;
      end if;
      --  At its own size, turned upright as its Orientation tag says.
      Imagelib.Decode
        (Bytes, Decoded, Outcome,
         Bounds => (Max_Source_Side   => Positive'Max (Width, Height),
                    Max_Source_Pixels => Width * Height,
                    Max_Input_Bytes   => Positive'Max (1, Data'Length)),
         Orient => True);
      if Outcome /= Imagelib.Decoded or else Decoded.Width /= Width or else Decoded.Height /= Height
        or else Natural (Decoded.Pixels.Length) /= 4 * Width * Height
      then
         Op.Release_Work (Reserved);
         Reserved := 0;
         Fail_Decoding (Op, Outcome, Result);
         return;
      end if;
      Image := new Images.Image'(Width => Width, Height => Height, Interpolate => True, others => <>);
      Image.Colour := new Byte_Array (1 .. Width * Height * 3);
      Image.Alpha := new Byte_Array (1 .. Width * Height);
      for P in 0 .. Width * Height - 1 loop
         for I in 0 .. 2 loop
            Image.Colour (3 * P + 1 + I) := Byte (Decoded.Pixels.Element (4 * P + I));
         end loop;
         Image.Alpha (P + 1) := Byte (Decoded.Pixels.Element (4 * P + 3));
      end loop;
      Result := Success;
   end Decode_Tiff;

   procedure Decode
     (Op       : in out Budgets.Operation;
      Kind     : Picture_Kind;
      Data     : Byte_Array;
      Image    : out Images.Image_Access;
      Reserved : out Byte_Count;
      Result   : out Status)
   is
   begin
      case Kind is
         when Jpeg_Picture =>
            Decode_Jpeg (Op, Data, Image, Reserved, Result);
         when Tiff_Picture =>
            Decode_Tiff (Op, Data, Image, Reserved, Result);
      end case;
   end Decode;

end Pdflib.Internal.Glyph_Pictures;
