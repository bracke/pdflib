--  @summary
--  Root of pdflib: common status, byte and count types, and the library
--  version.
--
--  @description
--  pdflib is a read-only native Ada PDF reader and software renderer. This
--  package declares the scalar types shared by every public child package.
--  Byte data is always Interfaces.Unsigned_8; offsets and lengths in a source
--  are Byte_Count, a nonnegative 64-bit range checked at every adapter.
--  No operation in pdflib executes document content as code; see
--  docs/SECURITY.md.

with Interfaces;
private with Ada.Finalization;

package Pdflib
  with Preelaborate
is

   --  One octet of PDF source or decoded data.
   subtype Byte is Interfaces.Unsigned_8;

   --  An in-memory byte buffer. Indexing starts wherever the caller chooses;
   --  pdflib never assumes 'First = 1 on a caller buffer.
   type Byte_Array is array (Positive range <>) of Byte;

   --  A nonnegative byte count or source offset. Converted to Natural only
   --  after a bounds check against the target buffer capacity.
   type Byte_Count is range 0 .. 2 ** 62;

   --  Outcome of a public operation. Success means fully supported semantics,
   --  subject to the quality flags returned with the result.
   --
   --  @enum Success The operation completed with fully supported semantics.
   --  @enum Invalid_Argument A caller argument was outside its documented domain.
   --  @enum Invalid_State The object was not in a state that permits the call.
   --  @enum IO_Error Reading the caller-authorized source failed.
   --  @enum Invalid_Document The document violates the PDF syntax or structure rules.
   --  @enum Unsupported_Version The header version is outside the supported profile.
   --  @enum Unsupported_Feature A feature outside the V1 subset is required.
   --  @enum Encrypted_Document The document is encrypted with a security handler, version or revision
   --  pdflib does not support (only the standard handler is supported).
   --  @enum Password_Required The document is encrypted and the password given (or the empty password,
   --  when none was given) opens it neither as the user nor as the owner.
   --  @enum Resource_Limit_Exceeded A configured resource or work limit was reached.
   --  @enum Cancelled The caller's cancellation token or deadline stopped the operation.
   --  @enum Internal_Error An internal consistency check failed; please report it.
   --  @enum Incomplete_Rendering Best-effort rendering omitted reported content.
   --  @enum Incomplete_Text Text mapping is ambiguous or incomplete.
   --  @enum Output_Too_Small A caller-supplied buffer cannot hold the result.
   --  @enum Truncated_Results More results exist than the requested maximum.
   type Status is
     (Success,
      Invalid_Argument,
      Invalid_State,
      IO_Error,
      Invalid_Document,
      Unsupported_Version,
      Unsupported_Feature,
      Encrypted_Document,
      Password_Required,
      Resource_Limit_Exceeded,
      Cancelled,
      Internal_Error,
      Incomplete_Rendering,
      Incomplete_Text,
      Output_Too_Small,
      Truncated_Results);

   --  True when Value is Success.
   --  @param Value The status to test.
   --  @return Whether the operation fully succeeded.
   function Succeeded (Value : Status) return Boolean is (Value = Success);

   --  Semantic version of this library build.
   --  @return The version string, for example "0.1.0-dev".
   function Version return String is ("0.1.0-dev");

   --  An opaque reference to a context's accounting state. Holding one keeps
   --  the account alive; it has no public operations. Documents, snapshots
   --  and owned outputs retain one internally.
   type Session_Handle is private;

   --  Common ancestor of Pdflib.Documents.Document. It has no public
   --  operations; it lets the library's facade packages (pages, metadata and
   --  later layers) reach an open document's internal state without making
   --  that state visible to clients.
   type Document_Base is abstract tagged limited private;

   --  Root of Display_Lists.Display_List, so that rendering, text and
   --  search layers reach a built snapshot without making it visible.
   type Display_List_Base is abstract tagged limited private;

