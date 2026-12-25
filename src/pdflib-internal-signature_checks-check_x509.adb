separate (Pdflib.Internal.Signature_Checks)
procedure Check_X509
  (Op        : in out Pdflib.Internal.Budgets.Operation;
   Source    : in out Pdflib.Internal.Sources.Source;
   Signature : Objects.Object;
   Ranges    : Range_Pair;
   Contents  : Byte_Array;
   Work      : in out Context;
   Info      : in out Signature_Info;
   Result    : out Status)
is
   Certs  : constant Objects.Object := Objects.Get (Signature, "Cert");
   Value  : constant Octets := To_Octets (Contents);
   Cursor : Offset := Value'First;
   Item   : CryptoLib.ASN1.Element;
   Status : Errors.Decode_Status;
   Digest : Blob_Vectors.Vector;

   --  /Cert: the signer's certificate, or an array whose first string is
   --  the signer's and whose others may build its path.
   procedure Read_Certificates is
   begin
      if Objects.Kind (Certs) = Objects.String_Object then
         Work.Leaf.Append (Objects.Bytes (Certs));
      elsif Objects.Kind (Certs) = Objects.Array_Object then
         for Index in 1 .. Objects.Length (Certs) loop
            if Objects.Kind (Objects.Element (Certs, Index)) /= Objects.String_Object then
               null;
            elsif Work.Leaf.Is_Empty then
               Work.Leaf.Append (Objects.Bytes (Objects.Element (Certs, Index)));
            else
               Keep (Work.Pool.Items, To_Octets (Objects.Bytes (Objects.Element (Certs, Index))));
            end if;
         end loop;
      end if;
   end Read_Certificates;

   function Integrity_Of (Outcome : CryptoLib.X509.Signatures.Verification_Result) return Integrity_Result is
     (case Outcome is
         when CryptoLib.X509.Signatures.Valid => Intact,
         when CryptoLib.X509.Signatures.Invalid_Signature | CryptoLib.X509.Signatures.Algorithm_Mismatch =>
           Invalid_Signature,
         when CryptoLib.X509.Signatures.Unsupported_Algorithm => Unsupported,
         when others => Malformed);
begin
   Result := Success;
   Info.Digest := SHA1;
   Info.Weak := True;
   Read_Certificates;
   if Value'Length > 0 then
      DER.Read_Octet_String (Value, Cursor, Value'Last, 0, Value_Limits, Item, Status);
   else
      Status := Errors.Truncated_Input;
   end if;
   if Work.Leaf.Is_Empty or else Status /= Errors.Ok or else not X509C.Is_Present (Decode (Work.Leaf (1))) then
      Info.Integrity := Malformed;
      return;
   end if;
   Name_Signer (Work, Info);
   Hash_Ranges (Op, Source, Ranges, CMS.SHA1, Digest, Result);
   if Result /= Success then
      return;
   end if;
   declare
      Leaf : constant Certificate := Decode (Work.Leaf (1));
      Outcome : constant CryptoLib.X509.Signatures.Verification_Result :=
        CryptoLib.X509.Signatures.Verify_Digest_With_Key
          (To_Octets (Digest (1)), CryptoLib.RSA.SHA1_Digest, Value (Item.First .. Item.Last),
           X509C.Public_Key_Algorithm_Of (Leaf), X509C.Public_Key (Leaf));
   begin
      Info.Integrity := Integrity_Of (Outcome);
   end;
end Check_X509;
