with Pdflib.Cancellation;
with Pdflib.Documents;
with Pdflib.Security;

package Pdflib.Linearized_Copies is

   --  @summary
   --  Copies of a document laid out for fast web view (SPECIFICATION D74).
   --
   --  @description
   --  Write hands the caller a complete new PDF of a document as it now reads, linearized as ISO 32000-2 Annex F
   --  lays out: the linearization dictionary first, then the first page's cross-reference section, the catalog,
   --  the primary hint stream and the first page with everything it uses, so that a reader fetching the file over
   --  a network can show page 1 before the rest arrives. The other pages follow in order, each with the objects only
   --  it uses, then the objects several pages share, then what no page uses, and last the main cross-reference
   --  section. The hint stream holds the page offset and shared object hint tables. Objects are renumbered, those
   --  in object streams written as ordinary objects, page attributes inherited from the page tree written on each
   --  page, and stream data copied byte for byte. Older revisions and what nothing reaches are left out. The
   --  library writes no file and never changes the source.
   --
   --  An encrypted document is copied as it was decrypted (SPECIFICATION D75): its strings as the resolver gives
   --  them and its streams read whole and decrypted, so that a copy is written in the clear unless a protection is
   --  given. A protected copy is sealed as the other copies are (D60), with AES-256 under a new key; its encryption
   --  dictionary follows the catalog, and the hint stream is encrypted as every other stream is.

   --  Writes a linearized copy of Doc.
   --  @param Doc An open document.
   --  @param Emit Receives the new document's bytes in order, in pieces of at most 64 KiB.
   --  @param Result Success; Invalid_State when Doc is not open; IO_Error when its file changed or the operating
   --  system gave no random bytes for Protect; Unsupported_Feature for a document without pages or a stream of an
   --  encrypted document that names a crypt filter of its own; Invalid_Document when a page is not a dictionary or
   --  values nest too deeply; Resource_Limit_Exceeded past the object or byte limits, or a stream past the work
   --  profile's encoded stream size when it must be decrypted or encrypted; Cancelled.
   --  @param Cancel Optional cancellation token.
   --  @param Protect When given and set, the password and permissions of the new document.
   procedure Write
     (Doc    : Documents.Document;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null;
      Protect : access constant Security.Protection := null);
end Pdflib.Linearized_Copies;
