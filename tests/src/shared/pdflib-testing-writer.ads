private with Ada.Containers.Ordered_Maps;
private with Ada.Strings.Unbounded;

--  @summary
--  Test-only PDF writer that computes byte offsets, cross-reference tables
--  and streams, object streams and incremental updates.
--
--  @description
--  Fixtures for the structure tests are built with this writer so that every
--  offset is exact by construction; a test then corrupts one precise detail.
--  Entries written since the last cross-reference section are pending and go
--  into the next section, which makes incremental updates natural.
package Pdflib.Testing.Writer is

   type Writer is tagged limited private;

   --  Starts the file with "%PDF-<Version>" and a binary comment line.
   procedure Header (W : in out Writer; Version : String := "1.7");

   --  Appends raw text.
   procedure Raw (W : in out Writer; Text : String);

   --  Current length of the file.
   function Position (W : Writer) return Natural;

   --  Writes "N G obj" Body "endobj" and records an in-use entry.
   procedure Object (W : in out Writer; Number : Positive; Body_Text : String; Generation : Natural := 0);

   --  Writes a stream object; Dict is the dictionary content without the
   --  enclosing "<<" ">>" and without /Length, which is added.
   procedure Stream (W : in out Writer; Number : Positive; Dict : String; Data : String; Generation : Natural := 0);

   --  Writes an uncompressed object stream holding Members (bodies, numbered
   --  First_Member, First_Member + 1, ...), records compressed entries for
   --  them and an in-use entry for the container.
   type Member_List is array (Positive range <>) of access constant String;
   procedure Object_Stream (W : in out Writer; Number : Positive; First_Member : Positive; Members : Member_List);

   --  Records entries explicitly (for corrupt or free entries).
   procedure Mark_Free (W : in out Writer; Number : Natural; Generation : Natural := 0);
   procedure Mark_Offset (W : in out Writer; Number : Positive; Offset : Natural; Generation : Natural := 0);
   procedure Mark_Compressed (W : in out Writer; Number : Positive; Container : Positive; Index : Natural);

   --  Writes a classic table of pending entries (object 0 is added for the
   --  first section), "trailer", Trailer ("<< ... >>"), startxref and %%EOF.
   procedure Classic_Xref (W : in out Writer; Trailer : String; With_Eof : Boolean := True);

   --  Writes a /Type /XRef stream object numbered Number holding pending
   --  entries plus its own; Extra is added to its dictionary. Widths are
   --  /W; a zero first width writes no type field (type 1 implied).
   procedure Stream_Xref
     (W : in out Writer; Number : Positive; Extra : String; Width_1 : Natural := 1; Width_2 : Natural := 4;
      Width_3 : Natural := 2; With_Eof : Boolean := True; Include_Zero : Boolean := True);

   --  Offset of the most recent cross-reference section.
   function Last_Xref (W : Writer) return Natural;

   --  Offset recorded for an object (its "N G obj" line).
   function Offset_Of (W : Writer; Number : Positive) return Natural;

   --  Discards the pending entries without writing them.
   procedure Drop_Pending (W : in out Writer);

   --  Writes "startxref" Offset "%%EOF".
   procedure Trailer_Tail (W : in out Writer; Offset : Natural);

   --  The file bytes.
   function Bytes (W : Writer) return Byte_Array;

   --  The file text.
   function Text (W : Writer) return String;

   --  Replaces the first occurrence of From (which must exist) by To of the
   --  same length, keeping every offset valid.
   procedure Patch (W : in out Writer; From : String; To : String)
   with Pre => From'Length = To'Length;

   --  Ten-digit zero-padded decimal.
   function Pad (Value : Natural; Width : Positive := 10) return String;

   --  Decimal image without the leading space.
   function Img (Value : Long_Long_Integer) return String;

private

   type Kind is (Free, In_Use, Compressed);

   type Entry_Value is record
      What       : Kind := Free;
      Offset     : Natural := 0;
      Generation : Natural := 0;
      Container  : Natural := 0;
      Index      : Natural := 0;
   end record;

   package Entry_Maps is new Ada.Containers.Ordered_Maps (Natural, Entry_Value);

   type Writer is tagged limited record
      Data      : Ada.Strings.Unbounded.Unbounded_String;
      Pending   : Entry_Maps.Map;
      All_Seen  : Entry_Maps.Map;
      Sections  : Natural := 0;
      Last      : Natural := 0;
   end record;

end Pdflib.Testing.Writer;
