private with Ada.Finalization;
with Interfaces;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Objects;

--  @summary
--  The standard security handler (ISO 32000-2 §7.6.4): authenticates a
--  password against a document's encryption dictionary and decrypts its
--  strings and streams (§7.6.2, §7.6.3, §7.6.5).
--
--  @description
--  Supported: /Filter /Standard with V 1, 2 and 4 (RC4 and AESV2, revisions
--  2 to 4), V 5 with revision 6 (AESV3, ISO 32000-2) and revision 5 (the
--  deprecated Adobe extension level 3), crypt filters with /CF, /StmF,
--  /StrF and /EFF, per-stream /Crypt filters and /EncryptMetadata false.
--  The primitives come from cryptolib (MD5, SHA-256/384/512, AES-CBC, RC4).
--
--  A Handler is set up once while a document opens and is read-only
--  afterwards, so concurrent queries share it. Its key material is wiped
--  when it is finalized; passwords and intermediate keys are wiped as soon
--  as they are no longer needed. Nothing here ever records a password or a
--  key in a diagnostic.
package Pdflib.Internal.Security is

   --  How one class of data is encrypted.
   type Method is (Identity, RC4, AES_128, AES_256, Unsupported);

   type Handler is tagged limited private;

   --  True once Setup succeeded.
   function Active (Item : Handler) return Boolean;

   --  Authenticates Password against the encryption dictionary.
   --  @param Encrypt The resolved /Encrypt dictionary.
   --  @param Encrypt_Number Its object number, or 0 when it is direct.
   --  @param First_ID The first string of the trailer /ID (empty if absent).
   --  @param Password UTF-8. Tried as the owner password, then as the user
   --  password; the empty string tries the empty user password.
   --  @param Result Success; Encrypted_Document for a security handler,
   --  version or revision outside the supported set; Invalid_Document for a
   --  malformed dictionary; Password_Required when the password does not
   --  open the document.
   procedure Setup
     (Item           : in out Handler;
      Op             : in out Budgets.Operation;
      Encrypt        : Objects.Object;
      Encrypt_Number : Objects.Object_Number;
      First_ID       : Byte_Array;
      Password       : String;
      Result         : out Status)
   with Pre => not Item.Active;

   --  The entries of a new revision 6 encryption dictionary (ISO 32000-2 §7.6.4.4): /O and /U with
   --  their salts, /OE and /UE wrapping the file key, /Perms sealing /P, and /P itself.
   type Revision_6_Entries is record
      O, U   : Byte_Array (1 .. 48) := [others => 0];
      OE, UE : Byte_Array (1 .. 32) := [others => 0];
      Perms  : Byte_Array (1 .. 16) := [others => 0];
      P      : Interfaces.Integer_32 := 0;
   end record;

   --  Sets Item up to encrypt a new document with revision 6 (AES-256): a random file key, sealed
   --  for User and Owner (Algorithms 8, 9 and 10), strings, streams and metadata all AESV3, and
   --  owner access. Revision 6 encrypts every object with the file key, so the object number given
   --  to Encrypt does not matter. The passwords are prepared as Setup prepares them (SASLprep,
   --  UTF-8, at most 127 bytes); an empty Owner stands for User.
   --  @param Permissions The /P bits (Table 22); the bits ISO 32000-2 reserves are set as it requires.
   --  @param Entries What the encryption dictionary must hold.
   --  @param Result Success, or IO_Error when the operating system gave no random bytes.
   procedure Create
     (Item        : in out Handler;
      Op          : in out Budgets.Operation;
      User        : String;
      Owner       : String;
      Permissions : Interfaces.Unsigned_32;
      Entries     : out Revision_6_Entries;
      Result      : out Status)
   with Pre => not Item.Active;

   --  Returns Value with every string decrypted, for the indirect object
   --  Number Generation read from the file (never for members of object
   --  streams, whose container is decrypted instead). The encryption
   --  dictionary, cross-reference stream dictionaries and signature
   --  /Contents are left as they are.
   procedure Decrypt_Strings
     (Item       : Handler;
      Op         : in out Budgets.Operation;
      Value      : in out Objects.Object;
      Number     : Objects.Object_Number;
      Generation : Objects.Generation_Number;
      Result     : out Status)
   with Pre => Item.Active;

   --  The method that applies to the data of a stream with Dictionary.
   function Stream_Method (Item : Handler; Dictionary : Objects.Object) return Method
   with Pre => Item.Active and then Objects."=" (Objects.Kind (Dictionary), Objects.Dictionary_Object);

   --  Decrypts Input with Which for object Number Generation into
   --  Output (1 .. Last). Output must be at least as long as Input.
   --  @param Result Success, or Invalid_Document when AES data is not a
   --  whole number of blocks or its padding is invalid.
   procedure Decrypt
     (Item       : Handler;
      Op         : in out Budgets.Operation;
      Which      : Method;
      Number     : Objects.Object_Number;
      Generation : Objects.Generation_Number;
      Input      : Byte_Array;
      Output     : out Byte_Array;
      Last       : out Natural;
      Result     : out Status)
   with Pre => Item.Active and then Which in RC4 | AES_128 | AES_256 and then Output'Length >= Input'Length;

   --  The length of Size bytes once Encrypt has sealed them with Which: the same for RC4, an IV and
   --  whole padded blocks for AES.
   function Sealed_Length (Which : Method; Size : Natural) return Natural is
     (if Which in AES_128 | AES_256 then 16 + (Size / 16 + 1) * 16 else Size);
   --  Encrypts Input with Which for object Number Generation into Output, the inverse of Decrypt:
   --  RC4 as it is, AES-CBC after a random IV from the operating system with PKCS#5 padding.
   --  Output must be Sealed_Length (Which, Input'Length) long. Input and Output are not copied, so
   --  a stream of any length may be encrypted in place of the heap.
   --  @param Result Success, or IO_Error when the operating system gave no random bytes.
   procedure Encrypt
     (Item       : Handler;
      Op         : in out Budgets.Operation;
      Which      : Method;
      Number     : Objects.Object_Number;
      Generation : Objects.Generation_Number;
      Input      : Byte_Array;
      Output     : out Byte_Array;
      Result     : out Status)
   with Pre => Item.Active and then Which in RC4 | AES_128 | AES_256
     and then Output'Length = Sealed_Length (Which, Input'Length);
   --  Facts for Pdflib.Security.
   function Revision (Item : Handler) return Natural;
   function Key_Bits (Item : Handler) return Natural;
   function String_Method (Item : Handler) return Method;
   function Default_Stream_Method (Item : Handler) return Method;
   function Owner_Access (Item : Handler) return Boolean;
   function Metadata_Encrypted (Item : Handler) return Boolean;
   function Permission_Bits (Item : Handler) return Interfaces.Unsigned_32;

private

   subtype Key_Length is Natural range 0 .. 32;
   subtype Key_Bytes is Byte_Array (1 .. 32);

   type Handler is new Ada.Finalization.Limited_Controlled with record
      Ready        : Boolean := False;
      Rev          : Natural := 0;
      Key          : Key_Bytes := [others => 0];
      Length       : Key_Length := 0;
      Strings      : Method := Identity;
      Streams      : Method := Identity;
      Files        : Method := Identity;   --  /EFF
      Metadata     : Boolean := True;
      Owner        : Boolean := False;
      Permissions  : Interfaces.Unsigned_32 := 0;
      Skip         : Objects.Object_Number := 0;   --  the encryption dictionary
      Filters      : Objects.Object := Objects.Null_Value;  --  /CF, for per-stream /Crypt
   end record;

   overriding procedure Finalize (Item : in out Handler);

end Pdflib.Internal.Security;
