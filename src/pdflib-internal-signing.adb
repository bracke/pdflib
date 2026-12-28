with Ada.Streams;
with CryptoLib.ASN1;
with CryptoLib.ECDSA;
with CryptoLib.Ed25519;
with CryptoLib.Errors;
with CryptoLib.PKCS12;
with CryptoLib.RSA;
with CryptoLib.Random;
with CryptoLib.X509;
with CryptoLib.X509.Certificates;

package body Pdflib.Internal.Signing is

   use Ada.Strings.Unbounded;
   use type Ada.Streams.Stream_Element_Offset;
   use type CryptoLib.Errors.Status;
   use type CryptoLib.PKCS12.Open_Status;
   use type CryptoLib.X509.Public_Key_Algorithm;

   subtype Octets is Ada.Streams.Stream_Element_Array;

   --  Object identifiers, their content octets in hexadecimal.
   OID_Data            : constant String := "2a864886f70d010701";
   OID_Signed_Data     : constant String := "2a864886f70d010702";
   OID_Content_Type    : constant String := "2a864886f70d010903";
   OID_Message_Digest  : constant String := "2a864886f70d010904";
   OID_Signing_Time    : constant String := "2a864886f70d010905";
   OID_Signing_Cert_V2 : constant String := "2a864886f70d010910022f";
   OID_SHA256          : constant String := "608648016503040201";
   OID_SHA384          : constant String := "608648016503040202";
   OID_SHA512          : constant String := "608648016503040203";
   OID_RSA_Encryption  : constant String := "2a864886f70d010101";
   OID_ECDSA_SHA256    : constant String := "2a8648ce3d040302";
   OID_ECDSA_SHA384    : constant String := "2a8648ce3d040303";
   OID_ECDSA_SHA512    : constant String := "2a8648ce3d040304";
   OID_Ed25519         : constant String := "2b6570";

   function Raw (Hex : String) return String is
      function Nibble (C : Character) return Natural is
        (if C in '0' .. '9' then Character'Pos (C) - Character'Pos ('0')
         else Character'Pos (C) - Character'Pos ('a') + 10);
      Text : String (1 .. Hex'Length / 2);
   begin
      for I in Text'Range loop
         Text (I) := Character'Val (16 * Nibble (Hex (Hex'First + 2 * I - 2)) + Nibble (Hex (Hex'First + 2 * I - 1)));
      end loop;
      return Text;
   end Raw;

   --  Data's bytes, indexed from 1.
   function To_Octets (Data : String) return Octets is
     (Octets'[for I in 1 .. Ada.Streams.Stream_Element_Offset (Data'Length) =>
                Ada.Streams.Stream_Element (Character'Pos (Data (Data'First + Natural (I) - 1)))]);

   function To_Text (Data : Octets) return String is
      Text : String (1 .. Data'Length);
   begin
      for I in Data'Range loop
         Text (Natural (I - Data'First) + 1) := Character'Val (Data (I));
      end loop;
      return Text;
   end To_Text;

   --  Overwrites Item's characters before it is let go.
   procedure Scrub (Item : in out Unbounded_String) is
   begin
      for I in 1 .. Length (Item) loop
         Replace_Element (Item, I, ASCII.NUL);
      end loop;
      Item := Null_Unbounded_String;
   end Scrub;

   --  A DER value: Tag, the length of Content, then Content.
   function TLV (Tag : Natural; Content : String) return String is
      Size : constant Natural := Content'Length;
      function Length_Of return String is
        (if Size < 128 then [1 => Character'Val (Size)]
         elsif Size < 256 then [Character'Val (16#81#), Character'Val (Size)]
         elsif Size < 65_536 then [Character'Val (16#82#), Character'Val (Size / 256), Character'Val (Size mod 256)]
         else [Character'Val (16#83#), Character'Val (Size / 65_536), Character'Val (Size / 256 mod 256),
               Character'Val (Size mod 256)]);
   begin
      return Character'Val (Tag) & Length_Of & Content;
   end TLV;

   function Sequence (Content : String) return String is (TLV (16#30#, Content));
   function Set (Content : String) return String is (TLV (16#31#, Content));
   function OID (Hex : String) return String is (TLV (16#06#, Raw (Hex)));
   function Octet_String (Content : String) return String is (TLV (16#04#, Content));

   --  A DER INTEGER of the big-endian magnitude Value.
   function Integer_Of (Value : String) return String is
      First : Positive := Value'First;
   begin
      while First < Value'Last and then Value (First) = ASCII.NUL loop
         First := First + 1;
      end loop;
      return TLV (16#02#, (if Character'Pos (Value (First)) >= 128 then [1 => ASCII.NUL] else "")
                          & Value (First .. Value'Last));
   end Integer_Of;

   --  Value without leading zero bytes.
   function Magnitude (Value : String) return String is
      First : Positive := Value'First;
   begin
      while First < Value'Last and then Value (First) = ASCII.NUL loop
         First := First + 1;
      end loop;
      return Value (First .. Value'Last);
   end Magnitude;

   --  Whether Left sorts before Right as DER orders the members of a SET OF.
   function Before (Left, Right : String) return Boolean is
   begin
      for I in 0 .. Natural'Min (Left'Length, Right'Length) - 1 loop
         if Left (Left'First + I) /= Right (Right'First + I) then
            return Left (Left'First + I) < Right (Right'First + I);
         end if;
      end loop;
      return Left'Length < Right'Length;
   end Before;

   function Digest_OID (Kind : Digest_Kind) return String is
     (case Kind is when SHA256 => OID_SHA256, when SHA384 => OID_SHA384, when SHA512 => OID_SHA512);

   function Hash (Kind : Digest_Kind; Data : String) return String is
     (case Kind is
         when SHA256 => To_Text (Octets (CryptoLib.Hashes.SHA256 (To_Octets (Data)))),
         when SHA384 => To_Text (Octets (CryptoLib.Hashes.SHA384 (To_Octets (Data)))),
         when SHA512 => To_Text (Octets (CryptoLib.Hashes.SHA512 (To_Octets (Data)))));

   procedure Start (Item : out Hasher; Kind : Digest_Kind) is
   begin
      Item.Kind := Kind;
      case Kind is
         when SHA256 => CryptoLib.Hashes.Initialize_SHA256 (Item.S256);
         when SHA384 => CryptoLib.Hashes.Initialize_SHA384 (Item.S384);
         when SHA512 => CryptoLib.Hashes.Initialize_SHA512 (Item.S512);
      end case;
   end Start;

   procedure Add (Item : in out Hasher; Data : Byte_Array) is
      Bytes : constant Octets :=
        [for I in 1 .. Ada.Streams.Stream_Element_Offset (Data'Length) =>
           Ada.Streams.Stream_Element (Data (Data'First + Natural (I) - 1))];
   begin
      case Item.Kind is
         when SHA256 => CryptoLib.Hashes.Update (Item.S256, Bytes);
         when SHA384 => CryptoLib.Hashes.Update (Item.S384, Bytes);
         when SHA512 => CryptoLib.Hashes.Update (Item.S512, Bytes);
      end case;
   end Add;

   function Digest (Item : in out Hasher) return String is
     (case Item.Kind is
         when SHA256 => To_Text (Octets (CryptoLib.Hashes.Finalize (Item.S256))),
         when SHA384 => To_Text (Octets (CryptoLib.Hashes.Finalize (Item.S384))),
         when SHA512 => To_Text (Octets (CryptoLib.Hashes.Finalize (Item.S512))));

   function Digest_Of (Item : Signer) return Digest_Kind is
     (case Item.Kind is when P384 => SHA384, when P521 | Ed25519 => SHA512, when others => SHA256);

   function Name (Item : Signer) return String is (To_String (Item.Common_Name));

   function Most_Bytes (Item : Signer) return Positive is (Length (Item.Certificates) + Length (Item.Leaf) + 4_096);

   overriding procedure Finalize (Item : in out Signer) is
   begin
      Clear (Item);
   end Finalize;

   procedure Clear (Item : in out Signer) is
   begin
      Scrub (Item.Secret);
      Scrub (Item.D);
      Scrub (Item.P);
      Scrub (Item.Q);
      Scrub (Item.DP);
      Scrub (Item.DQ);
      Scrub (Item.QInv);
      Item.Kind := None;
   end Clear;

   procedure Open (Item : in out Signer; Bundle, Password : String; Result : out Status) is
      Opened : CryptoLib.PKCS12.Bundle;
      Found  : CryptoLib.PKCS12.Open_Status;
      Algorithm : CryptoLib.X509.Public_Key_Algorithm;

      --  Whether Certificate's public key is the bundle's key.
      function Matches (Certificate : CryptoLib.X509.Certificates.Certificate) return Boolean is
         Key : constant String := To_Text (CryptoLib.X509.Certificates.Public_Key (Certificate));
      begin
         if CryptoLib.X509.Certificates.Public_Key_Algorithm_Of (Certificate) /= Algorithm then
            return False;
         end if;
         case Item.Kind is
            when RSA =>
               return Ada.Strings.Unbounded.Index (To_Unbounded_String (Key), Magnitude (To_String (Item.N))) > 0;
            when Ed25519 =>
               return Key = To_String (Item.Public);
            when P256 | P384 | P521 =>
               declare
                  Width : constant Positive := (case Item.Kind is when P256 => 32, when P384 => 48, when others => 66);
                  Point : Octets (1 .. Ada.Streams.Stream_Element_Offset (1 + 2 * Width));
               begin
                  return CryptoLib.ECDSA.Public_Key_Raw
                    ((case Item.Kind is when P256 => CryptoLib.ECDSA.Nistp256, when P384 => CryptoLib.ECDSA.Nistp384,
                      when others => CryptoLib.ECDSA.Nistp521),
                     To_Octets (To_String (Item.Secret)), Point) = CryptoLib.Errors.Ok
                    and then Key = To_Text (Point);
               end;
            when None =>
               return False;
         end case;
      end Matches;
   begin
      Clear (Item);
      Item.Leaf := Null_Unbounded_String;
      Item.Certificates := Null_Unbounded_String;
      Item.Common_Name := Null_Unbounded_String;
      CryptoLib.PKCS12.Open (To_Octets (Bundle), Password, CryptoLib.ASN1.Default_Limits, Opened, Found);
      if Found /= CryptoLib.PKCS12.Ok or else not CryptoLib.PKCS12.Has_Private_Key (Opened) then
         Result := Invalid_Argument;
         return;
      end if;
      Algorithm := CryptoLib.PKCS12.Key_Algorithm_Of (Opened);
      case Algorithm is
         when CryptoLib.X509.RSA =>
            Item.Kind := RSA;
            Item.N := To_Unbounded_String (To_Text (CryptoLib.PKCS12.RSA_Modulus (Opened)));
            Item.E := To_Unbounded_String (To_Text (CryptoLib.PKCS12.RSA_Exponent (Opened)));
            Item.D := To_Unbounded_String (To_Text (CryptoLib.PKCS12.RSA_Private_Exponent (Opened)));
            Item.P := To_Unbounded_String (To_Text (CryptoLib.PKCS12.RSA_Prime_P (Opened)));
            Item.Q := To_Unbounded_String (To_Text (CryptoLib.PKCS12.RSA_Prime_Q (Opened)));
            Item.DP := To_Unbounded_String (To_Text (CryptoLib.PKCS12.RSA_Exponent_P (Opened)));
            Item.DQ := To_Unbounded_String (To_Text (CryptoLib.PKCS12.RSA_Exponent_Q (Opened)));
            Item.QInv := To_Unbounded_String (To_Text (CryptoLib.PKCS12.RSA_Coefficient (Opened)));
         when CryptoLib.X509.ECDSA_P256 | CryptoLib.X509.ECDSA_P384 | CryptoLib.X509.ECDSA_P521 =>
            Item.Kind := (case Algorithm is when CryptoLib.X509.ECDSA_P256 => P256,
                          when CryptoLib.X509.ECDSA_P384 => P384, when others => P521);
            Item.Secret := To_Unbounded_String (To_Text (CryptoLib.PKCS12.Private_Value (Opened)));
         when CryptoLib.X509.Ed25519 =>
            Item.Kind := Ed25519;
            Item.Secret := To_Unbounded_String (To_Text (CryptoLib.PKCS12.Private_Value (Opened)));
            declare
               Public : Octets (1 .. 32);
            begin
               if Length (Item.Secret) /= 32
                 or else CryptoLib.Ed25519.Public_Key_From_Seed (To_Octets (To_String (Item.Secret)), Public)
                   /= CryptoLib.Errors.Ok
               then
                  Clear (Item);
                  Result := Invalid_Argument;
                  return;
               end if;
               Item.Public := To_Unbounded_String (To_Text (Public));
            end;
         when others =>
            CryptoLib.PKCS12.Wipe (Opened);
            Result := Unsupported_Feature;
            return;
      end case;
      for I in 1 .. CryptoLib.PKCS12.Certificate_Count (Opened) loop
         declare
            Data   : constant Octets := CryptoLib.PKCS12.Certificate_Bytes (Opened, I);
            Status : CryptoLib.X509.Certificates.Decode_Status;
            Certificate : constant CryptoLib.X509.Certificates.Certificate :=
              CryptoLib.X509.Certificates.Decode_DER (Data, CryptoLib.ASN1.Default_Limits, Status);
         begin
            if Length (Item.Leaf) = 0 and then CryptoLib.X509.Certificates.Is_Present (Certificate)
              and then Matches (Certificate)
            then
               Item.Leaf := To_Unbounded_String (To_Text (Data));
               Item.Common_Name :=
                 To_Unbounded_String (CryptoLib.X509.Certificates.Subject_Common_Name (Certificate));
            else
               Append (Item.Certificates, To_Text (Data));
            end if;
         end;
      end loop;
      CryptoLib.PKCS12.Wipe (Opened);
      if Length (Item.Leaf) = 0 then
         Clear (Item);
         Result := Invalid_Argument;
         return;
      end if;
      Result := Success;
   end Open;

   procedure Sign
     (Item      : Signer;
      Digest    : String;
      Time      : String;
      Signature : out Unbounded_String;
      Result    : out Status)
   is
      Kind : constant Digest_Kind := Digest_Of (Item);
      Leaf : constant String := To_String (Item.Leaf);
      Leaf_Status : CryptoLib.X509.Certificates.Decode_Status;
      Leaf_Item : constant CryptoLib.X509.Certificates.Certificate :=
        CryptoLib.X509.Certificates.Decode_DER (To_Octets (Leaf), CryptoLib.ASN1.Default_Limits, Leaf_Status);
      Year : constant Natural := Natural'Value (Time (Time'First .. Time'First + 3));
      When_Signed : constant String :=
        (if Year in 1950 .. 2049 then TLV (16#17#, Time (Time'First + 2 .. Time'Last) & "Z")
         else TLV (16#18#, Time & "Z"));
      function Attribute (Kind_OID, Value : String) return String is (Sequence (OID (Kind_OID) & Set (Value)));
      Attributes : array (1 .. 4) of Unbounded_String :=
        [To_Unbounded_String (Attribute (OID_Content_Type, OID (OID_Data))),
         To_Unbounded_String (Attribute (OID_Signing_Time, When_Signed)),
         To_Unbounded_String (Attribute (OID_Message_Digest, Octet_String (Digest))),
         To_Unbounded_String
           (Attribute (OID_Signing_Cert_V2,
                       Sequence (Sequence (Sequence (Octet_String (Hash (SHA256, Leaf)))))))];
      Signed : Unbounded_String;
      Value  : Unbounded_String;
      Code   : CryptoLib.Errors.Status := CryptoLib.Errors.Ok;
   begin
      Signature := Null_Unbounded_String;
      --  DER orders the attributes of the set by their encodings.
      for I in Attributes'Range loop
         for J in I + 1 .. Attributes'Last loop
            if Before (To_String (Attributes (J)), To_String (Attributes (I))) then
               declare
                  Kept : constant Unbounded_String := Attributes (I);
               begin
                  Attributes (I) := Attributes (J);
                  Attributes (J) := Kept;
               end;
            end if;
         end loop;
      end loop;
      for A of Attributes loop
         Append (Signed, A);
      end loop;
      declare
         Message : constant Octets := To_Octets (Set (To_String (Signed)));
      begin
         case Item.Kind is
            when RSA =>
               declare
                  Modulus : constant String := Magnitude (To_String (Item.N));
                  Output  : Octets (1 .. Modulus'Length);
                  Random  : CryptoLib.Random.Random_Source;
               begin
                  CryptoLib.Random.Initialize_Production (Random);
                  Code := CryptoLib.RSA.Sign_PKCS1_V1_5
                    (To_Octets (Modulus), To_Octets (To_String (Item.E)), To_Octets (To_String (Item.D)),
                     CryptoLib.RSA.SHA256, Message, Random, Output,
                     To_Octets (To_String (Item.P)), To_Octets (To_String (Item.Q)), To_Octets (To_String (Item.DP)),
                     To_Octets (To_String (Item.DQ)), To_Octets (To_String (Item.QInv)));
                  Value := To_Unbounded_String (To_Text (Output));
               end;
            when P256 | P384 | P521 =>
               declare
                  Width : constant Ada.Streams.Stream_Element_Offset :=
                    (case Item.Kind is when P256 => 32, when P384 => 48, when others => 66);
                  R, S  : Octets (1 .. Width);
                  Into  : Octets (1 .. CryptoLib.ECDSA.Maximum_DER_Signature_Length);
                  Last  : Ada.Streams.Stream_Element_Offset;
                  Key   : constant Octets := To_Octets (To_String (Item.Secret));
               begin
                  Code := (case Item.Kind is
                              when P256 => CryptoLib.ECDSA.Sign_Nistp256_Raw (Key, Message, R, S),
                              when P384 => CryptoLib.ECDSA.Sign_Nistp384_Raw (Key, Message, R, S),
                              when others => CryptoLib.ECDSA.Sign_Nistp521_Raw (Key, Message, R, S));
                  if Code = CryptoLib.Errors.Ok then
                     Code := CryptoLib.ECDSA.Encode_DER_Signature (R, S, Into, Last);
                  end if;
                  if Code = CryptoLib.Errors.Ok then
                     Value := To_Unbounded_String (To_Text (Into (Into'First .. Last)));
                  end if;
               end;
            when Ed25519 =>
               declare
                  Output : Octets (1 .. 64);
               begin
                  Code := CryptoLib.Ed25519.Sign
                    (To_Octets (To_String (Item.Secret)), To_Octets (To_String (Item.Public)), Message, Output);
                  Value := To_Unbounded_String (To_Text (Output));
               end;
            when None =>
               Code := CryptoLib.Errors.Internal_Error;
         end case;
      end;
      if Code /= CryptoLib.Errors.Ok or else not CryptoLib.X509.Certificates.Is_Present (Leaf_Item) then
         Result := Resource_Limit_Exceeded;
         return;
      end if;
      declare
         Signature_Algorithm : constant String :=
           (case Item.Kind is
               when RSA => Sequence (OID (OID_RSA_Encryption) & TLV (16#05#, "")),
               when P256 => Sequence (OID (OID_ECDSA_SHA256)),
               when P384 => Sequence (OID (OID_ECDSA_SHA384)),
               when P521 => Sequence (OID (OID_ECDSA_SHA512)),
               when others => Sequence (OID (OID_Ed25519)));
         Signer_Info : constant String :=
           Sequence (Integer_Of ([1 => Character'Val (1)])
                     & Sequence (To_Text (CryptoLib.X509.Certificates.Issuer_Bytes (Leaf_Item))
                                 & TLV (16#02#, To_Text (CryptoLib.X509.Certificates.Serial_Number (Leaf_Item))))
                     & Sequence (OID (Digest_OID (Kind)))
                     & TLV (16#A0#, To_String (Signed))
                     & Signature_Algorithm
                     & Octet_String (To_String (Value)));
         Signed_Data : constant String :=
           Sequence (Integer_Of ([1 => Character'Val (1)])
                     & Set (Sequence (OID (Digest_OID (Kind))))
                     & Sequence (OID (OID_Data))
                     & TLV (16#A0#, Leaf & To_String (Item.Certificates))
                     & Set (Signer_Info));
      begin
         Signature := To_Unbounded_String (Sequence (OID (OID_Signed_Data) & TLV (16#A0#, Signed_Data)));
      end;
      Result := Success;
   end Sign;

end Pdflib.Internal.Signing;
