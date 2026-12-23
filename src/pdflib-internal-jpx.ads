with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;

--  @summary
--  JPXDecode through jpeglib's native Ada JPEG 2000 decoder.
--
--  @description
--  The adapter reads a JPEG 2000 codestream or JP2 file, checks its image
--  size against the profile's image limits before any sample allocation,
--  decodes it (jpeglib applies a JP2 palette and component mapping) and
--  converts the channels to the image pipeline's samples: the colour
--  channels interleaved at 8 or 16 bits, rows packed, and optionally an
--  8-bit opacity plane for /SMaskInData. Sub-sampled channels are expanded
--  to the image grid by replication; signed channels are offset by half
--  their range, as PDF readers commonly do. sYCC data is converted to RGB.
--  The colour channels follow a JP2 cdef association when it numbers them,
--  else the channel order.
package Pdflib.Internal.JPX is

   --  Where the colour space of the samples comes from when the image
   --  dictionary has no /ColorSpace.
   --  @enum By_Count No colour specification: gray, RGB or CMYK by channel count.
   --  @enum Gray The enumerated greyscale space.
   --  @enum RGB The enumerated sRGB space, or sYCC converted to RGB.
   --  @enum CMYK The enumerated CMYK space.
   --  @enum Unmanaged An enumerated or vendor space pdflib does not convert:
   --  treated by channel count and flagged.
   --  @enum Profile An ICC profile; its bytes are in Decoded.ICC.
   type Colour_Source is (By_Count, Gray, RGB, CMYK, Unmanaged, Profile);

   --  @field Width Image width in samples.
   --  @field Height Image height in samples.
   --  @field Colours Interleaved colour channels per sample.
   --  @field BPC 8 or 16 bits per colour sample (big-endian at 16).
   --  @field Samples The colour samples, rows packed.
   --  @field Alpha Opacity, one byte per sample, when requested and present.
   --  @field Premultiplied Whether the colour samples are premultiplied by Alpha.
   --  @field Colour The colour space of the samples.
   --  @field ICC The ICC profile when Colour = Profile.
   --  @field Full_Width The image's width before any resolution reduction.
   --  @field Full_Height Its height before any resolution reduction.
   --  @field Reduced Resolution levels discarded (0: the full image).
   type Decoded is limited record
      Width         : Natural := 0;
      Height        : Natural := 0;
      Colours       : Natural := 0;
      BPC           : Positive := 8;
      Samples       : Byte_Buffers.Owned;
      Alpha         : Byte_Buffers.Owned;
      Premultiplied : Boolean := False;
      Colour        : Colour_Source := By_Count;
      ICC           : Byte_Buffers.Owned;
      Full_Width    : Natural := 0;
      Full_Height   : Natural := 0;
      Reduced       : Natural := 0;
   end record;

   --  @param Op Accounting, cancellation and limits.
   --  @param Input The JPXDecode stream.
   --  @param Want_Alpha Whether an opacity channel is returned (/SMaskInData 1 or 2).
   --  @param Raw_Index Whether the single colour channel holds palette indices
   --  for an /Indexed space: kept unscaled at 8 bits (precision at most 8).
   --  @param Min_Width With Min_Height, when either is positive: the image
   --  is decoded at the lowest resolution level (ISO/IEC 15444-1 B.5) that is
   --  still at least Min_Width x Min_Height samples, discarding the levels
   --  above it; 0 and 0 decode it in full.
   --  @param Min_Height See Min_Width.
   --  @param Item The samples.
   --  @param Result Success, Invalid_Document, Unsupported_Feature, a limit or Cancelled.
   procedure Decode
     (Op         : in out Budgets.Operation;
      Input      : Byte_Array;
      Want_Alpha : Boolean;
      Raw_Index  : Boolean;
      Item       : in out Decoded;
      Result     : out Status;
      Min_Width  : Natural := 0;
      Min_Height : Natural := 0);

end Pdflib.Internal.JPX;
