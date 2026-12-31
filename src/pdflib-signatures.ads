with Ada.Containers.Indefinite_Holders;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Ada.Strings.Wide_Wide_Unbounded;
with Pdflib.Cancellation;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Metadata;
private with Pdflib.Internal.Signature_Stores;

package Pdflib.Signatures is

   use Ada.Strings.Wide_Wide_Unbounded;

   --  @summary
   --  Validation of the document's digital signatures and document time
   --  stamps (ISO 32000-2 12.8), as inert data.
   --
   --  @description
   --  Each signature is checked in parts that are reported separately, so a
   --  caller can tell a document altered since it was signed from a signer
   --  it does not trust:
   --
   --  Integrity: the /ByteRange covers the whole revision but the /Contents
   --  string, and the CMS signature (or RFC 3161 token) is the signer's over
   --  the digest of those bytes.
   --
   --  Changes after signing: whether later incremental updates exist, and
   --  whether what they change is permitted by the certification signature's
   --  DocMDP level and by FieldMDP locks (see Change_Kind).
   --
   --  Trust: a certification path from the signer to a trust anchor the
   --  caller supplied in a Trust_Store. Without anchors trust is Unknown.
   --
   --  Revocation: from revocation data in the document (/DSS, the signer's
   --  adbe-revocationInfoArchival attribute, CRLs in the CMS) and in the
   --  Trust_Store. Nothing is fetched: there is no network access and no
   --  document-originated I/O (docs/SPECIFICATION.md D40).
   --
   --  Time: a time stamp on the signature is verified like the signature,
   --  and its time is preferred to the signer's own claim.
   --
   --  Accepted /SubFilter values: adbe.pkcs7.detached, ETSI.CAdES.detached
   --  and ETSI.RFC3161, and the legacy adbe.pkcs7.sha1 and adbe.x509.rsa_sha1,
   --  which are verified and reported as Weak. Public-key security handlers
   --  are not signature formats and are not read here.

   --  The certificates and revocation data a caller trusts or supplies.
   type Trust_Store is tagged private;

   --  Adds a certificate the caller trusts as a trust anchor.
   --  @param Store The store.
   --  @param DER The certificate's DER encoding.
   --  @param Result Success, or Invalid_Argument when it does not decode.
   procedure Add_Trust_Anchor (Store : in out Trust_Store; DER : Byte_Array; Result : out Status);

   --  Adds an intermediate certificate for building paths; it is not trusted.
   --  @param Store The store.
   --  @param DER The certificate's DER encoding.
   --  @param Result Success, or Invalid_Argument when it does not decode.
   procedure Add_Certificate (Store : in out Trust_Store; DER : Byte_Array; Result : out Status);

   --  Adds a certificate revocation list.
   --  @param Store The store.
   --  @param DER The CRL's DER encoding.
   --  @param Result Success, or Invalid_Argument when it does not decode.
   procedure Add_CRL (Store : in out Trust_Store; DER : Byte_Array; Result : out Status);

   --  Adds an OCSP response.
   --  @param Store The store.
   --  @param DER The OCSPResponse's DER encoding.
   --  @param Result Success, or Invalid_Argument when it does not decode.
   procedure Add_OCSP_Response (Store : in out Trust_Store; DER : Byte_Array; Result : out Status);

   --  An empty store: no anchors, so trust is Unknown.
   --  @return The store.
   function Empty_Store return Trust_Store;

   --  Which time certificates and revocation data are judged at.
   --  @enum Signing_Time The time of a valid time stamp on the signature,
   --  else the signer's claimed signing time, else the current time.
   --  @enum Current_Time The current time.
   --  @enum Given_Time Options.Time.
   type Time_Policy is (Signing_Time, Current_Time, Given_Time);

   --  How signatures are validated.
   --  @field Validation_Time Which time to judge at.
   --  @field Time The time for Given_Time, in UTC.
   --  @field Use_Document_Revocation Whether revocation data in the
   --  document is used, besides the Trust_Store's.
   --  @field Minimum_RSA_Bits The smallest RSA modulus accepted in a path.
   type Validation_Options is record
      Validation_Time         : Time_Policy := Signing_Time;
      Time                    : Metadata.Date_Value;
      Use_Document_Revocation : Boolean := True;
      Minimum_RSA_Bits        : Natural := 2_048;
   end record;

   --  What a signature is.
   --  @enum Approval An approval signature.
   --  @enum Certification A certification (author) signature with DocMDP.
   --  @enum Document_Timestamp A document time stamp (ETSI.RFC3161).
   type Signature_Kind is (Approval, Certification, Document_Timestamp);

   --  The /SubFilter.
   --  @enum PKCS7_Detached adbe.pkcs7.detached.
   --  @enum CAdES_Detached ETSI.CAdES.detached.
   --  @enum RFC3161_Timestamp ETSI.RFC3161.
   --  @enum PKCS7_SHA1 adbe.pkcs7.sha1 (legacy, weak).
   --  @enum X509_RSA_SHA1 adbe.x509.rsa_sha1 (legacy, weak).
   --  @enum Unknown_Format Another or missing /SubFilter: not verified.
   type Signature_Format is
     (PKCS7_Detached, CAdES_Detached, RFC3161_Timestamp, PKCS7_SHA1, X509_RSA_SHA1, Unknown_Format);

   --  The digest over the signed bytes.
   --  @enum SHA1 SHA-1 (weak).
   --  @enum SHA256 SHA-256.
   --  @enum SHA384 SHA-384.
   --  @enum SHA512 SHA-512.
   --  @enum Unknown_Digest Not determined.
   type Digest_Kind is (SHA1, SHA256, SHA384, SHA512, Unknown_Digest);

   --  Whether the signed bytes are what was signed.
   --  @enum Intact The signature verifies over the signed bytes.
   --  @enum Altered The signed bytes' digest is not the signed digest.
   --  @enum Invalid_Signature The signature does not verify under the
   --  signer's key.
   --  @enum Invalid_Byte_Range /ByteRange does not cover the revision from
   --  its start up to /Contents and on to its end.
   --  @enum Malformed The signature value does not decode.
   --  @enum Unsupported An algorithm or format that is not verified.
   type Integrity_Result is (Intact, Altered, Invalid_Signature, Invalid_Byte_Range, Malformed, Unsupported);

   --  What the signed bytes cover.
   --  @enum Whole_Document The whole file but /Contents.
   --  @enum Earlier_Revision A revision that later updates follow.
   --  @enum Not_Determined Integrity failed before coverage was known.
   type Coverage_Result is (Whole_Document, Earlier_Revision, Not_Determined);

   --  Whether later revisions change what the signature permits.
   --  @enum No_Changes Nothing follows the signed revision.
   --  @enum Permitted Every change is permitted.
   --  @enum Not_Permitted Some change is not permitted.
   --  @enum Not_Checked Not analysed (an encrypted or repaired document, a
   --  changed object that repeats a key, or integrity failed).
   type Modification_Result is (No_Changes, Permitted, Not_Permitted, Not_Checked);

   --  Kinds of change found after the signed revision.
   --  @enum Form_Filled Field values and widget appearances.
   --  @enum Signature_Added Signature fields and signatures.
   --  @enum Annotations_Changed Annotations other than widgets.
   --  @enum Security_Data_Added /DSS and its certificates, CRLs and OCSP
   --  responses (always permitted).
   --  @enum Timestamp_Added Document time stamps (always permitted).
   --  @enum Locked_Field_Changed A field a FieldMDP lock names.
   --  @enum Other_Changes Anything else: page content, resources, the page
   --  tree, metadata.
   type Change_Kind is
     (Form_Filled, Signature_Added, Annotations_Changed, Security_Data_Added, Timestamp_Added,
      Locked_Field_Changed, Other_Changes);

   --  The kinds of change that were found.
   type Change_Set is array (Change_Kind) of Boolean;

   --  Whether the signer's certificate leads to a trust anchor.
   --  @enum Trusted A valid path to a trust anchor at the validation time.
   --  @enum Not_Trusted No valid path: none found, or the path failed
   --  (expired, wrong key usage, weak key); see Trust_Detail.
   --  @enum Unknown No trust anchors were supplied, or the signer's
   --  certificate is not in the document.
   type Trust_Result is (Trusted, Not_Trusted, Unknown);

   --  What revocation data says about the path.
   --  @enum Good Every certificate below the anchor is covered and not
   --  revoked.
   --  @enum Revoked A certificate in the path is revoked.
   --  @enum Unknown Some certificate is not covered by usable data.
   --  @enum Not_Checked No trusted path to check.
   type Revocation_Result is (Good, Revoked, Unknown, Not_Checked);

   --  Where revocation data about a certificate in the signer's path can be
   --  fetched (SPECIFICATION D51). pdflib never fetches it: a caller that
   --  chooses to go online fetches it and adds what comes back with Add_CRL
   --  or Add_OCSP_Response, then validates again.
   --  @enum CRL_Source A certificate revocation list, fetched from URL with
   --  HTTP GET.
   --  @enum OCSP_Source An OCSP responder at URL, sent Request with HTTP POST
   --  as application/ocsp-request.
   type Revocation_Source_Kind is (CRL_Source, OCSP_Source);

   --  An OCSP request's DER encoding.
   package Request_Holders is new Ada.Containers.Indefinite_Holders (Byte_Array);

   --  One place to fetch revocation data from.
   --  @field Kind A CRL or an OCSP responder.
   --  @field URL An http or https URL the certificate names, printable ASCII.
   --  @field Request For OCSP, the request to send (no nonce); empty for a CRL.
   type Revocation_Source is record
      Kind    : Revocation_Source_Kind := CRL_Source;
      URL     : Ada.Strings.Unbounded.Unbounded_String;
      Request : Request_Holders.Holder;
   end record;

   --  Revocation sources, in path order, the signer's certificate first.
   package Revocation_Source_Vectors is new Ada.Containers.Vectors (Positive, Revocation_Source);

   --  Most revocation sources one signature lists.
   Most_Revocation_Sources : constant := 16;

   --  Where the signing time comes from.
   --  @enum Timestamp A verified time stamp.
   --  @enum Signer_Claim The CMS signingTime attribute.
   --  @enum Signature_Dictionary The signature dictionary's /M.
   --  @enum No_Time None.
   type Time_Source is (Timestamp, Signer_Claim, Signature_Dictionary, No_Time);

   --  One signature or document time stamp.
   --  @field Field_Name The signature field's full name.
   --  @field Kind Approval, certification or document time stamp.
   --  @field Format The /SubFilter.
   --  @field Digest The digest over the signed bytes.
   --  @field Weak SHA-1 is used, or the format is a legacy one.
   --  @field Integrity Whether the signed bytes are what was signed.
   --  @field Coverage What the signed bytes cover.
   --  @field Signed_Bytes The end of the signed revision in the file.
   --  @field Later_Revisions How many revisions follow the signed one.
   --  @field Modifications Whether those revisions are permitted.
   --  @field Changes Which kinds of change they make.
   --  @field Permission The DocMDP level governing changes (1, 2 or 3).
   --  @field Trust Whether the signer leads to a trust anchor.
   --  @field Trust_Detail Why a path failed, when Trust is Not_Trusted.
   --  @field Revocation What revocation data says.
   --  @field Revocation_Sources Where more revocation data can be fetched,
   --  when the path is trusted and Revocation is Unknown (D51); else empty.
   --  @field Has_Timestamp A time stamp is attached to the signature.
   --  @field Timestamp_Integrity Whether that time stamp verifies.
   --  @field Timestamp_Trust Whether its authority leads to a trust anchor.
   --  @field Signing_Time When it was signed, by Time_Of.
   --  @field Time_Of Where Signing_Time comes from.
   --  @field Validation_Time The time the path and revocation were judged at.
   --  @field Signer The signer's (or time-stamping authority's) common name.
   --  @field Issuer The common name of its certificate's issuer.
   --  @field Reason /Reason, as given.
   --  @field Location /Location, as given.
   type Signature_Info is record
      Field_Name          : Unbounded_Wide_Wide_String;
      Kind                : Signature_Kind := Approval;
      Format              : Signature_Format := Unknown_Format;
      Digest              : Digest_Kind := Unknown_Digest;
      Weak                : Boolean := False;
      Integrity           : Integrity_Result := Unsupported;
      Coverage            : Coverage_Result := Not_Determined;
      Signed_Bytes        : Byte_Count := 0;
      Later_Revisions     : Natural := 0;
      Modifications       : Modification_Result := Not_Checked;
      Changes             : Change_Set := [others => False];
      Permission          : Natural := 3;
      Trust               : Trust_Result := Unknown;
      Trust_Detail        : Unbounded_Wide_Wide_String;
      Revocation          : Revocation_Result := Not_Checked;
      Revocation_Sources  : Revocation_Source_Vectors.Vector;
      Has_Timestamp       : Boolean := False;
      Timestamp_Integrity : Integrity_Result := Unsupported;
      Timestamp_Trust     : Trust_Result := Unknown;
      Signing_Time        : Metadata.Date_Value;
      Time_Of             : Time_Source := No_Time;
      Validation_Time     : Metadata.Date_Value;
      Signer              : Unbounded_Wide_Wide_String;
      Issuer              : Unbounded_Wide_Wide_String;
      Reason              : Unbounded_Wide_Wide_String;
      Location            : Unbounded_Wide_Wide_String;
   end record;

   --  The signatures in field order.
   type Signature_List is tagged private;

   --  The number of signatures.
   --  @param List The signatures.
   --  @return Number of signatures.
   function Length (List : Signature_List) return Natural;

   --  One signature.
   --  @param List The signatures.
   --  @param Index 1-based position.
   --  @return The signature.
   function Element (List : Signature_List; Index : Positive) return Signature_Info
   with Pre => Index <= Length (List);

   --  Finds and validates every signed signature field.
   --  @param Doc An open document.
   --  @param Trust What the caller trusts.
   --  @param Options How to validate.
   --  @param Signatures The signatures, in the order of the field tree.
   --  @param Messages Diagnostics of this call.
   --  @param Result Success (also without signatures; each signature's own
   --  outcome is in its Signature_Info), Invalid_Document, IO_Error,
   --  Resource_Limit_Exceeded, Cancelled or Invalid_State.
   --  @param Cancel Optional cancellation token.
   procedure Get_Signatures
     (Doc        : Documents.Document;
      Trust      : Trust_Store'Class;
      Options    : Validation_Options;
      Signatures : out Signature_List;
      Messages   : out Diagnostics.Diagnostic_List;
      Result     : out Status;
      Cancel     : Cancellation.Token_Access := null)
   with Pre => Doc.Is_Open;

private

   package Signature_Vectors is new Ada.Containers.Vectors (Positive, Signature_Info);

   type Signature_List is tagged record
      Items : Signature_Vectors.Vector;
   end record;

   type Trust_Store is tagged record
      Data : Pdflib.Internal.Signature_Stores.Store_Data;
   end record;

end Pdflib.Signatures;
