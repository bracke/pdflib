with Ada.Strings.Unbounded;
private with Ada.Finalization;
private with CryptoLib.Hashes;

--  @summary
--  CMS signatures for the signature dictionaries pdflib writes (SPECIFICATION D57).
--
--  @description
--  Opens a signer's PKCS#12 bundle with its password through CryptoLib, keeps
--  its private key only as long as the Signer lives, and makes a detached CMS
--  SignedData over a digest of the signed byte ranges: the content type, the
--  message digest, the signing time and the ESS signing certificate as signed
--  attributes, the bundle's certificates, and an RSA PKCS#1 v1.5, ECDSA or
--  Ed25519 signature by key. Bytes are held as Latin-1 characters.
package Pdflib.Internal.Signing is

   --  The digest a key signs with.
   type Digest_Kind is (SHA256, SHA384, SHA512);

   --  An opened signer; its key is scrubbed when it is cleared or goes out of scope.
   type Signer is limited private;

   --  Opens Bundle with Password.
   --  @param Item The signer.
   --  @param Bundle The PKCS#12 bytes.
   --  @param Password Its password.
   --  @param Result Success; Invalid_Argument for a bundle that does not open with this password or holds no
   --  private key or no certificate for it; Unsupported_Feature for a key of a kind not signed with.
   procedure Open (Item : in out Signer; Bundle, Password : String; Result : out Status);

   --  Scrubs Item's key.
   --  @param Item The signer.
   procedure Clear (Item : in out Signer);

   --  The digest Item signs with.
   --  @param Item An open signer.
   --  @return The digest.
   function Digest_Of (Item : Signer) return Digest_Kind;

   --  The signing certificate's subject common name, or "".
   --  @param Item An open signer.
   --  @return The name.
   function Name (Item : Signer) return String;

   --  The most bytes Sign can give.
   --  @param Item An open signer.
   --  @return The bound.
   function Most_Bytes (Item : Signer) return Positive;

   --  The CMS SignedData over Digest, made at Time.
   --  @param Item An open signer.
   --  @param Digest The digest of the signed bytes, made with Digest_Of.
   --  @param Time 14 digits YYYYMMDDHHMMSS, in UTC.
   --  @param Signature The DER encoding.
   --  @param Result Success, or Resource_Limit_Exceeded when the key fails to sign.
   procedure Sign
     (Item      : Signer;
      Digest    : String;
      Time      : String;
      Signature : out Ada.Strings.Unbounded.Unbounded_String;
      Result    : out Status);

   --  A digest made a piece at a time.
   type Hasher is limited private;

   --  Starts a digest.
   --  @param Item The hasher.
   --  @param Kind The digest.
   procedure Start (Item : out Hasher; Kind : Digest_Kind);

   --  Adds Data to the digest.
   --  @param Item A started hasher.
   --  @param Data The bytes.
   procedure Add (Item : in out Hasher; Data : Byte_Array);

   --  The digest of what was added.
   --  @param Item A started hasher.
   --  @return The digest's bytes.
   function Digest (Item : in out Hasher) return String;

private

   --  @field Kind The digest.
   --  @field S256, S384, S512 The context of that digest.
   type Hasher is limited record
      Kind : Digest_Kind := SHA256;
      S256 : CryptoLib.Hashes.SHA256_Context;
      S384 : CryptoLib.Hashes.SHA384_Context;
      S512 : CryptoLib.Hashes.SHA512_Context;
   end record;

   type Key_Kind is (None, RSA, P256, P384, P521, Ed25519);

   --  @field Kind The key's kind.
   --  @field Secret The EC scalar or Ed25519 seed.
   --  @field Public The Ed25519 public key.
   --  @field N, E, D, P, Q, DP, DQ, QInv The RSA key's parts, big-endian.
   --  @field Leaf The signing certificate's DER.
   --  @field Certificates Every certificate of the bundle, each as a DER value, the leaf first.
   --  @field Common_Name The leaf's subject common name.
   type Signer is new Ada.Finalization.Limited_Controlled with record
      Kind                           : Key_Kind := None;
      Secret, Public                 : Ada.Strings.Unbounded.Unbounded_String;
      N, E, D, P, Q, DP, DQ, QInv    : Ada.Strings.Unbounded.Unbounded_String;
      Leaf, Certificates             : Ada.Strings.Unbounded.Unbounded_String;
      Common_Name                    : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   overriding procedure Finalize (Item : in out Signer);

end Pdflib.Internal.Signing;
