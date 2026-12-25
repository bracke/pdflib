with CryptoLib.ASN1;
with CryptoLib.X509;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Signature_Stores;
with Pdflib.Internal.Sources;
with Pdflib.Metadata;
with Pdflib.Signatures;

--  @summary
--  Verification of one signature dictionary: byte range, digest, CMS or
--  RFC 3161 signature, time stamp, certification path and revocation
--  (docs/SPECIFICATION.md D40).
package Pdflib.Internal.Signature_Checks is

   use Pdflib.Signatures;

   package Objects renames Pdflib.Internal.Objects;

   subtype Octets is CryptoLib.ASN1.Octets;

   package Stores renames Pdflib.Internal.Signature_Stores;
   package Blob_Vectors renames Stores.Blob_Vectors;

   --  Pdflib bytes as CryptoLib octets, and back.
   function To_Octets (Data : Byte_Array) return Octets;
   function To_Bytes (Data : Octets) return Byte_Array;

   --  A certificate time as a UTC date, and a date as a certificate time.
   function To_Date (Value : CryptoLib.X509.Certificate_Time) return Metadata.Date_Value;
   function To_Time (Value : Metadata.Date_Value) return CryptoLib.X509.Certificate_Time;

   --  The current time in UTC.
   function Now return CryptoLib.X509.Certificate_Time;

   --  Verifies the signature dictionary Signature (resolved, with its
   --  /Contents and /ByteRange direct) and fills Info's integrity, coverage,
   --  format, digest, time, trust and revocation; Info's field name and kind
   --  are the caller's.
   --  @param Op The operation, charged per hashed block and decoded object.
   --  @param Source The document source, read for the byte ranges.
   --  @param Signature The signature dictionary.
   --  @param Trust The caller's trust store.
   --  @param Options How to validate.
   --  @param Found What the document's /DSS holds.
   --  @param Info The signature's record.
   --  @param Result Success (each check's own outcome is in Info),
   --  IO_Error, Resource_Limit_Exceeded or Cancelled.
   procedure Check
     (Op        : in out Pdflib.Internal.Budgets.Operation;
      Source    : in out Pdflib.Internal.Sources.Source;
      Signature : Objects.Object;
      Trust     : Stores.Store_Data;
      Options   : Validation_Options;
      Found     : Stores.Document_Data;
      Info      : in out Signature_Info;
      Result    : out Status);

end Pdflib.Internal.Signature_Checks;
