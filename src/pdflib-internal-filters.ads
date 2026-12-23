with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Sources;

--  @summary
--  Stream filter chains (ISO 32000-1 §7.4).
--
--  @description
--  Filters run in declared order with validated parameters. Every stage
--  output is bounded by Decoded_Stream_Bytes, charged to the operation's
--  cumulative Total_Decoded_Bytes and work units, and reserved before it
--  grows; an intermediate buffer is released as soon as the next stage has
--  consumed it. Each decoder validates its terminator and rejects trailing
--  data, except PDF whitespace after an end-of-data marker. Image codecs
--  (DCTDecode, CCITTFaxDecode) are terminal stages handled by the image
--  pipeline: Decode_Bytes stops before them and reports the stage.
--  JPXDecode, JBIG2Decode and Crypt are explicitly unsupported. Unknown
--  filter names are Unsupported_Feature.
package Pdflib.Internal.Filters is

   type Filter_Kind is
     (ASCII_Hex, ASCII_85, Run_Length, Flate, LZW, CCITT_Fax, DCT, JPX, JBIG2, Crypt);

   subtype Byte_Filter is Filter_Kind range ASCII_Hex .. LZW;
   subtype Image_Filter is Filter_Kind range CCITT_Fax .. JBIG2;

   --  Maps a filter name to its kind. Abbreviations (AHx, A85, RL, Fl, LZW,
   --  CCF, DCT) are legal only in inline images.
   procedure Lookup
     (Name               : String;
      Allow_Abbreviation : Boolean;
      Kind               : out Filter_Kind;
      Known              : out Boolean);

   ---------------------------------------------------------------------------
   --  Individual byte filters. Input is the whole encoded payload; Output
   --  receives the decoded bytes. Params is the DecodeParms dictionary or
   --  Null_Value.
   ---------------------------------------------------------------------------

   procedure ASCII_Hex_Decode
     (Op : in out Budgets.Operation; Input : Byte_Array; Output : in out Byte_Buffers.Owned; Result : out Status);

   procedure ASCII_85_Decode
     (Op : in out Budgets.Operation; Input : Byte_Array; Output : in out Byte_Buffers.Owned; Result : out Status);

   procedure Run_Length_Decode
     (Op : in out Budgets.Operation; Input : Byte_Array; Output : in out Byte_Buffers.Owned; Result : out Status);

   procedure Flate_Decode
     (Op     : in out Budgets.Operation;
      Input  : Byte_Array;
      Params : Objects.Object;
      Output : in out Byte_Buffers.Owned;
      Result : out Status);

   procedure LZW_Decode
     (Op     : in out Budgets.Operation;
      Input  : Byte_Array;
      Params : Objects.Object;
      Output : in out Byte_Buffers.Owned;
      Result : out Status);

   --  Applies /Predictor, /Colors, /BitsPerComponent, /Columns of Params to
   --  already-decompressed Input (Flate and LZW only). Predictor 1 copies.
   procedure Apply_Predictor
     (Op     : in out Budgets.Operation;
      Input  : Byte_Array;
      Params : Objects.Object;
      Output : in out Byte_Buffers.Owned;
      Result : out Status);

   ---------------------------------------------------------------------------
   --  Chains
   ---------------------------------------------------------------------------

   --  A terminal image stage left for the image pipeline.
   type Image_Stage is record
      Present : Boolean := False;
      Kind    : Filter_Kind := DCT;
      Params  : Objects.Object := Objects.Null_Value;
   end record;

   --  Reads the encoded bytes of Stream (a Stream_Object) from Source,
   --  decrypted when the document is encrypted (ISO 32000-2 §7.6.2): with
   --  the method of the stream's /Crypt filter, its /Type or the document's
   --  default (Security.Stream_Method).
   procedure Read_Encoded
     (Op     : in out Budgets.Operation;
      Source : in out Sources.Source;
      Stream : Objects.Object;
      Output : in out Byte_Buffers.Owned;
      Result : out Status);

   --  Decodes a filter chain over Encoded.
   --  @param Filters /Filter value: a name, an array of names, or null.
   --  @param Params /DecodeParms value: a dictionary, an array with one entry
   --  (dictionary or null) per filter, or null.
   --  @param Allow_Image When False, an image filter in the chain is
   --  Unsupported_Feature; when True, the chain stops before it and Image
   --  describes it (it must be the last filter).
   --  @param Allow_Abbreviation Inline-image abbreviated names.
   --  @param Crypt_Applied Read_Encoded has decrypted the data, so a /Crypt
   --  filter in first position passes it through; otherwise /Crypt is
   --  Unsupported_Feature.
   procedure Decode_Bytes
     (Op                 : in out Budgets.Operation;
      Encoded            : in out Byte_Buffers.Owned;
      Filters            : Objects.Object;
      Params             : Objects.Object;
      Allow_Image        : Boolean;
      Allow_Abbreviation : Boolean;
      Output             : in out Byte_Buffers.Owned;
      Image              : out Image_Stage;
      Result             : out Status;
      Crypt_Applied      : Boolean := False);

   --  Reads and decodes a stream object's data (no image stage allowed).
   procedure Decode_Stream
     (Op     : in out Budgets.Operation;
      Source : in out Sources.Source;
      Stream : Objects.Object;
      Output : in out Byte_Buffers.Owned;
      Result : out Status);

   --  As Decode_Bytes, for a Best_Effort build (SPECIFICATION D28): when
   --  FlateDecode or LZWDecode data is truncated or corrupt, the bytes decoded
   --  before the error (cut to whole predictor rows) are the stage's output,
   --  later stages decode them, a Stream_Truncated_Kept warning is recorded
   --  and Truncated is True. Every limit still applies.
   procedure Decode_Bytes_Partial
     (Op                 : in out Budgets.Operation;
      Encoded            : in out Byte_Buffers.Owned;
      Filters            : Objects.Object;
      Params             : Objects.Object;
      Allow_Image        : Boolean;
      Allow_Abbreviation : Boolean;
      Output             : in out Byte_Buffers.Owned;
      Image              : out Image_Stage;
      Truncated          : out Boolean;
      Result             : out Status;
      Crypt_Applied      : Boolean := False);

   --  As Decode_Stream, keeping truncated Flate and LZW data as
   --  Decode_Bytes_Partial does.
   procedure Decode_Stream_Partial
     (Op        : in out Budgets.Operation;
      Source    : in out Sources.Source;
      Stream    : Objects.Object;
      Output    : in out Byte_Buffers.Owned;
      Truncated : out Boolean;
      Result    : out Status);

end Pdflib.Internal.Filters;
