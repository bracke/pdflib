with Ada.Containers.Indefinite_Vectors;

--  @summary
--  The DER values signature validation works with: what a caller trusts or
--  supplies, and what a document's /DSS holds (docs/SPECIFICATION.md D40).
package Pdflib.Internal.Signature_Stores is

   --  DER values, each one certificate, CRL or OCSP response.
   package Blob_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, Byte_Array);

   --  A caller's trust anchors, intermediate certificates, CRLs and OCSP
   --  responses.
   --  @field Anchors Trusted certificates.
   --  @field Certificates Untrusted certificates for building paths.
   --  @field CRLs Certificate revocation lists.
   --  @field Responses OCSP responses.
   type Store_Data is record
      Anchors      : Blob_Vectors.Vector;
      Certificates : Blob_Vectors.Vector;
      CRLs         : Blob_Vectors.Vector;
      Responses    : Blob_Vectors.Vector;
   end record;

   --  What a document's /DSS holds.
   --  @field Certificates /Certs.
   --  @field CRLs /CRLs.
   --  @field Responses /OCSPs.
   type Document_Data is record
      Certificates : Blob_Vectors.Vector;
      CRLs         : Blob_Vectors.Vector;
      Responses    : Blob_Vectors.Vector;
   end record;

end Pdflib.Internal.Signature_Stores;
