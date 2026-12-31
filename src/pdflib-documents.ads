with Pdflib.Inputs;
with Pdflib.Cancellation;
with Pdflib.Contexts;
with Pdflib.Diagnostics;
with Pdflib.Limits;

package Pdflib.Documents is

   --  @summary
   --  Opening and closing PDF documents from caller-supplied files or memory.
   --
   --  @description
   --  A Document is a limited, controlled owner of one opened PDF: its source,
   --  cross-reference index and object cache. Opening reads the header, the
   --  tail, every cross-reference revision and the trailer, authenticates
   --  encryption, resolves the document catalog and builds the ordered page
   --  index (page dictionaries and their inherited attributes); no other object
   --  is parsed until it is needed. A damaged file is repaired while it opens
   --  unless the caller passes Repair => False; the index and the page list
   --  are repaired only then and never change once the document is open. A
   --  file source is read in bounded chunks, never loaded whole. A memory
   --  source is copied after its size has been reserved.
   --
   --  Opening requires a closed document. A failed open leaves it closed with
   --  nothing retained except the diagnostics of the attempt. Close is
   --  idempotent and is also performed by finalization.
   --
   --  A document opened with a Context shares that context's accounting and
   --  concurrency cap and keeps the accounting alive after the context handle
   --  is destroyed. A document opened with a Limit_Profile gets a private
   --  context with the same model.
   --
   --  Task safety: queries on one open document may run concurrently; Close
   --  must not run concurrently with any other call on the same document.

   --  An opened PDF document, or a closed one.
   type Document is new Pdflib.Document_Base with private;

   --  Opens a caller-supplied file within a shared context.
   --  @param Item A closed document.
   --  @param Path UTF-8 file name chosen by the caller.
   --  @param Context An open context.
   --  @param Result Success; Invalid_State when Item is open or the context
   --  admits no new work; Invalid_Argument when Context is not open; IO_Error;
   --  Invalid_Document; Unsupported_Version; Unsupported_Feature;
   --  Encrypted_Document (an unsupported security handler); Password_Required
   --  (the password does not open an encrypted document);
   --  Resource_Limit_Exceeded; Cancelled.
   --  @param Cancel Optional token polled while opening.
   --  @param Password UTF-8, for an encrypted document (Pdflib.Security): tried
   --  as the owner password, then as the user password. The default, empty,
   --  opens documents whose user password is empty. pdflib keeps no copy of it
   --  and never records it in a diagnostic.
   --  @param Repair Whether a damaged file is repaired while it opens
   --  (SPECIFICATION D28): cross-reference data that cannot be used is
   --  rebuilt by scanning the file for objects, a header after offset 0 is
   --  accepted, a page tree that cannot be used is rebuilt from the page
   --  objects, streams whose /Length is wrong are delimited by their
   --  "endstream" whenever they are read, and a key that a dictionary repeats
   --  keeps its last value (D67). Each repair is reported by a warning
   --  (Xref_Reconstructed, Header_Offset_Applied, Page_Tree_Rebuilt,
   --  Stream_Length_Repaired, Duplicate_Key_Repaired) and Was_Repaired. With False, such a file fails
   --  with Invalid_Document. Limits, cancellation, I/O errors, unsupported
   --  versions and features, and encryption are never repaired.
   procedure Open_File
     (Item     : in out Document;
      Path     : String;
      Context  : Contexts.Context;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null;
      Password : String := "";
      Repair   : Boolean := True);

   --  Open a borrowed, version-checked reader under a shared context.
   --  @param Item Closed document. Close it before releasing Input.
   --  @param Input Caller-owned reader satisfying Pdflib.Inputs.
   --  @param Context Shared resource account.
   --  @param Result As for Open_File, including IO_Error for a stale source.
   --  @param Cancel Optional cooperative cancellation.
   --  @param Password UTF-8 password as for Open_File.
   --  @param Repair Permit bounded structural repair.
   procedure Open_Source
     (Item     : in out Document;
      Input    : not null Inputs.Reader_Access;
      Context  : Contexts.Context;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null;
      Password : String := "";
      Repair   : Boolean := True);

   --  Check before and after each operation, including use of cached data.
   --  On failure discard results, close and require explicit reopen.
   --  @param Item Document to check.
   --  @return True for an owned memory source or a current Open_Source
   --  reader. False for closed documents and untracked Open_File sources.
   function Source_Current (Item : Document) return Boolean;

   --  Raw SHA-256 digest of the original bytes, before any decryption or repair.
   subtype Source_Digest is Byte_Array (1 .. 32);

   --  Hash in bounded chunks using the same source as the parser.
   --  @param Item Document opened by Open_Memory or Open_Source.
   --  @param Digest SHA-256 on success, all zero on failure.
   --  @param Result Success, Invalid_State for closed or untracked documents,
   --  IO_Error on change or read error, Cancelled or Resource_Limit_Exceeded.
   --  @param Cancel Optional cooperative cancellation.
   procedure Fingerprint
     (Item : Document; Digest : out Source_Digest; Result : out Status;
      Cancel : Cancellation.Token_Access := null);

   --  Opens a caller-supplied file with a private context.
   --  @param Item A closed document.
   --  @param Path UTF-8 file name chosen by the caller.
   --  @param Profile Limits for the private context; validated first.
   --  @param Result As for the context overload.
   --  @param Cancel Optional token polled while opening.
   --  @param Password As for the first overload.
   --  @param Repair As for the first overload.
   procedure Open_File
     (Item     : in out Document;
      Path     : String;
      Profile  : Limits.Limit_Profile;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null;
      Password : String := "";
      Repair   : Boolean := True);

   --  Opens a copy of Data within a shared context. The copy is reserved
   --  (Memory_Source_Bytes, Document_Live_Bytes) before it is allocated.
   --  @param Item A closed document.
   --  @param Data PDF bytes; copied.
   --  @param Context An open context.
   --  @param Result As for Open_File.
   --  @param Cancel Optional token polled while opening.
   --  @param Password As for the first overload.
   --  @param Repair As for the first overload.
   procedure Open_Memory
     (Item     : in out Document;
      Data     : Byte_Array;
      Context  : Contexts.Context;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null;
      Password : String := "";
      Repair   : Boolean := True);

   --  Opens a copy of Data with a private context.
   --  @param Item A closed document.
   --  @param Data PDF bytes; copied.
   --  @param Profile Limits for the private context; validated first.
   --  @param Result As for Open_File.
   --  @param Cancel Optional token polled while opening.
   --  @param Password As for the first overload.
   --  @param Repair As for the first overload.
   procedure Open_Memory
     (Item     : in out Document;
      Data     : Byte_Array;
      Profile  : Limits.Limit_Profile;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null;
      Password : String := "";
      Repair   : Boolean := True);

   --  Releases everything the document owns. Idempotent.
   --  @param Item The document.
   procedure Close (Item : in out Document);

   --  Names the directory holding the substitutes for fonts a document uses
   --  without embedding them: the 14 URW base35 OpenType files that pdflib
   --  distributes under share/fonts/urw-base35 (see share/ASSETS.md), under
   --  their own file names. Only those names are read there; the document
   --  never chooses a path. Without a directory, or when a file is missing,
   --  text in such a font is unsupported (Strict) or left out and reported
   --  (Best_Effort). Each substitution is reported with the Font_Substituted
   --  quality flag.
   --  @param Item An open document.
   --  @param Path The directory, chosen by the caller; "" for none.
   --  @param Result Success; Invalid_State when Item is closed;
   --  Invalid_Argument when Path is not an existing directory.
   procedure Set_Standard_Font_Directory (Item : in out Document; Path : String; Result : out Status);

   --  The Adobe character collections of CID-keyed fonts that a caller's
   --  CJK font can stand in for.
   --  @enum Japan1 Adobe-Japan1: Japanese.
   --  @enum GB1 Adobe-GB1: simplified Chinese.
   --  @enum CNS1 Adobe-CNS1: traditional Chinese.
   --  @enum Korea1 Adobe-Korea1: Korean.
   type CJK_Collection is (Japan1, GB1, CNS1, Korea1);

   --  The design of a CJK substitute.
   --  @enum Sans Gothic, hei and dotum designs; used for every font that is not serif.
   --  @enum Serif Mincho, song, ming and batang designs.
   type CJK_Style is (Sans, Serif);

   --  Names the font that draws CID-keyed fonts (CIDFontType0 and
   --  CIDFontType2) of one collection and style that a document uses
   --  without embedding them. Any TrueType or OpenType file (.ttf, .otf) or
   --  collection (.ttc, .otc) whose Unicode cmap covers the text will do,
   --  such as one of the Noto CJK families; the document never chooses a
   --  path. A font's collection is its CIDSystemInfo (Adobe with Japan1,
   --  GB1, CNS1 or Korea1); a font of another ordering (Adobe-Identity) with
   --  a /ToUnicode map uses the first collection, in the order Japan1, GB1,
   --  CNS1, Korea1, that has a font. Its style is Serif when the
   --  FontDescriptor's Serif flag is set or its name contains Mincho, Ming,
   --  Song, Batang, Myungjo or Serif, else Sans; a missing Serif font falls
   --  back to the collection's Sans font. Each CID is drawn with the
   --  substitute's glyph for the CID's Unicode value (the collection's
   --  Adobe-*-UCS2 map, else the font's /ToUnicode), stretched horizontally
   --  to the PDF's width; vertical text is drawn with upright glyphs, and
   --  bold fonts are drawn in the substitute's own weight
   --  (SPECIFICATION D31). Each substitution is reported with the
   --  Font_Substituted quality flag. Without a font for the collection,
   --  such text is unsupported (Strict) or left out and reported
   --  (Best_Effort), as before; a file that cannot be read as a font when
   --  it is first used is treated the same way.
   --  @param Item An open document.
   --  @param Collection The collection.
   --  @param Style The style.
   --  @param Path The font file, chosen by the caller; "" to clear the role.
   --  @param Face_Index The face of a collection file, counted from 0; 0 for
   --  a single font.
   --  @param Result Success; Invalid_State when Item is closed;
   --  Invalid_Argument when Path is not an existing regular file or the file
   --  has no face Face_Index (only its header is read here).
   procedure Set_CJK_Font
     (Item       : in out Document;
      Collection : CJK_Collection;
      Style      : CJK_Style;
      Path       : String;
      Result     : out Status;
      Face_Index : Natural := 0);

   --  Whether the document is open.
   --  @param Item The document.
   --  @return True after a successful open and before Close.
   function Is_Open (Item : Document) return Boolean;

   --  Header version, for example 1 and 7 for "%PDF-1.7".
   --  @param Item An open document.
   --  @return The major version digit.
   function Major_Version (Item : Document) return Natural
   with Pre => Is_Open (Item);

   --  Minor header version, for example 7 for "%PDF-1.7".
   --  @param Item An open document.
   --  @return The minor version digit.
   function Minor_Version (Item : Document) return Natural
   with Pre => Is_Open (Item);

   --  Number of cross-reference revisions read (1 when never updated).
   --  @param Item An open document.
   --  @return The revision count.
   function Revision_Count (Item : Document) return Positive
   with Pre => Is_Open (Item);

   --  Whether opening repaired the document (see Open_File's Repair): its
   --  index was rebuilt or patched by scanning, its header was found after
   --  offset 0, its page list was rebuilt, or an object read while it opened
   --  had a wrong stream /Length or repeated a key. Open_Diagnostics says what was repaired.
   --  @param Item An open document.
   --  @return True when a repair was applied while it opened.
   function Was_Repaired (Item : Document) return Boolean
   with Pre => Is_Open (Item);

   --  Number of object numbers listed by the merged index.
   --  @param Item An open document.
   --  @return The indexed object count, free entries included.
   function Indexed_Objects (Item : Document) return Natural
   with Pre => Is_Open (Item);

   --  Diagnostics of the most recent open attempt (successful or not).
   --  @param Item The document.
   --  @return A copy of the bounded list.
   function Open_Diagnostics (Item : Document) return Diagnostics.Diagnostic_List;

   --  Bytes this document currently holds in its accounting (source copy,
   --  index and caches).
   --  @param Item An open document.
   --  @return Live bytes.
   function Live_Bytes (Item : Document) return Byte_Count
   with Pre => Is_Open (Item);

private

   type Document is new Pdflib.Document_Base with record
      Messages : Diagnostics.Diagnostic_List;
   end record;

   --  Closes the document, as Close.
   --  @param Item The document.
   overriding procedure Finalize (Item : in out Document);

end Pdflib.Documents;
