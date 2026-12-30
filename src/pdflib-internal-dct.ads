with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Objects;

--  @summary
--  DCTDecode through the native Ada jpeglib decoder.
--
--  @description
--  The adapter reads the JPEG header, checks its dimensions and component
--  count against the profile's image limits before any pixel allocation,
--  chooses the colour transform by the PDF DCTDecode rules (DecodeParms
--  /ColorTransform, else the Adobe APP14 transform byte, else YCbCr for
--  three and plain CMYK for four components) and decodes into interleaved
--  8-bit samples: gray, RGB or CMYK. No inversion is applied to CMYK; a
--  /Decode array in the image dictionary is applied by the image pipeline.
--  A gray or three-component image can be decoded at a half, a quarter or an
--  eighth of its size, averaged down in the inverse transform.
package Pdflib.Internal.DCT is

   --  What an image's width and height are divided by, rounded up.
   subtype Reduction is Positive range 1 .. 8
   with Static_Predicate => Reduction in 1 | 2 | 4 | 8;

   --  An axis of Size samples reduced By.
   function Reduced (Size : Positive; By : Reduction) return Positive is ((Size - 1) / By + 1);

   --  The most an image of Width by Height samples can be reduced by and
   --  still have Want_Width by Want_Height (0 and 0: not at all).
   function Largest_Reduction (Width, Height : Positive; Want_Width, Want_Height : Natural) return Reduction;

   --  Decodes a JPEG image.
   --  @param Op Accounting.
   --  @param Input The JPEG stream.
   --  @param Params DecodeParms dictionary or Null_Value.
   --  @param Output Interleaved samples, rows packed.
   --  @param Width The image's own width; the output has it Reduced By.
   --  @param Height The image's own height, likewise.
   --  @param Components 1, 3 or 4.
   --  @param Result Success, Invalid_Document, Unsupported_Feature or a limit.
   --  @param By What to reduce the image by; four components are not reduced
   --  well (jpeglib keeps single samples), so the caller asks for 1 there.
   procedure Decode
     (Op         : in out Budgets.Operation;
      Input      : Byte_Array;
      Params     : Objects.Object;
      Output     : in out Byte_Buffers.Owned;
      Width      : out Natural;
      Height     : out Natural;
      Components : out Natural;
      Result     : out Status;
      By         : Reduction := 1);

end Pdflib.Internal.DCT;
