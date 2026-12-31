with Interfaces;
with Pdflib.Diagnostics;

package body Pdflib.Internal.Parser is

   use type Lexer.Token_Kind;
   use type Objects.Object_Kind;
   use type Interfaces.Unsigned_8;

   package Diag renames Pdflib.Diagnostics;

   overriding procedure Resolve_Length
     (Source : in out No_Indirect_Lengths;
      Ref    : Objects.Reference;
      Value  : out Long_Long_Integer;
      Result : out Status)
   is
      pragma Unreferenced (Source, Ref);
   begin
      Value := 0;
      Result := Invalid_Document;
   end Resolve_Length;

   function To_Text (Data : Byte_Array) return String is
   begin
      return Result : String (1 .. Data'Length) do
         for I in Data'Range loop
            Result (I - Data'First + 1) := Character'Val (Data (I));
         end loop;
      end return;
   end To_Text;

   procedure Fail (Op : in out Budgets.Operation; Id : Diag.Code; Offset : Byte_Count; Result : out Status) is
   begin
      Op.Fail (Id, Invalid_Document, Result, Long_Long_Integer (Offset));
   end Fail;

   procedure Charge_Bytes
     (Op : in out Budgets.Operation; Bytes : Byte_Count; Charged : in out Byte_Count; Result : out Status)
   is
   begin
      Op.Reserve_Work (Bytes, Result);
      if Result = Success then
         Charged := Charged + Bytes;
      end if;
   end Charge_Bytes;

   procedure Parse_Value
     (Lex     : in out Lexer.Lexer;
      Op      : in out Budgets.Operation;
      First   : Lexer.Token;
      Depth   : Natural;
      Repair  : Boolean;
      Item    : out Objects.Object;
      Charged : in out Byte_Count;
      Result  : out Status);

   --  After an integer token: "N G R" is a reference; otherwise rewind.
   procedure Integer_Or_Reference
     (Lex     : in out Lexer.Lexer;
      Op      : in out Budgets.Operation;
      First   : Lexer.Token;
      Item    : out Objects.Object;
      Result  : out Status)
   is
      Saved  : constant Byte_Count := Lex.Position;
      Second : Lexer.Token;
      Third  : Lexer.Token;
   begin
      Item := Objects.Make_Integer (First.Integer);
      Lex.Next (Second, Result);
      if Result /= Success then
         return;
      end if;
      if Second.Kind = Lexer.Integer_Token then
         Lex.Next (Third, Result);
         if Result /= Success then
            return;
         end if;
         if Lex.Is_Keyword (Third, "R") then
            if First.Integer < 1 or else First.Integer > Long_Long_Integer (Op.Profile.Max_Object_Number)
              or else Second.Integer < 0 or else Second.Integer > 65_535
            then
               Fail (Op, Diag.Object_Malformed, First.Start, Result);
               return;
            end if;
            Item := Objects.Make_Reference
              ((Number => Objects.Object_Number (First.Integer),
                Generation => Objects.Generation_Number (Second.Integer)));
            return;
         end if;
      end if;
      Lex.Seek (Saved);
      Result := Success;
   end Integer_Or_Reference;

   procedure Parse_Array
     (Lex     : in out Lexer.Lexer;
      Op      : in out Budgets.Operation;
      Start   : Byte_Count;
      Depth   : Natural;
      Repair  : Boolean;
      Item    : out Objects.Object;
      Charged : in out Byte_Count;
      Result  : out Status)
   is
      Builder : Objects.Array_Builder;
      Current : Lexer.Token;
      Element : Objects.Object;
   begin
      Item := Objects.Null_Value;
      loop
         Lex.Next (Current, Result);
         if Result /= Success then
            return;
         end if;
         case Current.Kind is
            when Lexer.Array_Close =>
               Builder.Finish (Item);
               return;
            when Lexer.End_Of_Input =>
               Fail (Op, Diag.Object_Malformed, Start, Result);
               return;
            when others =>
               if Builder.Count >= Natural (Op.Profile.Container_Entries) then
                  Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result, Long_Long_Integer (Start));
                  return;
               end if;
               Parse_Value (Lex, Op, Current, Depth + 1, Repair, Element, Charged, Result);
               if Result /= Success then
                  return;
               end if;
               Charge_Bytes (Op, 64, Charged, Result);
               if Result /= Success then
                  return;
               end if;
               Builder.Append (Element);
         end case;
      end loop;
   end Parse_Array;

   procedure Parse_Dictionary
     (Lex     : in out Lexer.Lexer;
      Op      : in out Budgets.Operation;
      Start   : Byte_Count;
      Depth   : Natural;
      Repair  : Boolean;
      Item    : out Objects.Object;
      Charged : in out Byte_Count;
      Result  : out Status)
   is
      Builder  : Objects.Dictionary_Builder;
      Current  : Lexer.Token;
      Value    : Objects.Object;
      Inserted : Boolean;
      Repeats  : Natural := 0;           --  entries whose key was there already (Repair)
      First_Repeat : Byte_Count := 0;    --  where the first of them starts
   begin
      Item := Objects.Null_Value;
      loop
         Lex.Next (Current, Result);
         if Result /= Success then
            return;
         end if;
         case Current.Kind is
            when Lexer.Dictionary_Close =>
               if Repeats > 0 then
                  Op.Note (Diag.Duplicate_Key_Repaired, Diag.Warning, Long_Long_Integer (First_Repeat),
                           [Long_Long_Integer (Repeats)]);
               end if;
               Builder.Finish (Item);
               return;
            when Lexer.Name_Token =>
               declare
                  Key : constant String := To_Text (Lex.Text);
                  Key_Start : constant Byte_Count := Current.Start;
               begin
                  if Builder.Count >= Natural (Op.Profile.Container_Entries) then
                     Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result, Long_Long_Integer (Start));
                     return;
                  end if;
                  Lex.Next (Current, Result);
                  if Result /= Success then
                     return;
                  end if;
                  if Current.Kind in Lexer.End_Of_Input | Lexer.Dictionary_Close then
                     Fail (Op, Diag.Object_Malformed, Key_Start, Result);
                     return;
                  end if;
                  Parse_Value (Lex, Op, Current, Depth + 1, Repair, Value, Charged, Result);
                  if Result /= Success then
                     return;
                  end if;
                  Charge_Bytes (Op, 112 + Byte_Count (Key'Length), Charged, Result);
                  if Result /= Success then
                     return;
                  end if;
                  Builder.Insert (Key, Value, Inserted);
                  if not Inserted then
                     if not Repair then
                        Fail (Op, Diag.Duplicate_Key, Key_Start, Result);
                        return;
                     end if;
                     Builder.Replace (Key, Value);
                     Repeats := Repeats + 1;
                     First_Repeat := (if Repeats = 1 then Key_Start else First_Repeat);
                  end if;
               end;
            when others =>
               --  Keys must be names (§7.3.7).
               Fail (Op, Diag.Object_Malformed, Current.Start, Result);
               return;
         end case;
      end loop;
   end Parse_Dictionary;

   --  The value of the keyword First: true, false or null.
   procedure Keyword_Value
     (Lex    : Lexer.Lexer;
      Op     : in out Budgets.Operation;
      First  : Lexer.Token;
      Item   : in out Objects.Object;
      Result : out Status)
   is
   begin
      if Lex.Is_Keyword (First, "true") then
         Item := Objects.Make_Boolean (True);
         Result := Success;
      elsif Lex.Is_Keyword (First, "false") then
         Item := Objects.Make_Boolean (False);
         Result := Success;
      elsif Lex.Is_Keyword (First, "null") then
         Result := Success;
      else
         Fail (Op, Diag.Object_Malformed, First.Start, Result);
      end if;
   end Keyword_Value;

   procedure Parse_Value
     (Lex     : in out Lexer.Lexer;
      Op      : in out Budgets.Operation;
      First   : Lexer.Token;
      Depth   : Natural;
      Repair  : Boolean;
      Item    : out Objects.Object;
      Charged : in out Byte_Count;
      Result  : out Status)
   is
   begin
      Item := Objects.Null_Value;
      if Depth > Natural (Op.Profile.Object_Nesting) then
         Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result, Long_Long_Integer (First.Start));
         return;
      end if;
      case First.Kind is
         when Lexer.Integer_Token =>
            Integer_Or_Reference (Lex, Op, First, Item, Result);
         when Lexer.Real_Token =>
            Item := Objects.Make_Real (First.Real);
            Result := Success;
         when Lexer.Name_Token =>
            Charge_Bytes (Op, 96 + Byte_Count (Lex.Text'Length), Charged, Result);
            if Result = Success then
               Item := Objects.Make_Name (Lex.Text);
            end if;
         when Lexer.String_Token | Lexer.Hex_String_Token =>
            Charge_Bytes (Op, 96 + Byte_Count (Lex.Text'Length), Charged, Result);
            if Result = Success then
               Item := Objects.Make_String (Lex.Text, Hex => First.Kind = Lexer.Hex_String_Token);
            end if;
         when Lexer.Array_Open =>
            Parse_Array (Lex, Op, First.Start, Depth, Repair, Item, Charged, Result);
         when Lexer.Dictionary_Open =>
            Parse_Dictionary (Lex, Op, First.Start, Depth, Repair, Item, Charged, Result);
         when Lexer.Keyword_Token =>
            Keyword_Value (Lex, Op, First, Item, Result);
         when Lexer.End_Of_Input | Lexer.Array_Close | Lexer.Dictionary_Close
            | Lexer.Brace_Open | Lexer.Brace_Close =>
            Fail (Op, Diag.Object_Malformed, First.Start, Result);
      end case;
   end Parse_Value;

   procedure Parse_Object_From
     (Lex     : in out Lexer.Lexer;
      Op      : in out Budgets.Operation;
      First   : Lexer.Token;
      Item    : out Objects.Object;
      Charged : out Byte_Count;
      Result  : out Status;
      Repair  : Boolean := False)
   is
   begin
      Charged := 0;
      Parse_Value (Lex, Op, First, 0, Repair, Item, Charged, Result);
      if Result /= Success and then Charged > 0 then
         Op.Release_Work (Charged);
         Charged := 0;
      end if;
   end Parse_Object_From;

   procedure Parse_Object
     (Lex     : in out Lexer.Lexer;
      Op      : in out Budgets.Operation;
      Item    : out Objects.Object;
      Charged : out Byte_Count;
      Result  : out Status;
      Repair  : Boolean := False)
   is
      First : Lexer.Token;
   begin
      Charged := 0;
      Item := Objects.Null_Value;
      Lex.Next (First, Result);
      if Result /= Success then
         return;
      end if;
      Parse_Object_From (Lex, Op, First, Item, Charged, Result, Repair);
   end Parse_Object;

   --  Expects the keyword Word as the next token.
   procedure Expect_Keyword (Lex : in out Lexer.Lexer; Op : in out Budgets.Operation; Word : String;
                             Result : out Status)
   is
      Current : Lexer.Token;
   begin
      Lex.Next (Current, Result);
      if Result = Success and then not Lex.Is_Keyword (Current, Word) then
         Fail (Op, (if Word = "endstream" then Diag.Stream_Terminator_Missing else Diag.Object_Malformed),
               Current.Start, Result);
      end if;
   end Expect_Keyword;

   procedure Parse_Indirect
     (Lex      : in out Lexer.Lexer;
      Op       : in out Budgets.Operation;
      Expected : Objects.Reference;
      Lengths  : in out Length_Source'Class;
      Item     : out Objects.Object;
      Charged  : out Byte_Count;
      Result   : out Status;
      Repair   : Boolean := False)
   is
      Header_Start : Byte_Count;
      Number_Token : Lexer.Token;
      Gen_Token    : Lexer.Token;
      Obj_Token    : Lexer.Token;
      After        : Lexer.Token;

      procedure Clean_Fail (Id : Diag.Code; Offset : Byte_Count; Value : Status := Invalid_Document) is
      begin
         if Charged > 0 then
            Op.Release_Work (Charged);
            Charged := 0;
         end if;
         Item := Objects.Null_Value;
         Op.Fail (Id, Value, Result, Long_Long_Integer (Offset));
      end Clean_Fail;

      --  Whether the header is not "Number Generation obj" of Expected.
      function Header_Mismatch return Boolean is
        (Number_Token.Kind /= Lexer.Integer_Token or else Gen_Token.Kind /= Lexer.Integer_Token
         or else not Lex.Is_Keyword (Obj_Token, "obj")
         or else Number_Token.Integer /= Long_Long_Integer (Expected.Number)
         or else Gen_Token.Integer /= Long_Long_Integer (Expected.Generation));

      --  Stream framing (§7.3.8.1).
      procedure Read_Stream is
         Dictionary : constant Objects.Object := Item;
         Data_Start : Byte_Count := Lex.Position;
         Value      : Byte;
         Length     : Long_Long_Integer := -1;
         Length_Obj : constant Objects.Object := Objects.Get (Dictionary, "Length");
         Declared   : Long_Long_Integer := -1;   --  /Length as declared, -1 when not a usable integer
         Usable     : Boolean := False;          --  Length is worth trying
         Data_End   : Byte_Count := Data_Start;
         Cursor     : Byte_Count := Data_Start;  --  where endstream is expected
         Found      : Boolean;
         Repaired   : Boolean := False;          --  the data was delimited by scanning
         To_End     : Boolean := False;          --  ... and runs to the end of the input
         Was_Quiet  : constant Boolean := Op.Is_Quiet;

         --  Failures that end the operation rather than make the length unusable.
         function Fatal (Value : Status) return Boolean is
           (Value in Resource_Limit_Exceeded | Cancelled | IO_Error | Internal_Error);

         --  Whether "endstream" follows At_End after an optional EOL; Cursor is where it must start.
         --  Result is not Success only for a failure that ends the operation, or (without
         --  Repair) when the lexer rejected the bytes there.
         procedure Check_End (At_End : Byte_Count; Is_There : out Boolean) is
            Keyword : Lexer.Token;
            Probe   : Status;
         begin
            Is_There := False;
            Cursor := At_End;
            Result := Success;
            if Cursor < Lex.Limit then
               Lex.Raw_Byte (Cursor, Value, Probe);
               if Probe /= Success then
                  Clean_Fail (Diag.Stream_Terminator_Missing, Cursor, Probe);
                  return;
               end if;
               if Value = 13 then
                  Cursor := Cursor + 1;
                  if Cursor < Lex.Limit then
                     Lex.Raw_Byte (Cursor, Value, Probe);
                     if Probe = Success and then Value = 10 then
                        Cursor := Cursor + 1;
                     end if;
                  end if;
               elsif Value = 10 then
                  Cursor := Cursor + 1;
               end if;
            end if;
            Lex.Seek (Cursor);
            if Repair then
               Op.Set_Quiet (True);
            end if;
            Lex.Next (Keyword, Probe);
            Op.Set_Quiet (Was_Quiet);
            if Probe = Success then
               Is_There := Lex.Is_Keyword (Keyword, "endstream") and then Keyword.Start = Cursor;
            elsif Fatal (Probe) then
               Clean_Fail (Diag.Stream_Terminator_Missing, Cursor, Probe);
            end if;
         end Check_End;

         --  Repair: the data ends before the EOL that precedes the first
         --  "endstream" after Data_Start, or at the end of the input when there
         --  is none; at most Encoded_Stream_Bytes are scanned.
         procedure Scan_End is
            Word    : constant String := "endstream";
            Ceiling : constant Byte_Count :=
              Byte_Count'Min (Lex.Limit, Data_Start + Op.Profile.Encoded_Stream_Bytes + 2 + Word'Length);
            P       : Byte_Count := Data_Start;
            Match   : Boolean;

            --  Whether Word starts at From; Result /= Success when the bytes cannot be read.
            procedure Match_Word (From : Byte_Count; Match : out Boolean) is
               Probe  : Status;
               Next_B : Byte;
            begin
               Match := True;
               for K in Word'Range loop
                  Lex.Raw_Byte (From + Byte_Count (K - Word'First), Next_B, Probe);
                  if Probe /= Success then
                     Clean_Fail (Diag.Stream_Terminator_Missing, From, Probe);
                     return;
                  end if;
                  if Next_B /= Character'Pos (Word (K)) then
                     Match := False;
                     exit;
                  end if;
               end loop;
            end Match_Word;

            --  Excludes the EOL before endstream at Data_End from the data.
            procedure Trim_EOL is
               Probe  : Status;
               Next_B : Byte;
            begin
               if Data_End > Data_Start then
                  Lex.Raw_Byte (Data_End - 1, Next_B, Probe);
                  if Probe = Success and then Next_B = 10 then
                     Data_End := Data_End - 1;
                     if Data_End > Data_Start then
                        Lex.Raw_Byte (Data_End - 1, Next_B, Probe);
                        if Probe = Success and then Next_B = 13 then
                           Data_End := Data_End - 1;
                        end if;
                     end if;
                  elsif Probe = Success and then Next_B = 13 then
                     Data_End := Data_End - 1;
                  end if;
               end if;
            end Trim_EOL;
         begin
            Repaired := True;
            Result := Success;
            while P + Word'Length <= Ceiling loop
               if (P - Data_Start) mod 256 = 0 then
                  Op.Charge (1, Result);
                  if Result /= Success then
                     Item := Objects.Null_Value;
                     return;
                  end if;
               end if;
               Match_Word (P, Match);
               if Result /= Success then
                  return;
               end if;
               if Match then
                  Data_End := P;
                  Trim_EOL;
                  if Data_End - Data_Start > Op.Profile.Encoded_Stream_Bytes then
                     Clean_Fail (Diag.Limit_Exceeded, Header_Start, Resource_Limit_Exceeded);
                     return;
                  end if;
                  Lex.Seek (P + Word'Length);
                  return;
               end if;
               P := P + 1;
            end loop;
            if Ceiling < Lex.Limit then
               Clean_Fail (Diag.Limit_Exceeded, Header_Start, Resource_Limit_Exceeded);
               return;
            end if;
            Data_End := Lex.Limit;   --  no endstream before the end of the input
            To_End := True;
            Lex.Seek (Lex.Limit);
         end Scan_End;

         --  "stream" must be followed by CR LF or LF, not CR alone; sets Data_Start.
         procedure Stream_EOL is
         begin
            Lex.Raw_Byte (Data_Start, Value, Result);
            if Result /= Success then
               Clean_Fail (Diag.Stream_Length_Invalid, Data_Start, Result);
               return;
            end if;
            if Value = 13 then
               Lex.Raw_Byte (Data_Start + 1, Value, Result);
               if Result /= Success or else Value /= 10 then
                  Clean_Fail (Diag.Stream_Length_Invalid, Data_Start);
                  return;
               end if;
               Data_Start := Data_Start + 2;
            elsif Value = 10 then
               Data_Start := Data_Start + 1;
            else
               Clean_Fail (Diag.Stream_Length_Invalid, Data_Start);
               return;
            end if;
         end Stream_EOL;

         --  /Length: direct, or resolved through Lengths. With Repair an unusable value is not an
         --  error: the data is delimited by scanning.
         procedure Read_Length (Proceed : out Boolean) is
         begin
            Proceed := True;
            case Objects.Kind (Length_Obj) is
               when Objects.Integer_Object =>
                  Length := Objects.Integer_Value (Length_Obj);
                  Usable := True;
               when Objects.Reference_Object =>
                  if Repair then
                     Op.Set_Quiet (True);
                  end if;
                  Lengths.Resolve_Length (Objects.Reference_Value (Length_Obj), Length, Result);
                  Op.Set_Quiet (Was_Quiet);
                  if Result = Success then
                     Usable := True;
                  elsif not Repair or else Fatal (Result) then
                     Clean_Fail (Diag.Stream_Length_Invalid, Header_Start, Result);
                     Proceed := False;
                     return;
                  end if;
               when others =>
                  if not Repair then
                     Clean_Fail (Diag.Stream_Length_Invalid, Header_Start);
                     Proceed := False;
                     return;
                  end if;
            end case;
         end Read_Length;

         --  Whether the length read is usable for the input and the profile.
         procedure Check_Length (Proceed : out Boolean) is
         begin
            Proceed := True;
            Declared := (if Usable then Length else -1);

            if Usable and then Length < 0 then
               if not Repair then
                  Clean_Fail (Diag.Stream_Length_Invalid, Header_Start);
                  Proceed := False;
                  return;
               end if;
               Usable := False;
            end if;
            if Usable and then Byte_Count (Length) > Lex.Limit - Data_Start then
               if not Repair then
                  Clean_Fail ((if Long_Long_Integer (Op.Profile.Encoded_Stream_Bytes) < Length then Diag.Limit_Exceeded
                               else Diag.Stream_Length_Invalid), Header_Start,
                              (if Long_Long_Integer (Op.Profile.Encoded_Stream_Bytes) < Length
                               then Resource_Limit_Exceeded else Invalid_Document));
                  Proceed := False;
                  return;
               end if;
               Usable := False;   --  beyond the input
            end if;
            if Usable and then Long_Long_Integer (Op.Profile.Encoded_Stream_Bytes) < Length then
               Clean_Fail (Diag.Limit_Exceeded, Header_Start, Resource_Limit_Exceeded);
               Proceed := False;
               return;
            end if;
         end Check_Length;

         --  After the data: optional EOL, then endstream (found by scanning when needed).
         procedure Delimit_Data (Proceed : out Boolean) is
         begin
            Proceed := True;
            if Usable then
               Data_End := Data_Start + Byte_Count (Length);
               Check_End (Data_End, Found);
               if Result /= Success then
                  Proceed := False;
                  return;
               end if;
               if not Found then
                  if not Repair then
                     Clean_Fail (Diag.Stream_Terminator_Missing, Cursor);
                     Proceed := False;
                     return;
                  end if;
                  Usable := False;
               end if;
            end if;
            if not Usable then
               Scan_End;
               if Result /= Success then
                  Proceed := False;
                  return;
               end if;
               Op.Note (Diag.Stream_Length_Repaired, Diag.Warning, Long_Long_Integer (Data_Start),
                        Arguments => [Long_Long_Integer (Data_End - Data_Start), Declared],
                        Object => Long_Long_Integer (Expected.Number),
                        Generation => Long_Long_Integer (Expected.Generation));
            end if;
         end Delimit_Data;

         --  After endstream: endobj (optional for a repaired stream).
         procedure Finish_Object (Proceed : out Boolean) is
         begin
            Proceed := True;
            if Repaired then
               --  A repaired stream need not be followed by endobj.
               if not To_End then
                  declare
                     Keyword : Lexer.Token;
                  begin
                     Op.Set_Quiet (True);
                     Lex.Next (Keyword, Result);
                     Op.Set_Quiet (Was_Quiet);
                     if Fatal (Result) then
                        Clean_Fail (Diag.Object_Malformed, Lex.Position, Result);
                        Proceed := False;
                        return;
                     end if;
                  end;
               end if;
            else
               Expect_Keyword (Lex, Op, "endobj", Result);
               if Result /= Success then
                  Clean_Fail (Diag.Object_Malformed, Lex.Position, Result);
                  Proceed := False;
                  return;
               end if;
            end if;
         end Finish_Object;

         Proceed : Boolean;
      begin
         if Objects.Has_Key (Dictionary, "F") or else Objects.Has_Key (Dictionary, "FFilter")
           or else Objects.Has_Key (Dictionary, "FDecodeParms")
         then
            Clean_Fail (Diag.External_Stream_Rejected, Header_Start, Unsupported_Feature);
            return;
         end if;
         Stream_EOL;
         if Result /= Success then
            return;
         end if;
         Read_Length (Proceed);
         if not Proceed then
            return;
         end if;
         Check_Length (Proceed);
         if not Proceed then
            return;
         end if;
         Delimit_Data (Proceed);
         if not Proceed then
            return;
         end if;
         Finish_Object (Proceed);
         if not Proceed then
            return;
         end if;
         Item := Objects.Make_Stream (Dictionary, Data_Start, Data_End - Data_Start, Expected.Number,
                                      Expected.Generation);
         Result := Success;
      end Read_Stream;
   begin
      Charged := 0;
      Item := Objects.Null_Value;
      Lex.Next (Number_Token, Result);
      if Result /= Success then
         return;
      end if;
      Header_Start := Number_Token.Start;
      Lex.Next (Gen_Token, Result);
      if Result /= Success then
         return;
      end if;
      Lex.Next (Obj_Token, Result);
      if Result /= Success then
         return;
      end if;
      if Header_Mismatch then
         Clean_Fail (Diag.Object_Header_Mismatch, Header_Start);
         return;
      end if;

      Parse_Object (Lex, Op, Item, Charged, Result, Repair);
      if Result /= Success then
         return;
      end if;

      Lex.Next (After, Result);
      if Result /= Success then
         Clean_Fail (Diag.Object_Malformed, Header_Start, Result);
         return;
      end if;

      if Lex.Is_Keyword (After, "endobj") then
         Result := Success;
         return;
      end if;

      if not Lex.Is_Keyword (After, "stream") or else Objects.Kind (Item) /= Objects.Dictionary_Object then
         Clean_Fail (Diag.Object_Malformed, After.Start);
         return;
      end if;

      Read_Stream;
   end Parse_Indirect;

end Pdflib.Internal.Parser;
