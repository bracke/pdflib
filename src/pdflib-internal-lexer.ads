private with Ada.Containers.Vectors;
private with Interfaces;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Sources;

--  @summary
--  PDF tokenizer over a bounded window of a Source (ISO 32000-1 §7.2, §7.3).
--
--  @description
--  The lexer reads through a fixed 64 KiB window, never the whole source. It
--  is restricted to a byte range [Start, Limit) so that an object-stream
--  slice or a content stream cannot be read past. Every token is checked
--  against Token_Bytes / Numeric_Token_Bytes before it grows, and charged to
--  the operation's work units. Numbers follow the PDF grammar exactly: an
--  optional sign, digits with at most one period, no exponent; integers are
--  exact 64-bit values. Literal strings handle nesting, all escapes, octal
--  escapes, line continuations and EOL normalization; hex strings pad an odd
--  final nibble; names decode #xx. Comments are skipped. The lexer never
--  interprets binary stream data: stream framing reads raw bytes through
--  Raw_Byte after the stream keyword.
package Pdflib.Internal.Lexer is

   type Token_Kind is
     (End_Of_Input,
      Integer_Token,
      Real_Token,
      Name_Token,
      String_Token,
      Hex_String_Token,
      Array_Open,
      Array_Close,
      Dictionary_Open,
      Dictionary_Close,
      Brace_Open,
      Brace_Close,
      Keyword_Token);

   --  A token. Name, string and keyword bytes are in the lexer (Text).
   type Token is record
      Kind    : Token_Kind := End_Of_Input;
      Start   : Byte_Count := 0;
      Integer : Long_Long_Integer := 0;
      Real    : Long_Float := 0.0;
   end record;

   type Lexer is tagged limited private;

   --  Binds the lexer to [Start, Limit) of Source. Source and Op must
   --  outlive the lexer.
   procedure Initialize
     (Item   : in out Lexer;
      Source : not null access Sources.Source;
      Op     : not null access Budgets.Operation;
      Start  : Byte_Count;
      Limit  : Byte_Count)
   with Pre => Start <= Limit;

   --  Reads the next token. On failure Result is Invalid_Document,
   --  Resource_Limit_Exceeded, Cancelled or IO_Error and a diagnostic with the
   --  offending offset is recorded.
   procedure Next (Item : in out Lexer; Result_Token : out Token; Result : out Status);

   --  Bytes of the most recent name, string or keyword token.
   function Text (Item : Lexer) return Byte_Array;

   --  Whether the most recent token is the keyword Word.
   function Is_Keyword (Item : Lexer; Current : Token; Word : String) return Boolean;

   --  Absolute offset of the next unread byte.
   function Position (Item : Lexer) return Byte_Count;

   --  Moves to an absolute offset within [Start, Limit].
   procedure Seek (Item : in out Lexer; Offset : Byte_Count)
   with Pre => Offset <= Item.Limit;

   function Limit (Item : Lexer) return Byte_Count;

   --  Reads the raw byte at an absolute offset (for stream framing).
   --  Result is Invalid_Document when Offset >= Limit.
   procedure Raw_Byte (Item : in out Lexer; Offset : Byte_Count; Value : out Byte; Result : out Status);

   --  PDF whitespace: NUL, HT, LF, FF, CR, SP.
   function Is_Whitespace (Value : Byte) return Boolean is
     (Value in 0 | 9 | 10 | 12 | 13 | 32);

   --  PDF delimiters: ( ) < > [ ] { } / %.
   function Is_Delimiter (Value : Byte) return Boolean is
     (Value in 16#28# | 16#29# | 16#3C# | 16#3E# | 16#5B# | 16#5D# | 16#7B# | 16#7D# | 16#2F# | 16#25#);

   function Is_Regular (Value : Byte) return Boolean is (not Is_Whitespace (Value) and then not Is_Delimiter (Value));

   --  Skips whitespace and comments; Result as for Next.
   procedure Skip_Space (Item : in out Lexer; Result : out Status);

private

   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte, Interfaces."=");

   Window_Size : constant := Sources.Max_Read;

   type Lexer is tagged limited record
      Source      : access Sources.Source;
      Op          : access Budgets.Operation;
      Start       : Byte_Count := 0;
      Limit       : Byte_Count := 0;
      Position    : Byte_Count := 0;
      Window      : Byte_Array (1 .. Window_Size);
      Window_Base : Byte_Count := 0;
      Window_Used : Natural := 0;
      Text        : Byte_Vectors.Vector;
   end record;

end Pdflib.Internal.Lexer;
