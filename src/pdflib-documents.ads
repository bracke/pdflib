with Pdflib.Cancellation;
with Pdflib.Contexts;
with Pdflib.Diagnostics;
with Pdflib.Limits;
private with Ada.Finalization;
private with Pdflib.Internal.Resolver;

--  @summary
--  Opening and closing PDF documents from caller-supplied files or memory.
--
--  @description
--  A Document is a limited, controlled owner of one opened PDF: its source,
--  cross-reference index and object cache. Opening reads the header, the
--  tail, every cross-reference revision and the trailer, rejects encryption,
--  and resolves the document catalog; no other object is parsed until it is
--  needed. A file source is read in bounded chunks, never loaded whole. A
--  memory source is copied after its size has been reserved.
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
package Pdflib.Documents is

   type Document is tagged limited private;

   --  Opens a caller-supplied file within a shared context.
   --  @param Item A closed document.
   --  @param Path UTF-8 file name chosen by the caller.
   --  @param Context An open context.
   --  @param Result Success; Invalid_State when Item is open or the context
   --  admits no new work; Invalid_Argument when Context is not open; IO_Error;
   --  Invalid_Document; Unsupported_Version; Unsupported_Feature;
   --  Encrypted_Document; Resource_Limit_Exceeded; Cancelled.
   --  @param Cancel Optional token polled while opening.
   procedure Open_File
     (Item    : in out Document;
      Path    : String;
      Context : Contexts.Context;
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null);

   --  Opens a caller-supplied file with a private context.
   --  @param Item A closed document.
   --  @param Path UTF-8 file name chosen by the caller.
   --  @param Profile Limits for the private context; validated first.
   --  @param Result As for the context overload.
   --  @param Cancel Optional token polled while opening.
   procedure Open_File
     (Item    : in out Document;
      Path    : String;
      Profile : Limits.Limit_Profile;
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null);

   --  Opens a copy of Data within a shared context. The copy is reserved
   --  (Memory_Source_Bytes, Document_Live_Bytes) before it is allocated.
   --  @param Item A closed document.
   --  @param Data PDF bytes; copied.
   --  @param Context An open context.
   --  @param Result As for Open_File.
   --  @param Cancel Optional token polled while opening.
   procedure Open_Memory
     (Item    : in out Document;
      Data    : Byte_Array;
      Context : Contexts.Context;
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null);

   --  Opens a copy of Data with a private context.
   --  @param Item A closed document.
   --  @param Data PDF bytes; copied.
   --  @param Profile Limits for the private context; validated first.
   --  @param Result As for Open_File.
   --  @param Cancel Optional token polled while opening.
   procedure Open_Memory
     (Item    : in out Document;
      Data    : Byte_Array;
      Profile : Limits.Limit_Profile;
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null);

   --  Releases everything the document owns. Idempotent.
   --  @param Item The document.
   procedure Close (Item : in out Document);

   --  Whether the document is open.
   --  @param Item The document.
   --  @return True after a successful open and before Close.
   function Is_Open (Item : Document) return Boolean;

   --  Header version, for example 1 and 7 for "%PDF-1.7".
   --  @param Item An open document.
   --  @return The major version digit.
   function Major_Version (Item : Document) return Natural
   with Pre => Is_Open (Item);

   --  @param Item An open document.
   --  @return The minor version digit.
   function Minor_Version (Item : Document) return Natural
   with Pre => Is_Open (Item);

   --  Number of cross-reference revisions read (1 when never updated).
   --  @param Item An open document.
   --  @return The revision count.
   function Revision_Count (Item : Document) return Positive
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

   type Document is new Ada.Finalization.Limited_Controlled with record
      Session  : Session_Handle;
      Settings : Limits.Limit_Profile := Limits.Default_Profile;
      State    : Internal.Resolver.Store_Access;
      Messages : Diagnostics.Diagnostic_List;
   end record;

   overriding procedure Finalize (Item : in out Document);

end Pdflib.Documents;
