with Pdflib.Internal.Budgets;
with Pdflib.Internal.Lexer;
with Pdflib.Internal.Objects;

--  @summary
--  Object parser: direct objects, indirect objects and stream framing
--  (ISO 32000-1 §7.3, §7.3.8, §7.3.10).
--
--  @description
--  Nesting depth (Object_Nesting) and entries per container
--  (Container_Entries) are checked before a container grows. Duplicate
--  dictionary keys are invalid. Every parsed object's approximate footprint
--  is reserved as operation work bytes and reported in Charged so the caller
--  can release it when the object is dropped or moved into an accounted
--  cache. A stream's data is located by its validated /Length (direct, or
--  resolved through a Length_Source), and by scanning for endstream only
--  when the caller asks for repair (SPECIFICATION D28);
--  after "stream" exactly CR LF or LF must follow, and after the data an
--  optional EOL then "endstream" and "endobj". External stream data (/F,
--  /FFilter, /FDecodeParms) is rejected without any file access.
package Pdflib.Internal.Parser is

   --  Resolves an indirect /Length value. Implemented by the object
   --  resolver (phase 4) with its own active-reference guard.
   type Length_Source is limited interface;

   procedure Resolve_Length
     (Source : in out Length_Source;
      Ref    : Objects.Reference;
      Value  : out Long_Long_Integer;
      Result : out Status) is abstract;

   --  A Length_Source that rejects every indirect length, used where no
   --  resolver exists yet (for example object-stream bootstrap).
   type No_Indirect_Lengths is limited new Length_Source with null record;

   overriding procedure Resolve_Length
     (Source : in out No_Indirect_Lengths;
      Ref    : Objects.Reference;
      Value  : out Long_Long_Integer;
      Result : out Status);

   --  Parses one direct object starting at the lexer position. A
   --  reference "N G R" is returned as a Reference_Object.
   --  @param Lex The lexer, positioned before the object.
   --  @param Op The operation (limits, work, diagnostics).
   --  @param Item The parsed object.
   --  @param Charged Work bytes reserved for Item; release when dropped.
   --  @param Result Success, Invalid_Document, Resource_Limit_Exceeded, Cancelled or IO_Error.
   --  @param Repair SPECIFICATION D67: a key a dictionary repeats keeps its last
   --  value, with a Duplicate_Key_Repaired warning, instead of failing.
   procedure Parse_Object
     (Lex     : in out Lexer.Lexer;
      Op      : in out Budgets.Operation;
      Item    : out Objects.Object;
      Charged : out Byte_Count;
      Result  : out Status;
      Repair  : Boolean := False);

   --  As Parse_Object, but the first token has already been read.
   procedure Parse_Object_From
     (Lex     : in out Lexer.Lexer;
      Op      : in out Budgets.Operation;
      First   : Lexer.Token;
      Item    : out Objects.Object;
      Charged : out Byte_Count;
      Result  : out Status;
      Repair  : Boolean := False);

   --  Parses "N G obj ... endobj" at the lexer position.
   --  @param Expected Required object number and generation.
   --  @param Lengths Resolver for an indirect /Length.
   --  @param Item The object; a Stream_Object locates its data by offset.
   --  @param Repair SPECIFICATION D28: when /Length is missing, invalid, beyond
   --  the input or does not lead to "endstream", the data ends before the EOL
   --  that precedes the first "endstream" after it (or at the end of the
   --  input), found by scanning at most Encoded_Stream_Bytes, with a
   --  Stream_Length_Repaired warning; endobj may then be missing.
   --  A repeated key keeps its last value, as for Parse_Object.
   procedure Parse_Indirect
     (Lex      : in out Lexer.Lexer;
      Op       : in out Budgets.Operation;
      Expected : Objects.Reference;
      Lengths  : in out Length_Source'Class;
      Item     : out Objects.Object;
      Charged  : out Byte_Count;
      Result   : out Status;
      Repair   : Boolean := False);

end Pdflib.Internal.Parser;
