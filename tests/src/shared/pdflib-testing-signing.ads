with Pdflib.Testing.Writer;

--  @summary
--  Test-only signer: builds PDF documents with digital signatures and
--  document time stamps in incremental updates, so the signature tests need
--  no external tool.
--
--  @description
--  Everything is made here, in DER, and signed with CryptoLib: a test PKI
--  of a root, an unrelated root, a signer, a revoked signer, a
--  time-stamping authority and an RSA signer, the root's CRL that revokes
--  the revoked signer, CMS SignedData values and RFC 3161 tokens. The
--  Ed25519 keys are derived from fixed labels; the RSA key was generated
--  once with CryptoLib.RSA.Generate_Keypair. Both signature schemes are
--  deterministic, so every document is the same byte for byte. The keys
--  protect nothing.
package Pdflib.Testing.Signing is

   --  The test certificates.
   type Certificate_Name is (Root, Other_Root, Signer, Revoked, Authority, RSA_Signer);

   --  A certificate's DER encoding.
   function Certificate (Name : Certificate_Name) return Byte_Array;

   --  The root's CRL, which revokes Revoked.
   function Revocation_List return Byte_Array;

   --  The signature format written.
   type Format is (Detached, CAdES, PKCS7_SHA1, X509_RSA_SHA1, Document_Timestamp, Unknown);

   --  How a signature is made.
   type Options is record
      Kind              : Format := Detached;
      Key               : Certificate_Name := Signer;   --  Signer, Revoked or RSA_Signer
      Timestamp         : Boolean := False;            --  a signature time stamp
      Certify           : Natural := 0;                --  DocMDP P; 0 for an approval signature
      Lock_All          : Boolean := False;            --  FieldMDP /Action /All
      Embed_Certificate : Boolean := True;
      Archive_CRL       : Boolean := False;            --  the CRL in adbe-revocationInfoArchival
      Wrong_Digest      : Boolean := False;            --  a messageDigest of other bytes
      Bad_Signature     : Boolean := False;            --  a flipped bit in the signature value
      Junk_Value        : Boolean := False;            --  a /Contents that is not a signature
   end record;

   --  The unsigned base document, version 1.7, with classic cross-reference
   --  tables. Objects: 1 catalog, 2 pages, 3 page, 4 form, 5 signature field
   --  "Approval", 6 text field "Name" (value "Alice"), 7 content stream,
   --  8 font, 9 signature field "Second". Both signature fields are widgets
   --  on the page.
   procedure Base (W : in out Writer.Writer);

   --  Signs signature field Field (5 or 9) in a new incremental update that
   --  holds the signature dictionary as object Value, the field, and for a
   --  certification the catalog.
   procedure Sign (W : in out Writer.Writer; Field : Positive; Value : Positive; Settings : Options := (others => <>));

   --  Ends an incremental update holding objects already written: a classic
   --  cross-reference section with /Prev, and %%EOF.
   procedure Finish_Update (W : in out Writer.Writer; Size : Positive);

   --  The text field's dictionary with the given value, for updates.
   function Name_Field (Value : String) return String;

   --  The catalog's dictionary, with Extra added.
   function Catalog (Extra : String := "") return String;

   --  The page's dictionary, with these annotations.
   function Page (Annots : String := "5 0 R 6 0 R 9 0 R") return String;

end Pdflib.Testing.Signing;
