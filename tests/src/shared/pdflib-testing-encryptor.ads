--  @summary
--  A test-only encryptor for the standard security handler: it computes the
--  /O, /U, /OE, /UE and /Perms entries from passwords (ISO 32000-2
--  Algorithms 3, 4, 5, 8, 9 and 10, the encrypting side, which pdflib does
--  not contain) and encrypts strings and stream data for given objects.
--
--  @description
--  Every byte string here is raw: one Character per byte. Passwords are
--  passed already encoded (PDFDocEncoding for revisions 2 to 4, SASLprep'd
--  UTF-8 for 5 and 6), so tests control exactly what is hashed. Random
--  values (salts, the revision 5/6 file key, AES IVs) are fixed so the
--  output is reproducible. During development its documents were checked
--  against MuPDF (mutool) and Poppler (pdfinfo, pdftotext).
package Pdflib.Testing.Encryptor is

   --  A crypt method: RC4 (CFM /V2), AES-128 (/AESV2), AES-256 (/AESV3) or none.
   type Cipher is (Identity, RC4, AESV2, AESV3);

   type Config is record
      Version          : Positive := 4;
      Revision         : Positive := 4;
      Key_Bytes        : Positive := 16;   --  5 .. 16 for RC4; 16 for AESV2; 32 for AESV3
      Strings          : Cipher := AESV2;
      Streams          : Cipher := AESV2;
      Encrypt_Metadata : Boolean := True;
      P                : Long_Long_Integer := -4;
      Corrupt_Perms    : Boolean := False;   --  /Perms that does not repeat /P
      Perms_Metadata   : Boolean := False;   --  /Perms whose metadata flag contradicts /EncryptMetadata
   end record;

   type Encryption (<>) is private;

   --  @param ID The first trailer /ID string (raw bytes).
   function Make (Settings : Config; User, Owner : String; ID : String) return Encryption;

   --  The /Encrypt dictionary.
   function Dictionary (Item : Encryption) return String;

   --  Data encrypted with Which for object Number Generation (raw bytes).
   function Encrypt
     (Item : Encryption; Which : Cipher; Number : Positive; Data : String; Generation : Natural := 0) return String;

   --  A string encrypted with the string method, as a hex string literal.
   function Literal (Item : Encryption; Number : Positive; Text : String; Generation : Natural := 0) return String;

   --  Raw bytes as a hex string literal.
   function Hex (Data : String) return String;

   --  The file key (raw bytes).
   function File_Key (Item : Encryption) return String;

private

   type Encryption (Key_Length : Natural) is record
      Settings : Config;
      Key      : String (1 .. Key_Length);
      O, U     : String (1 .. 48);
      O_Length : Natural;
      OE, UE   : String (1 .. 32);
      Perms    : String (1 .. 16);
   end record;

end Pdflib.Testing.Encryptor;
