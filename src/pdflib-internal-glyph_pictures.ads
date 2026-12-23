with Pdflib.Internal.Budgets;
with Pdflib.Internal.Images;

--  @summary
--  The JPEG and TIFF pictures of sbix colour glyphs.
--
--  @description
--  Apple's sbix table allows a glyph's picture to be a JPEG ("jpg ") or a
--  TIFF ("tiff") file besides PNG (decoded by Pdflib.Internal.PNG). A JPEG
--  goes through the DCTDecode adapter (jpeglib) with no DecodeParms: gray
--  and RGB are kept, CMYK is converted naively and the image marked
--  Approximate. A TIFF (and only a TIFF: imagelib's format detection must say
--  so) goes through imagelib's TIFF decoder, which reads the first image of
--  the file (strips or tiles; uncompressed, PackBits, LZW, Deflate, JPEG or
--  fax coding; associated or unassociated alpha) to straight-alpha RGBA, turned
--  upright as its Orientation tag says. Both check the
--  picture's size against the profile's image limits before decoding, and
--  charge the decoded planes to the operation.
package Pdflib.Internal.Glyph_Pictures is

   --  The kinds of picture decoded here.
   --  @enum Jpeg_Picture A JPEG file.
   --  @enum Tiff_Picture A TIFF file.
   type Picture_Kind is (Jpeg_Picture, Tiff_Picture);

   --  Decodes a picture.
   --  @param Op The operation, charged for the work and the decoded planes.
   --  @param Kind The picture's format.
   --  @param Data The file.
   --  @param Image The image (not a stencil), or null unless Result is
   --  Success.
   --  @param Reserved Work reserved on Op for Image's planes, for the caller
   --  to release with the image.
   --  @param Result Success; Invalid_Document when Data is not a well-formed
   --  file (no diagnostic is kept: the caller says what held it);
   --  Unsupported_Feature when it uses a feature the decoder does not read
   --  (no diagnostic is kept either); a limit (Limit_Exceeded) or
   --  cancellation status.
   procedure Decode
     (Op       : in out Budgets.Operation;
      Kind     : Picture_Kind;
      Data     : Byte_Array;
      Image    : out Images.Image_Access;
      Reserved : out Byte_Count;
      Result   : out Status);

end Pdflib.Internal.Glyph_Pictures;
