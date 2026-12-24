separate (Pdflib.Internal.Cross_References)
--  Parses a cross-reference stream at Start into Target; its dictionary is the trailer.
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

   type Width_Array is array (1 .. 3) of Natural;
   type Field_Array is array (1 .. 3) of Long_Long_Integer;

   --  Parses the indirect stream object at Start, checks that it is an /XRef stream and decodes it
   --  into Data. Valid is False when Parse_Stream must return.
   procedure Read_Stream_Object (Valid : out Boolean) is
   begin
      Valid := False;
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
      Valid := True;
   end Read_Stream_Object;

   --  Reads /Size and the three /W field widths; Row is their sum. Valid is False when malformed.
   procedure Read_Widths
     (Dict : Objects.Object; Size : out Long_Long_Integer; Widths : out Width_Array; Row : out Natural;
      Valid : out Boolean)
   is
      W : constant Objects.Object := Objects.Get (Dict, "W");
   begin
      Widths := [others => 0];
      Row := 0;
      Integer_Value (Objects.Get (Dict, "Size"), Size, Valid);
      if not Valid or else Size < 0 or else Size > Long_Long_Integer (Op.Profile.Max_Object_Number) + 1
        or else Objects.Kind (W) /= Objects.Array_Object or else Objects.Length (W) /= 3
      then
         Fail (Op, Diag.Xref_Malformed, Start, Result);
         Valid := False;
         return;
      end if;
      for K in 1 .. 3 loop
         declare
            V : Long_Long_Integer;
         begin
            Integer_Value (Objects.Element (W, K), V, Valid);
            if not Valid or else V not in 0 .. 8 then
               Fail (Op, Diag.Xref_Malformed, Start, Result);
               Valid := False;
               return;
            end if;
            Widths (K) := Natural (V);
         end;
      end loop;
      Row := Widths (1) + Widths (2) + Widths (3);
      if Row = 0 then
         Fail (Op, Diag.Xref_Malformed, Start, Result);
         Valid := False;
      end if;
   end Read_Widths;

   --  Checks /Index (default [0 Size]) and sums its counts into Total. Valid is False when malformed.
   procedure Read_Ranges
     (Ranges : in out Objects.Object; Size : Long_Long_Integer; Total : in out Long_Long_Integer;
      Valid : out Boolean)
   is
   begin
      Valid := False;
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
      Valid := True;
   end Read_Ranges;

   --  Adds the entry of object Number from its decoded row Fields. Halt is True when Parse_Stream
   --  must return.
   procedure Add_Row (Number : Long_Long_Integer; Fields : in out Field_Array; Halt : out Boolean) is
   begin
      Halt := True;
      case Fields (1) is
         when 0 =>
            Add_Entry (Op, Target, Number,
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
            Add_Entry (Op, Target, Number,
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
            Add_Entry (Op, Target, Number,
                       (Kind => Compressed_Entry, Stream => Objects.Object_Number (Fields (2)),
                        Index => Natural (Fields (3)), others => <>), Start, False, Result);
         when others =>
            --  Unknown types are references to the null object (§7.5.8.3).
            Add_Entry (Op, Target, Number, (Kind => Free_Entry, others => <>), Start, False,
                       Result);
      end case;
      if Result /= Success then
         return;
      end if;
      Halt := False;
   end Add_Row;

   --  Decodes the rows of every /Index range from Bytes. Halt is True when Parse_Stream must return.
   procedure Decode_Rows
     (Ranges : Objects.Object; Widths : Width_Array; Bytes : Byte_Array; Halt : out Boolean)
   is
      Cursor : Natural := Bytes'First;
   begin
      Halt := False;
      for Pair in 1 .. Objects.Length (Ranges) / 2 loop
         declare
            First : constant Long_Long_Integer := Objects.Integer_Value (Objects.Element (Ranges, 2 * Pair - 1));
            Count : constant Long_Long_Integer := Objects.Integer_Value (Objects.Element (Ranges, 2 * Pair));
         begin
            for K in 0 .. Count - 1 loop
               declare
                  Fields : Field_Array := [others => 0];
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
                  Add_Row (First + K, Fields, Halt);
                  if Halt then
                     return;
                  end if;
               end;
            end loop;
         end;
      end loop;
   end Decode_Rows;

   Valid : Boolean;
begin
   Trailer := Objects.Null_Value;
   Read_Stream_Object (Valid);
   if not Valid then
      return;
   end if;
   declare
      Dict   : constant Objects.Object := Objects.Stream_Dictionary (Item);
      Size   : Long_Long_Integer;
      Widths : Width_Array;
      Row    : Natural;
      Bytes  : constant Byte_Array := Data.Data.all;
      Ranges : Objects.Object := Objects.Get (Dict, "Index");
      Total  : Long_Long_Integer := 0;
      Halt   : Boolean;
   begin
      Read_Widths (Dict, Size, Widths, Row, Valid);
      if not Valid then
         return;
      end if;
      Read_Ranges (Ranges, Size, Total, Valid);
      if not Valid then
         return;
      end if;
      --  The decoded data must hold exactly one row per indexed entry.
      if Total * Long_Long_Integer (Row) /= Long_Long_Integer (Bytes'Length) then
         Fail (Op, Diag.Xref_Malformed, Start, Result);
         return;
      end if;
      Decode_Rows (Ranges, Widths, Bytes, Halt);
      if Halt then
         return;
      end if;
      Trailer := Dict;
   end;
   Result := Success;
end Parse_Stream;
