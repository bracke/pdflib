with AUnit.Assertions;
with Pdflib.Cancellation;
with Pdflib.Diagnostics;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Parser;
with Pdflib.Internal.Test_Support;
with Pdflib.Limits;

package body Pdflib.Testing.Test_Filters is
   use AUnit.Assertions;
   use Pdflib.Internal.Test_Support;
   use type Pdflib.Cancellation.Token_Access;
   use type Pdflib.Byte;

   package Filters renames Pdflib.Internal.Filters;
   package Obj renames Pdflib.Internal.Objects;
   package Buffers renames Pdflib.Internal.Byte_Buffers;
   package Diag renames Pdflib.Diagnostics;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P03 stream filters");
   end Name;

   LF : constant Character := Character'Val (10);

   Message : constant String := "Hello, PDF world! Hello, PDF world! 0123456789";

   --  zlib.compress (Message, 9) from an independent implementation.
   Zlib_Message : constant Byte_Array :=
     [16#78#, 16#DA#, 16#F3#, 16#48#, 16#CD#, 16#C9#, 16#C9#, 16#D7#, 16#51#, 16#08#, 16#70#, 16#71#, 16#53#,
      16#28#, 16#CF#, 16#2F#, 16#CA#, 16#49#, 16#51#, 16#54#, 16#F0#, 16#C0#, 16#10#, 16#31#, 16#30#, 16#34#,
      16#32#, 16#36#, 16#31#, 16#35#, 16#33#, 16#B7#, 16#B0#, 16#04#, 16#00#, 16#50#, 16#74#, 16#0D#, 16#54#];

   --  The same message as raw Deflate (no zlib wrapper) and as gzip.
   Raw_Message : constant Byte_Array := Zlib_Message (3 .. 35);

   Gzip_Message : constant Byte_Array :=
     [16#1F#, 16#8B#, 16#08#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#02#, 16#03#] & Raw_Message
     & [16#15#, 16#1F#, 16#12#, 16#79#, 16#2E#, 16#00#, 16#00#, 16#00#];

   --  zlib of 10,000 zero bytes.
   Zlib_Zeros : constant Byte_Array :=
     [16#78#, 16#DA#, 16#ED#, 16#C1#, 16#01#, 16#0D#, 16#00#, 16#00#, 16#00#, 16#C2#, 16#A0#, 16#F7#, 16#4F#,
      16#6D#, 16#0E#, 16#37#, 16#A0#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#,
      16#E0#, 16#DF#, 16#00#, 16#27#, 16#10#, 16#00#, 16#01#];

   --  zlib of PNG-Up predicted rows [2,1,2,3][2,1,1,1].
   Zlib_Png_Up : constant Byte_Array :=
     [16#78#, 16#9C#, 16#63#, 16#62#, 16#64#, 16#62#, 16#66#, 16#62#, 16#64#, 16#64#, 16#04#, 16#00#, 16#00#,
      16#48#, 16#00#, 16#0E#];

   type Decoder is access procedure
     (Op : in out Internal.Budgets.Operation; Input : Byte_Array; Output : in out Buffers.Owned; Result : out Status);

   function Decode_With (Code : Decoder; Input : Byte_Array; Output : out Status;
                 Profile : Limits.Limit_Profile := Limits.Default_Profile) return String
   is
      Env : Environment;
      Out_Buf : Buffers.Owned;
   begin
      Start (Env, Profile);
      Code (Env.Op, Input, Out_Buf, Output);
      if Output = Success then
         return To_String (Out_Buf.Data.all);
      end if;
      return "";
   end Decode_With;

   --  Decodes Input with a full chain given as PDF syntax for /Filter and /DecodeParms.
   function Chain (Input : Byte_Array; Filter_Text : String; Parms_Text : String; Output : out Status;
                   Profile : Limits.Limit_Profile := Limits.Default_Profile;
                   Cancel : Pdflib.Cancellation.Token_Access := null) return String
   is
      Env     : Environment;
      F, P    : Obj.Object;
      Charged : Byte_Count;
      Encoded : Buffers.Owned;
      Out_Buf : Buffers.Owned;
      Image   : Filters.Image_Stage;
      Builder : Buffers.Builder;
      R       : Status;
   begin
      Setup (Env, Filter_Text & " " & Parms_Text, Profile);
      if Cancel /= null then
         --  Started with the token clear, then requested, so the request is
         --  first observed by the filter loop rather than by Start.
         Env.Op.Finish;
         Pdflib.Cancellation.Reset (Cancel.all);
         Env.Op.Start (Env.Context.Session, Profile, Cancel, Result => R);
         Pdflib.Cancellation.Request (Cancel.all);
      end if;
      Internal.Parser.Parse_Object (Env.Lex, Env.Op, F, Charged, R);
      Internal.Parser.Parse_Object (Env.Lex, Env.Op, P, Charged, R);
      Builder.Start (Env.Op'Unchecked_Access, Byte_Count'Last);
      Builder.Append (Input, R);
      Builder.Finish (Encoded, R);
      Filters.Decode_Bytes (Env.Op, Encoded, F, P, False, False, Out_Buf, Image, Output);
      if Output = Success then
         return To_String (Out_Buf.Data.all);
      end if;
      return "";
   end Chain;

   procedure ASCII_Hex (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R : Status;
   begin
      Assert (Decode_With (Filters.ASCII_Hex_Decode'Access, To_Bytes ("48656C6C6F>"), R) = "Hello" and then R = Success,
              "hex");
      Assert (Decode_With (Filters.ASCII_Hex_Decode'Access, To_Bytes ("4 8" & LF & "6>"), R) = "H`",
              "odd nibble and space");
      Assert (Decode_With (Filters.ASCII_Hex_Decode'Access, To_Bytes ("41>  " & LF), R) = "A", "whitespace after EOD");
      Assert (Decode_With (Filters.ASCII_Hex_Decode'Access, To_Bytes (">"), R) = "" and then R = Success, "empty");
      Assert (Decode_With (Filters.ASCII_Hex_Decode'Access, To_Bytes ("4G>"), R) = "" and then R = Invalid_Document,
              "invalid digit accepted");
      Assert (Decode_With (Filters.ASCII_Hex_Decode'Access, To_Bytes ("41"), R) = "" and then R = Invalid_Document,
              "missing terminator accepted");
      Assert (Decode_With (Filters.ASCII_Hex_Decode'Access, To_Bytes ("41>X"), R) = "" and then R = Invalid_Document,
              "trailing data accepted");
   end ASCII_Hex;

   procedure ASCII_85 (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R : Status;
   begin
      Assert (Decode_With (Filters.ASCII_85_Decode'Access,
                   To_Bytes ("87cURD_*#-6q/;CDfTZ)+Ws<eCi""#@+AbHq+EqaECh+\30JP==1c70M3&p~>"), R) = Message,
              "reference vector");
      Assert (Decode_With (Filters.ASCII_85_Decode'Access, To_Bytes ("z@:E^~>"), R)
              = [1 .. 4 => Character'Val (0)] & "abc",
              "z group and partial group");
      Assert (Decode_With (Filters.ASCII_85_Decode'Access, To_Bytes ("87c" & LF & "URD]~>"), R) /= ""
              and then R = Success,
              "whitespace inside groups");
      Assert (Decode_With (Filters.ASCII_85_Decode'Access, To_Bytes ("8z7cU~>"), R) = "" and then R = Invalid_Document,
              "z inside a group accepted");
      Assert (Decode_With (Filters.ASCII_85_Decode'Access, To_Bytes ("87cUR8~>"), R) = "" and then R = Invalid_Document,
              "one-character final group accepted");
      Assert (Decode_With (Filters.ASCII_85_Decode'Access, To_Bytes ("uuuuu~>"), R) = "" and then R = Invalid_Document,
              "group overflow accepted");
      Assert (Decode_With (Filters.ASCII_85_Decode'Access, To_Bytes ("87cUR"), R) = "" and then R = Invalid_Document,
              "missing terminator accepted");
      Assert (Decode_With (Filters.ASCII_85_Decode'Access, To_Bytes ("87cUR~"), R) = "" and then R = Invalid_Document,
              "half terminator accepted");
      Assert (Decode_With (Filters.ASCII_85_Decode'Access, To_Bytes ("87cUR~>x"), R) = "" and then R = Invalid_Document,
              "trailing data accepted");
      Assert (Decode_With (Filters.ASCII_85_Decode'Access, To_Bytes ("87{UR~>"), R) = "" and then R = Invalid_Document,
              "out-of-range character accepted");
   end ASCII_85;

   procedure Run_Length (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R : Status;
   begin
      Assert (Decode_With (Filters.Run_Length_Decode'Access, [2, 97, 98, 99, 254, 120, 128], R) = "abcxxx", "runs");
      Assert (Decode_With (Filters.Run_Length_Decode'Access, [129, 120, 128], R) = [1 .. 128 => 'x'], "longest repeat");
      Assert (Decode_With (Filters.Run_Length_Decode'Access, [128], R) = "" and then R = Success, "empty");
      Assert (Decode_With (Filters.Run_Length_Decode'Access, [2, 97, 98], R) = "" and then R = Invalid_Document,
              "short literal run accepted");
      Assert (Decode_With (Filters.Run_Length_Decode'Access, [254], R) = "" and then R = Invalid_Document,
              "short repeat accepted");
      Assert (Decode_With (Filters.Run_Length_Decode'Access, [0, 97], R) = "" and then R = Invalid_Document,
              "missing EOD accepted");
      Assert (Decode_With (Filters.Run_Length_Decode'Access, [0, 97, 128, 1], R) = "" and then R = Invalid_Document,
              "data after EOD accepted");
   end Run_Length;

   procedure Flate (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R : Status;
      Bad_Checksum : Byte_Array := Zlib_Message;
   begin
      Assert (Chain (Zlib_Message, "/FlateDecode", "null", R) = Message and then R = Success, "zlib reference");
      Assert (Chain (Zlib_Message & To_Bytes (" " & LF), "/FlateDecode", "null", R) = Message,
              "whitespace after Adler-32");
      Bad_Checksum (Bad_Checksum'Last) := Bad_Checksum (Bad_Checksum'Last) + 1;
      Assert (Chain (Bad_Checksum, "/FlateDecode", "null", R) = "" and then R = Invalid_Document,
              "wrong Adler-32 accepted");
      Assert (Chain (Raw_Message, "/FlateDecode", "null", R) = "" and then R = Invalid_Document,
              "raw deflate accepted");
      Assert (Chain (Gzip_Message, "/FlateDecode", "null", R) = "" and then R = Invalid_Document,
              "gzip accepted");
      Assert (Chain (Zlib_Message (1 .. 20), "/FlateDecode", "null", R) = "" and then R = Invalid_Document,
              "truncated stream accepted");
      Assert (Chain (Zlib_Message & To_Bytes ("junk"), "/FlateDecode", "null", R) = "" and then R = Invalid_Document,
              "trailing garbage accepted");
      Assert (Chain (Zlib_Png_Up, "/FlateDecode", "<< /Predictor 12 /Columns 3 >>", R)
              = [Character'Val (1), Character'Val (2), Character'Val (3),
                 Character'Val (2), Character'Val (3), Character'Val (4)], "flate with PNG predictor");
   end Flate;

   procedure LZW (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R     : Status;
      Plain : constant String := To_String (Read_File (Fixture_Dir & "/filters/lzw_plain.bin"));
   begin
      --  ISO 32000-1 §7.4.4.2 worked example.
      Assert (Chain ([16#80#, 16#0B#, 16#60#, 16#50#, 16#22#, 16#0C#, 16#0C#, 16#85#, 16#01#], "/LZWDecode", "null", R)
              = "-----A---B" and then R = Success, "specification example");
      Assert (Chain (Read_File (Fixture_Dir & "/filters/lzw_early1.bin"), "/LZWDecode", "null", R) = Plain,
              "code growth to 12 bits, EarlyChange 1");
      Assert (Chain (Read_File (Fixture_Dir & "/filters/lzw_early0.bin"), "/LZWDecode", "<< /EarlyChange 0 >>", R)
              = Plain, "code growth, EarlyChange 0");
      Assert (Chain (Read_File (Fixture_Dir & "/filters/lzw_early0.bin"), "/LZWDecode", "null", R) /= Plain,
              "EarlyChange mismatch decoded identically");
      Assert (Chain ([16#80#, 16#0B#, 16#60#, 16#50#, 16#22#, 16#0C#, 16#0C#, 16#85#], "/LZWDecode", "null", R) = ""
              and then R = Invalid_Document, "missing EOD accepted");
      Assert (Chain ([16#80#, 16#0B#, 16#60#, 16#50#, 16#22#, 16#0C#, 16#0C#, 16#85#, 16#01#, 16#41#], "/LZWDecode",
                     "null", R) = "" and then R = Invalid_Document, "data after EOD accepted");
      --  Clear, then code 300 (not yet defined): invalid.
      Assert (Chain ([16#80#, 16#4B#, 16#00#, 16#00#], "/LZWDecode", "null", R) = ""
              and then R = Invalid_Document, "undefined code accepted");
      Assert (Chain ([16#80#, 16#0B#, 16#60#, 16#50#], "/LZWDecode", "<< /EarlyChange 2 >>", R) = ""
              and then R = Invalid_Document, "invalid EarlyChange accepted");
   end LZW;

   procedure Predictors (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      function P (Input : Byte_Array; Parms : String; R : out Status) return Byte_Array is
         Env     : Environment;
         Params  : Obj.Object;
         Charged : Byte_Count;
         Out_Buf : Buffers.Owned;
      begin
         Setup (Env, Parms);
         Internal.Parser.Parse_Object (Env.Lex, Env.Op, Params, Charged, R);
         Filters.Apply_Predictor (Env.Op, Input, Params, Out_Buf, R);
         return (if R = Success then Out_Buf.Data.all else []);
      end P;
      R : Status;
   begin
      Assert (P ([1, 1, 1, 1], "<< /Predictor 10 /Columns 3 >>", R) = [1, 2, 3], "PNG sub");
      Assert (P ([0, 5, 6, 7, 2, 1, 1, 1], "<< /Predictor 15 /Columns 3 >>", R) = [5, 6, 7, 6, 7, 8], "PNG up");
      --  Average: row 2 = [3,1,1] with prev [10,20,30]: 1 + 10/2... computed by hand.
      Assert (P ([0, 10, 20, 30, 3, 1, 1, 1], "<< /Predictor 13 /Columns 3 >>", R) = [10, 20, 30, 6, 14, 23],
              "PNG average");
      --  Paeth with prev [10,20,30], current raw [4,1,1,1]: a=0,b=10,c=0 -> b; then a=11,b=20,c=10 -> b...
      Assert (P ([0, 10, 20, 30, 4, 1, 1, 1], "<< /Predictor 14 /Columns 3 >>", R) = [10, 20, 30, 11, 21, 31],
              "PNG Paeth");
      Assert (P ([0, 1, 2, 3, 4, 5, 6, 1, 1, 1, 1, 1, 1, 1], "<< /Predictor 12 /Colors 3 /Columns 2 >>", R)
              = [1, 2, 3, 4, 5, 6, 1, 1, 1, 2, 2, 2], "PNG multi-colour sub across pixels");
      Assert (P ([1, 1, 1], "<< /Predictor 2 /Columns 3 >>", R) = [1, 2, 3], "TIFF 8 bit");
      Assert (P ([10, 20, 30, 1, 2, 3], "<< /Predictor 2 /Colors 3 /Columns 2 >>", R) = [10, 20, 30, 11, 22, 33],
              "TIFF 8 bit, 3 colours");
      Assert (P ([16#11#, 16#11#], "<< /Predictor 2 /BitsPerComponent 4 /Columns 4 >>", R) = [16#12#, 16#34#],
              "TIFF 4 bit");
      Assert (P ([16#55#], "<< /Predictor 2 /BitsPerComponent 2 /Columns 4 >>", R) = [16#6C#], "TIFF 2 bit wraps");
      Assert (P ([16#FF#], "<< /Predictor 2 /BitsPerComponent 1 /Columns 8 >>", R) = [16#AA#], "TIFF 1 bit");
      Assert (P ([0, 1, 0, 16#FF#], "<< /Predictor 2 /BitsPerComponent 16 /Columns 2 >>", R) = [0, 1, 1, 0],
              "TIFF 16 bit carries");
      Assert (P ([16#21#, 16#11#], "<< /Predictor 2 /BitsPerComponent 4 /Colors 2 /Columns 2 >>", R)
              = [16#21#, 16#32#], "TIFF 4 bit per component");
      Assert (P ([0, 1, 2, 2, 1, 2], "<< /Predictor 11 /BitsPerComponent 16 /Columns 1 >>", R) = [1, 2, 2, 4],
              "PNG 16 bit up row");
      Assert (P ([1, 2, 3], "<< /Predictor 12 /Columns 3 >>", R) = [] and then R = Invalid_Document,
              "partial PNG row accepted");
      Assert (P ([5, 1, 1, 1], "<< /Predictor 12 /Columns 3 >>", R) = [] and then R = Invalid_Document,
              "PNG filter type 5 accepted");
      Assert (P ([1, 2], "<< /Predictor 2 /Columns 3 >>", R) = [] and then R = Invalid_Document,
              "partial TIFF row accepted");
      Assert (P ([1], "<< /Predictor 3 >>", R) = [] and then R = Invalid_Document, "predictor 3 accepted");
      Assert (P ([1], "<< /Predictor 2 /BitsPerComponent 3 >>", R) = [] and then R = Invalid_Document,
              "3 bits accepted");
      Assert (P ([1], "<< /Predictor 2 /Columns 0 >>", R) = [] and then R = Invalid_Document, "zero columns accepted");
      Assert (P ([1], "<< /Predictor 2 /Colors 0 >>", R) = [] and then R = Invalid_Document, "zero colours accepted");
      Assert (P ([1], "<< /Predictor 2 /Columns 2147483647 /Colors 32 /BitsPerComponent 16 >>", R) = []
              and then R = Invalid_Document, "oversized row accepted");
      Assert (P ([1], "<< /Predictor (x) >>", R) = [] and then R = Invalid_Document, "non-integer predictor accepted");
   end Predictors;

   procedure Chains_And_Budgets (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R : Status;
      P : Limits.Limit_Profile := Limits.Default_Profile;
      Hex_Of_Zlib : String (1 .. Zlib_Message'Length * 2 + 1);
      Hex_Digit : constant String := "0123456789ABCDEF";

      --  Stage budgets summed across a hex and Flate chain.
      procedure Cumulative_Budget is
         Hex : String (1 .. Zlib_Zeros'Length * 2 + 1);
      begin
         for I in Zlib_Zeros'Range loop
            Hex (2 * I - 1) := Hex_Digit (Natural (Zlib_Zeros (I)) / 16 + 1);
            Hex (2 * I) := Hex_Digit (Natural (Zlib_Zeros (I)) mod 16 + 1);
         end loop;
         Hex (Hex'Last) := '>';
         Assert (Chain (To_Bytes (Hex), "[/AHx /FlateDecode]", "null", R) = "" and then R = Unsupported_Feature,
                 "abbreviation");
         Assert (Chain (To_Bytes (Hex), "[/ASCIIHexDecode /FlateDecode]", "null", R, P)'Length = 10_000,
                 "chain within cumulative budget");
         P.Total_Decoded_Bytes := 10_033 - 1;
         P.Decoded_Stream_Bytes := 10_000;
         Assert (Chain (To_Bytes (Hex), "[/ASCIIHexDecode /FlateDecode]", "null", R, P) = ""
                 and then R = Resource_Limit_Exceeded, "cumulative intermediate bytes not charged");
      end Cumulative_Budget;
   begin
      for I in Zlib_Message'Range loop
         Hex_Of_Zlib (2 * I - 1) := Hex_Digit (Natural (Zlib_Message (I)) / 16 + 1);
         Hex_Of_Zlib (2 * I) := Hex_Digit (Natural (Zlib_Message (I)) mod 16 + 1);
      end loop;
      Hex_Of_Zlib (Hex_Of_Zlib'Last) := '>';
      Assert (Chain (To_Bytes (Hex_Of_Zlib), "[/ASCIIHexDecode /FlateDecode]", "[null null]", R) = Message,
              "two-stage chain");
      Assert (Chain (To_Bytes (Hex_Of_Zlib), "[/ASCIIHexDecode /FlateDecode]", "null", R) = Message,
              "chain with absent parameters");
      Assert (Chain (To_Bytes (Hex_Of_Zlib), "[/ASCIIHexDecode /FlateDecode]", "<< >>", R) = ""
              and then R = Invalid_Document, "single dictionary for two filters accepted");
      Assert (Chain (To_Bytes (Hex_Of_Zlib), "[/ASCIIHexDecode /FlateDecode]", "[null]", R) = ""
              and then R = Invalid_Document, "parameter array length mismatch accepted");
      Assert (Chain (To_Bytes ("41>"), "/Frobnicate", "null", R) = "" and then R = Unsupported_Feature,
              "unknown filter");
      Assert (Chain (To_Bytes ("41>"), "/AHx", "null", R) = "" and then R = Unsupported_Feature,
              "abbreviation outside inline image");
      Assert (Chain (To_Bytes ("41>"), "/JPXDecode", "null", R) = "" and then R = Unsupported_Feature, "JPX");
      Assert (Chain (To_Bytes ("41>"), "/JBIG2Decode", "null", R) = "" and then R = Unsupported_Feature, "JBIG2");
      Assert (Chain (To_Bytes ("41>"), "/Crypt", "null", R) = "" and then R = Unsupported_Feature, "Crypt");
      Assert (Chain (To_Bytes ("41>"), "/DCTDecode", "null", R) = "" and then R = Unsupported_Feature,
              "image codec in a byte stream");
      Assert (Chain (To_Bytes ("41>"), "(x)", "null", R) = "" and then R = Invalid_Document, "non-name filter");
      Assert (Chain (To_Bytes ("41"), "null", "null", R) = "41" and then R = Success, "no filter copies");

      --  Compressed bomb: 33 bytes inflate to 10,000; a 5,000-byte stage limit stops it.
      P.Decoded_Stream_Bytes := 5_000;
      P.Total_Decoded_Bytes := 5_000;
      Assert (Chain (Zlib_Zeros, "/FlateDecode", "null", R, P) = "" and then R = Resource_Limit_Exceeded,
              "bomb not stopped by stage limit");
      --  Cumulative limit across stages: each stage under 10,000 but together over 15,000.
      P := Limits.Default_Profile;
      P.Total_Decoded_Bytes := 15_000;
      P.Decoded_Stream_Bytes := 15_000;
      Cumulative_Budget;
      P := Limits.Default_Profile;
      P.Filter_Chain_Length := 1;
      Assert (Chain (To_Bytes (Hex_Of_Zlib), "[/ASCIIHexDecode /FlateDecode]", "null", R, P) = ""
              and then R = Resource_Limit_Exceeded, "filter chain length limit");
   end Chains_And_Budgets;

   procedure Cancellation_Stops_Decoding (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Token : aliased Pdflib.Cancellation.Token;
      R     : Status;
      --  RunLength of 4 MiB: 32768 repeat runs of 128 bytes each.
      Input : Byte_Array (1 .. 65_537);
   begin
      for I in 0 .. 32_767 loop
         Input (2 * I + 1) := 129;
         Input (2 * I + 2) := 65;
      end loop;
      Input (Input'Last) := 128;
      Assert (Chain (Input, "/RunLengthDecode", "null", R)'Length = 4 * 1_048_576, "uncancelled decode");
      Pdflib.Cancellation.Request (Token);
      Assert (Chain (Input, "/RunLengthDecode", "null", R, Cancel => Token'Unchecked_Access) = ""
              and then R = Cancelled, "cancellation not observed in filter loop");
   end Cancellation_Stops_Decoding;

   procedure Native_Dependency (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R : Status;
   begin
      --  P03-05 in-process part: Flate decodes from memory with no file or
      --  process side effect; the link-closure audit is a check_all lane.
      Assert (Chain (Zlib_Message, "/FlateDecode", "null", R) = Message and then R = Success, "native flate");
      Assert (Diag.Identifier (Diag.Filter_Trailing_Data) = "pdf.filter.filter_trailing_data", "diagnostic id");
   end Native_Dependency;

   --  Decodes Input like Chain, with inline-image abbreviations allowed or the Best_Effort partial decode.
   function Chain_With (Input : Byte_Array; Filter_Text : String; Parms_Text : String; Output : out Status;
                        Abbreviated : Boolean := False; Keep : Boolean := False;
                        Profile : Limits.Limit_Profile := Limits.Default_Profile) return String
   is
      Env       : Environment;
      F, P      : Obj.Object;
      Charged   : Byte_Count;
      Encoded   : Buffers.Owned;
      Out_Buf   : Buffers.Owned;
      Image     : Filters.Image_Stage;
      Builder   : Buffers.Builder;
      Truncated : Boolean := False;
      R         : Status;
   begin
      Setup (Env, Filter_Text & " " & Parms_Text, Profile);
      Internal.Parser.Parse_Object (Env.Lex, Env.Op, F, Charged, R);
      Internal.Parser.Parse_Object (Env.Lex, Env.Op, P, Charged, R);
      Builder.Start (Env.Op'Unchecked_Access, Byte_Count'Last);
      Builder.Append (Input, R);
      Builder.Finish (Encoded, R);
      if Keep then
         Filters.Decode_Bytes_Partial (Env.Op, Encoded, F, P, False, Abbreviated, Out_Buf, Image, Truncated, Output);
         Assert (Output /= Success or else Truncated = Env.Op.Messages.Contains (Diag.Stream_Truncated_Kept),
                 "truncation flag and warning disagree");
      else
         Filters.Decode_Bytes (Env.Op, Encoded, F, P, False, Abbreviated, Out_Buf, Image, Output);
      end if;
      if Output = Success then
         return To_String (Out_Buf.Data.all);
      end if;
      return "";
   end Chain_With;

   procedure Filter_Edges (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R       : Status;
      Small   : constant Limits.Limit_Profile :=
        (Limits.Default_Profile with delta Decoded_Stream_Bytes => 4, Total_Decoded_Bytes => 4);
      --  The specification's LZW example without its EOD code: "-----A---B", then the data ends.
      LZW_Cut : constant Byte_Array := [16#80#, 16#0B#, 16#60#, 16#50#, 16#22#, 16#0C#, 16#0C#, 16#85#];
      Long    : String (1 .. 10_001);

      --  LZWDecode called on its own.
      procedure LZW_Alone is
         Env     : Environment;
         Out_Buf : Buffers.Owned;
      begin
         Start (Env);
         Filters.LZW_Decode (Env.Op, LZW_Cut & [16#01#], Obj.Null_Value, Out_Buf, R);
         Assert (R = Success and then To_String (Out_Buf.Data.all) = "-----A---B", "LZW_Decode");
      end LZW_Alone;

      --  Predictor 1 copies its input.
      procedure Predictor_Copies is
         Env     : Environment;
         Params  : Obj.Object;
         Charged : Byte_Count;
         Out_Buf : Buffers.Owned;
      begin
         Setup (Env, "<< /Predictor 1 >>");
         Internal.Parser.Parse_Object (Env.Lex, Env.Op, Params, Charged, R);
         Filters.Apply_Predictor (Env.Op, [1, 2, 3], Params, Out_Buf, R);
         Assert (R = Success and then Out_Buf.Data.all = [1, 2, 3], "predictor 1 copies");
      end Predictor_Copies;

      --  The output ceiling stops a predicted row.
      procedure Predictor_Ceiling is
         Env     : Environment;
         Params  : Obj.Object;
         Charged : Byte_Count;
         Out_Buf : Buffers.Owned;
      begin
         Setup (Env, "<< /Predictor 12 /Columns 3 >>", Small);
         Internal.Parser.Parse_Object (Env.Lex, Env.Op, Params, Charged, R);
         Filters.Apply_Predictor (Env.Op, [0, 1, 2, 3, 0, 4, 5, 6], Params, Out_Buf, R);
         Assert (R = Resource_Limit_Exceeded, "predicted rows over the ceiling");
      end Predictor_Ceiling;
   begin
      --  Inline-image abbreviations.
      Assert (Chain_With (To_Bytes ("z~>"), "/A85", "null", R, Abbreviated => True) = [1 .. 4 => Character'Val (0)],
              "A85");
      Assert (Chain_With ([2, 97, 98, 99, 128], "/RL", "null", R, Abbreviated => True) = "abc", "RL");
      Assert (Chain_With ([16#80#, 16#0B#, 16#60#, 16#50#, 16#22#, 16#0C#, 16#0C#, 16#85#, 16#01#], "/LZW", "null", R,
                          Abbreviated => True) = "-----A---B", "LZW");
      Assert (Chain_With (To_Bytes ("x"), "/CCF", "null", R, Abbreviated => True) = ""
              and then R = Unsupported_Feature, "CCF is an image filter");
      Assert (Chain_With (To_Bytes ("x"), "/DCT", "null", R, Abbreviated => True) = ""
              and then R = Unsupported_Feature, "DCT is an image filter");
      --  Lower-case hex digits, and more than one charge step of output.
      Assert (Chain_With (To_Bytes ("48656c6C6f>"), "/ASCIIHexDecode", "null", R) = "Hello", "lower-case hex");
      for K in 1 .. 5_000 loop
         Long (2 * K - 1 .. 2 * K) := "41";
      end loop;
      Long (Long'Last) := '>';
      Assert (Chain_With (To_Bytes (Long), "/ASCIIHexDecode", "null", R) = [1 .. 5_000 => 'A'], "5,000 bytes");
      --  The output ceiling stops every decoder where it is reached.
      Assert (Chain_With (To_Bytes ("4142434445>"), "/ASCIIHexDecode", "null", R, Profile => Small) = ""
              and then R = Resource_Limit_Exceeded, "hex over the ceiling");
      Assert (Chain_With (To_Bytes ("414243444>"), "/ASCIIHexDecode", "null", R, Profile => Small) = ""
              and then R = Resource_Limit_Exceeded, "final hex nibble over the ceiling");
      Assert (Chain_With (To_Bytes ("zz~>"), "/ASCII85Decode", "null", R, Profile => Small) = ""
              and then R = Resource_Limit_Exceeded, "z over the ceiling");
      Assert (Chain_With (To_Bytes ("z@:E^~>"), "/ASCII85Decode", "null", R, Profile => Small) = ""
              and then R = Resource_Limit_Exceeded, "final ASCII85 group over the ceiling");
      --  Parameter shapes.
      Assert (Chain_With (To_Bytes ("41>"), "/ASCIIHexDecode", "5", R) = "" and then R = Invalid_Document,
              "DecodeParms neither dictionary nor array");
      Assert (Chain_With (To_Bytes ("41>"), "[/ASCIIHexDecode]", "[5]", R) = "" and then R = Invalid_Document,
              "DecodeParms element neither dictionary nor null");
      Assert (Chain_With (To_Bytes ("41>"), "[(ASCIIHexDecode)]", "null", R) = "" and then R = Invalid_Document,
              "filter element not a name");
      --  Best_Effort (D28): truncated LZW data is kept, cut to whole predictor rows.
      Assert (Chain_With (LZW_Cut, "/LZWDecode", "null", R, Keep => True) = "-----A---B" and then R = Success,
              "truncated LZW kept");
      Assert (Chain_With (LZW_Cut, "/LZWDecode", "<< /Predictor 2 /Columns 3 >>", R, Keep => True)'Length = 9
              and then R = Success, "kept LZW cut to whole rows");
      Assert (Chain_With (LZW_Cut, "/LZWDecode", "<< /Predictor 3 >>", R, Keep => True) = ""
              and then R = Invalid_Document, "kept LZW with an invalid predictor");
      Assert (Chain_With (LZW_Cut, "/LZWDecode", "<< /Predictor 2 /Columns 2147483647 /Colors 32"
                          & " /BitsPerComponent 16 >>", R, Keep => True) = ""
              and then R = Invalid_Document, "kept LZW with an oversized predictor row");
      --  LZWDecode on its own.
      LZW_Alone;
      --  Predictor 1 copies; the ceiling stops a predicted row.
      Predictor_Copies;
      Predictor_Ceiling;
   end Filter_Edges;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, ASCII_Hex'Access, "P03-01 ASCIIHexDecode vectors and errors");
      Register_Routine (T, ASCII_85'Access, "P03-01 ASCII85Decode vectors and errors");
      Register_Routine (T, Run_Length'Access, "P03-01 RunLengthDecode vectors and errors");
      Register_Routine (T, Flate'Access, "P03-01 FlateDecode strict zlib wrapper");
      Register_Routine (T, LZW'Access, "P03-02 LZWDecode clear, EOD, growth and EarlyChange");
      Register_Routine (T, Predictors'Access, "P03-03 predictors at 1/2/4/8/16 bits");
      Register_Routine (T, Chains_And_Budgets'Access, "P03-04 chains, bombs and cumulative budget");
      Register_Routine (T, Cancellation_Stops_Decoding'Access, "P03-04 cancellation in filters");
      Register_Routine (T, Filter_Edges'Access,
                        "P03-04 abbreviations, ceilings, parameter shapes, kept LZW, predictor 1");
      Register_Routine (T, Native_Dependency'Access, "P03-05 native in-memory flate");
   end Register_Tests;

end Pdflib.Testing.Test_Filters;
