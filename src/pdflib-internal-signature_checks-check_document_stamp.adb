separate (Pdflib.Internal.Signature_Checks)
procedure Check_Document_Stamp
  (Op       : in out Pdflib.Internal.Budgets.Operation;
   Source   : in out Pdflib.Internal.Sources.Source;
   Ranges   : Range_Pair;
   Contents : Byte_Array;
   Work     : in out Context;
   Info     : in out Signature_Info;
   Result   : out Status)
is
   Status : Errors.Decode_Status;
   Token  : constant TS.Token := TS.Decode (To_Octets (Contents), Value_Limits, Status, Allow_Padding => True);
   Digest : Blob_Vectors.Vector;
begin
   Result := Success;
   Info.Kind := Document_Timestamp;
   if Status /= Errors.Ok then
      Info.Integrity := Malformed;
      return;
   end if;
   Info.Digest := Kind_Of (TS.Imprint_Algorithm (Token));
   Info.Weak := TS.Imprint_Algorithm (Token) = CMS.SHA1;
   if TS.Imprint_Algorithm (Token) = CMS.Unknown_Digest then
      Info.Integrity := Unsupported;
      return;
   end if;
   Hash_Ranges (Op, Source, Ranges, TS.Imprint_Algorithm (Token), Digest, Result);
   if Result /= Success then
      return;
   end if;
   Info.Integrity := Verify_Token (Token, To_Octets (Digest (1)), Work);
   Name_Signer (Work, Info);
   if Info.Integrity = Intact then
      Work.Signed_At := TS.Generation_Time (Token);
      Work.Stamped := True;
   end if;
end Check_Document_Stamp;
