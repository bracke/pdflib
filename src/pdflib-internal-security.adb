with Ada.Streams;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with CryptoLib.Ciphers;
with CryptoLib.Errors;
with CryptoLib.Hashes;
with CryptoLib.RC4;
with CryptoLib.Secure_Wipe;
with Pdflib.Diagnostics;
with Pdflib.Internal.Text_Strings;
with Pdflib.Internal.Unicode;

package body Pdflib.Internal.Security is

   package Diag renames Pdflib.Diagnostics;
   package SE renames Ada.Streams;

   use type CryptoLib.Errors.Status;
   use type Interfaces.Unsigned_32;
   use type SE.Stream_Element;
   use type SE.Stream_Element_Array;
   use type SE.Stream_Element_Offset;
   use type Objects.Object_Kind;
   use type Objects.Object_Number;

   subtype Bytes is SE.Stream_Element_Array;
   subtype Offset is SE.Stream_Element_Offset;

   --  The 32-byte padding of Algorithm 2 step a.
   Padding : constant Bytes (1 .. 32) :=
     [16#28#, 16#BF#, 16#4E#, 16#5E#, 16#4E#, 16#75#, 16#8A#, 16#41#, 16#64#, 16#00#, 16#4E#, 16#56#, 16#FF#, 16#FA#,
      16#01#, 16#08#, 16#2E#, 16#2E#, 16#00#, 16#B6#, 16#D0#, 16#68#, 16#3E#, 16#80#, 16#2F#, 16#0C#, 16#A9#, 16#FE#,
      16#64#, 16#53#, 16#69#, 16#7A#];

   Max_Password : constant := 127;   --  UTF-8 bytes used by revisions 5 and 6
   Zero_IV      : constant Bytes (1 .. 16) := [others => 0];
   No_Bytes     : constant Bytes (1 .. 0) := [others => 0];

   procedure Wipe (Data : in out Bytes) is
   begin
      if Data'Length > 0 then
         CryptoLib.Secure_Wipe.Wipe (Data'Address, Natural (Data'Length));
      end if;
   end Wipe;

   function To_SE (Data : Byte_Array) return Bytes is
      Result : Bytes (1 .. Offset (Data'Length));
   begin
      for K in Data'Range loop
         Result (Offset (K - Data'First + 1)) := SE.Stream_Element (Data (K));
      end loop;
      return Result;
   end To_SE;

   function From_SE (Data : Bytes) return Byte_Array is
      Result : Byte_Array (1 .. Natural (Data'Length));
   begin
      for K in Data'Range loop
         Result (Natural (K - Data'First + 1)) := Byte (Data (K));
      end loop;
      return Result;
   end From_SE;

   function Little_Endian (Value : Interfaces.Unsigned_32; Count : Positive) return Bytes is
      Result : Bytes (1 .. Offset (Count));
      Rest   : Interfaces.Unsigned_32 := Value;
   begin
      for K in Result'Range loop
         Result (K) := SE.Stream_Element (Rest and 16#FF#);
         Rest := Interfaces.Shift_Right (Rest, 8);
      end loop;
      return Result;
   end Little_Endian;

   function MD5 (Data : Bytes) return Bytes is
      Digest : constant CryptoLib.Hashes.MD5_Digest := CryptoLib.Hashes.MD5 (Data);
      Result : Bytes (1 .. 16);
   begin
      for K in Digest'Range loop
         Result (Offset (K)) := Digest (K);
      end loop;
      return Result;
   end MD5;

   function SHA (Bits : Positive; Data : Bytes) return Bytes is
   begin
      case Bits is
         when 256 =>
            declare
               D : constant CryptoLib.Hashes.SHA256_Digest := CryptoLib.Hashes.SHA256 (Data);
               R : Bytes (1 .. 32);
            begin
               for K in D'Range loop
                  R (Offset (K)) := D (K);
               end loop;
               return R;
            end;
         when 384 =>
            declare
               D : constant CryptoLib.Hashes.SHA384_Digest := CryptoLib.Hashes.SHA384 (Data);
               R : Bytes (1 .. 48);
            begin
               for K in D'Range loop
                  R (Offset (K)) := D (K);
               end loop;
               return R;
            end;
         when others =>
            declare
               D : constant CryptoLib.Hashes.SHA512_Digest := CryptoLib.Hashes.SHA512 (Data);
               R : Bytes (1 .. 64);
            begin
               for K in D'Range loop
                  R (Offset (K)) := D (K);
               end loop;
               return R;
            end;
      end case;
   end SHA;

   --  RC4 with Key over Data; callers keep key and lengths in RC4's domain.
   function RC4 (Key, Data : Bytes) return Bytes is
      Result : Bytes (1 .. Data'Length);
   begin
      if CryptoLib.RC4.Apply (Key, Data, Result) /= CryptoLib.Errors.Ok then
         raise Program_Error with "RC4 key or length outside its domain";
      end if;
      return Result;
   end RC4;

   function XOR_Key (Key : Bytes; Value : SE.Stream_Element) return Bytes is
      Result : Bytes (Key'Range);
   begin
      for K in Key'Range loop
         Result (K) := Key (K) xor Value;
      end loop;
      return Result;
   end XOR_Key;

   function AES_Name (Key_Size : Offset) return String is (if Key_Size = 16 then "aes128-cbc" else "aes256-cbc");

   --  AES-CBC without padding; callers pass whole blocks and valid keys.
   function AES_Decrypt (Key, IV, Data : Bytes) return Bytes is
      Result : Bytes (1 .. Data'Length);
   begin
      if CryptoLib.Ciphers.Decrypt_CBC_Raw (AES_Name (Key'Length), Key, IV, Data, Result) /= CryptoLib.Errors.Ok
      then
         raise Program_Error with "AES-CBC decryption arguments outside their domain";
      end if;
      return Result;
   end AES_Decrypt;

   function AES_Encrypt (Key, IV, Data : Bytes) return Bytes is
      Result : Bytes (1 .. Data'Length);
   begin
      if CryptoLib.Ciphers.Encrypt_CBC_Raw (AES_Name (Key'Length), Key, IV, Data, Result) /= CryptoLib.Errors.Ok
      then
         raise Program_Error with "AES-CBC encryption arguments outside their domain";
      end if;
      return Result;
   end AES_Encrypt;

   ---------------------------------------------------------------------------
   --  Passwords
   ---------------------------------------------------------------------------

   function Raw_Bytes (Password : String; Limit : Natural := Natural'Last) return Bytes is
      Count  : constant Natural := Natural'Min (Password'Length, Limit);
      Result : Bytes (1 .. Offset (Count));
   begin
      for K in Result'Range loop
         Result (K) := Character'Pos (Password (Password'First + Natural (K) - 1));
      end loop;
      return Result;
   end Raw_Bytes;

   --  The password in PDFDocEncoding (revisions 2 to 4), or its UTF-8 bytes
   --  when it is not UTF-8 or a character has no PDFDocEncoding code.
   function PDF_Doc_Password (Password : String) return Bytes is
   begin
      declare
         Text  : constant Wide_Wide_String := Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Decode (Password);
         Coded : Bytes (1 .. Text'Length);
      begin
         for K in Text'Range loop
            declare
               Found : Boolean := False;
            begin
               if Text (K) /= Text_Strings.Replacement then
                  for Code in Byte loop
                     if Text_Strings.PDF_Doc_Scalar (Code) = Text (K) then
                        Coded (Offset (K - Text'First + 1)) := SE.Stream_Element (Code);
                        Found := True;
                        exit;
                     end if;
                  end loop;
               end if;
               if not Found then
                  Wipe (Coded);
                  return Raw_Bytes (Password);
               end if;
            end;
         end loop;
         return Coded;
      end;
   exception
      when Ada.Strings.UTF_Encoding.Encoding_Error =>
         return Raw_Bytes (Password);
   end PDF_Doc_Password;

   --  The first 32 bytes of Password, padded with Padding (Algorithm 2 a).
   function Pad (Password : Bytes) return Bytes is
      Result : Bytes (1 .. 32);
      Used   : constant Offset := Offset'Min (32, Password'Length);
   begin
      Result (1 .. Used) := Password (Password'First .. Password'First + Used - 1);
      Result (Used + 1 .. 32) := Padding (1 .. 32 - Used);
      return Result;
   end Pad;

   --  SASLprep (RFC 4013) as far as pdflib's Unicode data allows: non-ASCII
   --  spaces become U+0020, characters commonly mapped to nothing are
   --  removed, and the result is NFC (not NFKC: pdflib has no compatibility
   --  decompositions). Then UTF-8, at most 127 bytes (§7.6.4.3.3).
   function UTF8_Password (Password : String) return Bytes is
   begin
      declare
         Text   : constant Wide_Wide_String := Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Decode (Password);
         Mapped : Wide_Wide_String (1 .. Text'Length);
         Count  : Natural := 0;
         Output : Unicode.Unit_Vectors.Vector;
      begin
         for C of Text loop
            case Wide_Wide_Character'Pos (C) is
               when 16#00AD# | 16#034F# | 16#1806# | 16#180B# .. 16#180D# | 16#200B# .. 16#200D# | 16#2060#
                  | 16#FE00# .. 16#FE0F# | 16#FEFF# =>
                  null;
               when 16#00A0# | 16#1680# | 16#2000# .. 16#200A# | 16#202F# | 16#205F# | 16#3000# =>
                  Count := Count + 1;
                  Mapped (Count) := ' ';
               when others =>
                  Count := Count + 1;
                  Mapped (Count) := C;
            end case;
         end loop;
         Unicode.Normalize (Mapped (1 .. Count), (NFC => True, others => False), Output);
         declare
            Normal : Wide_Wide_String (1 .. Natural (Output.Length));
         begin
            for K in Normal'Range loop
               Normal (K) := Wide_Wide_Character'Val (Output (K).Value);
            end loop;
            return Raw_Bytes (Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode (Normal), Max_Password);
         end;
      end;
   exception
      when Ada.Strings.UTF_Encoding.Encoding_Error =>
         return Raw_Bytes (Password, Max_Password);
   end UTF8_Password;

   ---------------------------------------------------------------------------
   --  Revisions 2 to 4 (Algorithms 1, 2, 4, 5, 7)
   ---------------------------------------------------------------------------

   type Legacy_Parameters (ID_Length : Offset) is record
      Rev      : Natural := 2;
      N        : Offset := 5;   --  file key bytes
      O        : Bytes (1 .. 32) := [others => 0];
      U        : Bytes (1 .. 32) := [others => 0];
      P        : Interfaces.Unsigned_32 := 0;
      ID       : Bytes (1 .. ID_Length) := [others => 0];
      Metadata : Boolean := True;
   end record;

   --  Algorithm 2: the file key of a padded user password.
   function Legacy_Key (Params : Legacy_Parameters; Padded : Bytes) return Bytes is
      Marker : constant Bytes :=
        (if Params.Rev >= 4 and then not Params.Metadata then [1 .. 4 => 16#FF#] else No_Bytes);
      Input  : Bytes := Padded & Params.O & Little_Endian (Params.P, 4) & Params.ID & Marker;
      Digest : Bytes := MD5 (Input);
   begin
      Wipe (Input);
      if Params.Rev >= 3 then
         for Round in 1 .. 50 loop
            Digest := MD5 (Digest (1 .. Params.N));
         end loop;
      end if;
      return Result : constant Bytes := Digest (1 .. Params.N) do
         Wipe (Digest);
      end return;
   end Legacy_Key;

   --  Algorithms 4 and 5: whether Key opens /U.
   function Legacy_Check (Params : Legacy_Parameters; Key : Bytes) return Boolean is
   begin
      if Params.Rev = 2 then
         return RC4 (Key, Padding) = Params.U;
      end if;
      declare
         Value : Bytes := RC4 (Key, MD5 (Padding & Params.ID));
      begin
         for Round in 1 .. 19 loop
            Value := RC4 (XOR_Key (Key, SE.Stream_Element (Round)), Value);
         end loop;
         return Value (1 .. 16) = Params.U (1 .. 16);
      end;
   end Legacy_Check;

   --  Algorithm 7 steps a to b: the padded user password that an owner
   --  password recovers from /O.
   function Legacy_Owner (Params : Legacy_Parameters; Password : Bytes) return Bytes is
      Digest : Bytes := MD5 (Pad (Password));
   begin
      if Params.Rev >= 3 then
         for Round in 1 .. 50 loop
            Digest := MD5 (Digest);
         end loop;
      end if;
      declare
         Key   : Bytes := Digest (1 .. Params.N);
         Value : Bytes := Params.O;
      begin
         if Params.Rev = 2 then
            Value := RC4 (Key, Value);
         else
            for Round in reverse 0 .. 19 loop
               Value := RC4 (XOR_Key (Key, SE.Stream_Element (Round)), Value);
            end loop;
         end if;
         Wipe (Key);
         Wipe (Digest);
         return Value;
      end;
   end Legacy_Owner;

   ---------------------------------------------------------------------------
   --  Revisions 5 and 6 (Algorithms 2.A, 2.B, 13)
   ---------------------------------------------------------------------------

   --  Algorithm 2.B for revision 6, plain SHA-256 for revision 5.
   function Hash (Rev : Natural; Password, Salt, User_Data : Bytes) return Bytes is
      K       : Bytes (1 .. 64);
      K_Last  : Offset := 32;
      Round   : Natural := 0;
   begin
      K (1 .. 32) := SHA (256, Password & Salt & User_Data);
      if Rev = 5 then
         return Result : constant Bytes := K (1 .. 32) do
            Wipe (K);
         end return;
      end if;
      loop
         declare
            Unit   : Bytes := Password & K (1 .. K_Last) & User_Data;
            Repeat : Bytes (1 .. 64 * Unit'Length);
            Sum    : Natural := 0;
         begin
            for R in 0 .. Offset (63) loop
               Repeat (R * Unit'Length + 1 .. (R + 1) * Unit'Length) := Unit;
            end loop;
            Wipe (Unit);
            declare
               E : Bytes := AES_Encrypt (K (1 .. 16), K (17 .. 32), Repeat);
            begin
               Wipe (Repeat);
               for J in Offset range 1 .. 16 loop
                  Sum := Sum + Natural (E (J));
               end loop;
               declare
                  Next : constant Bytes :=
                    SHA ((case Sum mod 3 is when 0 => 256, when 1 => 384, when others => 512), E);
               begin
                  K_Last := Next'Length;
                  K (1 .. K_Last) := Next;
               end;
               Round := Round + 1;
               exit when Round >= 64 and then Natural (E (E'Last)) <= Round - 32;
               Wipe (E);
            end;
         end;
      end loop;
      return Result : constant Bytes := K (1 .. 32) do
         Wipe (K);
      end return;
   end Hash;

   ---------------------------------------------------------------------------
   --  The encryption dictionary
   ---------------------------------------------------------------------------

   function Method_Of_Filter
     (Filters : Objects.Object; Name : String; Size : out Offset) return Method
   is
      Entry_Value : Objects.Object;
      CFM         : Objects.Object;
      Length      : Objects.Object;
   begin
      Size := 16;
      if Name = "Identity" then
         return Identity;
      end if;
      if Objects.Kind (Filters) /= Objects.Dictionary_Object or else not Objects.Has_Key (Filters, Name) then
         return Unsupported;
      end if;
      Entry_Value := Objects.Get (Filters, Name);
      if Objects.Kind (Entry_Value) /= Objects.Dictionary_Object then
         return Unsupported;
      end if;
      CFM := Objects.Get (Entry_Value, "CFM");
      Length := Objects.Get (Entry_Value, "Length");
      if Objects.Kind (Length) = Objects.Integer_Object then
         --  /Length is in bytes (§7.6.6); some producers write bits.
         declare
            Value : constant Long_Long_Integer := Objects.Integer_Value (Length);
         begin
            if Value in 5 .. 16 then
               Size := Offset (Value);
            elsif Value in 40 .. 128 and then Value mod 8 = 0 then
               Size := Offset (Value / 8);
            end if;
         end;
      end if;
      if Objects.Is_Name (CFM, "V2") then
         return RC4;
      elsif Objects.Is_Name (CFM, "AESV2") then
         Size := 16;
         return AES_128;
      elsif Objects.Is_Name (CFM, "AESV3") then
         Size := 32;
         return AES_256;
      else
         return Unsupported;   --  /None (handler-decrypted) or unknown
      end if;
   end Method_Of_Filter;

   function Name_Or (Item : Objects.Object; Default : String) return String is
     (if Objects.Kind (Item) = Objects.Name_Object then Objects.Name_Text (Item) else Default);

   function String_Bytes (Dict : Objects.Object; Key : String) return Bytes is
      Item : constant Objects.Object := Objects.Get (Dict, Key);
   begin
      if Objects.Kind (Item) /= Objects.String_Object then
         return No_Bytes;
      end if;
      return To_SE (Objects.Bytes (Item));
   end String_Bytes;

   procedure Setup
     (Item           : in out Handler;
      Op             : in out Budgets.Operation;
      Encrypt        : Objects.Object;
      Encrypt_Number : Objects.Object_Number;
      First_ID       : Byte_Array;
      Password       : String;
      Result         : out Status)
   is
      V, R, P_Value : Objects.Object;

      procedure Malformed is
      begin
         Op.Fail (Diag.Encryption_Malformed, Invalid_Document, Result);
      end Malformed;

      procedure Unsupported_Handler is
      begin
         Op.Fail (Diag.Encryption_Present, Encrypted_Document, Result);
      end Unsupported_Handler;

      procedure Wrong_Password is
      begin
         Op.Fail ((if Password = "" then Diag.Password_Missing else Diag.Password_Incorrect), Password_Required,
                  Result);
      end Wrong_Password;

      Version  : Long_Long_Integer;
      Revision_Value : Long_Long_Integer;
      Key_Size : Offset := 5;
   begin
      Result := Success;
      if Objects.Kind (Encrypt) /= Objects.Dictionary_Object then
         Malformed;
         return;
      end if;
      if not Objects.Is_Name (Objects.Get (Encrypt, "Filter"), "Standard") then
         Unsupported_Handler;   --  public-key and third-party handlers
         return;
      end if;
      V := Objects.Get (Encrypt, "V");
      R := Objects.Get (Encrypt, "R");
      P_Value := Objects.Get (Encrypt, "P");
      if Objects.Kind (R) /= Objects.Integer_Object or else Objects.Kind (P_Value) /= Objects.Integer_Object
        or else (Objects.Kind (V) /= Objects.Integer_Object and then not Objects.Is_Null (V))
      then
         Malformed;
         return;
      end if;
      Version := (if Objects.Is_Null (V) then 0 else Objects.Integer_Value (V));
      Revision_Value := Objects.Integer_Value (R);
      if Objects.Integer_Value (P_Value) not in -2 ** 31 .. 2 ** 32 - 1 then
         Malformed;
         return;
      end if;
      Item.Permissions := Interfaces.Unsigned_32 (Objects.Integer_Value (P_Value) mod 2 ** 32);
      if not (Version in 1 | 2 | 4 and then Revision_Value in 2 .. 4)
        and then not (Version = 5 and then Revision_Value in 5 | 6)
      then
         Unsupported_Handler;
         return;
      end if;
      Item.Rev := Natural (Revision_Value);
      Item.Skip := Encrypt_Number;
      declare
         EM : constant Objects.Object := Objects.Get (Encrypt, "EncryptMetadata");
      begin
         Item.Metadata := (if Version >= 4 and then Objects.Kind (EM) = Objects.Boolean_Object
                           then Objects.Boolean_Value (EM) else True);
      end;

      --  Methods and key length.
      case Version is
         when 1 =>
            Item.Strings := RC4;
            Item.Streams := RC4;
            Key_Size := 5;
         when 2 =>
            Item.Strings := RC4;
            Item.Streams := RC4;
            declare
               Length : constant Objects.Object := Objects.Get (Encrypt, "Length");
            begin
               if Objects.Is_Null (Length) then
                  Key_Size := 5;
               elsif Objects.Kind (Length) = Objects.Integer_Object
                 and then Objects.Integer_Value (Length) in 40 .. 128
                 and then Objects.Integer_Value (Length) mod 8 = 0
               then
                  Key_Size := Offset (Objects.Integer_Value (Length) / 8);
               else
                  Malformed;
                  return;
               end if;
            end;
         when others =>
            Item.Filters := Objects.Get (Encrypt, "CF");
            declare
               String_Size, Stream_Size, File_Size : Offset;
               Stream_Name : constant String := Name_Or (Objects.Get (Encrypt, "StmF"), "Identity");
            begin
               Item.Strings := Method_Of_Filter (Item.Filters, Name_Or (Objects.Get (Encrypt, "StrF"), "Identity"),
                                                 String_Size);
               Item.Streams := Method_Of_Filter (Item.Filters, Stream_Name, Stream_Size);
               Item.Files := Method_Of_Filter (Item.Filters, Name_Or (Objects.Get (Encrypt, "EFF"), Stream_Name),
                                               File_Size);
               if Item.Strings = Unsupported or else Item.Streams = Unsupported then
                  Unsupported_Handler;
                  return;
               end if;
               Key_Size := (if Version = 5 then 32
                            elsif Item.Streams /= Identity then Stream_Size
                            elsif Item.Strings /= Identity then String_Size
                            else 16);
               if Version = 5 and then (Item.Strings in RC4 | AES_128 or else Item.Streams in RC4 | AES_128) then
                  Malformed;
                  return;
               end if;
               if Version = 4 and then (Item.Strings = AES_256 or else Item.Streams = AES_256) then
                  Malformed;
                  return;
               end if;
            end;
      end case;
      if Item.Rev = 2 then
         Key_Size := 5;
      end if;
      Item.Length := Key_Length (Key_Size);

      --  Authentication.
      if Item.Rev <= 4 then
         declare
            O : constant Bytes := String_Bytes (Encrypt, "O");
            U : constant Bytes := String_Bytes (Encrypt, "U");
            Params : Legacy_Parameters (Offset (First_ID'Length));
         begin
            if O'Length < 32 or else U'Length < 32 then
               Malformed;
               return;
            end if;
            Params.Rev := Item.Rev;
            Params.N := Key_Size;
            Params.O := O (O'First .. O'First + 31);
            Params.U := U (U'First .. U'First + 31);
            Params.P := Item.Permissions;
            Params.ID := To_SE (First_ID);
            Params.Metadata := Item.Metadata;
            declare
               Given : Bytes := PDF_Doc_Password (Password);
            begin
               --  As the owner password first, so its holder gets owner access.
               if Password /= "" then
                  declare
                     Recovered : Bytes := Legacy_Owner (Params, Given);
                     Key       : Bytes := Legacy_Key (Params, Recovered);
                  begin
                     Wipe (Recovered);
                     if Legacy_Check (Params, Key) then
                        Item.Key (1 .. Integer (Key_Size)) := From_SE (Key);
                        Item.Owner := True;
                        Item.Ready := True;
                     end if;
                     Wipe (Key);
                  end;
               end if;
               if not Item.Ready then
                  declare
                     Padded : Bytes := Pad (Given);
                     Key    : Bytes := Legacy_Key (Params, Padded);
                  begin
                     Wipe (Padded);
                     if Legacy_Check (Params, Key) then
                        Item.Key (1 .. Integer (Key_Size)) := From_SE (Key);
                        Item.Ready := True;
                     end if;
                     Wipe (Key);
                  end;
               end if;
               Wipe (Given);
            end;
         end;
      else
         declare
            O  : constant Bytes := String_Bytes (Encrypt, "O");
            U  : constant Bytes := String_Bytes (Encrypt, "U");
            OE : constant Bytes := String_Bytes (Encrypt, "OE");
            UE : constant Bytes := String_Bytes (Encrypt, "UE");
         begin
            if O'Length < 48 or else U'Length < 48 or else OE'Length < 32 or else UE'Length < 32 then
               Malformed;
               return;
            end if;
            declare
               O48   : constant Bytes (1 .. 48) := O (O'First .. O'First + 47);
               U48   : constant Bytes (1 .. 48) := U (U'First .. U'First + 47);
               OE32  : constant Bytes (1 .. 32) := OE (OE'First .. OE'First + 31);
               UE32  : constant Bytes (1 .. 32) := UE (UE'First .. UE'First + 31);
               Given : Bytes := UTF8_Password (Password);
            begin
               --  Algorithm 12 (owner), then Algorithm 11 (user).
               if Password /= "" then
                  declare
                     Check : Bytes := Hash (Item.Rev, Given, O48 (33 .. 40), U48);
                  begin
                     if Check = O48 (1 .. 32) then
                        declare
                           Middle : Bytes := Hash (Item.Rev, Given, O48 (41 .. 48), U48);
                           Key    : Bytes := AES_Decrypt (Middle, Zero_IV, OE32);
                        begin
                           Item.Key := From_SE (Key);
                           Item.Owner := True;
                           Item.Ready := True;
                           Wipe (Middle);
                           Wipe (Key);
                        end;
                     end if;
                     Wipe (Check);
                  end;
               end if;
               if not Item.Ready then
                  declare
                     Check : Bytes := Hash (Item.Rev, Given, U48 (33 .. 40), No_Bytes);
                  begin
                     if Check = U48 (1 .. 32) then
                        declare
                           Middle : Bytes := Hash (Item.Rev, Given, U48 (41 .. 48), No_Bytes);
                           Key    : Bytes := AES_Decrypt (Middle, Zero_IV, UE32);
                        begin
                           Item.Key := From_SE (Key);
                           Item.Ready := True;
                           Wipe (Middle);
                           Wipe (Key);
                        end;
                     end if;
                     Wipe (Check);
                  end;
               end if;
               Wipe (Given);
            end;
            --  Algorithm 13: /Perms must repeat /P (and the metadata flag).
            if Item.Ready then
               declare
                  Perms : constant Bytes := String_Bytes (Encrypt, "Perms");
               begin
                  if Perms'Length >= 16 then
                     declare
                        Clear : Bytes :=
                          AES_Decrypt (To_SE (Item.Key), Zero_IV, Perms (Perms'First .. Perms'First + 15));
                     begin
                        if Clear (10 .. 12) /= [Character'Pos ('a'), Character'Pos ('d'), Character'Pos ('b')]
                          or else Clear (1 .. 4) /= Little_Endian (Item.Permissions, 4)
                          or else (Clear (9) = Character'Pos ('T')) /= Item.Metadata
                        then
                           Op.Note (Diag.Permissions_Inconsistent, Diag.Warning);
                        end if;
                        Wipe (Clear);
                     end;
                  elsif Item.Rev = 6 then
                     Op.Note (Diag.Permissions_Inconsistent, Diag.Warning);
                  end if;
               end;
            end if;
         end;
      end if;
      if not Item.Ready then
         Item.Key := [others => 0];
         Wrong_Password;
         return;
      end if;
      Result := Success;
   end Setup;

   function Active (Item : Handler) return Boolean is (Item.Ready);
   function Revision (Item : Handler) return Natural is (Item.Rev);
   function Key_Bits (Item : Handler) return Natural is (8 * Item.Length);
   function String_Method (Item : Handler) return Method is (Item.Strings);
   function Default_Stream_Method (Item : Handler) return Method is (Item.Streams);
   function Owner_Access (Item : Handler) return Boolean is (Item.Owner);
   function Metadata_Encrypted (Item : Handler) return Boolean is (Item.Metadata);
   function Permission_Bits (Item : Handler) return Interfaces.Unsigned_32 is (Item.Permissions);

   ---------------------------------------------------------------------------
   --  Decryption
   ---------------------------------------------------------------------------

   --  Algorithm 1 (revisions 2 to 4) or the file key (revisions 5, 6).
   function Object_Key
     (Item : Handler; Which : Method; Number : Objects.Object_Number; Generation : Objects.Generation_Number)
      return Bytes
   is
      File_Key : Bytes := To_SE (Item.Key (1 .. Item.Length));
   begin
      if Which = AES_256 then
         return File_Key;
      end if;
      declare
         Salt   : constant Bytes := (if Which = AES_128 then [16#73#, 16#41#, 16#6C#, 16#54#] else No_Bytes);
         Input  : Bytes := File_Key & Little_Endian (Interfaces.Unsigned_32 (Number), 3)
                           & Little_Endian (Interfaces.Unsigned_32 (Generation), 2) & Salt;
         Digest : Bytes := MD5 (Input);
         Size   : constant Offset := Offset'Min (Offset (Item.Length) + 5, 16);
      begin
         Wipe (Input);
         Wipe (File_Key);
         return Result : constant Bytes := Digest (1 .. Size) do
            Wipe (Digest);
         end return;
      end;
   end Object_Key;

   procedure Decrypt
     (Item       : Handler;
      Op         : in out Budgets.Operation;
      Which      : Method;
      Number     : Objects.Object_Number;
      Generation : Objects.Generation_Number;
      Input      : Byte_Array;
      Output     : out Byte_Array;
      Last       : out Natural;
      Result     : out Status)
   is
      Key : Bytes := Object_Key (Item, Which, Number, Generation);
   begin
      Last := 0;
      Op.Charge (Byte_Count (Input'Length / 4_096 + 1), Result);
      if Result /= Success then
         Wipe (Key);
         return;
      end if;
      if Input'Length = 0 then
         Wipe (Key);
         Result := Success;
         return;
      end if;
      declare
         In_View : Bytes (1 .. Offset (Input'Length)) with Import, Address => Input'Address;
      begin
         if Which = RC4 then
            declare
               Out_View : Bytes (1 .. Offset (Input'Length))
                 with Import, Address => Output (Output'First)'Address;
            begin
               if CryptoLib.RC4.Apply (Key, In_View, Out_View) /= CryptoLib.Errors.Ok then
                  raise Program_Error with "RC4 object key outside its domain";
               end if;
            end;
            Last := Output'First + Input'Length - 1;
         else
            --  AES: a 16-byte IV, then CBC blocks with PKCS#5 padding (§7.6.3).
            if Input'Length mod 16 /= 0 or else Input'Length < 32 then
               if Input'Length = 16 then   --  an IV alone encrypts the empty string
                  Wipe (Key);
                  Last := Output'First - 1;
                  Result := Success;
                  return;
               end if;
               Wipe (Key);
               Op.Fail (Diag.Decryption_Failed, Invalid_Document, Result);
               return;
            end if;
            declare
               Size     : constant Offset := In_View'Length - 16;
               Out_View : Bytes (1 .. Size) with Import, Address => Output (Output'First)'Address;
               Pad_Size : Offset;
            begin
               if CryptoLib.Ciphers.Decrypt_CBC_Raw
                   (AES_Name (Key'Length), Key, In_View (1 .. 16), In_View (17 .. In_View'Last), Out_View)
                 /= CryptoLib.Errors.Ok
               then
                  raise Program_Error with "AES object key outside its domain";
               end if;
               Pad_Size := Offset (Out_View (Size));
               if Pad_Size not in 1 .. 16
                 or else (for some K in Size - Pad_Size + 1 .. Size => Offset (Out_View (K)) /= Pad_Size)
               then
                  Wipe (Key);
                  Op.Fail (Diag.Decryption_Failed, Invalid_Document, Result);
                  return;
               end if;
               Last := Output'First + Natural (Size - Pad_Size) - 1;
            end;
         end if;
      end;
      Wipe (Key);
      Result := Success;
   end Decrypt;

   function Stream_Method (Item : Handler; Dictionary : Objects.Object) return Method is
      Filter : constant Objects.Object := Objects.Get (Dictionary, "Filter");
      First  : Objects.Object := Filter;
      Params : Objects.Object := Objects.Get (Dictionary, "DecodeParms");
      Size   : Offset;
   begin
      if Objects.Is_Name (Objects.Get (Dictionary, "Type"), "XRef") then
         return Identity;
      end if;
      if Objects.Kind (Filter) = Objects.Array_Object and then Objects.Length (Filter) > 0 then
         First := Objects.Element (Filter, 1);
         Params := (if Objects.Kind (Params) = Objects.Array_Object and then Objects.Length (Params) > 0
                    then Objects.Element (Params, 1) else Objects.Null_Value);
      end if;
      if Objects.Is_Name (First, "Crypt") then
         return Method_Of_Filter
           (Item.Filters,
            (if Objects.Kind (Params) = Objects.Dictionary_Object
             then Name_Or (Objects.Get (Params, "Name"), "Identity") else "Identity"),
            Size);
      end if;
      if not Item.Metadata and then Objects.Is_Name (Objects.Get (Dictionary, "Type"), "Metadata") then
         return Identity;
      end if;
      if Objects.Is_Name (Objects.Get (Dictionary, "Type"), "EmbeddedFile") then
         return Item.Files;
      end if;
      return Item.Streams;
   end Stream_Method;

   procedure Decrypt_Strings
     (Item       : Handler;
      Op         : in out Budgets.Operation;
      Value      : in out Objects.Object;
      Number     : Objects.Object_Number;
      Generation : Objects.Generation_Number;
      Result     : out Status)
   is
      function Is_Signature (Dict : Objects.Object) return Boolean is
        (Objects.Is_Name (Objects.Get (Dict, "Type"), "Sig")
         or else Objects.Is_Name (Objects.Get (Dict, "Type"), "DocTimeStamp")
         or else (Objects.Has_Key (Dict, "ByteRange") and then Objects.Has_Key (Dict, "Contents")
                  and then Objects.Has_Key (Dict, "Filter")));

      procedure Walk (Node : in out Objects.Object) is
      begin
         if Result /= Success then
            return;
         end if;
         case Objects.Kind (Node) is
            when Objects.String_Object =>
               declare
                  Plain : constant Byte_Array := Objects.Bytes (Node);
                  Clear : Byte_Array (1 .. Plain'Length);
                  Last  : Natural;
               begin
                  Decrypt (Item, Op, Item.Strings, Number, Generation, Plain, Clear, Last, Result);
                  if Result = Success then
                     Node := Objects.Make_String (Clear (1 .. Last), Objects.Is_Hex (Node));
                  end if;
               end;
            when Objects.Array_Object =>
               declare
                  Builder : Objects.Array_Builder;
               begin
                  for K in 1 .. Objects.Length (Node) loop
                     declare
                        Child : Objects.Object := Objects.Element (Node, K);
                     begin
                        Walk (Child);
                        Builder.Append (Child);
                     end;
                  end loop;
                  Builder.Finish (Node);
               end;
            when Objects.Dictionary_Object =>
               declare
                  Builder   : Objects.Dictionary_Builder;
                  Inserted  : Boolean;
                  Signature : constant Boolean := Is_Signature (Node);
               begin
                  for K in 1 .. Objects.Length (Node) loop
                     declare
                        Key   : constant String := Objects.Key_At (Node, K);
                        Child : Objects.Object := Objects.Value_At (Node, K);
                     begin
                        if not (Signature and then Key = "Contents") then
                           Walk (Child);
                        end if;
                        Builder.Insert (Key, Child, Inserted);
                     end;
                  end loop;
                  Builder.Finish (Node);
               end;
            when Objects.Stream_Object =>
               declare
                  Dict : Objects.Object := Objects.Stream_Dictionary (Node);
               begin
                  if not Objects.Is_Name (Objects.Get (Dict, "Type"), "XRef") then
                     Walk (Dict);
                     Node := Objects.Make_Stream (Dict, Objects.Stream_Offset (Node), Objects.Stream_Length (Node),
                                                  Objects.Stream_Number (Node), Objects.Stream_Generation (Node));
                  end if;
               end;
            when others =>
               null;
         end case;
      end Walk;
   begin
      Result := Success;
      if Number = Item.Skip or else Item.Strings = Identity then
         return;
      end if;
      Walk (Value);
   end Decrypt_Strings;

   overriding procedure Finalize (Item : in out Handler) is
   begin
      CryptoLib.Secure_Wipe.Wipe (Item.Key'Address, Item.Key'Length);
      Item.Ready := False;
   end Finalize;

end Pdflib.Internal.Security;
