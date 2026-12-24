separate (Pdflib.Internal.Cross_References)
--  Parses a classic cross-reference table at Start into Target, and its trailer.
procedure Parse_Table
  (Op      : in out Budgets.Operation;
   Source  : in out Sources.Source;
   Start   : Byte_Count;
   Target  : in out Revision;
   Trailer : out Objects.Object;
   Result  : out Status;
   Shift   : Byte_Count := 0)
is
   Lex   : Lexer.Lexer;
   Token : Lexer.Token;

   subtype Entry_Line is Byte_Array (1 .. 20);

   --  Parses the trailer dictionary that follows the "trailer" keyword Keyword.
   procedure Read_Trailer (Keyword : Lexer.Token) is
      Charged : Byte_Count;
   begin
      Parser.Parse_Object (Lex, Op, Trailer, Charged, Result);
      if Result /= Success or else Objects.Kind (Trailer) /= Objects.Dictionary_Object then
         Fail (Op, Diag.Trailer_Malformed, Keyword.Start, Result);
      end if;
   end Read_Trailer;

   --  Reads the count of the subsection whose first object number is First_Token; Valid is
   --  False (with the failure recorded) when the header is malformed.
   procedure Read_Subsection_Header
     (First_Token : Lexer.Token; Count_Token : out Lexer.Token; Valid : out Boolean)
   is
   begin
      Lex.Next (Count_Token, Result);
      Valid := not (Result /= Success or else First_Token.Kind /= Lexer.Integer_Token
        or else Count_Token.Kind /= Lexer.Integer_Token
        or else First_Token.Integer < 0 or else Count_Token.Integer < 0
        or else First_Token.Integer > Long_Long_Integer (Op.Profile.Max_Object_Number) + 1
        or else Count_Token.Integer > Long_Long_Integer (Op.Profile.Max_Object_Number) + 1);
      if not Valid then
         Fail (Op, Diag.Xref_Malformed, First_Token.Start, Result);
      end if;
   end Read_Subsection_Header;

   --  Reads the 20 bytes of the entry at Entry_Start into Line. Valid is False when Result fails.
   procedure Read_Line (Entry_Start : Byte_Count; Line : out Entry_Line; Valid : out Boolean) is
   begin
      Line := [others => 0];
      Valid := False;
      if Entry_Start > Source.Length or else Source.Length - Entry_Start < 20 then
         Fail (Op, Diag.Xref_Malformed, Entry_Start, Result);
         return;
      end if;
      for B in Line'Range loop
         Lex.Raw_Byte (Entry_Start + Byte_Count (B - 1), Line (B), Result);
         if Result /= Success then
            return;
         end if;
      end loop;
      Valid := True;
   end Read_Line;

   --  Accumulates the decimal digits Line (From .. To) into Value; False at a non-digit.
   function Read_Digits
     (Line : Entry_Line; From, To : Positive; Value : in out Long_Long_Integer) return Boolean
   is
   begin
      for B in From .. To loop
         if not Is_Digit (Line (B)) then
            return False;
         end if;
         Value := Value * 10 + Long_Long_Integer (Line (B)) - Character'Pos ('0');
      end loop;
      return True;
   end Read_Digits;

   --  The separators, the type byte, the two-byte EOL or the generation of Line are invalid.
   function Malformed_Entry (Line : Entry_Line; Gen_Val : Long_Long_Integer) return Boolean is
     (Line (11) /= 32 or else Line (17) /= 32
      or else Line (18) not in Character'Pos ('n') | Character'Pos ('f')
      or else not ((Line (19) = 32 and then Line (20) in 10 | 13)
                   or else (Line (19) = 13 and then Line (20) = 10))
      or else Gen_Val > 65_536
      or else (Gen_Val = 65_536 and then Line (18) /= Character'Pos ('f')));

   --  Reads the entry of object Number at the lexer position. Halt is True when Parse_Table must
   --  return (malformed entry or failure).
   procedure Read_Entry (Number : Long_Long_Integer; Halt : out Boolean) is
      Entry_Start : constant Byte_Count := Lex.Position;
      Line        : Entry_Line;
      Offset_Val  : Long_Long_Integer := 0;
      Gen_Val     : Long_Long_Integer := 0;
      Valid       : Boolean;
   begin
      Halt := True;
      Read_Line (Entry_Start, Line, Valid);
      if not Valid then
         return;
      end if;
      --  "nnnnnnnnnn ggggg n" + two-byte EOL: exactly 20 bytes (§7.5.4).
      if not Read_Digits (Line, 1, 10, Offset_Val) or else not Read_Digits (Line, 12, 16, Gen_Val)
        or else Malformed_Entry (Line, Gen_Val)
      then
         Fail (Op, Diag.Xref_Malformed, Entry_Start, Result);
         return;
      end if;
      --  MuPDF writes generation 65536 for the head of the free list; a free
      --  entry's generation only matters for reuse, so it is read as 65535.
      Gen_Val := Long_Long_Integer'Min (Gen_Val, 65_535);
      if Line (18) = Character'Pos ('n') then
         Offset_Val := Offset_Val + Long_Long_Integer (Shift);
         if Offset_Val <= 0 or else Offset_Val >= Long_Long_Integer (Source.Length) then
            Fail (Op, Diag.Xref_Bad_Offset, Entry_Start, Result);
            return;
         end if;
         Add_Entry (Op, Target, Number,
                    (Kind => Offset_Entry, Offset => Byte_Count (Offset_Val),
                     Generation => Objects.Generation_Number (Gen_Val), others => <>),
                    Entry_Start, False, Result);
      else
         Add_Entry (Op, Target, Number,
                    (Kind => Free_Entry, Generation => Objects.Generation_Number (Gen_Val), others => <>),
                    Entry_Start, False, Result);
      end if;
      if Result /= Success then
         return;
      end if;
      Lex.Seek (Entry_Start + 20);
      Halt := False;
   end Read_Entry;
begin
   Trailer := Objects.Null_Value;
   Lex.Initialize (Source'Unchecked_Access, Op'Unchecked_Access, Start, Source.Length);
   Lex.Next (Token, Result);
   if Result /= Success or else not Lex.Is_Keyword (Token, "xref") then
      Fail (Op, Diag.Xref_Malformed, Start, Result);
      return;
   end if;
   loop
      Lex.Next (Token, Result);
      if Result /= Success then
         return;
      end if;
      if Lex.Is_Keyword (Token, "trailer") then
         Read_Trailer (Token);
         return;
      end if;
      declare
         First_Token : constant Lexer.Token := Token;
         Count_Token : Lexer.Token;
         Valid       : Boolean;
         Halt        : Boolean;
      begin
         Read_Subsection_Header (First_Token, Count_Token, Valid);
         if not Valid then
            return;
         end if;
         --  The subsection header line ends with an EOL; entries follow.
         Lex.Skip_Space (Result);
         if Result /= Success then
            return;
         end if;
         for K in 0 .. Count_Token.Integer - 1 loop
            Read_Entry (First_Token.Integer + K, Halt);
            if Halt then
               return;
            end if;
         end loop;
      end;
   end loop;
end Parse_Table;
