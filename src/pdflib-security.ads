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

with Pdflib.Documents;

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

end Pdflib.Security;
