private with Ada.Containers.Ordered_Maps;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Sources;

--  @summary
--  File header, tail, cross-reference tables and streams, trailers and
--  revision merging (ISO 32000-1 §7.5).
--
--  @description
--  The header must start at offset 0 within a bounded 1 KiB region. The tail
--  is read from the last 1 KiB only: the last "%%EOF" may be followed by PDF
--  whitespace and nothing else, and must be preceded by "startxref", an
--  integer offset and EOLs. There is no reconstruction by scanning. Classic
--  sections are parsed with exact 20-byte entries; xref streams require
--  /Type /XRef, a direct /Length, valid /W and /Index, and are decoded with
--  the ordinary filter chain. /Prev chains are followed newest first with a
--  visited-offset set and Revision_Count limit; the newest entry for an
--  object number wins, including free entries. A hybrid file's /XRefStm
--  supplements its own revision: entries the classic table does not list are
--  taken from the stream before older revisions are consulted. The index is a
--  sparse ordered map capped at Object_Count.
package Pdflib.Internal.Cross_References is

   type Entry_Kind is (Free_Entry, Offset_Entry, Compressed_Entry);

   type Xref_Entry is record
      Kind       : Entry_Kind := Free_Entry;
      Offset     : Byte_Count := 0;                         --  Offset_Entry: byte offset
      Generation : Objects.Generation_Number := 0;          --  Offset_Entry / Free_Entry
      Stream     : Objects.Object_Number := 0;              --  Compressed_Entry: object stream number
      Index      : Natural := 0;                            --  Compressed_Entry: index in that stream
   end record;

   type Pdf_Version is record
      Major : Natural := 1;
      Minor : Natural := 0;
   end record;

   type Index is tagged limited private;

   --  Reads header, tail, every revision and the effective trailer.
   --  @param Item An empty index.
   --  @param Op Operation charged for work and temporary bytes.
   --  @param Source The document source.
   --  @param Result Success, Invalid_Document, Unsupported_Version,
   --  Unsupported_Feature, Resource_Limit_Exceeded, Cancelled or IO_Error.
   --  Encryption is not decided here: see Trailer.
   procedure Load
     (Item   : in out Index;
      Op     : in out Budgets.Operation;
      Source : in out Sources.Source;
      Result : out Status);

   --  Header version.
   function Version (Item : Index) return Pdf_Version;

   --  The effective (newest) trailer dictionary.
   function Trailer (Item : Index) return Objects.Object;

   --  Number of revisions read (1 for an unrevised file).
   function Revisions (Item : Index) return Natural;

   --  Number of indexed object numbers.
   function Count (Item : Index) return Natural;

   --  Looks up an object number. Found is False when no revision lists it.
   procedure Find (Item : Index; Number : Objects.Object_Number; Value : out Xref_Entry; Found : out Boolean);

   --  Whether the newest revision ended with an xref stream.
   function Uses_Streams (Item : Index) return Boolean;

private

   package Entry_Maps is new Ada.Containers.Ordered_Maps
     (Objects.Object_Number, Xref_Entry, Objects."<");

   type Index is tagged limited record
      Entries   : Entry_Maps.Map;
      Trailer   : Objects.Object;
      Version   : Pdf_Version;
      Revisions : Natural := 0;
      Streams   : Boolean := False;
   end record;

end Pdflib.Internal.Cross_References;
