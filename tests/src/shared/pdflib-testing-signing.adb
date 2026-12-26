with Ada.Containers.Indefinite_Vectors;
with Ada.Streams;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with CryptoLib.ASN1;
with CryptoLib.ASN1.Errors;
with CryptoLib.Ed25519;
with CryptoLib.Errors;
with CryptoLib.Hashes;
with CryptoLib.Modexp;
with CryptoLib.RSA;
with CryptoLib.Random;
with CryptoLib.X509.Certificates;

package body Pdflib.Testing.Signing is

   use Ada.Strings.Unbounded;
   use type CryptoLib.Errors.Status;
   use type Ada.Streams.Stream_Element_Offset;

   subtype Octets is Ada.Streams.Stream_Element_Array;

   package String_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, String);

   --  The RSA test key (2048 bits), made once with CryptoLib.RSA.Generate_Keypair
   --  on 2026-12-25. Ed25519 keys are derived below from fixed labels.
   RSA_Modulus : constant String :=
     "d35f393b672d7d7e7b05e872b8c938336af5dbf38fb86bf82a639c547d1c611c496f3a1f5a9a9fa3859cce5230923bae" &
     "86319bcebc7fcb7fb54105e5f2d7d2b32bfd393ac545a4aea6e095790d0f3b8812f3a9043b358a330c373a7a9a4a2a46" &
     "b62a437f0d35e2848b8547b501100aa07bc1c10b5a4fa6709e0009ce799d218b94973f1ac885fd3d3997207c0a7b0b6f" &
     "dea693e47f9d835779861ee508b0ffaf5f8831b21bde2f88d3394716466cc058d47353bdb95c533b8fd1d50e0cf8f1da" &
     "5b0528f10f25a1862356727409eb3632a80dc7987b51f97a9cd9a1c76dfef6a41dade0bab322f7bca50965fee7d18942" &
     "2e4bbf479953c1c7698b3958adfe4005";
   RSA_Exponent : constant String :=
     "010001";
   RSA_Private : constant String :=
     "3c7006da50673671dad556a0aeeb8231598d1126345b042c425a9711a5705ee80aab4e103704ed4e815ed3b3b685a9a0" &
     "fe67e2e81b07e37511ab94f72a17c1fc4f40a9837f72a962f2fe565ef577fc8aacf894c44bf5c41d5289dc23c048228c" &
     "737be42ec8e5366eb5c2173dcf1efa1ae728007db18602ce42af3a1e9ab16e2c88eef8a70c4e5bf942f1c81a49bfd28b" &
     "f605d6143d76058465dc3e7fe042f1a2aaccd05d8f9730e7aff8c47a9ced0604cc6ce070adf446190f2597fe1c7ccf5a" &
     "7c1643cf35b6450c9c0e49d8055431597135e48801472487e68ce5f6f419cd0b8b96523caadc4d3c79308d464b122fdf" &
     "3674ea461e823e1343db41bb6c89f045";

   --  Object identifiers, content octets in hexadecimal.
   OID_Data            : constant String := "2a864886f70d010701";
   OID_Signed_Data     : constant String := "2a864886f70d010702";
   OID_Content_Type    : constant String := "2a864886f70d010903";
   OID_Message_Digest  : constant String := "2a864886f70d010904";
   OID_Signing_Time    : constant String := "2a864886f70d010905";
   OID_Signing_Cert_V2 : constant String := "2a864886f70d010910022f";
   OID_Timestamp_Token : constant String := "2a864886f70d010910020e";
   OID_TST_Info        : constant String := "2a864886f70d0109100104";
   OID_Revocation_Info : constant String := "2a864886f72f010108";
   OID_SHA256          : constant String := "608648016503040201";
   OID_SHA512          : constant String := "608648016503040203";
   OID_Ed25519         : constant String := "2b6570";
   OID_RSA_Encryption  : constant String := "2a864886f70d010101";
   OID_SHA256_With_RSA : constant String := "2a864886f70d01010b";
   OID_Common_Name     : constant String := "550403";
   OID_Key_Identifier  : constant String := "551d0e";
   OID_Key_Usage       : constant String := "551d0f";
   OID_Basic           : constant String := "551d13";
   OID_CRL_Number      : constant String := "551d14";
   OID_Authority_Key   : constant String := "551d23";
   OID_Extended_Usage  : constant String := "551d25";
   OID_Time_Stamping   : constant String := "2b06010505070308";
   OID_Policy          : constant String := "2a030401";
   OID_CRL_Points      : constant String := "551d1f";
   OID_Authority_Info  : constant String := "2b06010505070101";
   OID_OCSP            : constant String := "2b06010505073001";

   --  The claimed time of every signature, and the time of every time stamp.
   Signing_Time : constant String := "270115120000Z";
   Stamp_Time   : constant String := "20270115120500Z";

   Contents_Bytes    : constant := 6_000;
   Range_Placeholder : constant String := "[0 0000000000 0000000000 0000000000]";

   function Raw (Hex : String) return String is
      function Nibble (C : Character) return Natural is
        (if C in '0' .. '9' then Character'Pos (C) - Character'Pos ('0')
         else Character'Pos (C) - Character'Pos ('a') + 10);
      Result : String (1 .. Hex'Length / 2);
   begin
      for Index in Result'Range loop
         Result (Index) := Character'Val
           (16 * Nibble (Hex (Hex'First + 2 * Index - 2)) + Nibble (Hex (Hex'First + 2 * Index - 1)));
      end loop;
      return Result;
   end Raw;

   function To_Octets (Data : String) return Octets is
      Result : Octets (1 .. Data'Length);
   begin
      for Index in Data'Range loop
         Result (Ada.Streams.Stream_Element_Offset (Index - Data'First + 1)) := Character'Pos (Data (Index));
      end loop;
      return Result;
   end To_Octets;

   function To_Text (Data : Octets) return String is
      Result : String (1 .. Data'Length);
   begin
      for Index in Data'Range loop
         Result (Natural (Index - Data'First) + 1) := Character'Val (Data (Index));
      end loop;
      return Result;
   end To_Text;

   function To_Bytes (Data : String) return Byte_Array is ([for C of Data => Byte (Character'Pos (C))]);

   function Hex (Data : String) return String is
      Digits_Of : constant String := "0123456789abcdef";
      Result    : String (1 .. 2 * Data'Length);
   begin
      for Index in Data'Range loop
         declare
            V : constant Natural := Character'Pos (Data (Index));
            K : constant Positive := 2 * (Index - Data'First) + 1;
         begin
            Result (K) := Digits_Of (V / 16 + 1);
            Result (K + 1) := Digits_Of (V mod 16 + 1);
         end;
      end loop;
      return Result;
   end Hex;

   function SHA256 (Data : String) return String is (To_Text (Octets (CryptoLib.Hashes.SHA256 (To_Octets (Data)))));
   function SHA1 (Data : String) return String is (To_Text (Octets (CryptoLib.Hashes.SHA1 (To_Octets (Data)))));
   function SHA512 (Data : String) return String is (To_Text (Octets (CryptoLib.Hashes.SHA512 (To_Octets (Data)))));

   ---------------------------------------------------------------------------
   --  DER
   ---------------------------------------------------------------------------

   function Length_Of (Size : Natural) return String is
     (if Size < 128 then [1 => Character'Val (Size)]
      elsif Size < 256 then [Character'Val (16#81#), Character'Val (Size)]
      else [Character'Val (16#82#), Character'Val (Size / 256), Character'Val (Size mod 256)]);

   function TLV (Tag : Natural; Content : String) return String is
     (Character'Val (Tag) & Length_Of (Content'Length) & Content);

   function Seq (Content : String) return String is (TLV (16#30#, Content));
   function Set (Content : String) return String is (TLV (16#31#, Content));
   function Octet_String (Content : String) return String is (TLV (16#04#, Content));
   function OID (Hex_Content : String) return String is (TLV (16#06#, Raw (Hex_Content)));
   function Algorithm (Hex_Content : String) return String is (Seq (OID (Hex_Content)));
   function Small_Integer (Value : Natural) return String is (TLV (16#02#, [1 => Character'Val (Value)]));
   function Context (Number : Natural; Content : String) return String is (TLV (16#A0# + Number, Content));
   function Attribute (Hex_OID : String; Value : String) return String is (Seq (OID (Hex_OID) & Set (Value)));

   --  The attributes in SET OF order (selection sort over a joined list).
   function Sorted (Items : String_Vectors.Vector) return String is
      Work   : String_Vectors.Vector := Items;
      Result : Unbounded_String;
   begin
      while not Work.Is_Empty loop
         declare
            Least : Positive := 1;
         begin
            for Index in 2 .. Natural (Work.Length) loop
               if Work (Index) < Work (Least) then
                  Least := Index;
               end if;
            end loop;
            Append (Result, Work (Least));
            Work.Delete (Least);
         end;
      end loop;
      return To_String (Result);
   end Sorted;

   --  An Ed25519 key's seed and public key, derived from a fixed label.
   function Seed_Of (Key : Certificate_Name) return String is
     (SHA256 ("pdflib test key " & Certificate_Name'Image (Key)));

   function Public_Of (Key : Certificate_Name) return String is
      Public : Octets (1 .. 32);
      Status : constant CryptoLib.Errors.Status :=
        CryptoLib.Ed25519.Public_Key_From_Seed (To_Octets (Seed_Of (Key)), Public);
   begin
      pragma Assert (Status = CryptoLib.Errors.Ok);
      return To_Text (Public);
   end Public_Of;

   --  A signature by Key: Ed25519, or RSA PKCS #1 v1.5 with SHA-256 for
   --  RSA_Signer.
   function Sign_Bytes (Key : Certificate_Name; Message : String) return String is
   begin
      if Key = RSA_Signer then
         declare
            Rng       : CryptoLib.Random.Random_Source;
            Signature : Octets (1 .. 256);
            Status    : CryptoLib.Errors.Status;
         begin
            CryptoLib.Random.Initialize_Deterministic (Rng, To_Octets ("pdflib test blinding"));
            Status := CryptoLib.RSA.Sign_PKCS1_V1_5
              (To_Octets (Raw (RSA_Modulus)), To_Octets (Raw (RSA_Exponent)), To_Octets (Raw (RSA_Private)),
               CryptoLib.RSA.SHA256, To_Octets (Message), Rng, Signature);
            pragma Assert (Status = CryptoLib.Errors.Ok);
            return To_Text (Signature);
         end;
      end if;
      declare
         Signature : Octets (1 .. 64);
         Status    : constant CryptoLib.Errors.Status :=
           CryptoLib.Ed25519.Sign (To_Octets (Seed_Of (Key)), To_Octets (Public_Of (Key)), To_Octets (Message),
                                   Signature);
      begin
         pragma Assert (Status = CryptoLib.Errors.Ok);
         return To_Text (Signature);
      end;
   end Sign_Bytes;

   --  An RSA PKCS #1 v1.5 signature over a SHA-1 digest, as adbe.x509.rsa_sha1
   --  carries it: the encoded block raised to the private exponent.
   function RSA_SHA1_Signature (Digest : String) return String is
      Prefix : constant String := Raw ("3021300906052b0e03021a05000414");
      Block  : constant String :=
        Character'Val (0) & Character'Val (1) & [1 .. 256 - 3 - Prefix'Length - Digest'Length => Character'Val (255)]
        & Character'Val (0) & Prefix & Digest;
   begin
      return To_Text (CryptoLib.Modexp.Mod_Exp (To_Octets (Block), To_Octets (Raw (RSA_Private)),
                                                To_Octets (Raw (RSA_Modulus))));
   end RSA_SHA1_Signature;

   ---------------------------------------------------------------------------
   --  The test PKI: certificates valid 2026-01-01 to 2056-01-01, issued by
   --  Root (Other_Root issues itself), and Root's CRL
   ---------------------------------------------------------------------------

   function Common_Name (Name : Certificate_Name) return String is
     (case Name is
         when Root       => "Pdflib Test Root",
         when Other_Root => "Pdflib Test Other Root",
         when Signer     => "Pdflib Test Signer",
         when Revoked    => "Pdflib Test Revoked Signer",
         when Authority  => "Pdflib Test Time Stamping Authority",
         when RSA_Signer => "Pdflib Test RSA Signer");

   function Issuer_Of (Name : Certificate_Name) return Certificate_Name is
     (if Name = Other_Root then Other_Root else Root);

   function Distinguished (Name : Certificate_Name) return String is
     (Seq (Set (Seq (OID (OID_Common_Name) & TLV (16#0C#, Common_Name (Name))))));

   function Bit_String (Content : String) return String is (TLV (16#03#, Character'Val (0) & Content));

   function Unsigned_Integer (Value : String) return String is
     (TLV (16#02#, (if Character'Pos (Value (Value'First)) >= 128 then Character'Val (0) & Value else Value)));

   function Public_Key_Info (Name : Certificate_Name) return String is
     (if Name = RSA_Signer
      then Seq (Seq (OID (OID_RSA_Encryption) & TLV (16#05#, ""))
                & Bit_String (Seq (Unsigned_Integer (Raw (RSA_Modulus)) & Unsigned_Integer (Raw (RSA_Exponent)))))
      else Seq (Algorithm (OID_Ed25519) & Bit_String (Public_Of (Name))));

   function Key_Identifier (Name : Certificate_Name) return String is
     (SHA1 (if Name = RSA_Signer then Raw (RSA_Modulus) else Public_Of (Name)));

   function Extension (Hex_OID : String; Critical : Boolean; Value : String) return String is
     (Seq (OID (Hex_OID) & (if Critical then TLV (16#01#, [1 => Character'Val (255)]) else "")
           & Octet_String (Value)));

   function Extensions (Name : Certificate_Name) return String is
      Usage : constant String :=
        (case Name is
            when Root | Other_Root => Raw ("03020106"),   --  keyCertSign, cRLSign
            when Authority         => Raw ("03020780"),   --  digitalSignature
            when others            => Raw ("030206c0"));  --  digitalSignature, nonRepudiation
   begin
      return Seq
        (Extension (OID_Basic, True, Seq (if Name in Root | Other_Root then TLV (16#01#, [1 => Character'Val (255)])
                                          else ""))
         & Extension (OID_Key_Usage, True, Usage)
         & (if Name = Authority then Extension (OID_Extended_Usage, True, Seq (OID (OID_Time_Stamping))) else "")
         & Extension (OID_Key_Identifier, False, Octet_String (Key_Identifier (Name)))
         & (if Name in Root | Other_Root then ""
            else Extension (OID_Authority_Key, False, Seq (TLV (16#80#, Key_Identifier (Issuer_Of (Name))))))
         & (if Name /= Signer then ""
            else Extension (OID_Authority_Info, False,
                            Seq (Seq (OID (OID_OCSP) & TLV (16#86#, "http://ocsp.example/"))))
              & Extension (OID_CRL_Points, False,
                           Seq (Seq (Context (0, Context (0, TLV (16#86#, "http://crl.example/root.crl"))))))));
   end Extensions;

   function Signed_Object (Issuer : Certificate_Name; To_Be_Signed : String) return String is
     (Seq (To_Be_Signed & Algorithm (OID_Ed25519) & Bit_String (Sign_Bytes (Issuer, To_Be_Signed))));

   function Certificate_Text (Name : Certificate_Name) return String is
     (Signed_Object
        (Issuer_Of (Name),
         Seq (Context (0, Small_Integer (2)) & Small_Integer (Certificate_Name'Pos (Name) + 1)
              & Algorithm (OID_Ed25519) & Distinguished (Issuer_Of (Name))
              & Seq (TLV (16#17#, "260101000000Z") & TLV (16#18#, "20560101000000Z"))
              & Distinguished (Name) & Public_Key_Info (Name) & Context (3, Extensions (Name)))));

   function Certificate (Name : Certificate_Name) return Byte_Array is (To_Bytes (Certificate_Text (Name)));

   --  Root's CRL, issued 2026-06-01: Revoked is revoked from that day.
   function Revocation_Text return String is
     (Signed_Object
        (Root,
         Seq (Small_Integer (1) & Algorithm (OID_Ed25519) & Distinguished (Root)
              & TLV (16#17#, "260601000000Z") & TLV (16#18#, "20560101000000Z")
              & Seq (Seq (Small_Integer (Certificate_Name'Pos (Revoked) + 1) & TLV (16#17#, "260601000000Z")))
              & Context (0, Seq (Extension (OID_CRL_Number, False, Small_Integer (1))
                                 & Extension (OID_Authority_Key, False,
                                              Seq (TLV (16#80#, Key_Identifier (Root)))))))));

   function Revocation_List return Byte_Array is (To_Bytes (Revocation_Text));

   --  The issuer and serial number of a certificate.
   function Issuer_And_Serial (Name : Certificate_Name) return String is
      Status : CryptoLib.ASN1.Errors.Decode_Status;
      Item   : constant CryptoLib.X509.Certificates.Certificate :=
        CryptoLib.X509.Certificates.Decode_DER
          (To_Octets (Certificate_Text (Name)), CryptoLib.ASN1.Default_Limits, Status);
   begin
      return Seq (To_Text (CryptoLib.X509.Certificates.Issuer_Bytes (Item))
                  & TLV (16#02#, To_Text (CryptoLib.X509.Certificates.Serial_Number (Item))));
   end Issuer_And_Serial;

   --  The signed attributes, in SET OF order.
   function Signed_Attributes
     (Content_Type : String; Content_Digest : String; Extra_Signed : String; With_Time : Boolean) return String
   is
      Attributes : String_Vectors.Vector;
   begin
      Attributes.Append (Attribute (OID_Content_Type, OID (Content_Type)));
      Attributes.Append (Attribute (OID_Message_Digest, Octet_String (Content_Digest)));
      if With_Time then
         Attributes.Append (Attribute (OID_Signing_Time, TLV (16#17#, Signing_Time)));
      end if;
      if Extra_Signed /= "" then
         Attributes.Append (Extra_Signed);
      end if;
      return Sorted (Attributes);
   end Signed_Attributes;

   --  The signature over signed attributes, optionally with one bit flipped.
   function Signature_Of (Key : Certificate_Name; Attributes : String; Bad : Boolean) return String is
      Value : String := Sign_Bytes (Key, Set (Attributes));
   begin
      if Bad then
         Value (10) := Character'Val (Character'Pos (Value (10)) / 2 * 2 + (1 - Character'Pos (Value (10)) mod 2));
      end if;
      return Value;
   end Signature_Of;

   --  A ContentInfo holding a SignedData with one Ed25519 signer.
   function Signed_Data
     (Key            : Certificate_Name;
      Content_Type   : String;   --  hex OID
      Encapsulated   : String;   --  "" for detached content
      Digest_OID     : String;
      Content_Digest : String;
      Extra_Signed   : String := "";
      Unsigned       : String := "";
      Certificates   : String := "";
      With_Time      : Boolean := True;
      Bad_Signature  : Boolean := False) return String
   is
      Attributes  : constant String := Signed_Attributes (Content_Type, Content_Digest, Extra_Signed, With_Time);
      Signer_Info : constant String :=
        Seq (Small_Integer (1) & Issuer_And_Serial (Key) & Algorithm (Digest_OID)
             & Context (0, Attributes)
             & (if Key = RSA_Signer then Seq (OID (OID_SHA256_With_RSA) & TLV (16#05#, ""))
                else Algorithm (OID_Ed25519))
             & Octet_String (Signature_Of (Key, Attributes, Bad_Signature))
             & (if Unsigned = "" then "" else Context (1, Unsigned)));
      Content : constant String :=
        Seq (OID (Content_Type) & (if Encapsulated = "" then "" else Context (0, Octet_String (Encapsulated))));
   begin
      return Seq
        (OID (OID_Signed_Data)
         & Context (0, Seq (Small_Integer ((if Content_Type = OID_Data then 1 else 3))
                            & Set (Algorithm (Digest_OID)) & Content
                            & (if Certificates = "" then "" else Context (0, Certificates))
                            & Set (Signer_Info))));
   end Signed_Data;

   --  An RFC 3161 token from the authority over a SHA-256 imprint.
   function Timestamp_Token (Imprint : String) return String is
      Info : constant String :=
        Seq (Small_Integer (1) & OID (OID_Policy) & Seq (Algorithm (OID_SHA256) & Octet_String (Imprint))
             & Small_Integer (7) & TLV (16#18#, Stamp_Time));
   begin
      return Signed_Data
        (Key => Authority, Content_Type => OID_TST_Info, Encapsulated => Info, Digest_OID => OID_SHA512,
         Content_Digest => SHA512 (Info), Certificates => Certificate_Text (Authority), With_Time => False);
   end Timestamp_Token;

   ---------------------------------------------------------------------------
   --  Documents
   ---------------------------------------------------------------------------

   function Signature_Field (Number : Positive; Name : String; Value : Natural) return String is
     ("<< /FT /Sig /T (" & Name & ") /Type /Annot /Subtype /Widget /Rect ["
      & (if Number = 5 then "10 10 110 40" else "10 120 110 150") & "] /P 3 0 R /F 4"
      & (if Value = 0 then "" else " /V " & Writer.Img (Long_Long_Integer (Value)) & " 0 R") & " >>");

   function Name_Field (Value : String) return String is
     ("<< /FT /Tx /T (Name) /V (" & Value & ") /Type /Annot /Subtype /Widget /Rect [10 50 110 70] /P 3 0 R >>");

   function Catalog (Extra : String := "") return String is
     ("<< /Type /Catalog /Pages 2 0 R /AcroForm 4 0 R" & Extra & " >>");

   function Page (Annots : String := "5 0 R 6 0 R 9 0 R") return String is
     ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents 7 0 R /Resources << /Font << /F1 8 0 R >> >>"
      & " /Annots [" & Annots & "] >>");

   procedure Base (W : in out Writer.Writer) is
   begin
      W.Header ("1.7");
      W.Object (1, Catalog);
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, Page);
      W.Object (4, "<< /Fields [5 0 R 6 0 R 9 0 R] /SigFlags 3 >>");
      W.Object (5, Signature_Field (5, "Approval", 0));
      W.Object (6, Name_Field ("Alice"));
      W.Stream (7, "", "BT /F1 12 Tf 10 100 Td (Hello) Tj ET");
      W.Object (8, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>");
      W.Object (9, Signature_Field (9, "Second", 0));
      W.Classic_Xref ("<< /Size 10 /Root 1 0 R >>");
   end Base;

   procedure Finish_Update (W : in out Writer.Writer; Size : Positive) is
   begin
      W.Classic_Xref ("<< /Size " & Writer.Img (Long_Long_Integer (Size)) & " /Root 1 0 R /Prev "
                      & Writer.Img (Long_Long_Integer (W.Last_Xref)) & " >>");
   end Finish_Update;

   function Sub_Filter_Of (Kind : Format) return String is
     (case Kind is
         when Detached           => "adbe.pkcs7.detached",
         when CAdES              => "ETSI.CAdES.detached",
         when PKCS7_SHA1         => "adbe.pkcs7.sha1",
         when X509_RSA_SHA1      => "adbe.x509.rsa_sha1",
         when Document_Timestamp => "ETSI.RFC3161",
         when Unknown            => "Example.Unknown");

   --  The /Reference entries: DocMDP when certifying, FieldMDP All.
   function Transforms_Of (Settings : Options) return String is
     ((if Settings.Certify > 0 then
          "<< /Type /SigRef /TransformMethod /DocMDP /TransformParams << /Type /TransformParams /P "
          & Writer.Img (Long_Long_Integer (Settings.Certify)) & " /V /1.2 >> >>"
       else "")
      & (if Settings.Lock_All then
            "<< /Type /SigRef /TransformMethod /FieldMDP /TransformParams << /Type /TransformParams"
            & " /Action /All /V /1.2 >> >>"
         else ""));

   Placeholder : constant String := "<" & [1 .. 2 * Contents_Bytes => 'f'] & ">";

   --  The signature dictionary, with placeholders for /ByteRange and /Contents.
   function Signature_Dictionary (Settings : Options) return String is
      Transforms : constant String := Transforms_Of (Settings);
      Stamp      : constant Boolean := Settings.Kind = Document_Timestamp;
   begin
      return "<< /Type /" & (if Stamp then "DocTimeStamp" else "Sig")
        & " /Filter /Adobe.PPKLite /SubFilter /" & Sub_Filter_Of (Settings.Kind) & " /ByteRange " & Range_Placeholder
        & " /Contents " & Placeholder
        & (if Settings.Kind = X509_RSA_SHA1 then " /Cert <" & Hex (Certificate_Text (RSA_Signer)) & ">" else "")
        & (if Stamp then "" else " /M (D:20270115120000Z) /Reason (Test)")
        & (if Transforms = "" then "" else " /Reference [" & Transforms & "]") & " >>";
   end Signature_Dictionary;

   --  The signer's digest: SHA-256 with RSA, SHA-512 with Ed25519 (RFC 8419 3.1).
   function Uses_RSA (Settings : Options) return Boolean is (Settings.Key = RSA_Signer);

   function Hash (Settings : Options; Data : String) return String is
     (if Uses_RSA (Settings) then SHA256 (Data) else SHA512 (Data));

   function Hash_OID (Settings : Options) return String is
     (if Uses_RSA (Settings) then OID_SHA256 else OID_SHA512);

   --  The digest of the byte ranges each format signs.
   function Range_Digest (Settings : Options; Covered : String) return String is
     (if Settings.Kind = Document_Timestamp then SHA256 (Covered)
      elsif Settings.Kind in PKCS7_SHA1 | X509_RSA_SHA1 then SHA1 (Covered)
      elsif Settings.Wrong_Digest then Hash (Settings, Covered & "x")
      else Hash (Settings, Covered));

   --  The extra signed attributes: CAdES's signing certificate, and the
   --  archived CRL.
   function Extra_Attributes (Settings : Options) return String is
     ((if Settings.Kind = CAdES
       then Attribute (OID_Signing_Cert_V2, Seq (Seq (Seq (Octet_String (SHA256 (Certificate_Text (Settings.Key)))))))
       else "")
      & (if Settings.Archive_CRL
         then Attribute (OID_Revocation_Info, Seq (Context (0, Seq (Revocation_Text)))) else ""));

   function Chain_Of (Settings : Options) return String is
     (if Settings.Embed_Certificate then Certificate_Text (Settings.Key) else "");

   --  What messageDigest holds: the digest of the byte ranges, or for
   --  adbe.pkcs7.sha1 of the encapsulated SHA-1 digest.
   function Signed_Digest_Of (Settings : Options; Digest : String) return String is
     (if Settings.Kind = PKCS7_SHA1 then Hash (Settings, Digest) else Digest);

   --  The /Contents value, with Unsigned as unsigned attributes.
   function Make_Value (Settings : Options; Digest, Unsigned : String) return String is
     (case Settings.Kind is
         when Document_Timestamp => Timestamp_Token (Digest),
         when X509_RSA_SHA1      => Octet_String (RSA_SHA1_Signature (Digest)),
         when PKCS7_SHA1         =>
            Signed_Data (Settings.Key, OID_Data, Digest, Hash_OID (Settings), Signed_Digest_Of (Settings, Digest),
                         Extra_Attributes (Settings), Unsigned, Chain_Of (Settings),
                         Bad_Signature => Settings.Bad_Signature),
         when others             =>
            Signed_Data (Settings.Key, OID_Data, "", Hash_OID (Settings), Signed_Digest_Of (Settings, Digest),
                         Extra_Attributes (Settings), Unsigned, Chain_Of (Settings),
                         Bad_Signature => Settings.Bad_Signature));

   --  The signature time stamp over the (deterministic) signature value,
   --  as an unsigned attribute.
   function Stamp_Attribute (Settings : Options; Digest : String) return String is
     (Attribute
        (OID_Timestamp_Token,
         Timestamp_Token
           (SHA256 (Signature_Of
              (Settings.Key,
               Signed_Attributes (OID_Data, Signed_Digest_Of (Settings, Digest), Extra_Attributes (Settings), True),
               Settings.Bad_Signature)))));

   function Pad_Contents (DER : String) return String is
      Text : constant String := Hex (DER);
   begin
      pragma Assert (Text'Length <= 2 * Contents_Bytes);
      return "<" & Text & [1 .. 2 * Contents_Bytes - Text'Length => '0'] & ">";
   end Pad_Contents;

   --  The /Contents value Settings ask for.
   function Contents_Of (Settings : Options; Digest : String) return String is
     (if Settings.Timestamp and then Settings.Kind not in Document_Timestamp | X509_RSA_SHA1
      then Pad_Contents (Make_Value (Settings, Digest, Stamp_Attribute (Settings, Digest)))
      elsif Settings.Junk_Value then Pad_Contents (Raw ("3003020101"))
      else Pad_Contents (Make_Value (Settings, Digest, "")));

   procedure Sign
     (W : in out Writer.Writer; Field : Positive; Value : Positive; Settings : Options := (others => <>))
   is
   begin
      W.Object (Value, Signature_Dictionary (Settings));
      W.Object (Field, Signature_Field (Field, (if Field = 5 then "Approval" else "Second"), Value));
      if Settings.Certify > 0 then
         W.Object (1, Catalog (" /Perms << /DocMDP " & Writer.Img (Long_Long_Integer (Value)) & " 0 R >>"));
      end if;
      Finish_Update (W, Positive'Max (10, Value + 1));

      declare
         Text   : constant String := W.Text;
         Gap    : constant Natural := Ada.Strings.Fixed.Index (Text, Placeholder) - 1;   --  offset of '<'
         After  : constant Natural := Gap + Placeholder'Length;
         Ranges : constant String :=
           "[0 " & Writer.Pad (Gap) & " " & Writer.Pad (After) & " " & Writer.Pad (Text'Length - After) & "]";
      begin
         W.Patch (Range_Placeholder, Ranges);
         declare
            Signed_Text : constant String := W.Text;
            Covered     : constant String := Signed_Text (1 .. Gap) & Signed_Text (After + 1 .. Signed_Text'Last);
         begin
            W.Patch (Placeholder, Contents_Of (Settings, Range_Digest (Settings, Covered)));
         end;
      end;
   end Sign;

end Pdflib.Testing.Signing;