private

   --  Shared accounting session. One exists per context (shared or
   --  document-private); documents, snapshots and owned outputs each retain
   --  a Session_Handle, so the accounting state outlives the caller's
   --  context object. The state is a protected object completed in the body.
   --  Session_Handle is reference counted and task-safe to copy.

   type Account_State;
   type Account_Access is access Account_State;

   type Session_Handle is new Ada.Finalization.Controlled with record
      State : Account_Access;
   end record;

   --  Copying a handle adds one reference to the shared account.
   --  @param Handle The new copy; a null handle stays null.
   overriding procedure Adjust (Handle : in out Session_Handle);
   --  Drops one reference and frees the account when it was the last one.
   --  @param Handle The handle being finalized; it is null afterwards.
   overriding procedure Finalize (Handle : in out Session_Handle);

   --  Creates a session with the given byte and operation ceilings.
   --  @param Total_Bytes Ceiling for the bytes reserved at once by all holders.
   --  @param Max_Operations Ceiling for concurrently admitted operations.
   --  @return A handle holding the only reference to the new account.
   function New_Session (Total_Bytes : Byte_Count; Max_Operations : Positive) return Session_Handle;

   --  Whether Handle refers to no account (No_Session or a finalized handle).
   --  @param Handle The handle to test.
   --  @return True when Handle has no account.
   function Is_Null (Handle : Session_Handle) return Boolean is (Handle.State = null);

   --  Reserves Bytes against the session total; Granted is False and
   --  nothing is charged when the total would be exceeded.
   --  @param Handle A non-null session.
   --  @param Bytes The number of bytes to reserve.
   --  @param Granted Whether the bytes were charged.
   procedure Reserve (Handle : Session_Handle; Bytes : Byte_Count; Granted : out Boolean)
   with Pre => not Is_Null (Handle);

   --  Releases bytes previously reserved. Releasing more than is live is an
   --  internal error and raises Program_Error.
   --  @param Handle A non-null session.
   --  @param Bytes The number of bytes to release.
   procedure Release (Handle : Session_Handle; Bytes : Byte_Count)
   with Pre => not Is_Null (Handle);

   --  Admits one more concurrent operation; Granted is False when the cap
   --  is reached. Closed admission does not stop operations of retained holders.
   --  @param Handle A non-null session.
   --  @param Granted Whether the operation was admitted.
   procedure Begin_Operation (Handle : Session_Handle; Granted : out Boolean)
   with Pre => not Is_Null (Handle);

   --  Ends one admitted operation. Ending more operations than were admitted
   --  is an internal error and raises Program_Error.
   --  @param Handle A non-null session.
   procedure End_Operation (Handle : Session_Handle)
   with Pre => not Is_Null (Handle);

   --  Marks the session closed to admission (Contexts.Destroy calls it);
   --  existing holders keep working. Only Admission_Open reports the mark:
   --  Documents.Open refuses a destroyed context through Contexts.Is_Open.
   --  @param Handle A non-null session.
   procedure Close_Admission (Handle : Session_Handle)
   with Pre => not Is_Null (Handle);

   --  Whether Close_Admission has not been called. No library code queries it.
   --  @param Handle A non-null session.
   --  @return True until Close_Admission.
   function Admission_Open (Handle : Session_Handle) return Boolean
   with Pre => not Is_Null (Handle);

   --  Bytes currently reserved by all holders.
   --  @param Handle A non-null session.
   --  @return The live byte count.
   function Live_Bytes (Handle : Session_Handle) return Byte_Count
   with Pre => not Is_Null (Handle);

   --  Largest Live_Bytes observed.
   --  @param Handle A non-null session.
   --  @return The peak live byte count.
   function Peak_Bytes (Handle : Session_Handle) return Byte_Count
   with Pre => not Is_Null (Handle);

   --  Operations currently admitted.
   --  @param Handle A non-null session.
   --  @return The number of operations begun and not yet ended.
   function Active_Operations (Handle : Session_Handle) return Natural
   with Pre => not Is_Null (Handle);

   --  The byte ceiling given to New_Session. No library code queries it.
   --  @param Handle A non-null session.
   --  @return The Total_Bytes ceiling.
   function Total_Bytes_Limit (Handle : Session_Handle) return Byte_Count
   with Pre => not Is_Null (Handle);

   No_Session : constant Session_Handle := (Ada.Finalization.Controlled with State => null);

   --  Internal state of an open document (Pdflib.Internal.Document_State
   --  derives from this); null while the document is closed.
   type Document_Core is abstract tagged limited null record;
   type Document_Core_Access is access all Document_Core'Class;

   type Document_Base is abstract new Ada.Finalization.Limited_Controlled with record
      Core : Document_Core_Access;
   end record;

   --  An immutable display-list snapshot (Pdflib.Internal.Display_Data
   --  derives from this); null while the list is not built.
   type Snapshot_Core is abstract tagged limited null record;
   type Snapshot_Core_Access is access all Snapshot_Core'Class;

   type Display_List_Base is abstract new Ada.Finalization.Limited_Controlled with record
      Core : Snapshot_Core_Access;
   end record;

end Pdflib;
