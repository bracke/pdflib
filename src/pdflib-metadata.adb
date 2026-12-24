with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;
with Pdflib.Internal.Text_Strings;

package body Pdflib.Metadata is

   use type Internal.Objects.Object_Kind;

   package Objects renames Internal.Objects;
   package Diag renames Pdflib.Diagnostics;

   function Decode_Text (Raw : Byte_Array) return Text_Value is
      Result   : Text_Value;
      Encoding : Internal.Text_Strings.Text_Encoding;
   begin
      Internal.Text_Strings.Decode (Raw, Result.Text, Encoding, Result.Valid);
      Result.Present := True;
      Result.Encoding := Text_Encoding'Val (Internal.Text_Strings.Text_Encoding'Pos (Encoding));
      return Result;
   end Decode_Text;

   function Days_In (Year : Natural; Month : Positive) return Positive is
     (case Month is
         when 4 | 6 | 9 | 11 => 30,
         when 2 => (if (Year mod 4 = 0 and then Year mod 100 /= 0) or else Year mod 400 = 0 then 29 else 28),
         when others => 31);

   function Parse_Date (Text : Wide_Wide_String) return Date_Value is
      Result : Date_Value;
      Pos    : Natural := Text'First;

      function Digit_At (Index : Positive) return Boolean is
        (Index <= Text'Last and then Text (Index) in '0' .. '9');

      --  Reads Count digits; Value is 0 and False returned when absent.
      function Read (Count : Positive; Value : out Natural) return Boolean is
      begin
         Value := 0;
         for K in 0 .. Count - 1 loop
            if not Digit_At (Pos + K) then
               return False;
            end if;
         end loop;
         for K in 0 .. Count - 1 loop
            Value := Value * 10 + (Wide_Wide_Character'Pos (Text (Pos + K)) - Wide_Wide_Character'Pos ('0'));
         end loop;
         Pos := Pos + Count;
         return True;
      end Read;

      function At_End return Boolean is (Pos > Text'Last);

      --  The date components after the year.
      subtype Date_Part is Date_Precision range Months .. Seconds;

      --  Stores Value as Part of Result; False when it is out of range.
      function Store (Part : Date_Part; Value : Natural) return Boolean is
      begin
         case Part is
            when Months =>
               if Value not in 1 .. 12 then
                  return False;
               end if;
               Result.Month := Value;
            when Days =>
               if Value < 1 or else Value > Days_In (Result.Year, Result.Month) then
                  return False;
               end if;
               Result.Day := Value;
            when Hours =>
               if Value > 23 then
                  return False;
               end if;
               Result.Hour := Value;
            when Minutes =>
               if Value > 59 then
                  return False;
               end if;
               Result.Minute := Value;
            when Seconds =>
               if Value > 59 then
                  return False;
               end if;
               Result.Second := Value;
         end case;
         return True;
      end Store;

      --  Reads HH, optionally 'mm, optionally ' of a zone offset; False when malformed.
      function Read_Offset (Hours, Mins : in out Natural) return Boolean is
      begin
         if not Read (2, Hours) or else Hours > 23 then
            return False;
         end if;
         if not At_End and then Text (Pos) = ''' then
            Pos := Pos + 1;
         end if;
         if not At_End then
            if not Read (2, Mins) or else Mins > 59 then
               return False;
            end if;
            if not At_End and then Text (Pos) = ''' then
               Pos := Pos + 1;
            end if;
         end if;
         return True;
      end Read_Offset;

      --  Reads the time zone into Result: Z, or + / - followed by HH, optionally 'mm, optionally '.
      --  False when it is malformed or followed by anything.
      function Read_Zone return Boolean is
         Sign  : constant Wide_Wide_Character := Text (Pos);
         Hours : Natural := 0;
         Mins  : Natural := 0;
      begin
         if Sign not in 'Z' | '+' | '-' then
            return False;
         end if;
         Pos := Pos + 1;
         if not At_End then
            if not Read_Offset (Hours, Mins) then
               return False;
            end if;
         elsif Sign /= 'Z' then
            return False;   --  "+" or "-" without hours
         end if;
         if not At_End then
            return False;
         end if;
         if Sign = 'Z' then
            if Hours /= 0 or else Mins /= 0 then
               return False;
            end if;
            Result.Zone := Universal;
         else
            Result.Zone := Offset;
            Result.Offset_Minutes := (if Sign = '-' then -1 else 1) * (Hours * 60 + Mins);
         end if;
         return True;
      end Read_Zone;

      Value : Natural;
   begin
      Result.Present := True;
      Result.Raw := To_Unbounded_Wide_Wide_String (Text);
      if Text'Length >= 2 and then Text (Pos .. Pos + 1) = "D:" then
         Pos := Pos + 2;
      end if;
      if not Read (4, Value) then
         return Result;
      end if;
      Result.Year := Value;
      --  Month, day, hour, minute, second: each present only if the previous is.
      for Part in Months .. Seconds loop
         exit when not Digit_At (Pos);
         if not Read (2, Value) or else not Store (Part, Value) then
            return Result;
         end if;
         Result.Precision := Part;
      end loop;
      if At_End then
         Result.Valid := True;
         return Result;
      end if;
      if not Read_Zone then
         return Result;
      end if;
      Result.Valid := True;
      return Result;
   end Parse_Date;

   function Text_Of (Value : Text_Value) return Wide_Wide_String is (To_Wide_Wide_String (Value.Text));

   procedure Get_Info
     (Doc      : Documents.Document;
      Info     : out Document_Info;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status)
   is
      State : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Op    : aliased Internal.Budgets.Operation;
   begin
      Info := (others => <>);
      Messages.Clear;
      Internal.Document_State.Begin_Query (State, Op, null, Result);
      if Result /= Success then
         Messages := Op.Messages.all;
         return;
      end if;
      declare
         Walk : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
         Dict : Objects.Object;

         procedure Read_Text (Key : String; Value : out Text_Value) is
            Item : Objects.Object;
         begin
            Value := (others => <>);
            if Result /= Success or else not Objects.Has_Key (Dict, Key) then
               return;
            end if;
            Walk.Direct (Objects.Get (Dict, Key), Item, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Item) = Objects.String_Object then
               Value := Decode_Text (Objects.Bytes (Item));
               if not Value.Valid then
                  Op.Note (Diag.Text_Invalid_Unicode, Diag.Warning);
               end if;
            elsif not Objects.Is_Null (Item) then
               Op.Note (Diag.Object_Malformed, Diag.Warning);
            end if;
         end Read_Text;

         procedure Read_Date (Key : String; Value : out Date_Value) is
            Raw : Text_Value;
         begin
            Value := (others => <>);
            Read_Text (Key, Raw);
            if Raw.Present then
               Value := Parse_Date (Text_Of (Raw));
               if not Value.Valid then
                  Op.Note (Diag.Object_Malformed, Diag.Warning);
               end if;
            end if;
         end Read_Date;
         --  Reads /Trapped into Info.Trapped.
         procedure Read_Trapped is
            Item : Objects.Object;
         begin
            Walk.Direct (Objects.Get (Dict, "Trapped"), Item, Result);
            if Result = Success then
               Info.Trapped :=
                 (if Objects.Is_Name (Item, "True") then Trapped
                  elsif Objects.Is_Name (Item, "False") then Not_Trapped
                  elsif Objects.Is_Name (Item, "Unknown") then Unknown
                  elsif Objects.Kind (Item) = Objects.Boolean_Object then
                    (if Objects.Boolean_Value (Item) then Trapped else Not_Trapped)
                  else Invalid);
            end if;
         end Read_Trapped;

         --  The Info dictionary key of a text entry.
         function Key_Name (Key : Info_Key) return String is
           (case Key is
               when Title => "Title", when Author => "Author", when Subject => "Subject",
               when Keywords => "Keywords", when Creator => "Creator", when Producer => "Producer");
      begin
         Walk.Direct (Objects.Get (State.Store.Index.Trailer, "Info"), Dict, Result);
         if Result /= Success then
            Messages := Op.Messages.all;
            return;
         end if;
         if Objects.Kind (Dict) /= Objects.Dictionary_Object then
            if not Objects.Is_Null (Dict) then
               Op.Note (Diag.Object_Malformed, Diag.Warning);
            end if;
            Messages := Op.Messages.all;
            return;
         end if;
         for Key in Info_Key loop
            declare
               Name : constant String := Key_Name (Key);
            begin
               Read_Text (Name, Info.Texts (Key));
            end;
         end loop;
         Read_Date ("CreationDate", Info.Creation_Date);
         Read_Date ("ModDate", Info.Modification_Date);
         if Result = Success and then Objects.Has_Key (Dict, "Trapped") then
            Read_Trapped;
         end if;
         Messages := Op.Messages.all;
      end;
   end Get_Info;

   function XMP (Doc : Documents.Document; Present : out Boolean; Result : out Status) return Byte_Array is
      State : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Op    : aliased Internal.Budgets.Operation;
   begin
      Present := False;
      Internal.Document_State.Begin_Query (State, Op, null, Result);
      if Result /= Success or else not Objects.Has_Key (State.Catalog, "Metadata") then
         return [];
      end if;
      declare
         Walk   : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
         Stream : Objects.Object;
         Data   : Internal.Byte_Buffers.Owned;
      begin
         Walk.Direct (Objects.Get (State.Catalog, "Metadata"), Stream, Result);
         if Result /= Success then
            return [];
         end if;
         if Objects.Kind (Stream) /= Objects.Stream_Object then
            Op.Fail (Diag.Object_Malformed, Invalid_Document, Result);
            return [];
         end if;
         Internal.Filters.Decode_Stream (Op, State.Store.Source.all, Stream, Data, Result);
         if Result /= Success then
            return [];
         end if;
         Present := True;
         return Data.Data.all;
      end;
   end XMP;

   function Effective_Version (Doc : Documents.Document) return Pdf_Version is
      State  : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Header : constant Pdf_Version := (Doc.Major_Version, Doc.Minor_Version);
      Name   : constant Objects.Object := Objects.Get (State.Catalog, "Version");
   begin
      if Objects.Kind (Name) = Objects.Name_Object then
         declare
            Text : constant String := Objects.Name_Text (Name);
         begin
            if Text'Length = 3 and then Text (Text'First) in '1' .. '2' and then Text (Text'First + 1) = '.'
              and then Text (Text'Last) in '0' .. '9'
            then
               declare
                  Candidate : constant Pdf_Version :=
                    (Character'Pos (Text (Text'First)) - Character'Pos ('0'),
                     Character'Pos (Text (Text'Last)) - Character'Pos ('0'));
               begin
                  if Candidate.Major > Header.Major
                    or else (Candidate.Major = Header.Major and then Candidate.Minor > Header.Minor)
                  then
                     return Candidate;
                  end if;
               end;
            end if;
         end;
      end if;
      return Header;
   end Effective_Version;

end Pdflib.Metadata;
