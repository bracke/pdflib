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
package Pdflib.Internal.DCT is

   --  @param Op Accounting.
   --  @param Input The JPEG stream.
   --  @param Params DecodeParms dictionary or Null_Value.
   --  @param Output Interleaved samples, rows packed.
   --  @param Width Decoded width.
   --  @param Height Decoded height.
   --  @param Components 1, 3 or 4.
   --  @param Result Success, Invalid_Document, Unsupported_Feature or a limit.
   procedure Decode
     (Op         : in out Budgets.Operation;
      Input      : Byte_Array;
      Params     : Objects.Object;
      Output     : in out Byte_Buffers.Owned;
      Width      : out Natural;
      Height     : out Natural;
      Components : out Natural;
      Result     : out Status);

end Pdflib.Internal.DCT;
