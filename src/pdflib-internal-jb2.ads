with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;

--  @summary
--  JBIG2Decode through jpeglib's native Ada JBIG2 decoder.
--
--  @description
--  The adapter decodes the page of a JBIG2 embedded stream (ITU-T T.88
--  generic decoding procedures), with the optional /JBIG2Globals segments,
--  into the image pipeline's 1-bit samples: rows packed, most significant
--  bit first. JBIG2 writes 1 for black; PDF defines the filter's output with
--  0 for black (a DeviceGray sample of 0 is black, and an image mask with
--  the default Decode paints 0), so the bits are inverted. The page size is
--  checked against the profile's image limits before the page is allocated.
package Pdflib.Internal.JB2 is

   --  @param Op Accounting, cancellation and limits.
   --  @param Input The JBIG2Decode stream.
   --  @param Globals The decoded /JBIG2Globals stream, empty when absent.
   --  @param Output The samples, ((Width + 7) / 8) bytes per row.
   --  @param Width Page width.
   --  @param Height Page height (of a striped page of unknown height: its decoded height).
   --  @param Result Success, Invalid_Document, Unsupported_Feature, a limit or Cancelled.
   procedure Decode
     (Op      : in out Budgets.Operation;
      Input   : Byte_Array;
      Globals : Byte_Array;
      Output  : in out Byte_Buffers.Owned;
      Width   : out Natural;
      Height  : out Natural;
      Result  : out Status);

end Pdflib.Internal.JB2;
