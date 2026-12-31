with Ada.Strings.Fixed;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Ada.Strings.Unbounded;
with Ada.Strings.Wide_Wide_Unbounded;
with AUnit.Assertions;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Limits;
with Pdflib.Signatures;
with Pdflib.Testing.Signing;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Signatures is

   use AUnit.Assertions;
   use Ada.Strings.Wide_Wide_Unbounded;

   package Sig renames Pdflib.Signatures;
   package Make renames Pdflib.Testing.Signing;

   use type Sig.Integrity_Result;
   use type Sig.Coverage_Result;
   use type Sig.Modification_Result;
   use type Sig.Trust_Result;
   use type Sig.Revocation_Result;
   use type Sig.Signature_Kind;
   use type Sig.Signature_Format;
   use type Sig.Digest_Kind;
   use type Sig.Time_Source;

   function UTF8 (Text : Wide_Wide_String) return String is
     (Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode (Text));

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D40 signatures");
   end Name;

   --  A store trusting the test root, optionally with its CRL.
   function Store (Anchor : Make.Certificate_Name := Make.Root; With_CRL : Boolean := False) return Sig.Trust_Store is
      Result : Sig.Trust_Store;
      Done   : Status;
   begin
      Result.Add_Trust_Anchor (Make.Certificate (Anchor), Done);
      Assert (Done = Success, "anchor " & Done'Image);
      if With_CRL then
         Result.Add_CRL (Make.Revocation_List, Done);
         Assert (Done = Success, "CRL " & Done'Image);
      end if;
      return Result;
   end Store;

   --  The signatures of a document.
   function Check
     (W       : Writer.Writer;
      Trust   : Sig.Trust_Store'Class := Sig.Empty_Store;
      Options : Sig.Validation_Options := (others => <>)) return Sig.Signature_List
   is
      Doc      : Documents.Document;
      List     : Sig.Signature_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Documents.Open_Memory (Doc, W.Bytes, Limits.Default_Profile, Result);
      Assert (Result = Success, "open " & Result'Image);
      Sig.Get_Signatures (Doc, Trust, Options, List, Messages, Result);
      Assert (Result = Success, "get signatures " & Result'Image);
      return List;
   end Check;

   function Only
     (W       : Writer.Writer;
      Trust   : Sig.Trust_Store'Class := Sig.Empty_Store;
      Options : Sig.Validation_Options := (others => <>)) return Sig.Signature_Info
   is
      List : constant Sig.Signature_List := Check (W, Trust, Options);
   begin
      Assert (List.Length = 1, "one signature, got" & List.Length'Image);
      return List.Element (1);
   end Only;

   function Signed (Settings : Make.Options := (others => <>)) return Writer.Writer is
   begin
      return W : Writer.Writer do
         Make.Base (W);
         Make.Sign (W, 5, 10, Settings);
      end return;
   end Signed;

   procedure Unsigned (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      W : Writer.Writer;
   begin
      Make.Base (W);
      Assert (Check (W).Length = 0, "an unsigned signature field is not a signature");
   end Unsigned;

   procedure Approval (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      W    : constant Writer.Writer := Signed;
      Info : Sig.Signature_Info := Only (W, Store);
   begin
      Assert (To_Wide_Wide_String (Info.Field_Name) = "Approval", "field name");
      Assert (Info.Kind = Sig.Approval and then Info.Format = Sig.PKCS7_Detached, "approval, adbe.pkcs7.detached");
      Assert (Info.Digest = Sig.SHA512 and then not Info.Weak, "SHA-512 (Ed25519), not weak");
      Assert (Info.Integrity = Sig.Intact, "intact: " & Info.Integrity'Image);
      Assert (Info.Coverage = Sig.Whole_Document and then Info.Modifications = Sig.No_Changes, "whole document");
      Assert (Info.Trust = Sig.Trusted,
              "trusted: " & Info.Trust'Image & " " & UTF8 (To_Wide_Wide_String (Info.Trust_Detail)));
      Assert (Info.Revocation = Sig.Unknown, "no revocation data: " & Info.Revocation'Image);
      Assert (To_Wide_Wide_String (Info.Signer) = "Pdflib Test Signer", "signer name");
      Assert (To_Wide_Wide_String (Info.Issuer) = "Pdflib Test Root", "issuer name");
      Assert (Info.Time_Of = Sig.Signer_Claim and then Info.Signing_Time.Year = 2027
              and then Info.Signing_Time.Hour = 12, "signing time from signingTime");
      Assert (To_Wide_Wide_String (Info.Reason) = "Test", "reason");

      Info := Only (W, Store (With_CRL => True));
      Assert (Info.Revocation = Sig.Good, "not revoked by the CRL: " & Info.Revocation'Image);
      Info := Only (W);
      Assert (Info.Integrity = Sig.Intact and then Info.Trust = Sig.Unknown, "no anchors: trust unknown");
      Info := Only (W, Store (Make.Other_Root));
      Assert (Info.Trust = Sig.Not_Trusted and then Length (Info.Trust_Detail) > 0, "another root: not trusted");
   end Approval;

   --  A trusted path with no revocation data lists where its certificates say
   --  the data is; once a CRL covers it, there is nothing left to fetch.
   procedure Sources (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use type Sig.Revocation_Source_Kind;
      use type Pdflib.Byte;
      W    : constant Writer.Writer := Signed;
      Info : Sig.Signature_Info := Only (W, Store);
   begin
      Assert (Info.Revocation = Sig.Unknown and then Natural (Info.Revocation_Sources.Length) = 2,
              "two sources:" & Info.Revocation_Sources.Length'Image);
      declare
         OCSP : constant Sig.Revocation_Source := Info.Revocation_Sources (1);
         CRL  : constant Sig.Revocation_Source := Info.Revocation_Sources (2);
      begin
         Assert (OCSP.Kind = Sig.OCSP_Source
                 and then Ada.Strings.Unbounded.To_String (OCSP.URL) = "http://ocsp.example/"
                 and then not OCSP.Request.Is_Empty and then OCSP.Request.Element'Length > 20
                 and then OCSP.Request.Element (OCSP.Request.Element'First) = 16#30#,
                 "the OCSP responder, with a request");
         Assert (CRL.Kind = Sig.CRL_Source
                 and then Ada.Strings.Unbounded.To_String (CRL.URL) = "http://crl.example/root.crl"
                 and then CRL.Request.Is_Empty, "the CRL location");
      end;
      Info := Only (W, Store (With_CRL => True));
      Assert (Info.Revocation = Sig.Good and then Info.Revocation_Sources.Is_Empty, "covered: nothing to fetch");
      Info := Only (W);
      Assert (Info.Trust = Sig.Unknown and then Info.Revocation_Sources.Is_Empty, "untrusted: nothing to fetch");
   end Sources;

   procedure Integrity (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      Assert (Only (Signed ((Wrong_Digest => True, others => <>))).Integrity = Sig.Altered, "wrong digest");
      Assert (Only (Signed ((Bad_Signature => True, others => <>))).Integrity = Sig.Invalid_Signature,
              "bad signature");
      Assert (Only (Signed ((Kind => Make.Unknown, others => <>))).Integrity = Sig.Unsupported, "unknown format");
      declare
         W : Writer.Writer := Signed;
      begin
         W.Patch ("(Hello)", "(Hellp)");
         Assert (Only (W).Integrity = Sig.Altered, "a changed byte in the signed range");
      end;
      declare
         W     : Writer.Writer := Signed;
         Text  : constant String := W.Text;
         First : constant Natural := Ada.Strings.Fixed.Index (Text, "/ByteRange [0 ");
      begin
         W.Patch (Text (First .. First + 13), "/ByteRange [1 ");
         Assert (Only (W).Integrity = Sig.Invalid_Byte_Range, "a range that does not start at 0");
      end;
   end Integrity;

   procedure Formats (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Info : Sig.Signature_Info;
   begin
      Info := Only (Signed ((Kind => Make.CAdES, others => <>)), Store);
      Assert (Info.Format = Sig.CAdES_Detached and then Info.Integrity = Sig.Intact and then Info.Trust = Sig.Trusted,
              "CAdES: " & Info.Integrity'Image);
      Info := Only (Signed ((Kind => Make.PKCS7_SHA1, others => <>)), Store);
      Assert (Info.Format = Sig.PKCS7_SHA1 and then Info.Integrity = Sig.Intact, "adbe.pkcs7.sha1: "
              & Info.Integrity'Image);
      Assert (Info.Weak and then Info.Digest = Sig.SHA1, "adbe.pkcs7.sha1 is weak");
      Info := Only (Signed ((Kind => Make.Document_Timestamp, others => <>)), Store);
      Assert (Info.Kind = Sig.Document_Timestamp and then Info.Format = Sig.RFC3161_Timestamp, "document time stamp");
      Assert (Info.Integrity = Sig.Intact and then Info.Trust = Sig.Trusted, "stamp verifies: "
              & Info.Integrity'Image & " " & Info.Trust'Image & " " & UTF8 (To_Wide_Wide_String (Info.Trust_Detail)));
      Assert (Info.Time_Of = Sig.Timestamp and then Info.Signing_Time.Minute = 5, "the stamp's time");
      Assert (To_Wide_Wide_String (Info.Signer) = "Pdflib Test Time Stamping Authority", "the authority signs");

      Info := Only (Signed ((Key => Make.RSA_Signer, others => <>)), Store);
      Assert (Info.Integrity = Sig.Intact and then Info.Digest = Sig.SHA256 and then Info.Trust = Sig.Trusted,
              "RSA PKCS #1 v1.5: " & Info.Integrity'Image & " " & Info.Trust'Image);
      Info := Only (Signed ((Key => Make.RSA_Signer, Bad_Signature => True, others => <>)), Store);
      Assert (Info.Integrity = Sig.Invalid_Signature, "RSA, bad signature: " & Info.Integrity'Image);
      Info := Only (Signed ((Kind => Make.X509_RSA_SHA1, Key => Make.RSA_Signer, others => <>)), Store);
      Assert (Info.Format = Sig.X509_RSA_SHA1 and then Info.Integrity = Sig.Intact, "adbe.x509.rsa_sha1: "
              & Info.Integrity'Image);
      Assert (Info.Weak and then Info.Digest = Sig.SHA1 and then Info.Trust = Sig.Trusted, "legacy, weak, trusted");
      Assert (To_Wide_Wide_String (Info.Signer) = "Pdflib Test RSA Signer", "the /Cert signer");
      declare
         W : Writer.Writer := Signed ((Kind => Make.X509_RSA_SHA1, Key => Make.RSA_Signer, others => <>));
      begin
         W.Patch ("(Hello)", "(Hellp)");
         Assert (Only (W).Integrity = Sig.Invalid_Signature, "adbe.x509.rsa_sha1 over altered bytes");
      end;
   end Formats;

   procedure Timestamps (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Info : constant Sig.Signature_Info := Only (Signed ((Timestamp => True, others => <>)), Store);
   begin
      Assert (Info.Integrity = Sig.Intact, "signature: " & Info.Integrity'Image);
      Assert (Info.Has_Timestamp and then Info.Timestamp_Integrity = Sig.Intact, "time stamp: "
              & Info.Timestamp_Integrity'Image);
      Assert (Info.Timestamp_Trust = Sig.Trusted, "authority trusted");
      Assert (Info.Time_Of = Sig.Timestamp and then Info.Signing_Time.Minute = 5, "time from the stamp");
      Assert (Info.Validation_Time.Minute = 5, "judged at the stamp's time");
   end Timestamps;

   procedure Revocation (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Info : Sig.Signature_Info;
   begin
      Info := Only (Signed ((Key => Make.Revoked, others => <>)), Store (With_CRL => True));
      Assert (Info.Integrity = Sig.Intact and then Info.Trust = Sig.Trusted, "revoked signer signs validly");
      Assert (Info.Revocation = Sig.Revoked, "revoked by the store's CRL: " & Info.Revocation'Image);
      Info := Only (Signed ((Key => Make.Revoked, Archive_CRL => True, others => <>)), Store);
      Assert (Info.Revocation = Sig.Revoked, "revoked by the signature's archived CRL: " & Info.Revocation'Image);
      Info := Only (Signed ((Key => Make.Revoked, Archive_CRL => True, others => <>)), Store,
                    (Use_Document_Revocation => False, others => <>));
      Assert (Info.Revocation = Sig.Unknown, "document data ignored: " & Info.Revocation'Image);
      Info := Only (Signed ((Archive_CRL => True, others => <>)), Store);
      Assert (Info.Revocation = Sig.Good, "archived CRL, not revoked: " & Info.Revocation'Image);
   end Revocation;

   --  A signed document followed by an update holding Objects.
   function Updated (Settings : Make.Options; Change : not null access procedure (W : in out Writer.Writer))
     return Sig.Signature_Info
   is
      W : Writer.Writer := Signed (Settings);
   begin
      Change (W);
      declare
         List : constant Sig.Signature_List := Check (W, Store);
      begin
         return List.Element (1);
      end;
   end Updated;

   procedure Fill_Name (W : in out Writer.Writer) is
   begin
      W.Object (6, Make.Name_Field ("Bob"));
      Make.Finish_Update (W, 11);
   end Fill_Name;

   procedure Sign_Second (W : in out Writer.Writer) is
   begin
      Make.Sign (W, 9, 11);
   end Sign_Second;

   procedure Stamp (W : in out Writer.Writer) is
   begin
      Make.Sign (W, 9, 11, (Kind => Make.Document_Timestamp, others => <>));
   end Stamp;

   procedure Add_Note (W : in out Writer.Writer) is
   begin
      W.Object (11, "<< /Type /Annot /Subtype /Text /Rect [150 150 170 170] /Contents (Note) >>");
      W.Object (3, Make.Page ("5 0 R 6 0 R 9 0 R 11 0 R"));
      Make.Finish_Update (W, 12);
   end Add_Note;

   procedure Change_Content (W : in out Writer.Writer) is
   begin
      W.Stream (7, "", "BT /F1 12 Tf 10 100 Td (Changed) Tj ET");
      Make.Finish_Update (W, 11);
   end Change_Content;

   procedure Add_Store (W : in out Writer.Writer) is
   begin
      W.Stream (11, "", "certificate bytes");
      W.Object (12, "<< /Certs [11 0 R] >>");
      W.Object (1, Make.Catalog (" /Perms << /DocMDP 10 0 R >> /DSS 12 0 R"));
      Make.Finish_Update (W, 13);
   end Add_Store;

   --  As Fill_Name, with a key repeated in the changed object.
   procedure Fill_Name_Twice (W : in out Writer.Writer) is
      Field : constant String := Make.Name_Field ("Bob");
   begin
      W.Object (6, "<< /V (Eve)" & Field (Field'First + 2 .. Field'Last));
      Make.Finish_Update (W, 11);
   end Fill_Name_Twice;

   procedure Repeated_Keys (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Info : Sig.Signature_Info;
   begin
      Info := Updated ((others => <>), Fill_Name_Twice'Access);
      Assert (Info.Integrity = Sig.Intact, "the signed revision is intact");
      Assert (Info.Modifications = Sig.Not_Checked, "not called permitted: " & Info.Modifications'Image);
      Info := Updated ((Certify => 1, others => <>), Fill_Name_Twice'Access);
      Assert (Info.Modifications in Sig.Not_Permitted | Sig.Not_Checked,
              "P 1: never permitted: " & Info.Modifications'Image);
   end Repeated_Keys;

   procedure Changes (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Info : Sig.Signature_Info;
   begin
      Info := Updated ((others => <>), Fill_Name'Access);
      Assert (Info.Integrity = Sig.Intact and then Info.Coverage = Sig.Earlier_Revision, "earlier revision");
      Assert (Info.Later_Revisions = 1, "one later revision:" & Info.Later_Revisions'Image);
      Assert (Info.Modifications = Sig.Permitted and then Info.Changes (Sig.Form_Filled),
              "approval: form filling permitted: " & Info.Modifications'Image);

      Info := Updated ((Certify => 1, others => <>), Fill_Name'Access);
      Assert (Info.Kind = Sig.Certification and then Info.Permission = 1, "certification P 1");
      Assert (Info.Modifications = Sig.Not_Permitted, "P 1 forbids form filling");
      Info := Updated ((Certify => 2, others => <>), Fill_Name'Access);
      Assert (Info.Modifications = Sig.Permitted, "P 2 permits form filling: " & Info.Modifications'Image);

      Info := Updated ((Certify => 2, others => <>), Sign_Second'Access);
      Assert (Info.Modifications = Sig.Permitted and then Info.Changes (Sig.Signature_Added),
              "P 2 permits signing: " & Info.Modifications'Image);
      Info := Updated ((Certify => 1, others => <>), Sign_Second'Access);
      Assert (Info.Modifications = Sig.Not_Permitted, "P 1 forbids signing");
      Info := Updated ((Certify => 1, others => <>), Stamp'Access);
      Assert (Info.Modifications = Sig.Permitted and then Info.Changes (Sig.Timestamp_Added),
              "P 1 permits document time stamps: " & Info.Modifications'Image);
      Info := Updated ((Certify => 1, others => <>), Add_Store'Access);
      Assert (Info.Modifications = Sig.Permitted and then Info.Changes (Sig.Security_Data_Added),
              "P 1 permits /DSS: " & Info.Modifications'Image);

      Info := Updated ((Certify => 2, others => <>), Add_Note'Access);
      Assert (Info.Changes (Sig.Annotations_Changed) and then Info.Modifications = Sig.Not_Permitted,
              "P 2 forbids annotations: " & Info.Modifications'Image);
      Info := Updated ((others => <>), Add_Note'Access);
      Assert (Info.Modifications = Sig.Permitted, "approval permits annotations: " & Info.Modifications'Image);

      Info := Updated ((others => <>), Change_Content'Access);
      Assert (Info.Changes (Sig.Other_Changes) and then Info.Modifications = Sig.Not_Permitted, "page content");

      Info := Updated ((Lock_All => True, others => <>), Fill_Name'Access);
      Assert (Info.Changes (Sig.Locked_Field_Changed) and then Info.Modifications = Sig.Not_Permitted,
              "FieldMDP All locks the text field");

      declare
         W    : Writer.Writer := Signed ((Certify => 2, others => <>));
         List : Sig.Signature_List;
      begin
         Make.Sign (W, 9, 11);
         List := Check (W, Store);
         Assert (List.Length = 2, "two signatures");
         Assert (List.Element (2).Kind = Sig.Approval and then List.Element (2).Coverage = Sig.Whole_Document
                 and then List.Element (2).Permission = 2, "the second covers all, under P 2");
      end;
   end Changes;

   procedure Malformed (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      Assert (Only (Signed ((Junk_Value => True, others => <>))).Integrity = Sig.Malformed, "not a SignedData");
      Assert (Only (Signed ((Kind => Make.Document_Timestamp, Junk_Value => True, others => <>))).Integrity
              = Sig.Malformed, "not a time-stamp token");
      declare
         W    : Writer.Writer := Signed;
         Text : constant String := W.Text;
         At_Contents : constant Natural := Ada.Strings.Fixed.Index (Text, "/Contents <") + 11;
      begin
         W.Patch ("/Contents <" & Text (At_Contents .. At_Contents + 3),
                  "/Contents <zz" & Text (At_Contents + 2 .. At_Contents + 3));
         Assert (Only (W).Integrity = Sig.Malformed, "a /Contents that is not hexadecimal: the value does not parse");
      end;
      declare
         W : Writer.Writer := Signed;
      begin
         W.Patch ("/ByteRange [", "/ByteRangX [");
         Assert (Only (W).Integrity = Sig.Invalid_Byte_Range, "no /ByteRange");
      end;
      declare
         W : Writer.Writer := Signed;
      begin
         W.Object (6, "<< /T (Loop) /Kids [6 0 R 5 0 R] >>");
         Make.Finish_Update (W, 11);
         Assert (Check (W).Length = 1, "a cycle in the field tree is walked once");
      end;
   end Malformed;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Unsigned'Access, "D40-01 an unsigned field is not a signature");
      Register_Routine (T, Approval'Access, "D40-02 approval signature: integrity, coverage, trust, names, time");
      Register_Routine (T, Integrity'Access, "D40-03 altered bytes, wrong digest, bad signature, bad byte range");
      Register_Routine (T, Formats'Access,
                        "D40-04 CAdES, RSA, adbe.pkcs7.sha1, adbe.x509.rsa_sha1, document time stamps");
      Register_Routine (T, Timestamps'Access, "D40-05 a signature time stamp gives the signing time");
      Register_Routine (T, Revocation'Access, "D40-06 offline revocation from the store and the document");
      Register_Routine (T, Changes'Access, "D40-07 changes after signing against DocMDP and FieldMDP");
      Register_Routine (T, Repeated_Keys'Access, "D67-02 a change that repeats a key is never permitted");
      Register_Routine (T, Malformed'Access, "D40-08 malformed values, missing ranges and field cycles");
      Register_Routine (T, Sources'Access, "D51-01 revocation sources of a trusted path without revocation data");
   end Register_Tests;

end Pdflib.Testing.Test_Signatures;
