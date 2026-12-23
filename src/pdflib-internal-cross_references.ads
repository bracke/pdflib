with Ada.Containers.Vectors;
private with Ada.Containers.Ordered_Maps;
private with Ada.Containers.Ordered_Sets;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Sources;

--  @summary
--  File header, tail, cross-reference tables and streams, trailers and
--  revision merging (ISO 32000-1 §7.5), and their repair (SPECIFICATION D28).
--
--  @description
--  Load reads the header within a bounded 1 KiB region (at offset 0 unless
--  the caller names another position). The tail is read from the last 1 KiB
--  only: the last "%%EOF" may be followed by PDF whitespace and nothing else,
--  and must be preceded by "startxref", an integer offset and EOLs. Classic
--  sections are parsed with exact 20-byte entries; xref streams require
--  /Type /XRef, a direct /Length, valid /W and /Index, and are decoded with
--  the ordinary filter chain. /Prev chains are followed newest first with a
--  visited-offset set and Revision_Count limit; the newest entry for an
--  object number wins, including free entries. A hybrid file's /XRefStm
--  supplements its own revision: entries the classic table does not list are
--  taken from the stream before older revisions are consulted. The index is a
--  sparse ordered map capped at Object_Count. Load never repairs.
--
--  Repair is separate and only used when the document is opened with Repair:
--  Find_Header looks for a header after offset 0, Verify checks that every
--  offset entry points at its "N G obj", and Reconstruct scans the source in
--  bounded chunks for "N G obj" and "trailer" (the last occurrence of an
--  object number wins), keeping the work charged per byte and per object.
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
   --  @param Header_At Where the header must start (repair: Find_Header).
   --  @param Shift Added to every offset of the cross-reference data
   --  (startxref, /Prev, /XRefStm and entries), for a file whose header is
   --  not at offset 0 (repair).
   procedure Load
     (Item      : in out Index;
      Op        : in out Budgets.Operation;
      Source    : in out Sources.Source;
      Result    : out Status;
      Header_At : Byte_Count := 0;
      Shift     : Byte_Count := 0);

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

   ---------------------------------------------------------------------------
   --  Repair (SPECIFICATION D28)
   ---------------------------------------------------------------------------

   --  Empties the index (entries, trailer, revisions, repair state).
   procedure Clear (Item : in out Index);

   --  Finds "%PDF-M.m" within the first 1 KiB.
   --  @param Position Where it starts, when Found.
   --  @param Result Success or IO_Error.
   procedure Find_Header
     (Op       : in out Budgets.Operation;
      Source   : in out Sources.Source;
      Position : out Byte_Count;
      Found    : out Boolean;
      Result   : out Status);

   --  Checks that every offset entry points at "N G obj" with its own number
   --  and generation, reading the source in bounded chunks in offset order.
   --  Entries that do not are remembered for Reconstruct.
   --  @param Consistent True when every offset entry matches.
   --  @param Result Success, Resource_Limit_Exceeded, Cancelled or IO_Error.
   procedure Verify
     (Item       : in out Index;
      Op         : in out Budgets.Operation;
      Source     : in out Sources.Source;
      Consistent : out Boolean;
      Result     : out Status);

   --  How Reconstruct uses what the scan found.
   --  @enum Replace_All The index and trailer are rebuilt from the scan alone.
   --  @enum Replace_Inconsistent Only the entries Verify rejected are
   --  replaced by scanned ones (or dropped when the scan has none), and
   --  object numbers the index lacks are added; the trailer is kept.
   type Rebuild_Mode is (Replace_All, Replace_Inconsistent);

   --  Rebuilds the index by scanning the source for "N G obj" at token
   --  boundaries (the last occurrence of a number wins; a candidate whose
   --  object does not parse is ignored) and "trailer" dictionaries. With
   --  Replace_All the effective trailer takes /Root from the last trailer or
   --  /Type /XRef stream dictionary that has one, and /Info, /ID and /Encrypt
   --  from the last that has each; without a /Root the last /Type /Catalog
   --  object is the root.
   --  @param Header_At Position of the header when Has_Header.
   --  @param Has_Header Whether Find_Header found one (else version 1.7).
   --  @param Found_Objects Object numbers found by the scan.
   --  @param Result Success, Invalid_Document (nothing usable found),
   --  Unsupported_Version, Resource_Limit_Exceeded, Cancelled or IO_Error.
   procedure Reconstruct
     (Item          : in out Index;
      Op            : in out Budgets.Operation;
      Source        : in out Sources.Source;
      Mode          : Rebuild_Mode;
      Header_At     : Byte_Count;
      Has_Header    : Boolean;
      Found_Objects : out Natural;
      Result        : out Status);

   --  Whether Reconstruct built the current entries.
   function Reconstructed (Item : Index) return Boolean;

   --  Object numbers.
   package Number_Vectors is new Ada.Containers.Vectors (Positive, Objects.Object_Number, Objects."=");

   --  The /Type /ObjStm streams the last Reconstruct found and indexed, in
   --  file order.
   function Object_Streams (Item : Index) return Number_Vectors.Vector;

   --  Lists object Number as member Position (0-based) of object stream
   --  Stream, unless the index has an entry for it other than one this
   --  procedure added (a later call wins over an earlier one).
   --  @param Result Success or Resource_Limit_Exceeded (Object_Count).
   procedure Add_Member
     (Item     : in out Index;
      Op       : in out Budgets.Operation;
      Number   : Objects.Object_Number;
      Stream   : Objects.Object_Number;
      Position : Natural;
      Result   : out Status);

   --  The last /Type /Catalog object the last Reconstruct found; Found is
   --  False when it found none.
   procedure Catalog_Candidate (Item : Index; Ref : out Objects.Reference; Found : out Boolean);

   --  References.
   package Reference_Vectors is new Ada.Containers.Vectors (Positive, Objects.Reference, Objects."=");

   --  Every in-use object in file order: offset entries by offset, members of
   --  object streams at their container's offset, in member order.
   function In_File_Order (Item : Index) return Reference_Vectors.Vector;

private

   package Entry_Maps is new Ada.Containers.Ordered_Maps
     (Objects.Object_Number, Xref_Entry, Objects."<");

   package Number_Sets is new Ada.Containers.Ordered_Sets (Objects.Object_Number, Objects."<", Objects."=");

   type Index is tagged limited record
      Entries   : Entry_Maps.Map;
      Trailer   : Objects.Object;
      Version   : Pdf_Version;
      Revisions : Natural := 0;
      Streams   : Boolean := False;
      Suspects  : Number_Sets.Set;          --  offset entries Verify rejected
      Rebuilt   : Boolean := False;
      Stream_List : Number_Vectors.Vector;  --  scanned object streams in file order
      Members   : Number_Sets.Set;          --  entries Add_Member added
      Catalog   : Objects.Reference;
      Has_Catalog : Boolean := False;
   end record;

end Pdflib.Internal.Cross_References;
