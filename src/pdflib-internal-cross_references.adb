with Interfaces;
with Pdflib.Diagnostics;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Lexer;
with Pdflib.Internal.Parser;

package body Pdflib.Internal.Cross_References is

   use type Interfaces.Unsigned_8;
   use type Lexer.Token_Kind;
   use type Objects.Object_Kind;
   use type Objects.Object_Number;
   use type Objects.Generation_Number;
   use type Ada.Containers.Count_Type;

   package Diag renames Pdflib.Diagnostics;

   package Offset_Sets is new Ada.Containers.Ordered_Sets (Byte_Count);

   Region : constant := 1_024;

   function Version (Item : Index) return Pdf_Version is (Item.Version);
   function Trailer (Item : Index) return Objects.Object is (Item.Trailer);
   function Revisions (Item : Index) return Natural is (Item.Revisions);
   function Count (Item : Index) return Natural is (Natural (Item.Entries.Length));
   function Uses_Streams (Item : Index) return Boolean is (Item.Streams);

   procedure Find (Item : Index; Number : Objects.Object_Number; Value : out Xref_Entry; Found : out Boolean) is
      Position : constant Entry_Maps.Cursor := Item.Entries.Find (Number);
   begin
      Found := Entry_Maps.Has_Element (Position);
      Value := (if Found then Entry_Maps.Element (Position) else (others => <>));
   end Find;

   procedure Fail (Op : in out Budgets.Operation; Id : Diag.Code; Offset : Byte_Count; Result : out Status;
                   Value : Status := Invalid_Document)
   is
   begin
      Op.Fail (Id, Value, Result, Long_Long_Integer (Offset));
   end Fail;

   function Is_Digit (Value : Byte) return Boolean is (Value in Character'Pos ('0') .. Character'Pos ('9'));

   --  Searches Data backwards for Pattern; returns its first index or 0.
   function Last_Index (Data : Byte_Array; Pattern : String) return Natural is
   begin
      for Start in reverse Data'First .. Data'Last - Pattern'Length + 1 loop
         declare
            Match : Boolean := True;
         begin
            for K in Pattern'Range loop
               if Data (Start + K - Pattern'First) /= Character'Pos (Pattern (K)) then
                  Match := False;
                  exit;
               end if;
            end loop;
            if Match then
               return Start;
            end if;
         end;
      end loop;
      return 0;
   end Last_Index;

   procedure Read_Header
     (Item : in out Index; Op : in out Budgets.Operation; Source : in out Sources.Source; At_Offset : Byte_Count;
      Result : out Status)
   is
      Count : constant Natural :=
        (if At_Offset >= Source.Length then 0 else Natural (Byte_Count'Min (Region, Source.Length - At_Offset)));
      Data  : Byte_Array (1 .. Count);
   begin
      Source.Read_At (At_Offset, Data, Result);
      if Result /= Success then
         Fail (Op, Diag.Source_Read_Failed, At_Offset, Result, IO_Error);
         return;
      end if;
      if Count < 8 or else Data (1 .. 5) /= [16#25#, 16#50#, 16#44#, 16#46#, 16#2D#] --  "%PDF-"
        or else not Is_Digit (Data (6)) or else Data (7) /= Character'Pos ('.') or else not Is_Digit (Data (8))
        or else (Count > 8 and then Is_Digit (Data (9)))
      then
         Fail (Op, Diag.Header_Missing, At_Offset, Result);
         return;
      end if;
      Item.Version := (Major => Natural (Data (6)) - Character'Pos ('0'),
                       Minor => Natural (Data (8)) - Character'Pos ('0'));
      if not ((Item.Version.Major = 1 and then Item.Version.Minor <= 7)
              or else (Item.Version.Major = 2 and then Item.Version.Minor = 0))
      then
         Fail (Op, Diag.Header_Version_Unsupported, At_Offset + 5, Result, Unsupported_Version);
         return;
      end if;
      Result := Success;
   end Read_Header;

   --  Finds the startxref offset in the last 1 KiB.
   procedure Read_Tail
     (Op : in out Budgets.Operation; Source : in out Sources.Source; Start_Offset : out Byte_Count;
      Result : out Status)
   is
      Length : constant Byte_Count := Source.Length;
      Count  : constant Natural := Natural (Byte_Count'Min (Region, Length));
      Base   : constant Byte_Count := Length - Byte_Count (Count);
      Data   : Byte_Array (1 .. Count);
      Eof    : Natural;
      Mark   : Natural;
   begin
      Start_Offset := 0;
      Source.Read_At (Base, Data, Result);
      if Result /= Success then
         Fail (Op, Diag.Source_Read_Failed, Base, Result, IO_Error);
         return;
      end if;
      Eof := Last_Index (Data, "%%EOF");
      if Eof = 0 then
         Fail (Op, Diag.Eof_Marker_Missing, Length, Result);
         return;
      end if;
      --  Documented tolerance: only PDF whitespace may follow the final %%EOF.
      for K in Eof + 5 .. Data'Last loop
         if not Lexer.Is_Whitespace (Data (K)) then
            Fail (Op, Diag.Eof_Marker_Missing, Base + Byte_Count (K - 1), Result);
            return;
         end if;
      end loop;
      Mark := Last_Index (Data (1 .. Eof - 1), "startxref");
      if Mark = 0 then
         Fail (Op, Diag.Startxref_Missing, Base, Result);
         return;
      end if;
      declare
         Lex   : Lexer.Lexer;
         Token : Lexer.Token;
         Value : Lexer.Token;
         After : Lexer.Token;
      begin
         Lex.Initialize (Source'Unchecked_Access, Op'Unchecked_Access, Base + Byte_Count (Mark - 1),
                         Base + Byte_Count (Eof - 1));
         Lex.Next (Token, Result);
         if Result = Success and then not Lex.Is_Keyword (Token, "startxref") then
            Fail (Op, Diag.Startxref_Missing, Base + Byte_Count (Mark - 1), Result);
            return;
         end if;
         if Result = Success then
            Lex.Next (Value, Result);
         end if;
         if Result = Success then
            Lex.Next (After, Result);
         end if;
         if Result /= Success
           or else Value.Kind /= Lexer.Integer_Token or else After.Kind /= Lexer.End_Of_Input
           or else Value.Integer < 0 or else Value.Integer >= Long_Long_Integer (Length)
         then
            Fail (Op, Diag.Startxref_Missing, Base + Byte_Count (Mark - 1), Result);
            return;
         end if;
         Start_Offset := Byte_Count (Value.Integer);
      end;
      Result := Success;
   end Read_Tail;

   --  Entries of one revision before merging (table, then XRefStm).
   type Revision is limited record
      Entries : Entry_Maps.Map;
   end record;

   procedure Add_Entry
     (Op     : in out Budgets.Operation;
      Target : in out Revision;
      Number : Long_Long_Integer;
      Value  : Xref_Entry;
      Offset : Byte_Count;
      Allow_Duplicate : Boolean;
      Result : out Status)
   is
      Inserted : Boolean;
      Position : Entry_Maps.Cursor;
   begin
      Op.Charge (1, Result);
      if Result /= Success then
         return;
      end if;
      if Number = 0 then
         --  Object 0 heads the free list; it is never a real object.
         return;
      end if;
      if Number < 0 or else Number > Long_Long_Integer (Op.Profile.Max_Object_Number) then
         Fail (Op, Diag.Xref_Malformed, Offset, Result);
         return;
      end if;
      Target.Entries.Insert (Objects.Object_Number (Number), Value, Position, Inserted);
      if not Inserted and then not Allow_Duplicate then
         Fail (Op, Diag.Xref_Malformed, Offset, Result);
         return;
      end if;
      if Target.Entries.Length > Ada.Containers.Count_Type (Op.Profile.Object_Count) then
         Fail (Op, Diag.Limit_Exceeded, Offset, Result, Resource_Limit_Exceeded);
      end if;
   end Add_Entry;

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
            declare
               Charged : Byte_Count;
            begin
               Parser.Parse_Object (Lex, Op, Trailer, Charged, Result);
               if Result /= Success or else Objects.Kind (Trailer) /= Objects.Dictionary_Object then
                  Fail (Op, Diag.Trailer_Malformed, Token.Start, Result);
               end if;
               return;
            end;
         end if;
         declare
            First_Token : constant Lexer.Token := Token;
            Count_Token : Lexer.Token;
         begin
            Lex.Next (Count_Token, Result);
            if Result /= Success or else First_Token.Kind /= Lexer.Integer_Token
              or else Count_Token.Kind /= Lexer.Integer_Token
              or else First_Token.Integer < 0 or else Count_Token.Integer < 0
              or else First_Token.Integer > Long_Long_Integer (Op.Profile.Max_Object_Number) + 1
              or else Count_Token.Integer > Long_Long_Integer (Op.Profile.Max_Object_Number) + 1
            then
               Fail (Op, Diag.Xref_Malformed, First_Token.Start, Result);
               return;
            end if;
            --  The subsection header line ends with an EOL; entries follow.
            Lex.Skip_Space (Result);
            if Result /= Success then
               return;
            end if;
            for K in 0 .. Count_Token.Integer - 1 loop
               declare
                  Entry_Start : constant Byte_Count := Lex.Position;
                  Line        : Byte_Array (1 .. 20);
                  Offset_Val  : Long_Long_Integer := 0;
                  Gen_Val     : Long_Long_Integer := 0;
               begin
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
                  --  "nnnnnnnnnn ggggg n" + two-byte EOL: exactly 20 bytes (§7.5.4).
                  for B in 1 .. 10 loop
                     if not Is_Digit (Line (B)) then
                        Fail (Op, Diag.Xref_Malformed, Entry_Start, Result);
                        return;
                     end if;
                     Offset_Val := Offset_Val * 10 + Long_Long_Integer (Line (B)) - Character'Pos ('0');
                  end loop;
                  for B in 12 .. 16 loop
                     if not Is_Digit (Line (B)) then
                        Fail (Op, Diag.Xref_Malformed, Entry_Start, Result);
                        return;
                     end if;
                     Gen_Val := Gen_Val * 10 + Long_Long_Integer (Line (B)) - Character'Pos ('0');
                  end loop;
                  if Line (11) /= 32 or else Line (17) /= 32
                    or else Line (18) not in Character'Pos ('n') | Character'Pos ('f')
                    or else not ((Line (19) = 32 and then Line (20) in 10 | 13)
                                 or else (Line (19) = 13 and then Line (20) = 10))
                    or else Gen_Val > 65_536
                    or else (Gen_Val = 65_536 and then Line (18) /= Character'Pos ('f'))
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
                     Add_Entry (Op, Target, First_Token.Integer + K,
                                (Kind => Offset_Entry, Offset => Byte_Count (Offset_Val),
                                 Generation => Objects.Generation_Number (Gen_Val), others => <>),
                                Entry_Start, False, Result);
                  else
                     Add_Entry (Op, Target, First_Token.Integer + K,
                                (Kind => Free_Entry, Generation => Objects.Generation_Number (Gen_Val), others => <>),
                                Entry_Start, False, Result);
                  end if;
                  if Result /= Success then
                     return;
                  end if;
                  Lex.Seek (Entry_Start + 20);
               end;
            end loop;
         end;
      end loop;
   end Parse_Table;

   procedure Integer_Value (Item : Objects.Object; Value : out Long_Long_Integer; Valid : out Boolean) is
   begin
      Valid := Objects.Kind (Item) = Objects.Integer_Object;
      Value := (if Valid then Objects.Integer_Value (Item) else 0);
   end Integer_Value;

   procedure Parse_Stream
     (Op      : in out Budgets.Operation;
      Source  : in out Sources.Source;
      Start   : Byte_Count;
      Target  : in out Revision;
      Trailer : out Objects.Object;
      Result  : out Status;
      Shift   : Byte_Count := 0)
   is
      Lex     : Lexer.Lexer;
      N, G    : Lexer.Token;
      Item    : Objects.Object;
      Charged : Byte_Count;
      None    : Parser.No_Indirect_Lengths;
      Data    : Byte_Buffers.Owned;
   begin
      Trailer := Objects.Null_Value;
      Lex.Initialize (Source'Unchecked_Access, Op'Unchecked_Access, Start, Source.Length);
      Lex.Next (N, Result);
      if Result = Success then
         Lex.Next (G, Result);
      end if;
      if Result /= Success or else N.Kind /= Lexer.Integer_Token or else G.Kind /= Lexer.Integer_Token
        or else N.Integer < 1 or else N.Integer > Long_Long_Integer (Objects.Max_Object_Number)
        or else G.Integer not in 0 .. 65_535
      then
         Fail (Op, Diag.Xref_Malformed, Start, Result);
         return;
      end if;
      Lex.Seek (Start);
      --  Bootstrap: the xref stream's /Length must be direct (No_Indirect_Lengths).
      Parser.Parse_Indirect
        (Lex, Op, (Objects.Object_Number (N.Integer), Objects.Generation_Number (G.Integer)), None, Item, Charged,
         Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Item) /= Objects.Stream_Object
        or else not Objects.Is_Name (Objects.Get (Item, "Type"), "XRef")
      then
         Fail (Op, Diag.Xref_Malformed, Start, Result);
         return;
      end if;
      Filters.Decode_Stream (Op, Source, Item, Data, Result);
      if Result /= Success then
         return;
      end if;
      declare
         Dict   : constant Objects.Object := Objects.Stream_Dictionary (Item);
         W      : constant Objects.Object := Objects.Get (Dict, "W");
         Size   : Long_Long_Integer;
         Valid  : Boolean;
         Widths : array (1 .. 3) of Natural;
         Row    : Natural;
         Bytes  : constant Byte_Array := Data.Data.all;
         Cursor : Natural := Bytes'First;
         Ranges : Objects.Object := Objects.Get (Dict, "Index");
         Total  : Long_Long_Integer := 0;
      begin
         Integer_Value (Objects.Get (Dict, "Size"), Size, Valid);
         if not Valid or else Size < 0 or else Size > Long_Long_Integer (Op.Profile.Max_Object_Number) + 1
           or else Objects.Kind (W) /= Objects.Array_Object or else Objects.Length (W) /= 3
         then
            Fail (Op, Diag.Xref_Malformed, Start, Result);
            return;
         end if;
         for K in 1 .. 3 loop
            declare
               V : Long_Long_Integer;
            begin
               Integer_Value (Objects.Element (W, K), V, Valid);
               if not Valid or else V not in 0 .. 8 then
                  Fail (Op, Diag.Xref_Malformed, Start, Result);
                  return;
               end if;
               Widths (K) := Natural (V);
            end;
         end loop;
         Row := Widths (1) + Widths (2) + Widths (3);
         if Row = 0 then
            Fail (Op, Diag.Xref_Malformed, Start, Result);
            return;
         end if;
         if Objects.Is_Null (Ranges) then
            declare
               B : Objects.Array_Builder;
            begin
               B.Append (Objects.Make_Integer (0));
               B.Append (Objects.Make_Integer (Size));
               B.Finish (Ranges);
            end;
         end if;
         if Objects.Kind (Ranges) /= Objects.Array_Object or else Objects.Length (Ranges) mod 2 /= 0 then
            Fail (Op, Diag.Xref_Malformed, Start, Result);
            return;
         end if;
         for Pair in 1 .. Objects.Length (Ranges) / 2 loop
            declare
               First, Count : Long_Long_Integer;
               V1, V2       : Boolean;
            begin
               Integer_Value (Objects.Element (Ranges, 2 * Pair - 1), First, V1);
               Integer_Value (Objects.Element (Ranges, 2 * Pair), Count, V2);
               if not (V1 and V2) or else First < 0 or else Count < 0
                 or else First > Long_Long_Integer (Op.Profile.Max_Object_Number) + 1
                 or else Count > Long_Long_Integer (Op.Profile.Max_Object_Number) + 1
               then
                  Fail (Op, Diag.Xref_Malformed, Start, Result);
                  return;
               end if;
               Total := Total + Count;
            end;
         end loop;
         --  The decoded data must hold exactly one row per indexed entry.
         if Total * Long_Long_Integer (Row) /= Long_Long_Integer (Bytes'Length) then
            Fail (Op, Diag.Xref_Malformed, Start, Result);
            return;
         end if;
         for Pair in 1 .. Objects.Length (Ranges) / 2 loop
            declare
               First : constant Long_Long_Integer := Objects.Integer_Value (Objects.Element (Ranges, 2 * Pair - 1));
               Count : constant Long_Long_Integer := Objects.Integer_Value (Objects.Element (Ranges, 2 * Pair));
            begin
               for K in 0 .. Count - 1 loop
                  declare
                     Fields : array (1 .. 3) of Long_Long_Integer := [others => 0];
                  begin
                     for F in 1 .. 3 loop
                        for B in 1 .. Widths (F) loop
                           Fields (F) := Fields (F) * 256 + Long_Long_Integer (Bytes (Cursor));
                           Cursor := Cursor + 1;
                        end loop;
                     end loop;
                     if Widths (1) = 0 then
                        Fields (1) := 1;   --  default type when its width is 0
                     end if;
                     case Fields (1) is
                        when 0 =>
                           Add_Entry (Op, Target, First + K,
                                      (Kind => Free_Entry,
                                       Generation => Objects.Generation_Number (Fields (3) mod 65_536),
                                       others => <>), Start, False, Result);
                        when 1 =>
                           Fields (2) := Fields (2) + Long_Long_Integer (Shift);
                           if Fields (2) <= 0 or else Fields (2) >= Long_Long_Integer (Source.Length)
                             or else Fields (3) > 65_535
                           then
                              Fail (Op, Diag.Xref_Bad_Offset, Start, Result);
                              return;
                           end if;
                           Add_Entry (Op, Target, First + K,
                                      (Kind => Offset_Entry, Offset => Byte_Count (Fields (2)),
                                       Generation => Objects.Generation_Number (Fields (3)), others => <>),
                                      Start, False, Result);
                        when 2 =>
                           if Fields (2) < 1 or else Fields (2) > Long_Long_Integer (Op.Profile.Max_Object_Number)
                             or else Fields (3) > Long_Long_Integer (Op.Profile.Object_Count)
                           then
                              Fail (Op, Diag.Xref_Malformed, Start, Result);
                              return;
                           end if;
                           Add_Entry (Op, Target, First + K,
                                      (Kind => Compressed_Entry, Stream => Objects.Object_Number (Fields (2)),
                                       Index => Natural (Fields (3)), others => <>), Start, False, Result);
                        when others =>
                           --  Unknown types are references to the null object (§7.5.8.3).
                           Add_Entry (Op, Target, First + K, (Kind => Free_Entry, others => <>), Start, False,
                                      Result);
                     end case;
                     if Result /= Success then
                        return;
                     end if;
                  end;
               end loop;
            end;
         end loop;
         Trailer := Dict;
      end;
      Result := Success;
   end Parse_Stream;

   --  Whether the bytes at Offset begin the keyword "xref".
   procedure Starts_With_Xref
     (Op : in out Budgets.Operation; Source : in out Sources.Source; Offset : Byte_Count; Is_Table : out Boolean;
      Result : out Status)
   is
      Lex   : Lexer.Lexer;
      Token : Lexer.Token;
   begin
      Lex.Initialize (Source'Unchecked_Access, Op'Unchecked_Access, Offset, Source.Length);
      Lex.Next (Token, Result);
      Is_Table := Result = Success and then Lex.Is_Keyword (Token, "xref") and then Token.Start = Offset;
      if Result = Success and then not Is_Table
        and then (Token.Kind /= Lexer.Integer_Token or else Token.Start /= Offset)
      then
         Fail (Op, Diag.Xref_Bad_Offset, Offset, Result);
      end if;
   end Starts_With_Xref;

   procedure Load
     (Item      : in out Index;
      Op        : in out Budgets.Operation;
      Source    : in out Sources.Source;
      Result    : out Status;
      Header_At : Byte_Count := 0;
      Shift     : Byte_Count := 0)
   is
      Visited : Offset_Sets.Set;
      Next    : Byte_Count;
      Has_Next : Boolean := True;
      Is_Newest : Boolean := True;

      procedure Merge (Part : Revision) is
         Position : Entry_Maps.Cursor;
         Inserted : Boolean;
      begin
         for C in Part.Entries.Iterate loop
            Item.Entries.Insert (Entry_Maps.Key (C), Entry_Maps.Element (C), Position, Inserted);
         end loop;
      end Merge;

      function Visit (Offset : Byte_Count) return Boolean is
      begin
         if Visited.Contains (Offset) then
            return False;
         end if;
         Visited.Insert (Offset);
         return True;
      end Visit;
   begin
      Read_Header (Item, Op, Source, Header_At, Result);
      if Result /= Success then
         return;
      end if;
      Read_Tail (Op, Source, Next, Result);
      if Result /= Success then
         return;
      end if;
      if Shift > 0 then
         if Next >= Source.Length - Shift then
            Fail (Op, Diag.Startxref_Missing, Next, Result);
            return;
         end if;
         Next := Next + Shift;
      end if;
      while Has_Next loop
         if not Visit (Next) then
            Fail (Op, Diag.Xref_Cycle, Next, Result);
            return;
         end if;
         Item.Revisions := Item.Revisions + 1;
         if Item.Revisions > Natural (Op.Profile.Revision_Count) then
            Fail (Op, Diag.Limit_Exceeded, Next, Result, Resource_Limit_Exceeded);
            return;
         end if;
         declare
            Part     : Revision;
            Section  : Objects.Object;
            Is_Table : Boolean;
         begin
            Starts_With_Xref (Op, Source, Next, Is_Table, Result);
            if Result /= Success then
               return;
            end if;
            if Is_Table then
               Parse_Table (Op, Source, Next, Part, Section, Result, Shift);
               if Result /= Success then
                  return;
               end if;
               --  Hybrid file: the XRefStm supplements this same revision.
               if Objects.Has_Key (Section, "XRefStm") then
                  declare
                     Stm   : constant Objects.Object := Objects.Get (Section, "XRefStm");
                     Extra : Revision;
                     Ignored : Objects.Object;
                     Position : Entry_Maps.Cursor;
                     Inserted : Boolean;
                  begin
                     if Objects.Kind (Stm) /= Objects.Integer_Object or else Objects.Integer_Value (Stm) <= 0
                       or else Objects.Integer_Value (Stm) >= Long_Long_Integer (Source.Length - Shift)
                     then
                        Fail (Op, Diag.Xref_Bad_Offset, Next, Result);
                        return;
                     end if;
                     if not Visit (Byte_Count (Objects.Integer_Value (Stm)) + Shift) then
                        Fail (Op, Diag.Xref_Cycle, Next, Result);
                        return;
                     end if;
                     Parse_Stream (Op, Source, Byte_Count (Objects.Integer_Value (Stm)) + Shift, Extra, Ignored, Result,
                                   Shift);
                     if Result /= Success then
                        return;
                     end if;
                     --  Decision D4 (ISO 32000-1 §7.5.8.4): the stream supplies
                     --  entries the table omits or lists as free; an in-use
                     --  table entry that the stream contradicts is a conflict.
                     for C in Extra.Entries.Iterate loop
                        Part.Entries.Insert (Entry_Maps.Key (C), Entry_Maps.Element (C), Position, Inserted);
                        if not Inserted then
                           if Entry_Maps.Element (Position).Kind = Free_Entry then
                              Part.Entries.Replace_Element (Position, Entry_Maps.Element (C));
                           elsif Entry_Maps.Element (Position) /= Entry_Maps.Element (C) then
                              Fail (Op, Diag.Xref_Malformed, Next, Result);
                              return;
                           end if;
                        end if;
                     end loop;
                  end;
               end if;
            else
               Parse_Stream (Op, Source, Next, Part, Section, Result, Shift);
               if Result /= Success then
                  return;
               end if;
               if Is_Newest then
                  Item.Streams := True;
               end if;
            end if;
            Merge (Part);
            if Item.Entries.Length > Ada.Containers.Count_Type (Op.Profile.Object_Count) then
               Fail (Op, Diag.Limit_Exceeded, Next, Result, Resource_Limit_Exceeded);
               return;
            end if;
            if Is_Newest then
               Item.Trailer := Section;
               Is_Newest := False;
            end if;
            declare
               Prev : constant Objects.Object := Objects.Get (Section, "Prev");
            begin
               if Objects.Is_Null (Prev) then
                  Has_Next := False;
               elsif Objects.Kind (Prev) /= Objects.Integer_Object or else Objects.Integer_Value (Prev) < 0
                 or else Objects.Integer_Value (Prev) >= Long_Long_Integer (Source.Length - Shift)
               then
                  Fail (Op, Diag.Xref_Bad_Offset, Next, Result);
                  return;
               else
                  Next := Byte_Count (Objects.Integer_Value (Prev)) + Shift;
               end if;
            end;
         end;
      end loop;
      --  An /Encrypt entry is authenticated by Pdflib.Documents before any
      --  ordinary object is parsed (Internal.Security).
      if Objects.Has_Key (Item.Trailer, "Encrypt")
        and then Objects.Kind (Objects.Get (Item.Trailer, "Encrypt"))
                   not in Objects.Reference_Object | Objects.Dictionary_Object
      then
         Fail (Op, Diag.Encryption_Malformed, 0, Result);
         return;
      end if;
      if Objects.Kind (Objects.Get (Item.Trailer, "Root")) /= Objects.Reference_Object then
         Fail (Op, Diag.Trailer_Malformed, 0, Result);
         return;
      end if;
      Result := Success;
   end Load;


   ---------------------------------------------------------------------------
   --  Repair (SPECIFICATION D28)
   ---------------------------------------------------------------------------

   procedure Clear (Item : in out Index) is
   begin
      Item.Entries.Clear;
      Item.Trailer := Objects.Null_Value;
      Item.Version := (others => <>);
      Item.Revisions := 0;
      Item.Streams := False;
      Item.Suspects.Clear;
      Item.Rebuilt := False;
      Item.Stream_List.Clear;
      Item.Members.Clear;
      Item.Catalog := (others => <>);
      Item.Has_Catalog := False;
   end Clear;

   function Reconstructed (Item : Index) return Boolean is (Item.Rebuilt);

   function Object_Streams (Item : Index) return Number_Vectors.Vector is (Item.Stream_List);

   procedure Catalog_Candidate (Item : Index; Ref : out Objects.Reference; Found : out Boolean) is
   begin
      Found := Item.Has_Catalog;
      Ref := Item.Catalog;
   end Catalog_Candidate;

   --  Whether Data begins "%PDF-d.d" not followed by another digit.
   function Is_Header (Data : Byte_Array; From : Positive) return Boolean is
     (From + 7 <= Data'Last
      and then Data (From .. From + 4) = [16#25#, 16#50#, 16#44#, 16#46#, 16#2D#]
      and then Is_Digit (Data (From + 5)) and then Data (From + 6) = Character'Pos ('.')
      and then Is_Digit (Data (From + 7))
      and then (From + 8 > Data'Last or else not Is_Digit (Data (From + 8))));

   procedure Find_Header
     (Op       : in out Budgets.Operation;
      Source   : in out Sources.Source;
      Position : out Byte_Count;
      Found    : out Boolean;
      Result   : out Status)
   is
      Count : constant Natural := Natural (Byte_Count'Min (Region, Source.Length));
      Data  : Byte_Array (1 .. Count);
   begin
      Position := 0;
      Found := False;
      Source.Read_At (0, Data, Result);
      if Result /= Success then
         Fail (Op, Diag.Source_Read_Failed, 0, Result, IO_Error);
         return;
      end if;
      for K in Data'Range loop
         if Is_Header (Data, K) then
            Position := Byte_Count (K - 1);
            Found := True;
            return;
         end if;
      end loop;
   end Find_Header;

   --  Whether Data (from its first byte, after optional whitespace) reads
   --  "Number Generation obj" followed by a token boundary or the end.
   function Header_Matches
     (Data : Byte_Array; Number : Objects.Object_Number; Generation : Objects.Generation_Number) return Boolean
   is
      K : Natural := Data'First;

      procedure Skip_White is
      begin
         while K <= Data'Last and then Lexer.Is_Whitespace (Data (K)) loop
            K := K + 1;
         end loop;
      end Skip_White;

      --  Reads at most Width digits; Valid is False when there are none.
      procedure Read_Digits (Width : Positive; Value : out Long_Long_Integer; Valid : out Boolean) is
         Start : constant Natural := K;
      begin
         Value := 0;
         while K <= Data'Last and then Is_Digit (Data (K)) and then K - Start < Width loop
            Value := Value * 10 + Long_Long_Integer (Data (K)) - Character'Pos ('0');
            K := K + 1;
         end loop;
         Valid := K > Start and then (K > Data'Last or else not Is_Digit (Data (K)));
      end Read_Digits;

      N, G     : Long_Long_Integer;
      V1, V2   : Boolean;
      Before   : Natural;
   begin
      Skip_White;
      Read_Digits (10, N, V1);
      if not V1 or else N /= Long_Long_Integer (Number) then
         return False;
      end if;
      Before := K;
      Skip_White;
      if K = Before then
         return False;
      end if;
      Read_Digits (5, G, V2);
      if not V2 or else G /= Long_Long_Integer (Generation) then
         return False;
      end if;
      Before := K;
      Skip_White;
      if K = Before or else K + 2 > Data'Last
        or else Data (K .. K + 2) /= [Character'Pos ('o'), Character'Pos ('b'), Character'Pos ('j')]
      then
         return False;
      end if;
      K := K + 3;
      return K > Data'Last or else not Lexer.Is_Regular (Data (K));
   end Header_Matches;

   procedure Verify
     (Item       : in out Index;
      Op         : in out Budgets.Operation;
      Source     : in out Sources.Source;
      Consistent : out Boolean;
      Result     : out Status)
   is
      type Pending is record
         Offset     : Byte_Count;
         Number     : Objects.Object_Number;
         Generation : Objects.Generation_Number;
      end record;
      package Pending_Vectors is new Ada.Containers.Vectors (Positive, Pending);
      function Before (Left, Right : Pending) return Boolean is (Left.Offset < Right.Offset);
      package Sorting is new Pending_Vectors.Generic_Sorting (Before);

      Window : constant := 64;   --  enough for "nnnnnnnnnn ggggg obj" and some leading whitespace
      Length : constant Byte_Count := Source.Length;
      List   : Pending_Vectors.Vector;
      Buffer : Byte_Array (1 .. Sources.Max_Read);
      Base   : Byte_Count := 0;
      Filled : Natural := 0;
   begin
      Consistent := True;
      Item.Suspects.Clear;
      for C in Item.Entries.Iterate loop
         if Entry_Maps.Element (C).Kind = Offset_Entry then
            List.Append
              (Pending'(Entry_Maps.Element (C).Offset, Entry_Maps.Key (C), Entry_Maps.Element (C).Generation));
         end if;
      end loop;
      Sorting.Sort (List);
      for P of List loop
         Op.Charge (1, Result);
         if Result /= Success then
            return;
         end if;
         if P.Offset >= Length then
            Consistent := False;
            Item.Suspects.Insert (P.Number);
         else
            if P.Offset - Base + Window > Byte_Count (Filled) then   --  offsets ascend, so P.Offset >= Base
               if P.Offset - Base + 1 > Byte_Count (Filled) or else Base + Byte_Count (Filled) < Length then
                  Base := P.Offset;
                  Filled := Natural (Byte_Count'Min (Sources.Max_Read, Length - Base));
                  Source.Read_At (Base, Buffer (1 .. Filled), Result);
                  if Result /= Success then
                     Fail (Op, Diag.Source_Read_Failed, Base, Result, IO_Error);
                     return;
                  end if;
                  Op.Charge (Byte_Count (Filled) / 256 + 1, Result);
                  if Result /= Success then
                     return;
                  end if;
               end if;
            end if;
            declare
               First : constant Positive := Natural (P.Offset - Base) + 1;
               Last  : constant Natural := Natural'Min (Filled, First + Window - 1);
            begin
               if not Header_Matches (Buffer (First .. Last), P.Number, P.Generation) then
                  Consistent := False;
                  Item.Suspects.Insert (P.Number);
               end if;
            end;
         end if;
      end loop;
      Result := Success;
   end Verify;

   procedure Reconstruct
     (Item          : in out Index;
      Op            : in out Budgets.Operation;
      Source        : in out Sources.Source;
      Mode          : Rebuild_Mode;
      Header_At     : Byte_Count;
      Has_Header    : Boolean;
      Found_Objects : out Natural;
      Result        : out Status)
   is
      type Located is record
         Number     : Objects.Object_Number;
         Generation : Objects.Generation_Number;
         Offset     : Byte_Count;
      end record;
      package Located_Vectors is new Ada.Containers.Vectors (Positive, Located);

      Length    : constant Byte_Count := Source.Length;
      Back      : constant := 64;   --  bytes kept before a chunk for "N G" ahead of "obj"
      Margin    : constant := 8;    --  bytes a keyword and its following byte need
      Was_Quiet : constant Boolean := Op.Is_Quiet;
      Scanned   : Entry_Maps.Map;
      Streams_Found : Located_Vectors.Vector;
      Catalogs  : Located_Vectors.Vector;
      Root, Info, ID, Encrypt : Objects.Object;
      Has_Root, Has_Info, Has_ID, Has_Encrypt : Boolean := False;
      Trailers  : Natural := 0;
      Buffer    : Byte_Array (1 .. Sources.Max_Read);

      --  Failures that end the operation; every other failure of a probe
      --  only means the candidate is not an object.
      function Fatal (Value : Status) return Boolean is
        (Value in Resource_Limit_Exceeded | Cancelled | IO_Error | Internal_Error);

      procedure Merge_Trailer (Dict : Objects.Object) is
      begin
         Trailers := Trailers + 1;
         if Objects.Kind (Objects.Get (Dict, "Root")) = Objects.Reference_Object then
            Root := Objects.Get (Dict, "Root");
            Has_Root := True;
         end if;
         if Objects.Has_Key (Dict, "Info") then
            Info := Objects.Get (Dict, "Info");
            Has_Info := True;
         end if;
         if Objects.Has_Key (Dict, "ID") then
            ID := Objects.Get (Dict, "ID");
            Has_ID := True;
         end if;
         if Objects.Has_Key (Dict, "Encrypt") then
            Encrypt := Objects.Get (Dict, "Encrypt");
            Has_Encrypt := True;
         end if;
      end Merge_Trailer;

      --  Parses the dictionary after "trailer" at Offset (quietly).
      procedure Probe_Trailer (Offset : Byte_Count; Result : out Status) is
         Lex     : Lexer.Lexer;
         Dict    : Objects.Object;
         Charged : Byte_Count := 0;
         Probe   : Status;
      begin
         Lex.Initialize (Source'Unchecked_Access, Op'Unchecked_Access, Offset, Length);
         Op.Set_Quiet (True);
         Parser.Parse_Object (Lex, Op, Dict, Charged, Probe);
         Op.Set_Quiet (Was_Quiet);
         Result := (if Fatal (Probe) then Probe else Success);
         if Probe = Success then
            if Charged > 0 then
               Op.Release_Work (Charged);
            end if;
            if Objects.Kind (Dict) = Objects.Dictionary_Object then
               Merge_Trailer (Dict);
            end if;
         end if;
      end Probe_Trailer;

      --  Parses the object whose header "Number Generation obj" starts at
      --  Offset (quietly) and records it when it parses.
      procedure Probe_Object (Offset : Byte_Count; Number, Generation : Long_Long_Integer; Result : out Status) is
         Lex       : Lexer.Lexer;
         Token     : Lexer.Token;
         Value     : Objects.Object;
         Charged   : Byte_Count := 0;
         Probe     : Status;
         Is_Stream : Boolean := False;
         Position  : Entry_Maps.Cursor;
         Inserted  : Boolean;
      begin
         Result := Success;
         if Number < 1 or else Number > Long_Long_Integer (Op.Profile.Max_Object_Number)
           or else Generation > 65_535
         then
            return;
         end if;
         Op.Charge (1, Result);
         if Result /= Success then
            return;
         end if;
         Lex.Initialize (Source'Unchecked_Access, Op'Unchecked_Access, Offset, Length);
         Op.Set_Quiet (True);
         for K in 1 .. 3 loop
            Lex.Next (Token, Probe);
            exit when Probe /= Success;
         end loop;
         if Probe = Success then
            Parser.Parse_Object (Lex, Op, Value, Charged, Probe);
         end if;
         if Probe = Success then
            Lex.Next (Token, Probe);
            Is_Stream := Probe = Success and then Lex.Is_Keyword (Token, "stream");
            Probe := (if Fatal (Probe) then Probe else Success);
         end if;
         Op.Set_Quiet (Was_Quiet);
         if Probe /= Success then
            Result := (if Fatal (Probe) then Probe else Success);
            return;
         end if;
         if Charged > 0 then
            Op.Release_Work (Charged);
         end if;
         declare
            Found : constant Xref_Entry :=
              (Kind => Offset_Entry, Offset => Offset, Generation => Objects.Generation_Number (Generation),
               others => <>);
            Key   : constant Objects.Object_Number := Objects.Object_Number (Number);
            Here  : constant Located := (Key, Objects.Generation_Number (Generation), Offset);
         begin
            Scanned.Insert (Key, Found, Position, Inserted);
            if not Inserted then
               Scanned.Replace_Element (Position, Found);   --  the last occurrence wins
            end if;
            if Scanned.Length > Ada.Containers.Count_Type (Op.Profile.Object_Count) then
               Fail (Op, Diag.Limit_Exceeded, Offset, Result, Resource_Limit_Exceeded);
               return;
            end if;
            if Objects.Kind (Value) = Objects.Dictionary_Object then
               declare
                  Kind_Name : constant Objects.Object := Objects.Get (Value, "Type");
               begin
                  if Objects.Is_Name (Kind_Name, "Catalog") then
                     Catalogs.Append (Here);
                  elsif Is_Stream and then Objects.Is_Name (Kind_Name, "ObjStm") then
                     Streams_Found.Append (Here);
                  elsif Is_Stream and then Objects.Is_Name (Kind_Name, "XRef") then
                     Merge_Trailer (Value);
                  end if;
               end;
            end if;
         end;
      end Probe_Object;

      --  Whether Word starts at Buffer (At_Index).
      function Matches (At_Index : Positive; Last : Natural; Word : String) return Boolean is
      begin
         if At_Index + Word'Length - 1 > Last then
            return False;
         end if;
         for K in Word'Range loop
            if Buffer (At_Index + K - Word'First) /= Character'Pos (Word (K)) then
               return False;
            end if;
         end loop;
         return True;
      end Matches;

      --  Looks back from "obj" at Buffer (At_Index) for "N G " at a token
      --  boundary; Start is the index of N's first digit.
      procedure Header_Before
        (At_Index : Positive; Base : Byte_Count; Valid : out Boolean; Start : out Natural;
         Number, Generation : out Long_Long_Integer)
      is
         K : Integer := At_Index - 1;

         function Space_Run return Boolean is
            Before : constant Integer := K;
         begin
            while K >= Buffer'First and then Lexer.Is_Whitespace (Buffer (K)) loop
               K := K - 1;
            end loop;
            return K < Before and then K >= Buffer'First;
         end Space_Run;

         procedure Digit_Run (Width : Positive; Value : out Long_Long_Integer; Ok : out Boolean) is
            Last_Digit : constant Integer := K;
            Scale      : Long_Long_Integer := 1;
         begin
            Value := 0;
            while K >= Buffer'First and then Is_Digit (Buffer (K)) and then Last_Digit - K < Width loop
               Value := Value + Scale * (Long_Long_Integer (Buffer (K)) - Character'Pos ('0'));
               Scale := Scale * 10;
               K := K - 1;
            end loop;
            Ok := K < Last_Digit and then (K < Buffer'First or else not Is_Digit (Buffer (K)));
         end Digit_Run;

         Ok : Boolean;
      begin
         Valid := False;
         Start := 0;
         Number := 0;
         Generation := 0;
         if not Space_Run then
            return;
         end if;
         Digit_Run (5, Generation, Ok);
         if not Ok or else not Space_Run then
            return;
         end if;
         Digit_Run (10, Number, Ok);
         if not Ok then
            return;
         end if;
         --  Before N: a token boundary, or the start of the file.
         if K < Buffer'First then
            Valid := Base = 0;
         else
            Valid := not Lexer.Is_Regular (Buffer (K));
         end if;
         Start := K + 1;
      end Header_Before;

      Next_Check : Byte_Count := 0;   --  absolute offset of the next byte that may start a keyword
   begin
      Found_Objects := 0;
      if Has_Header then
         Read_Header (Item, Op, Source, Header_At, Result);
         if Result /= Success then
            return;
         end if;
      else
         Item.Version := (Major => 1, Minor => 7);
      end if;
      while Next_Check < Length loop
         declare
            Base   : constant Byte_Count := (if Next_Check > Back then Next_Check - Back else 0);
            Count  : constant Natural := Natural (Byte_Count'Min (Sources.Max_Read, Length - Base));
            At_End : constant Boolean := Base + Byte_Count (Count) = Length;
            Stop   : constant Natural := (if At_End then Count else Count - Margin);
         begin
            Source.Read_At (Base, Buffer (1 .. Count), Result);
            if Result /= Success then
               Fail (Op, Diag.Source_Read_Failed, Base, Result, IO_Error);
               return;
            end if;
            Op.Charge (Byte_Count (Count) / 256 + 1, Result);
            if Result /= Success then
               return;
            end if;
            for I in Natural (Next_Check - Base) + 1 .. Stop loop
               if Buffer (I) = Character'Pos ('o') and then Matches (I, Count, "obj")
                 and then (I + 3 > Count or else not Lexer.Is_Regular (Buffer (I + 3)))
               then
                  declare
                     Valid              : Boolean;
                     Start              : Natural;
                     Number, Generation : Long_Long_Integer;
                  begin
                     Header_Before (I, Base, Valid, Start, Number, Generation);
                     if Valid then
                        Probe_Object (Base + Byte_Count (Start - 1), Number, Generation, Result);
                        if Result /= Success then
                           return;
                        end if;
                     end if;
                  end;
               elsif Buffer (I) = Character'Pos ('t') and then Matches (I, Count, "trailer")
                 and then (I + 7 > Count or else not Lexer.Is_Regular (Buffer (I + 7)))
                 and then ((I = 1 and then Base = 0) or else (I > 1 and then not Lexer.Is_Regular (Buffer (I - 1))))
               then
                  Probe_Trailer (Base + Byte_Count (I - 1 + 7), Result);
                  if Result /= Success then
                     return;
                  end if;
               end if;
            end loop;
            exit when At_End;
            Next_Check := Base + Byte_Count (Stop);
         end;
      end loop;
      Found_Objects := Natural (Scanned.Length);
      if Scanned.Is_Empty then
         Fail (Op, Diag.Xref_Malformed, 0, Result);
         return;
      end if;
      Item.Stream_List.Clear;
      Item.Members.Clear;
      Item.Has_Catalog := False;
      case Mode is
         when Replace_All =>
            Item.Entries := Scanned;
         when Replace_Inconsistent =>
            for N of Item.Suspects loop
               if Scanned.Contains (N) then
                  Item.Entries.Replace (N, Scanned.Element (N));
               else
                  Item.Entries.Exclude (N);
               end if;
            end loop;
            for C in Scanned.Iterate loop
               if not Item.Entries.Contains (Entry_Maps.Key (C)) then
                  Item.Entries.Insert (Entry_Maps.Key (C), Entry_Maps.Element (C));
               end if;
            end loop;
            if Item.Entries.Length > Ada.Containers.Count_Type (Op.Profile.Object_Count) then
               Fail (Op, Diag.Limit_Exceeded, 0, Result, Resource_Limit_Exceeded);
               return;
            end if;
      end case;
      Item.Suspects.Clear;
      --  Containers and catalogs count only where their scanned object is the indexed one.
      declare
         function Current (Place : Located) return Boolean is
            Position : constant Entry_Maps.Cursor := Item.Entries.Find (Place.Number);
         begin
            return Entry_Maps.Has_Element (Position)
              and then Entry_Maps.Element (Position).Kind = Offset_Entry
              and then Entry_Maps.Element (Position).Offset = Place.Offset;
         end Current;
      begin
         for Place of Streams_Found loop
            if Current (Place) and then Place.Generation = 0 and then not Item.Stream_List.Contains (Place.Number)
            then
               Item.Stream_List.Append (Place.Number);
            end if;
         end loop;
         for Place of reverse Catalogs loop
            if Current (Place) then
               Item.Catalog := (Place.Number, Place.Generation);
               Item.Has_Catalog := True;
               exit;
            end if;
         end loop;
      end;
      if Mode = Replace_All then
         declare
            Builder  : Objects.Dictionary_Builder;
            Inserted : Boolean;
            Root_Ok  : Boolean := Has_Root;
         begin
            if Root_Ok then
               declare
                  Position : constant Entry_Maps.Cursor :=
                    Item.Entries.Find (Objects.Reference_Value (Root).Number);
               begin
                  --  A root missing from the scanned objects may be an object stream member.
                  Root_Ok :=
                    (if Entry_Maps.Has_Element (Position) then Entry_Maps.Element (Position).Kind /= Free_Entry
                     else not Item.Stream_List.Is_Empty);
               end;
            end if;
            if not Root_Ok and then Item.Has_Catalog then
               Root := Objects.Make_Reference (Item.Catalog);
               Root_Ok := True;
            end if;
            if not Root_Ok then
               Fail (Op, Diag.Trailer_Malformed, 0, Result);
               return;
            end if;
            Builder.Insert ("Root", Root, Inserted);
            if Has_Info then
               Builder.Insert ("Info", Info, Inserted);
            end if;
            if Has_ID then
               Builder.Insert ("ID", ID, Inserted);
            end if;
            if Has_Encrypt then
               Builder.Insert ("Encrypt", Encrypt, Inserted);
            end if;
            Builder.Finish (Item.Trailer);
         end;
         Item.Revisions := Natural'Max (1, Trailers);
         Item.Streams := False;
         if Has_Encrypt and then Objects.Kind (Encrypt) not in Objects.Reference_Object | Objects.Dictionary_Object
         then
            Fail (Op, Diag.Encryption_Malformed, 0, Result);
            return;
         end if;
      end if;
      Item.Rebuilt := True;
      Result := Success;
   end Reconstruct;

   procedure Add_Member
     (Item     : in out Index;
      Op       : in out Budgets.Operation;
      Number   : Objects.Object_Number;
      Stream   : Objects.Object_Number;
      Position : Natural;
      Result   : out Status)
   is
      Value : constant Xref_Entry := (Kind => Compressed_Entry, Stream => Stream, Index => Position, others => <>);
   begin
      Result := Success;
      if Number = 0 or else Number = Stream then
         return;
      end if;
      if Item.Entries.Contains (Number) then
         if Item.Members.Contains (Number) then
            Item.Entries.Replace (Number, Value);
         end if;
         return;
      end if;
      Op.Charge (1, Result);
      if Result /= Success then
         return;
      end if;
      if Item.Entries.Length >= Ada.Containers.Count_Type (Op.Profile.Object_Count) then
         Fail (Op, Diag.Limit_Exceeded, 0, Result, Resource_Limit_Exceeded);
         return;
      end if;
      Item.Entries.Insert (Number, Value);
      Item.Members.Insert (Number);
   end Add_Member;

   function In_File_Order (Item : Index) return Reference_Vectors.Vector is
      type Placed is record
         Offset   : Byte_Count;
         Position : Natural;   --  0 for a direct object, member index + 1 for a compressed one
         Ref      : Objects.Reference;
      end record;
      package Placed_Vectors is new Ada.Containers.Vectors (Positive, Placed);
      function Before (Left, Right : Placed) return Boolean is
        (Left.Offset < Right.Offset or else (Left.Offset = Right.Offset and then Left.Position < Right.Position));
      package Sorting is new Placed_Vectors.Generic_Sorting (Before);
      List   : Placed_Vectors.Vector;
      Answer : Reference_Vectors.Vector;
   begin
      for C in Item.Entries.Iterate loop
         declare
            Value : constant Xref_Entry := Entry_Maps.Element (C);
         begin
            case Value.Kind is
               when Free_Entry =>
                  null;
               when Offset_Entry =>
                  List.Append (Placed'(Value.Offset, 0, (Entry_Maps.Key (C), Value.Generation)));
               when Compressed_Entry =>
                  declare
                     Container : constant Entry_Maps.Cursor := Item.Entries.Find (Value.Stream);
                  begin
                     if Entry_Maps.Has_Element (Container) and then Entry_Maps.Element (Container).Kind = Offset_Entry
                     then
                        List.Append
                          (Placed'(Entry_Maps.Element (Container).Offset, Value.Index + 1, (Entry_Maps.Key (C), 0)));
                     end if;
                  end;
            end case;
         end;
      end loop;
      Sorting.Sort (List);
      for P of List loop
         Answer.Append (P.Ref);
      end loop;
      return Answer;
   end In_File_Order;

end Pdflib.Internal.Cross_References;
