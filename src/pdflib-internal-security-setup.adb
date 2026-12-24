separate (Pdflib.Internal.Security)
--  Reads the standard security handler's encryption dictionary and authenticates Password.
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

   --  Checks the dictionary type, the handler and the /V, /R, /P entries, and sets the permissions.
   procedure Read_Header (Continue : out Boolean) is
   begin
      Continue := False;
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
      Continue := True;
   end Read_Header;

   --  Accepts the supported version and revision pairs and records the revision, the encryption
   --  dictionary's object number and the metadata flag.
   procedure Check_Version (Continue : out Boolean) is
   begin
      Continue := False;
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
      Continue := True;
   end Check_Version;

   --  Version 2: the key size from /Length.
   procedure Version_2_Key_Size (Continue : out Boolean) is
      Length : constant Objects.Object := Objects.Get (Encrypt, "Length");
   begin
      Continue := False;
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
      Continue := True;
   end Version_2_Key_Size;

   --  Versions 4 and 5: the methods and the key size from the crypt filters.
   procedure Filter_Methods (Continue : out Boolean) is
      String_Size, Stream_Size, File_Size : Offset;
      Stream_Name : constant String := Name_Or (Objects.Get (Encrypt, "StmF"), "Identity");
   begin
      Continue := False;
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
      Continue := True;
   end Filter_Methods;

   --  Methods and key length.
   procedure Select_Methods (Continue : out Boolean) is
   begin
      Continue := True;
      case Version is
         when 1 =>
            Item.Strings := RC4;
            Item.Streams := RC4;
            Key_Size := 5;
         when 2 =>
            Item.Strings := RC4;
            Item.Streams := RC4;
            Version_2_Key_Size (Continue);
         when others =>
            Item.Filters := Objects.Get (Encrypt, "CF");
            Filter_Methods (Continue);
      end case;
   end Select_Methods;

   --  Revisions 2 to 4: authenticates Password as the owner password, then as the user password.
   procedure Authenticate_Legacy (Continue : out Boolean) is
      O : constant Bytes := String_Bytes (Encrypt, "O");
      U : constant Bytes := String_Bytes (Encrypt, "U");
      Params : Legacy_Parameters (Offset (First_ID'Length));
   begin
      Continue := False;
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
      Continue := True;
   end Authenticate_Legacy;

   --  Algorithm 13: /Perms must repeat /P (and the metadata flag).
   procedure Check_Perms is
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
   end Check_Perms;

   --  Revisions 5 and 6: Algorithm 12 (owner), then Algorithm 11 (user), then Algorithm 13.
   procedure Authenticate_AES (Continue : out Boolean) is
      O  : constant Bytes := String_Bytes (Encrypt, "O");
      U  : constant Bytes := String_Bytes (Encrypt, "U");
      OE : constant Bytes := String_Bytes (Encrypt, "OE");
      UE : constant Bytes := String_Bytes (Encrypt, "UE");
   begin
      Continue := False;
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
      if Item.Ready then
         Check_Perms;
      end if;
      Continue := True;
   end Authenticate_AES;

   Ok : Boolean;
begin
   Result := Success;
   Read_Header (Ok);
   if not Ok then
      return;
   end if;
   Check_Version (Ok);
   if not Ok then
      return;
   end if;
   Select_Methods (Ok);
   if not Ok then
      return;
   end if;
   if Item.Rev = 2 then
      Key_Size := 5;
   end if;
   Item.Length := Key_Length (Key_Size);

   --  Authentication.
   if Item.Rev <= 4 then
      Authenticate_Legacy (Ok);
   else
      Authenticate_AES (Ok);
   end if;
   if not Ok then
      return;
   end if;
   if not Item.Ready then
      Item.Key := [others => 0];
      Wrong_Password;
      return;
   end if;
   Result := Success;
end Setup;
