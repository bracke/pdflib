with Ada.Streams;
with CryptoLib.Ciphers;
with CryptoLib.Errors;
with CryptoLib.Hashes;
with CryptoLib.RC4;

package body Pdflib.Testing.Encryptor is

   use type Ada.Streams.Stream_Element_Offset;
   use type CryptoLib.Errors.Status;

   Padding : constant String :=
     [Character'Val (16#28#), Character'Val (16#BF#), Character'Val (16#4E#), Character'Val (16#5E#),
      Character'Val (16#4E#), Character'Val (16#75#), Character'Val (16#8A#), Character'Val (16#41#),
      Character'Val (16#64#), Character'Val (16#00#), Character'Val (16#4E#), Character'Val (16#56#),
      Character'Val (16#FF#), Character'Val (16#FA#), Character'Val (16#01#), Character'Val (16#08#),
      Character'Val (16#2E#), Character'Val (16#2E#), Character'Val (16#00#), Character'Val (16#B6#),
      Character'Val (16#D0#), Character'Val (16#68#), Character'Val (16#3E#), Character'Val (16#80#),
      Character'Val (16#2F#), Character'Val (16#0C#), Character'Val (16#A9#), Character'Val (16#FE#),
      Character'Val (16#64#), Character'Val (16#53#), Character'Val (16#69#), Character'Val (16#7A#)];

   function To_SE (Data : String) return Ada.Streams.Stream_Element_Array is
      Result : Ada.Streams.Stream_Element_Array (1 .. Data'Length);
   begin
      for K in Data'Range loop
         Result (Ada.Streams.Stream_Element_Offset (K - Data'First + 1)) := Character'Pos (Data (K));
      end loop;
      return Result;
   end To_SE;

   function From_SE (Data : Ada.Streams.Stream_Element_Array) return String is
      Result : String (1 .. Data'Length);
   begin
      for K in Data'Range loop
         Result (Natural (K - Data'First + 1)) := Character'Val (Data (K));
      end loop;
      return Result;
   end From_SE;

   function MD5 (Data : String) return String is
      D : constant CryptoLib.Hashes.MD5_Digest := CryptoLib.Hashes.MD5 (To_SE (Data));
      R : String (1 .. 16);
   begin
      for K in D'Range loop
         R (K) := Character'Val (D (K));
      end loop;
      return R;
   end MD5;

   function SHA (Kind : Natural; Data : String) return String is
      Bytes : constant Ada.Streams.Stream_Element_Array := To_SE (Data);
   begin
      case Kind is
         when 0 =>
            declare
               D : constant CryptoLib.Hashes.SHA256_Digest := CryptoLib.Hashes.SHA256 (Bytes);
               R : String (1 .. 32);
            begin
               for K in D'Range loop
                  R (K) := Character'Val (D (K));
               end loop;
               return R;
            end;
         when 1 =>
            declare
               D : constant CryptoLib.Hashes.SHA384_Digest := CryptoLib.Hashes.SHA384 (Bytes);
               R : String (1 .. 48);
            begin
               for K in D'Range loop
                  R (K) := Character'Val (D (K));
               end loop;
               return R;
            end;
         when others =>
            declare
               D : constant CryptoLib.Hashes.SHA512_Digest := CryptoLib.Hashes.SHA512 (Bytes);
               R : String (1 .. 64);
            begin
               for K in D'Range loop
                  R (K) := Character'Val (D (K));
               end loop;
               return R;
            end;
      end case;
   end SHA;

   function RC4 (Key, Data : String) return String is
      Output : Ada.Streams.Stream_Element_Array (1 .. Data'Length);
   begin
      if Data'Length = 0 then
         return "";
      end if;
      if CryptoLib.RC4.Apply (To_SE (Key), To_SE (Data), Output) /= CryptoLib.Errors.Ok then
         raise Program_Error with "test RC4";
      end if;
      return From_SE (Output);
   end RC4;

   --  AES-CBC encryption of whole blocks.
   function AES (Key, IV, Data : String) return String is
      Output : Ada.Streams.Stream_Element_Array (1 .. Data'Length);
   begin
      if CryptoLib.Ciphers.Encrypt_CBC_Raw
          ((if Key'Length = 16 then "aes128-cbc" else "aes256-cbc"), To_SE (Key), To_SE (IV), To_SE (Data), Output)
        /= CryptoLib.Errors.Ok
      then
         raise Program_Error with "test AES";
      end if;
      return From_SE (Output);
   end AES;

   function Xor_All (Key : String; Value : Natural) return String is
      type Octet is mod 256;
      Result : String := Key;
   begin
      for C of Result loop
         C := Character'Val (Octet (Character'Pos (C)) xor Octet (Value));
      end loop;
      return Result;
   end Xor_All;

   function Pad (Password : String) return String is
     (if Password'Length >= 32 then Password (Password'First .. Password'First + 31)
      else Password & Padding (1 .. 32 - Password'Length));

   function Little (Value : Long_Long_Integer; Count : Positive) return String is
      Rest   : Long_Long_Integer := Value mod 2 ** 32;
      Result : String (1 .. Count);
   begin
      for C of Result loop
         C := Character'Val (Rest mod 256);
         Rest := Rest / 256;
      end loop;
      return Result;
   end Little;

   Zero_16 : constant String (1 .. 16) := [others => Character'Val (0)];

   --  One round of Algorithm 2.B and the rounds after it; K changes length
   --  with the hash each round chooses, so each round is a call.
   function Rounds (Password, User_Data, K : String; Round : Natural) return String is
      One : constant String := Password & K & User_Data;
      K1  : String (1 .. 64 * One'Length);
   begin
      for R in 0 .. 63 loop
         K1 (R * One'Length + 1 .. (R + 1) * One'Length) := One;
      end loop;
      declare
         E   : constant String := AES (K (K'First .. K'First + 15), K (K'First + 16 .. K'First + 31), K1);
         Sum : Natural := 0;
      begin
         for J in 1 .. 16 loop
            Sum := Sum + Character'Pos (E (J));
         end loop;
         declare
            Next : constant String := SHA (Sum mod 3, E);
         begin
            if Round + 1 >= 64 and then Character'Pos (E (E'Last)) <= Round + 1 - 32 then
               return Next (1 .. 32);
            end if;
            return Rounds (Password, User_Data, Next, Round + 1);
         end;
      end;
   end Rounds;

   --  Algorithm 2.B (revision 6), or SHA-256 (revision 5).
   function Hash (Revision : Positive; Password, Salt, User_Data : String) return String is
      K : constant String := SHA (0, Password & Salt & User_Data);
   begin
      return (if Revision = 5 then K else Rounds (Password, User_Data, K, 0));
   end Hash;

   --  Revisions 2 to 4: the RC4 file key of N bytes, O and U.
   function Make_RC4 (Settings : Config; User, Owner : String; ID : String; N : Positive) return Encryption is
      Owner_Text : constant String := (if Owner = "" then User else Owner);
      Digest     : String := MD5 (Pad (Owner_Text));
   begin
      if Settings.Revision >= 3 then
         for R in 1 .. 50 loop
            Digest := MD5 (Digest);
         end loop;
      end if;
      declare
         Owner_Key : constant String := Digest (1 .. N);
         O         : String := RC4 (Owner_Key, Pad (User));
      begin
         if Settings.Revision >= 3 then
            for R in 1 .. 19 loop
               O := RC4 (Xor_All (Owner_Key, R), O);
            end loop;
         end if;
         declare
            Marker : constant String :=
              (if Settings.Revision >= 4 and then not Settings.Encrypt_Metadata
               then [1 .. 4 => Character'Val (255)] else "");
            Key    : String := MD5 (Pad (User) & O & Little (Settings.P, 4) & ID & Marker);
            U      : String (1 .. 32);
         begin
            if Settings.Revision >= 3 then
               for R in 1 .. 50 loop
                  Key := MD5 (Key (1 .. N));
               end loop;
            end if;
            if Settings.Revision = 2 then
               U := RC4 (Key (1 .. N), Padding);
            else
               declare
                  V : String := RC4 (Key (1 .. N), MD5 (Padding & ID));
               begin
                  for R in 1 .. 19 loop
                     V := RC4 (Xor_All (Key (1 .. N), R), V);
                  end loop;
                  U := V & Zero_16;
               end;
            end if;
            return (Key_Length => N, Settings => Settings, Key => Key (1 .. N),
                    O => O & Zero_16, U => U & Zero_16, O_Length => 32,
                    OE => [others => ' '], UE => [others => ' '], Perms => [others => ' ']);
         end;
      end;
   end Make_RC4;

   --  Revisions 5 and 6: the AES-256 file key, O, U, OE, UE and Perms.
   function Make_AES (Settings : Config; User, Owner : String) return Encryption is
      Key  : String (1 .. 32);
      UVS  : constant String := "uvsalt01";
      UKS  : constant String := "ukysalt2";
      OVS  : constant String := "ovsalt03";
      OKS  : constant String := "okysalt4";
   begin
      for K in Key'Range loop
         Key (K) := Character'Val ((K * 37 + 11) mod 256);
      end loop;
      declare
         U     : constant String := Hash (Settings.Revision, User, UVS, "") & UVS & UKS;
         UE    : constant String := AES (Hash (Settings.Revision, User, UKS, ""), Zero_16, Key);
         O     : constant String := Hash (Settings.Revision, Owner, OVS, U) & OVS & OKS;
         OE    : constant String := AES (Hash (Settings.Revision, Owner, OKS, U), Zero_16, Key);
         Plain : constant String :=
           Little ((if Settings.Corrupt_Perms then Settings.P + 4 else Settings.P), 4)
           & [1 .. 4 => Character'Val (255)]
           & (if Settings.Encrypt_Metadata /= Settings.Perms_Metadata then "T" else "F") & "adb" & "rndm";
      begin
         return (Key_Length => 32, Settings => Settings, Key => Key, O => O, U => U, O_Length => 48,
                 OE => OE, UE => UE, Perms => AES (Key, Zero_16, Plain));
      end;
   end Make_AES;

   function Make (Settings : Config; User, Owner : String; ID : String) return Encryption is
      N : constant Positive := (if Settings.Revision = 2 then 5 else Settings.Key_Bytes);
   begin
      if Settings.Revision <= 4 then
         return Make_RC4 (Settings, User, Owner, ID, N);
      end if;
      return Make_AES (Settings, User, Owner);
   end Make;

   function Hex (Data : String) return String is
      Digits_Of : constant String := "0123456789ABCDEF";
      Result    : String (1 .. 2 * Data'Length);
   begin
      for K in Data'Range loop
         Result (2 * (K - Data'First) + 1) := Digits_Of (Character'Pos (Data (K)) / 16 + 1);
         Result (2 * (K - Data'First) + 2) := Digits_Of (Character'Pos (Data (K)) mod 16 + 1);
      end loop;
      return "<" & Result & ">";
   end Hex;

   function CFM (Which : Cipher) return String is
     (case Which is
         when Identity => "/None",
         when RC4      => "/V2",
         when AESV2    => "/AESV2",
         when AESV3    => "/AESV3");

   --  The streams' filter is /StdCF, as most producers name it (MuPDF reads
   --  no other name); strings with a different method use /StdStr.
   function Filter_Name (S : Config; Which : Cipher) return String is
     (if Which = Identity then "/Identity" elsif Which = S.Streams or else S.Streams = Identity then "/StdCF"
      else "/StdStr");

   function Dictionary (Item : Encryption) return String is
      S    : Config renames Item.Settings;
      Base : constant String :=
        "<< /Filter /Standard /V" & S.Version'Image & " /R" & S.Revision'Image
        & " /Length" & Natural'Image (8 * Item.Key_Length) & " /P " & Long_Long_Integer'Image (S.P)
        & " /O " & Hex (Item.O (1 .. Item.O_Length)) & " /U " & Hex (Item.U (1 .. Item.O_Length));
      Size : constant String := Natural'Image (if S.Version = 5 then 32 elsif S.Streams = AESV2
                                                 or else S.Strings = AESV2 then 16 else Item.Key_Length);
      Main : constant Cipher := (if S.Streams /= Identity then S.Streams else S.Strings);
      Filters : constant String :=
        (if S.Version >= 4 then
            " /CF <<"
            & (if Main /= Identity then " /StdCF << /CFM " & CFM (Main) & " /Length" & Size & " >>" else "")
            & (if S.Strings /= Identity and then S.Strings /= Main
               then " /StdStr << /CFM " & CFM (S.Strings) & " /Length" & Size & " >>" else "")
            & " >> /StmF " & Filter_Name (S, S.Streams) & " /StrF " & Filter_Name (S, S.Strings)
            & (if S.Encrypt_Metadata then "" else " /EncryptMetadata false")
         else "");
      Extra : constant String :=
        (if S.Revision >= 5 then " /OE " & Hex (Item.OE) & " /UE " & Hex (Item.UE) & " /Perms " & Hex (Item.Perms)
         else "");
   begin
      return Base & Filters & Extra & " >>";
   end Dictionary;

   function Encrypt
     (Item : Encryption; Which : Cipher; Number : Positive; Data : String; Generation : Natural := 0) return String
   is
      Salt : constant String := (if Which = AESV2 then "sAlT" else "");
      Key  : constant String :=
        (if Which = AESV3 then Item.Key
         else MD5 (Item.Key & Little (Long_Long_Integer (Number), 3) & Little (Long_Long_Integer (Generation), 2)
                   & Salt) (1 .. Natural'Min (Item.Key_Length + 5, 16)));
   begin
      case Which is
         when Identity =>
            return Data;
         when RC4 =>
            return RC4 (Key, Data);
         when AESV2 | AESV3 =>
            declare
               Fill : constant Positive := 16 - Data'Length mod 16;
               IV   : String (1 .. 16);
            begin
               for K in IV'Range loop
                  IV (K) := Character'Val ((Number * 7 + K * 13) mod 256);
               end loop;
               return IV & AES (Key, IV, Data & [1 .. Fill => Character'Val (Fill)]);
            end;
      end case;
   end Encrypt;

   function Literal (Item : Encryption; Number : Positive; Text : String; Generation : Natural := 0) return String is
     (Hex (Encrypt (Item, Item.Settings.Strings, Number, Text, Generation)));

   function File_Key (Item : Encryption) return String is (Item.Key);

end Pdflib.Testing.Encryptor;
