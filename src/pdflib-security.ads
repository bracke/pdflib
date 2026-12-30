--  @summary
--  Facts about an open document's encryption (ISO 32000-2 section 7.6).
--
--  @description
--  pdflib opens documents encrypted with the standard security handler:
--  revisions 2 to 4 (RC4 and AES-128) and 6 (AES-256), and the deprecated
--  revision 5. Pass the password to Documents.Open_File or Open_Memory; a
--  document whose user password is empty opens without one.
--
--  The permission flags are reported, not enforced: pdflib renders,
--  extracts and searches an opened document whatever they say, and the
--  caller decides what to allow. Once a document is decrypted the flags
--  protect nothing by themselves; Owner_Access tells whether the owner
--  password opened it.

with Interfaces;
with Pdflib.Documents;
private with Ada.Finalization;

package Pdflib.Security is

   --  How strings or streams are encrypted.
   --  @enum None Not encrypted (also an /Identity crypt filter).
   --  @enum RC4 RC4 (revisions 2 to 4).
   --  @enum AES_128 AES-128 in CBC mode (AESV2).
   --  @enum AES_256 AES-256 in CBC mode (AESV3, revisions 5 and 6).
   type Cipher is (None, RC4, AES_128, AES_256);

   --  The user access permissions of /P (Table 22). Each is True when the
   --  document allows it.
   --  @field Print Printing.
   --  @field Print_High_Quality Printing at full quality (revision 3 and
   --  later; otherwise the same as Print).
   --  @field Modify Changing the document other than by the operations below.
   --  @field Copy Copying or extracting text and graphics.
   --  @field Annotate Adding or changing annotations and filling form fields.
   --  @field Fill_Forms Filling existing form fields, even when Annotate is
   --  False (revision 3 and later; otherwise the same as Annotate).
   --  @field Extract_For_Accessibility Extracting text and graphics for
   --  accessibility (revision 3 and later; otherwise the same as Copy).
   --  @field Assemble Inserting, rotating or deleting pages and creating
   --  bookmarks or thumbnails (revision 3 and later; otherwise the same as
   --  Modify).
   type Permissions is record
      Print                     : Boolean := True;
      Print_High_Quality        : Boolean := True;
      Modify                    : Boolean := True;
      Copy                      : Boolean := True;
      Annotate                  : Boolean := True;
      Fill_Forms                : Boolean := True;
      Extract_For_Accessibility : Boolean := True;
      Assemble                  : Boolean := True;
   end record;

   --  An open document's encryption.
   --  @field Encrypted The document is encrypted; the other fields are then
   --  meaningful.
   --  @field Revision The standard security handler's revision (/R).
   --  @field Strings How strings are encrypted.
   --  @field Streams How streams are encrypted by default.
   --  @field Key_Bits The file key's length in bits.
   --  @field Owner_Access The owner password opened the document.
   --  @field Metadata_Encrypted The document's metadata streams are encrypted.
   --  @field Allowed The permissions of /P.
   type Security_Info is record
      Encrypted          : Boolean := False;
      Revision           : Natural := 0;
      Strings            : Cipher := None;
      Streams            : Cipher := None;
      Key_Bits           : Natural := 0;
      Owner_Access       : Boolean := False;
      Metadata_Encrypted : Boolean := False;
      Allowed            : Permissions;
   end record;

   --  The encryption of an open document.
   --  @param Doc An open document.
   --  @return Its encryption; Encrypted is False for an unencrypted document.
   function Info (Doc : Documents.Document) return Security_Info
   with Pre => Documents.Is_Open (Doc);


   --  A password, and what it allows, for a new document pdflib writes (Page_Copies, its
   --  redactions and compactions): the new document is encrypted with the standard security
   --  handler's revision 6, AES-256 for strings, streams and metadata (ISO 32000-2 §7.6.4.4),
   --  under a new random key. The user password opens it with Allowed; the owner password opens
   --  it with every permission. A Protection holds the passwords until it is cleared or
   --  finalized, and wipes them then; pdflib keeps no copy.
   type Protection is limited private;

   --  The longest password accepted, in bytes of UTF-8. Revision 6 uses the first 127 bytes of
   --  the password once prepared (SASLprep); longer ones are cut there, as other readers cut them.
   Max_Password_Bytes : constant := 1_024;

   --  Whether Item protects a new document.
   --  @param Item The protection.
   --  @return True once Protect set it, until Clear.
   function Is_Set (Item : Protection) return Boolean;

   --  Sets Item to protect a new document.
   --  @param Item The protection to set.
   --  @param User_Password Opens the document with Allowed; empty lets anyone open it so.
   --  @param Owner_Password Opens it with every permission; empty for the same as User_Password.
   --  @param Allowed What the user password allows.
   procedure Protect
     (Item           : in out Protection;
      User_Password  : String;
      Owner_Password : String;
      Allowed        : Permissions := (others => True))
   with Pre => User_Password'Length + Owner_Password'Length > 0
     and then User_Password'Length <= Max_Password_Bytes and then Owner_Password'Length <= Max_Password_Bytes,
     Post => Is_Set (Item);

   --  Forgets and wipes the passwords; a new document is then written without encryption.
   --  @param Item The protection to clear.
   procedure Clear (Item : in out Protection)
   with Post => not Is_Set (Item);

   --  The user password Protect set ("" when not set).
   --  @param Item The protection.
   --  @return The password, UTF-8.
   function User_Password (Item : Protection) return String;

   --  The owner password Protect set ("" when not set or left empty).
   --  @param Item The protection.
   --  @return The password, UTF-8.
   function Owner_Password (Item : Protection) return String;

   --  What the user password allows (every permission when not set).
   --  @param Item The protection.
   --  @return The permissions.
   function Allowed (Item : Protection) return Permissions;

   --  The /P bits of Allowed (Table 22): print 3, modify 4, copy 5, annotate 6, fill forms 9,
   --  extract for accessibility 10, assemble 11, print in high quality 12 (with print only).
   --  @param Allowed The permissions.
   --  @return The bits, the others clear.
   function Permission_Flags (Allowed : Permissions) return Interfaces.Unsigned_32;

private
   type Password_Access is access String;
   --  @field Set Whether Protect set it.
   --  @field User The user password, on the heap so it can be wiped.
   --  @field Owner The owner password, likewise.
   --  @field Granted What the user password allows.
   type Protection is new Ada.Finalization.Limited_Controlled with record
      Set     : Boolean := False;
      User    : Password_Access;
      Owner   : Password_Access;
      Granted : Permissions;
   end record;
   --  Wipes the passwords.
   --  @param Item The protection going away.
   overriding procedure Finalize (Item : in out Protection);
end Pdflib.Security;
