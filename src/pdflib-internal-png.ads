with Pdflib.Internal.Budgets;
with Pdflib.Internal.Images;

--  @summary
--  A bounded PNG decoder, for the colour glyphs of bitmap fonts.
--
--  @description
--  Decodes a PNG image (ISO/IEC 15948) as CBDT and sbix font tables carry
--  them: chunks with their CRC checked, IHDR, PLTE, tRNS and IDAT, the
--  image data inflated by the native zlib, the five row filters, Adam7
--  interlacing, and every colour type and bit depth, to 8-bit RGB (16-bit
--  samples keep their high byte) with an alpha plane when the image has
--  transparency. Other ancillary chunks are skipped; gamma, colour
--  profiles and the like are not applied. An unknown critical chunk is
--  malformed. Sizes are bounded by the profile's Image_Width,
--  Image_Height, Image_Pixels and Image_Decoded_Bytes.
package Pdflib.Internal.PNG is

   --  Decodes a PNG image.
   --  @param Op The operation, charged for the work and the decoded planes.
   --  @param Data The PNG file.
   --  @param Image The image (not a stencil), or null unless Result is
   --  Success.
   --  @param Reserved Work reserved on Op for Image's planes, for the caller
   --  to release with the image.
   --  @param Result Success; Invalid_Document when Data is not a well-formed
   --  PNG (no diagnostic is recorded: the caller says what held it), or
   --  with Filter_Data_Corrupt from inflate; a limit (Limit_Exceeded) or
   --  cancellation status.
   procedure Decode
     (Op       : in out Budgets.Operation;
      Data     : Byte_Array;
      Image    : out Images.Image_Access;
      Reserved : out Byte_Count;
      Result   : out Status);

end Pdflib.Internal.PNG;
