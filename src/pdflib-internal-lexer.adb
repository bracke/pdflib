with Pdflib.Diagnostics;

package body Pdflib.Internal.Lexer is

   use type Diagnostics.Code;
   use type Interfaces.Unsigned_8;
   use type Ada.Containers.Count_Type;

   procedure Initialize
     (Item   : in out Lexer;
      Source : not null access Sources.Source;
      Op     : not null access Budgets.Operation;
      Start  : Byte_Count;
      Limit  : Byte_Count)
   is
   begin
      --  The spec contract requires Source and Op to outlive the lexer.
      Item.Source := Source.all'Unchecked_Access;
      Item.Op := Op.all'Unchecked_Access;
      Item.Start := Start;
      Item.Limit := Byte_Count'Min (Limit, Source.Length);
      Item.Position := Start;
      Item.Window_Base := 0;
      Item.Window_Used := 0;
      Item.Text.Clear;
   end Initialize;

   function Position (Item : Lexer) return Byte_Count is (Item.Position);

   function Limit (Item : Lexer) return Byte_Count is (Item.Limit);

   procedure Seek (Item : in out Lexer; Offset : Byte_Count) is
   begin
      Item.Position := Offset;
   end Seek;

   procedure Fail
     (Item : in out Lexer; Id : Diagnostics.Code; Offset : Byte_Count; Result : out Status)
   is
      Value : constant Status :=
        (if Id = Diagnostics.Limit_Exceeded then Resource_Limit_Exceeded else Invalid_Document);
   begin
      Item.Op.Fail (Id, Value, Result, Long_Long_Integer (Offset));
   end Fail;

   --  Makes Offset available in the window. Result /= Success on I/O failure.
   procedure Fetch (Item : in out Lexer; Offset : Byte_Count; Value : out Byte; Result : out Status) is
   begin
      if Item.Window_Used > 0
        and then Offset >= Item.Window_Base
        and then Offset < Item.Window_Base + Byte_Count (Item.Window_Used)
      then
         Value := Item.Window (Item.Window'First + Natural (Offset - Item.Window_Base));
         Result := Success;
         return;
      end if;
      declare
         Count : constant Natural := Natural (Byte_Count'Min (Byte_Count (Window_Size), Item.Limit - Offset));
      begin
         Item.Op.Charge (1, Result);
         if Result /= Success then
            Value := 0;
            return;
         end if;
         Item.Source.Read_At (Offset, Item.Window (1 .. Count), Result);
         if Result /= Success then
            Item.Window_Used := 0;
            Value := 0;
            Item.Op.Note (Diagnostics.Source_Read_Failed, Diagnostics.Error, Long_Long_Integer (Offset));
            Result := IO_Error;
            return;
         end if;
         Item.Window_Base := Offset;
         Item.Window_Used := Count;
         Value := Item.Window (1);
      end;
   end Fetch;

   procedure Raw_Byte (Item : in out Lexer; Offset : Byte_Count; Value : out Byte; Result : out Status) is
   begin
      if Offset >= Item.Limit then
         Value := 0;
         Fail (Item, Diagnostics.Token_Malformed, Offset, Result);
         return;
      end if;
      Fetch (Item, Offset, Value, Result);
   end Raw_Byte;

   --  Current byte; Available is False at the limit.
   procedure Peek (Item : in out Lexer; Value : out Byte; Available : out Boolean; Result : out Status) is
   begin
      if Item.Position >= Item.Limit then
         Value := 0;
         Available := False;
         Result := Success;
         return;
      end if;
      Available := True;
      Fetch (Item, Item.Position, Value, Result);
   end Peek;

   procedure Skip_Space (Item : in out Lexer; Result : out Status) is
      Value     : Byte;
      Available : Boolean;
   begin
      loop
         Peek (Item, Value, Available, Result);
         if Result /= Success or else not Available then
            return;
         end if;
         if Is_Whitespace (Value) then
            Item.Position := Item.Position + 1;
         elsif Value = Character'Pos ('%') then
            loop
               Item.Position := Item.Position + 1;
               Peek (Item, Value, Available, Result);
               if Result /= Success or else not Available then
                  return;
               end if;
               exit when Value in 10 | 13;
            end loop;
         else
            return;
         end if;
      end loop;
   end Skip_Space;

   function Text (Item : Lexer) return Byte_Array is
   begin
      return Result : Byte_Array (1 .. Natural (Item.Text.Length)) do
         for I in Result'Range loop
            Result (I) := Item.Text (I);
         end loop;
      end return;
   end Text;

   function Is_Keyword (Item : Lexer; Current : Token; Word : String) return Boolean is
   begin
      if Current.Kind /= Keyword_Token or else Natural (Item.Text.Length) /= Word'Length then
         return False;
      end if;
      for I in Word'Range loop
         if Item.Text (I - Word'First + 1) /= Character'Pos (Word (I)) then
            return False;
         end if;
      end loop;
      return True;
   end Is_Keyword;

   procedure Append (Item : in out Lexer; Value : Byte; Start : Byte_Count; Result : out Status) is
   begin
      if Byte_Count (Item.Text.Length) >= Item.Op.Profile.Token_Bytes then
         Fail (Item, Diagnostics.Limit_Exceeded, Start, Result);
         return;
      end if;
      Item.Text.Append (Value);
      Result := Success;
   end Append;

   function Hex_Value (Value : Byte) return Integer is
     (case Value is
         when Character'Pos ('0') .. Character'Pos ('9') => Integer (Value) - Character'Pos ('0'),
         when Character'Pos ('a') .. Character'Pos ('f') => Integer (Value) - Character'Pos ('a') + 10,
         when Character'Pos ('A') .. Character'Pos ('F') => Integer (Value) - Character'Pos ('A') + 10,
         when others => -1);

   procedure Literal_String (Item : in out Lexer; Start : Byte_Count; Result : out Status) is
      Depth     : Natural := 1;
      Value     : Byte;
      Available : Boolean;

      procedure Take (Result : out Status) is
      begin
         Peek (Item, Value, Available, Result);
         if Result = Success and then not Available then
            Fail (Item, Diagnostics.Token_Malformed, Start, Result);
         elsif Result = Success then
            Item.Position := Item.Position + 1;
         end if;
      end Take;

      --  After a CR: a following LF belongs to the same EOL.
      procedure Skip_Line_Feed is
      begin
         Peek (Item, Value, Available, Result);
         if Result = Success and then Available and then Value = 10 then
            Item.Position := Item.Position + 1;
         end if;
      end Skip_Line_Feed;

      --  \ddd: up to three octal digits, the first one in Value.
      procedure Octal_Escape is
         Code : Natural := Natural (Value) - Character'Pos ('0');
      begin
         for Digit in 2 .. 3 loop
            Peek (Item, Value, Available, Result);
            if Result /= Success then
               return;
            end if;
            exit when not Available or else Value not in Character'Pos ('0') .. Character'Pos ('7');
            Code := Code * 8 + Natural (Value) - Character'Pos ('0');
            Item.Position := Item.Position + 1;
         end loop;
         --  High-order overflow of \ddd is ignored (§7.3.4.2).
         Append (Item, Byte (Code mod 256), Start, Result);
      end Octal_Escape;

      --  The escape sequence after a backslash.
      procedure Escape is
      begin
         Take (Result);
         if Result /= Success then
            return;
         end if;
         case Value is
            when Character'Pos ('n') => Append (Item, 10, Start, Result);
            when Character'Pos ('r') => Append (Item, 13, Start, Result);
            when Character'Pos ('t') => Append (Item, 9, Start, Result);
            when Character'Pos ('b') => Append (Item, 8, Start, Result);
            when Character'Pos ('f') => Append (Item, 12, Start, Result);
            when Character'Pos ('(') | Character'Pos (')') | Character'Pos ('\') =>
               Append (Item, Value, Start, Result);
            when Character'Pos ('0') .. Character'Pos ('7') =>
               Octal_Escape;
            when 13 =>
               --  Line continuation: backslash EOL produces nothing; CR LF is one EOL.
               Skip_Line_Feed;
            when 10 =>
               Result := Success;
            when others =>
               --  An unknown escape: the backslash is ignored.
               Append (Item, Value, Start, Result);
         end case;
      end Escape;
   begin
      loop
         Take (Result);
         if Result /= Success then
            return;
         end if;
         case Value is
            when Character'Pos ('\') =>
               Escape;
            when Character'Pos ('(') =>
               Depth := Depth + 1;
               Append (Item, Value, Start, Result);
            when Character'Pos (')') =>
               Depth := Depth - 1;
               if Depth = 0 then
                  Result := Success;
                  return;
               end if;
               Append (Item, Value, Start, Result);
            when 13 =>
               --  Unescaped EOL in any form is read as a single LF.
               Skip_Line_Feed;
               if Result = Success then
                  Append (Item, 10, Start, Result);
               end if;
            when others =>
               Append (Item, Value, Start, Result);
         end case;
         if Result /= Success then
            return;
         end if;
      end loop;
   end Literal_String;

   procedure Hex_String (Item : in out Lexer; Start : Byte_Count; Result : out Status) is
      Value     : Byte;
      Available : Boolean;
      High      : Integer := -1;
   begin
      loop
         Peek (Item, Value, Available, Result);
         if Result /= Success then
            return;
         elsif not Available then
            Fail (Item, Diagnostics.Token_Malformed, Start, Result);
            return;
         end if;
         Item.Position := Item.Position + 1;
         if Value = Character'Pos ('>') then
            if High >= 0 then
               --  Odd final nibble: pad with 0 (§7.3.4.3).
               Append (Item, Byte (High * 16), Start, Result);
            end if;
            return;
         elsif not Is_Whitespace (Value) then
            declare
               Digit : constant Integer := Hex_Value (Value);
            begin
               if Digit < 0 then
                  Fail (Item, Diagnostics.Token_Malformed, Item.Position - 1, Result);
                  return;
               end if;
               if High < 0 then
                  High := Digit;
               else
                  Append (Item, Byte (High * 16 + Digit), Start, Result);
                  if Result /= Success then
                     return;
                  end if;
                  High := -1;
               end if;
            end;
         end if;
      end loop;
   end Hex_String;

   procedure Name (Item : in out Lexer; Start : Byte_Count; Result : out Status) is
      Value     : Byte;
      Available : Boolean;
   begin
      loop
         Peek (Item, Value, Available, Result);
         if Result /= Success or else not Available or else not Is_Regular (Value) then
            return;
         end if;
         Item.Position := Item.Position + 1;
         if Value = Character'Pos ('#') then
            declare
               Hex_Digits : array (1 .. 2) of Integer;
            begin
               for D of Hex_Digits loop
                  Peek (Item, Value, Available, Result);
                  if Result /= Success then
                     return;
                  end if;
                  D := (if Available then Hex_Value (Value) else -1);
                  if D < 0 then
                     Fail (Item, Diagnostics.Token_Malformed, Item.Position, Result);
                     return;
                  end if;
                  Item.Position := Item.Position + 1;
               end loop;
               if Hex_Digits (1) = 0 and then Hex_Digits (2) = 0 then
                  --  The null byte cannot be part of a name (§7.3.5).
                  Fail (Item, Diagnostics.Token_Malformed, Item.Position - 3, Result);
                  return;
               end if;
               Append (Item, Byte (Hex_Digits (1) * 16 + Hex_Digits (2)), Start, Result);
            end;
         else
            Append (Item, Value, Start, Result);
         end if;
         if Result /= Success then
            return;
         end if;
      end loop;
   end Name;

   --  Classifies a regular-character run as a number or a keyword.
   procedure Number_Or_Keyword
     (Item : in out Lexer; Start : Byte_Count; Current : in out Token; Result : out Status)
   is
      Data       : constant Byte_Array := Text (Item);
      First      : constant Byte := Data (Data'First);
      Index      : Positive := Data'First;
      Negative   : Boolean := False;
      Seen_Point : Boolean := False;
      Digit_Count     : Natural := 0;
      Mantissa   : Long_Long_Integer := 0;
      Overflow   : Boolean := False;
      Fraction   : Natural := 0;
      Float_Acc  : Long_Float := 0.0;

      --  Reads the digits and the point from Index on; Result /= Success when malformed.
      procedure Scan_Digits is
      begin
         Result := Success;
         for I in Index .. Data'Last loop
            if Data (I) = Character'Pos ('.') then
               if Seen_Point then
                  Fail (Item, Diagnostics.Token_Malformed, Start, Result);
                  return;
               end if;
               Seen_Point := True;
            elsif Data (I) in Character'Pos ('0') .. Character'Pos ('9') then
               declare
                  D : constant Long_Long_Integer := Long_Long_Integer (Data (I)) - Character'Pos ('0');
               begin
                  Digit_Count := Digit_Count + 1;
                  if Seen_Point then
                     Fraction := Fraction + 1;
                  end if;
                  Float_Acc := Float_Acc * 10.0 + Long_Float (D);
                  if not Overflow and then Mantissa <= (Long_Long_Integer'Last - D) / 10 then
                     Mantissa := Mantissa * 10 + D;
                  else
                     Overflow := True;
                  end if;
               end;
            else
               --  Exponents, commas and other characters are not PDF number syntax.
               Fail (Item, Diagnostics.Token_Malformed, Start, Result);
               return;
            end if;
         end loop;
      end Scan_Digits;

      --  The real number read; Result /= Success when out of range.
      procedure Make_Real is
         Value : Long_Float := (if Overflow then Float_Acc else Long_Float (Mantissa));
      begin
         Value := Value / 10.0 ** Fraction;
         if not Value'Valid or else Value > Long_Float'Last / 2.0 then
            Fail (Item, Diagnostics.Number_Out_Of_Range, Start, Result);
            return;
         end if;
         Current.Kind := Real_Token;
         Current.Real := (if Negative then -Value else Value);
         Result := Success;
      end Make_Real;
   begin
      if First not in Character'Pos ('0') .. Character'Pos ('9') | Character'Pos ('+') | Character'Pos ('-')
        | Character'Pos ('.')
      then
         Current.Kind := Keyword_Token;
         Result := Success;
         return;
      end if;
      if Byte_Count (Data'Length) > Item.Op.Profile.Numeric_Token_Bytes then
         Fail (Item, Diagnostics.Limit_Exceeded, Start, Result);
         return;
      end if;
      if First in Character'Pos ('+') | Character'Pos ('-') then
         Negative := First = Character'Pos ('-');
         Index := Index + 1;
      end if;
      Scan_Digits;
      if Result /= Success then
         return;
      end if;
      if Digit_Count = 0 then
         Fail (Item, Diagnostics.Token_Malformed, Start, Result);
         return;
      end if;
      if not Seen_Point then
         if Overflow then
            Fail (Item, Diagnostics.Number_Out_Of_Range, Start, Result);
            return;
         end if;
         Current.Kind := Integer_Token;
         Current.Integer := (if Negative then -Mantissa else Mantissa);
      else
         Make_Real;
         if Result /= Success then
            return;
         end if;
      end if;
      Result := Success;
   end Number_Or_Keyword;

   --  The token kind of a bracket or brace.
   function Bracket_Kind (Value : Byte) return Token_Kind is
     (case Value is
         when Character'Pos ('[') => Array_Open,
         when Character'Pos (']') => Array_Close,
         when Character'Pos ('{') => Brace_Open,
         when others => Brace_Close);

   --  After '<': a dictionary opening or a hexadecimal string.
   procedure Angle_Open (Item : in out Lexer; Start : Byte_Count; Result_Token : in out Token; Result : out Status) is
      Value     : Byte;
      Available : Boolean;
   begin
      Peek (Item, Value, Available, Result);
      if Result = Success and then Available and then Value = Character'Pos ('<') then
         Item.Position := Item.Position + 1;
         Result_Token.Kind := Dictionary_Open;
      elsif Result = Success then
         Result_Token.Kind := Hex_String_Token;
         Hex_String (Item, Start, Result);
      end if;
   end Angle_Open;

   --  After '>': a dictionary closing.
   procedure Angle_Close (Item : in out Lexer; Start : Byte_Count; Result_Token : in out Token; Result : out Status)
   is
      Value     : Byte;
      Available : Boolean;
   begin
      Peek (Item, Value, Available, Result);
      if Result = Success and then Available and then Value = Character'Pos ('>') then
         Item.Position := Item.Position + 1;
         Result_Token.Kind := Dictionary_Close;
      elsif Result = Success then
         Fail (Item, Diagnostics.Token_Malformed, Start, Result);
      end if;
   end Angle_Close;

   --  A run of regular characters starting with First: a number or a keyword.
   procedure Regular_Run
     (Item : in out Lexer; First : Byte; Start : Byte_Count; Result_Token : in out Token; Result : out Status)
   is
      Value     : Byte;
      Available : Boolean;
   begin
      Append (Item, First, Start, Result);
      while Result = Success loop
         Peek (Item, Value, Available, Result);
         exit when Result /= Success or else not Available or else not Is_Regular (Value);
         Item.Position := Item.Position + 1;
         Append (Item, Value, Start, Result);
      end loop;
      if Result = Success then
         Number_Or_Keyword (Item, Start, Result_Token, Result);
      end if;
   end Regular_Run;

   procedure Next (Item : in out Lexer; Result_Token : out Token; Result : out Status) is
      Value     : Byte;
      Available : Boolean;
      Start     : Byte_Count;
   begin
      Result_Token := (others => <>);
      Item.Text.Clear;
      Skip_Space (Item, Result);
      if Result /= Success then
         return;
      end if;
      Start := Item.Position;
      Result_Token.Start := Start;
      Peek (Item, Value, Available, Result);
      if Result /= Success then
         return;
      elsif not Available then
         Result_Token.Kind := End_Of_Input;
         return;
      end if;
      Item.Op.Charge (1, Result);
      if Result /= Success then
         return;
      end if;
      Item.Position := Item.Position + 1;
      case Value is
         when Character'Pos ('[') | Character'Pos (']') | Character'Pos ('{') | Character'Pos ('}') =>
            Result_Token.Kind := Bracket_Kind (Value);
         when Character'Pos ('(') =>
            Result_Token.Kind := String_Token;
            Literal_String (Item, Start, Result);
         when Character'Pos (')') =>
            Fail (Item, Diagnostics.Token_Malformed, Start, Result);
         when Character'Pos ('/') =>
            Result_Token.Kind := Name_Token;
            Name (Item, Start, Result);
         when Character'Pos ('<') =>
            Angle_Open (Item, Start, Result_Token, Result);
         when Character'Pos ('>') =>
            Angle_Close (Item, Start, Result_Token, Result);
         when others =>
            Regular_Run (Item, Value, Start, Result_Token, Result);
      end case;
      if Result = Success and then Item.Text.Length >= 64 then
         Item.Op.Charge (Byte_Count (Item.Text.Length) / 64, Result);
      end if;
   end Next;

end Pdflib.Internal.Lexer;
