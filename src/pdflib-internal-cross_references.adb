with Ada.Containers.Ordered_Sets;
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
     (Item : in out Index; Op : in out Budgets.Operation; Source : in out Sources.Source; Result : out Status)
   is
      Count : constant Natural := Natural (Byte_Count'Min (Region, Source.Length));
      Data  : Byte_Array (1 .. Count);
   begin
      Source.Read_At (0, Data, Result);
      if Result /= Success then
         Fail (Op, Diag.Source_Read_Failed, 0, Result, IO_Error);
         return;
      end if;
      if Count < 8 or else Data (1 .. 5) /= [16#25#, 16#50#, 16#44#, 16#46#, 16#2D#] --  "%PDF-"
        or else not Is_Digit (Data (6)) or else Data (7) /= Character'Pos ('.') or else not Is_Digit (Data (8))
        or else (Count > 8 and then Is_Digit (Data (9)))
      then
         Fail (Op, Diag.Header_Missing, 0, Result);
         return;
      end if;
      Item.Version := (Major => Natural (Data (6)) - Character'Pos ('0'),
                       Minor => Natural (Data (8)) - Character'Pos ('0'));
      if not ((Item.Version.Major = 1 and then Item.Version.Minor <= 7)
              or else (Item.Version.Major = 2 and then Item.Version.Minor = 0))
      then
         Fail (Op, Diag.Header_Version_Unsupported, 5, Result, Unsupported_Version);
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
      Result  : out Status)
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
      Result  : out Status)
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
     (Item   : in out Index;
      Op     : in out Budgets.Operation;
      Source : in out Sources.Source;
      Result : out Status)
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
      Read_Header (Item, Op, Source, Result);
      if Result /= Success then
         return;
      end if;
      Read_Tail (Op, Source, Next, Result);
      if Result /= Success then
         return;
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
               Parse_Table (Op, Source, Next, Part, Section, Result);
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
                       or else Objects.Integer_Value (Stm) >= Long_Long_Integer (Source.Length)
                     then
                        Fail (Op, Diag.Xref_Bad_Offset, Next, Result);
                        return;
                     end if;
                     if not Visit (Byte_Count (Objects.Integer_Value (Stm))) then
                        Fail (Op, Diag.Xref_Cycle, Next, Result);
                        return;
                     end if;
                     Parse_Stream (Op, Source, Byte_Count (Objects.Integer_Value (Stm)), Extra, Ignored, Result);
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
               Parse_Stream (Op, Source, Next, Part, Section, Result);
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
                 or else Objects.Integer_Value (Prev) >= Long_Long_Integer (Source.Length)
               then
                  Fail (Op, Diag.Xref_Bad_Offset, Next, Result);
                  return;
               else
                  Next := Byte_Count (Objects.Integer_Value (Prev));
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

end Pdflib.Internal.Cross_References;
