--  Smaller copies of a document (SPECIFICATION D56).
package Pdflib.Page_Copies.Compactions is

   --  @summary
   --  Smaller copies of a document.
   --
   --  @description
   --  Write hands the caller a complete new PDF of every page of a document
   --  that takes less space (SPECIFICATION D56). What no page, outline entry,
   --  link or form field uses is left out, as in every page copy. A stream that
   --  is not compressed, or compressed with Flate alone, is compressed again at
   --  zlib's best level and kept when that is smaller. With Reduce_Images, an
   --  8-bit image that a page, or a form on it, draws finer than one and a half
   --  times Resolution is scaled down to Resolution, and written as JPEG at
   --  Quality when it was JPEG or when JPEG takes less than half the space,
   --  otherwise losslessly; it is kept as it was when that is not smaller.
   --  Images with a stencil or colour-key mask, indexed, separation or CMYK
   --  colours, fewer bits per sample, or JBIG2, CCITT or JPEG 2000 data are
   --  kept, as are images drawn only in patterns, glyphs or annotations. When a
   --  page cannot be read in full no image is scaled, since how finely that
   --  page draws them is not known. The library writes no file and never
   --  changes the source.

   --  What to do with images.
   --  @enum Keep_Images Images keep their pixels; only their compression may change.
   --  @enum Reduce_Images Images drawn finer than needed are scaled down.
   type Image_Policy is (Keep_Images, Reduce_Images);

   --  How to make a copy smaller.
   --  @field Images What to do with images.
   --  @field Resolution The resolution, in pixels per inch, that images are scaled down to.
   --  @field Quality The JPEG quality of images written as JPEG.
   type Options is record
      Images     : Image_Policy := Reduce_Images;
      Resolution : Positive range 36 .. 2_400 := 150;
      Quality    : Positive range 1 .. 100 := 75;
   end record;

   --  What a copy changed.
   --  @field Streams The streams compressed again.
   --  @field Images The images scaled down.
   type Report is record
      Streams : Natural := 0;
      Images  : Natural := 0;
   end record;

   --  Writes a smaller copy of Doc.
   --  @param Doc An open document.
   --  @param Settings How to make it smaller.
   --  @param Emit Receives the new document's bytes in order, in pieces of at most 64 KiB.
   --  @param Result Success, otherwise as for Page_Copies.Write. An encrypted document is
   --  made smaller as it was decrypted.
   --  @param Done What was changed.
   --  @param Cancel Optional cancellation token.
   --  @param Protect As for Page_Copies.Write: the new document's password, when set.
   procedure Write
     (Doc      : Documents.Document;
      Settings : Options;
      Emit     : not null access procedure (Data : Byte_Array);
      Result   : out Status;
      Done     : out Report;
      Cancel   : Cancellation.Token_Access := null;
      Protect  : access constant Security.Protection := null);

end Pdflib.Page_Copies.Compactions;
