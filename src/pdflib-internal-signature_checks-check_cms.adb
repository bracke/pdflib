separate (Pdflib.Internal.Signature_Checks)
procedure Check_CMS
  (Op       : in out Pdflib.Internal.Budgets.Operation;
   Source   : in out Pdflib.Internal.Sources.Source;
   Ranges   : Range_Pair;
   Contents : Byte_Array;
   Options  : Validation_Options;
   Work     : in out Context;
   Info     : in out Signature_Info;
   Result   : out Status)
is
   Status : Errors.Decode_Status;
   Signed : constant CMS.Signed_Data :=
     CMS.Decode (To_Octets (Contents), Value_Limits, Status, Allow_Padding => True);
   Kind   : constant CMS.Digest_Algorithm :=
     (if Status = Errors.Ok then CMS.Signer_Digest (Signed, 1) else CMS.Unknown_Digest);
   Digest : Blob_Vectors.Vector;
   Algorithm : constant Octets :=
     (if Status = Errors.Ok then CMS.Signer_Signature_Algorithm (Signed, 1) else [1 .. 0 => 0]);
   --  What the SignedData says about its signer, and the certificates
   --  and revocation data it carries.
   procedure Describe_Signer is
   begin
      Info.Digest := Kind_Of (Kind);
      Info.Weak := Info.Weak or else Kind = CMS.SHA1 or else Algorithm = OIDs.SHA1_With_RSA
        or else Algorithm = OIDs.ECDSA_With_SHA1;
      Add_Certificates (Signed, Work);
      if Options.Use_Document_Revocation then
         for Index in 1 .. CMS.CRL_Count (Signed) loop
            Keep (Work.CRLs, CMS.CRL_Bytes (Signed, Index));
         end loop;
         Read_Archive (CMS.Signed_Attribute (Signed, 1, OIDs.Adobe_Revocation_Info_Archival), Work.CRLs,
                       Work.Responses);
      end if;
      if CMS.Has_Signing_Time (Signed, 1) then
         Info.Signing_Time := To_Date (CMS.Signing_Time (Signed, 1));
         Info.Time_Of := Signer_Claim;
      end if;
      Find_Signer (Signed, Work);
      Name_Signer (Work, Info);
   end Describe_Signer;
begin
   Result := Success;
   if Status /= Errors.Ok then
      Info.Integrity := Malformed;
      return;
   end if;
   Describe_Signer;
   if Kind = CMS.Unknown_Digest then
      Info.Integrity := Unsupported;
      return;
   elsif Work.Leaf.Is_Empty then
      Info.Integrity := Malformed;
      return;
   end if;

   Hash_Ranges (Op, Source, Ranges, (if Info.Format = PKCS7_SHA1 then CMS.SHA1 else Kind), Digest, Result);
   if Result /= Success then
      return;
   end if;
   if Info.Format = PKCS7_SHA1 then
      --  The signed content is the SHA-1 digest of the byte ranges: that
      --  is the digest that binds the document.
      Info.Digest := SHA1;
      if not CMS.Has_Content (Signed) or else To_Bytes (CMS.Content (Signed)) /= Digest (1) then
         Info.Integrity := Altered;
         return;
      end if;
      Digest.Replace_Element (1, To_Bytes (CMS.Digest_Of (Kind, CMS.Content (Signed))));
   end if;
   Info.Integrity :=
     Map (CMS.Verify_Signer (Signed, 1, To_Octets (Digest (1)), Decode (Work.Leaf (1))));
   Check_Signature_Stamp (Signed, Options, Work, Info);
end Check_CMS;
