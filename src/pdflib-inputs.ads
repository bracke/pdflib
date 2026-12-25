package Pdflib.Inputs is

   --  @summary
   --  Caller-owned, version-checked random access to a single PDF.
   --
   --  @description
   --  Use when a caller must track the exact opened file across queries. A
   --  reader belongs to the caller and must remain alive, bound to the same
   --  source, until the document closes. Its operations must tolerate concurrent
   --  calls. They receive only offsets and bytes, never document-selected paths.
   --  Implementations report I/O errors through their results and must not call
   --  back into the document. No reader operation is responsible for PDF syntax.

   --  One version of a caller-authorized byte source.
   type Reader is limited interface;

   --  The fixed length at acquisition.
   --  @param Item Held source.
   --  @return Original number of bytes.
   function Length (Item : Reader) return Byte_Count is abstract;

   --  Check the originally acquired identity, size and change token. A
   --  mismatch must invalidate this reader permanently.
   --  @param Item Held source.
   --  @return False on replacement, mutation or unverifiable identity.
   function Current (Item : Reader) return Boolean is abstract;

   --  Read exactly Buffer'Length bytes of the held version, at most 65536.
   --  @param Item Held source.
   --  @param Offset Zero-based position within the original length.
   --  @param Buffer Nonempty destination.
   --  @param OK False on a short read, source change or error.
   procedure Read_At (Item : in out Reader; Offset : Byte_Count; Buffer : out Byte_Array; OK : out Boolean)
     is abstract;

   --  Non-owning reference. The caller closes the reader after Document.Close.
   type Reader_Access is access all Reader'Class;
end Pdflib.Inputs;
