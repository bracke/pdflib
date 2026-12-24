with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.ICC;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;

--  @summary
--  Image XObject and inline image decoding into immutable pixel planes.
--
--  @description
--  An image dictionary is validated before any sample is decoded: Width,
--  Height and their product against the profile limits, BitsPerComponent
--  (1, 2, 4, 8, 16; 1 for stencil masks), the colour space, Decode (2 * N
--  numbers), Interpolate, ImageMask, Mask (stencil stream or colour-key
--  ranges) and SMask (a DeviceGray image; Matte only with equal dimensions).
--  Samples come from the byte filter chain and optionally a terminal codec
--  (DCTDecode through jpeglib, CCITTFaxDecode); the decoded size must equal
--  Height rows of ceil (Width * N * BPC / 8) bytes exactly, and codec
--  dimensions and components must match the dictionary: nothing is cropped
--  or padded. Decode maps samples (Dmin + s * (Dmax - Dmin) / (2^BPC - 1))
--  before Indexed lookup and colour conversion; colour keys compare the
--  original samples. The result is an RGB plane (none for stencil masks),
--  an optional image-resolution alpha plane (colour key or stencil) and an
--  optional mask plane at the mask's own resolution (Mask stream or SMask).
--  JPXDecode and JBIG2Decode are Unsupported_Feature.
package Pdflib.Internal.Images is

   type Image is limited record
      Width, Height : Positive := 1;
      Stencil       : Boolean := False;
      Interpolate   : Boolean := False;
      Colour        : Byte_Array_Access;   --  RGB, 3 bytes per pixel, top row first; null for stencils
      Alpha         : Byte_Array_Access;   --  image-resolution alpha, or null (opaque)
      Mask_Width    : Natural := 0;
      Mask_Height   : Natural := 0;
      Mask          : Byte_Array_Access;   --  mask-resolution alpha, or null
      Mask_Interpolate : Boolean := False;
      Soft_Mask     : Boolean := False;    --  Mask comes from /SMask or /SMaskInData (not a stencil /Mask)
      Approximate   : Boolean := False;    --  DeviceCMYK converted naively
      ICC           : Boolean := False;    --  an ICC profile was not applied
      No_Marks      : Boolean := False;    --  its space is Separation /None (or DeviceN of /None only)
   end record;

   type Image_Access is access Image;

   procedure Free (Item : in out Image_Access);

   --  Bytes held by the planes of Item.
   function Footprint (Item : Image) return Byte_Count;

   --  Decodes an image.
   --  @param Walk Traversal (accounting, references, stream data).
   --  @param Dict The image dictionary (inline images: abbreviations legal).
   --  @param Encoded The encoded bytes (consumed).
   --  @param Resources Resources for named colour spaces.
   --  @param Inline Whether Dict and Encoded come from BI/ID/EI.
   --  @param Target The image; null on failure.
   --  @param Result Success, Invalid_Document, Unsupported_Feature or a limit.
   --  @param Intent The graphics state's rendering intent; the image's own
   --  /Intent, when present, is used instead.
   --  @param Keep_Partial Best_Effort (SPECIFICATION D28): FlateDecode or LZWDecode
   --  sample data that is truncated or corrupt is kept as far as it decodes
   --  and the missing samples are zero, with a Stream_Truncated_Kept warning.
   --  @param Output_Intent The document's CMYK OutputIntent profile, or null:
   --  DeviceCMYK colour (also as a base, alternate or the data's own space)
   --  is converted through it (SPECIFICATION D30), else naively.
   procedure Load
     (Walk      : in out Resolver.Traversal;
      Dict      : Objects.Object;
      Encoded   : in out Byte_Buffers.Owned;
      Resources : Objects.Object;
      Inline    : Boolean;
      Target    : out Image_Access;
      Result    : out Status;
      Intent    : ICC.Intent := ICC.Relative_Colorimetric;
      Want_Width  : Natural := 0;
      Want_Height : Natural := 0;
      Keep_Partial : Boolean := False;
      Output_Intent : access constant ICC.Profile := null);

   --  Decodes an Image XObject stream. Want_Width and Want_Height, when
   --  positive, are the samples the image is drawn with: a JPXDecode image
   --  without /SMask or /Mask is then decoded at the lowest resolution level
   --  that still has as many, and the image reports that reduced size.
   --  Keep_Partial and Output_Intent are as for Load.
   procedure Load_Stream
     (Walk      : in out Resolver.Traversal;
      Stream    : Objects.Object;
      Resources : Objects.Object;
      Target    : out Image_Access;
      Result    : out Status;
      Intent    : ICC.Intent := ICC.Relative_Colorimetric;
      Want_Width  : Natural := 0;
      Want_Height : Natural := 0;
      Keep_Partial : Boolean := False;
      Output_Intent : access constant ICC.Profile := null);

   --  Bytes of the unfiltered sample data of an inline image dictionary
   --  (to delimit unfiltered inline data); False when it cannot be known.
   procedure Inline_Data_Length
     (Walk      : in out Resolver.Traversal;
      Dict      : Objects.Object;
      Resources : Objects.Object;
      Length    : out Natural;
      Known     : out Boolean;
      Result    : out Status);

end Pdflib.Internal.Images;
