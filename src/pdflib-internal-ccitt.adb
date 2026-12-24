with Ada.Unchecked_Deallocation;
with Pdflib.Diagnostics;

package body Pdflib.Internal.CCITT is

   use type Objects.Object_Kind;
   use type Interfaces.Unsigned_8;

   ---------------------------------------------------------------------
   --  Code tables (ITU-T T.4 tables 2 and 3, T.6 table 1)

   type Code_Text is access constant String;

   type Run_Code is record
      Run  : Natural;
      Bits : Code_Text;
   end record;

   type Run_Table is array (Positive range <>) of Run_Code;

   function C (S : String) return Code_Text is (new String'(S));

   White_Codes : constant Run_Table :=
     [(0, C ("00110101")), (1, C ("000111")), (2, C ("0111")), (3, C ("1000")), (4, C ("1011")),
      (5, C ("1100")), (6, C ("1110")), (7, C ("1111")), (8, C ("10011")), (9, C ("10100")),
      (10, C ("00111")), (11, C ("01000")), (12, C ("001000")), (13, C ("000011")), (14, C ("110100")),
      (15, C ("110101")), (16, C ("101010")), (17, C ("101011")), (18, C ("0100111")), (19, C ("0001100")),
      (20, C ("0001000")), (21, C ("0010111")), (22, C ("0000011")), (23, C ("0000100")), (24, C ("0101000")),
      (25, C ("0101011")), (26, C ("0010011")), (27, C ("0100100")), (28, C ("0011000")), (29, C ("00000010")),
      (30, C ("00000011")), (31, C ("00011010")), (32, C ("00011011")), (33, C ("00010010")),
      (34, C ("00010011")), (35, C ("00010100")), (36, C ("00010101")), (37, C ("00010110")),
      (38, C ("00010111")), (39, C ("00101000")), (40, C ("00101001")), (41, C ("00101010")),
      (42, C ("00101011")), (43, C ("00101100")), (44, C ("00101101")), (45, C ("00000100")),
      (46, C ("00000101")), (47, C ("00001010")), (48, C ("00001011")), (49, C ("01010010")),
      (50, C ("01010011")), (51, C ("01010100")), (52, C ("01010101")), (53, C ("00100100")),
      (54, C ("00100101")), (55, C ("01011000")), (56, C ("01011001")), (57, C ("01011010")),
      (58, C ("01011011")), (59, C ("01001010")), (60, C ("01001011")), (61, C ("00110010")),
      (62, C ("00110011")), (63, C ("00110100")),
      (64, C ("11011")), (128, C ("10010")), (192, C ("010111")), (256, C ("0110111")), (320, C ("00110110")),
      (384, C ("00110111")), (448, C ("01100100")), (512, C ("01100101")), (576, C ("01101000")),
      (640, C ("01100111")), (704, C ("011001100")), (768, C ("011001101")), (832, C ("011010010")),
      (896, C ("011010011")), (960, C ("011010100")), (1024, C ("011010101")), (1088, C ("011010110")),
      (1152, C ("011010111")), (1216, C ("011011000")), (1280, C ("011011001")), (1344, C ("011011010")),
      (1408, C ("011011011")), (1472, C ("010011000")), (1536, C ("010011001")), (1600, C ("010011010")),
      (1664, C ("011000")), (1728, C ("010011011"))];

   Black_Codes : constant Run_Table :=
     [(0, C ("0000110111")), (1, C ("010")), (2, C ("11")), (3, C ("10")), (4, C ("011")), (5, C ("0011")),
      (6, C ("0010")), (7, C ("00011")), (8, C ("000101")), (9, C ("000100")), (10, C ("0000100")),
      (11, C ("0000101")), (12, C ("0000111")), (13, C ("00000100")), (14, C ("00000111")),
      (15, C ("000011000")), (16, C ("0000010111")), (17, C ("0000011000")), (18, C ("0000001000")),
      (19, C ("00001100111")), (20, C ("00001101000")), (21, C ("00001101100")), (22, C ("00000110111")),
      (23, C ("00000101000")), (24, C ("00000010111")), (25, C ("00000011000")), (26, C ("000011001010")),
      (27, C ("000011001011")), (28, C ("000011001100")), (29, C ("000011001101")), (30, C ("000001101000")),
      (31, C ("000001101001")), (32, C ("000001101010")), (33, C ("000001101011")), (34, C ("000011010010")),
      (35, C ("000011010011")), (36, C ("000011010100")), (37, C ("000011010101")), (38, C ("000011010110")),
      (39, C ("000011010111")), (40, C ("000001101100")), (41, C ("000001101101")), (42, C ("000011011010")),
      (43, C ("000011011011")), (44, C ("000001010100")), (45, C ("000001010101")), (46, C ("000001010110")),
      (47, C ("000001010111")), (48, C ("000001100100")), (49, C ("000001100101")), (50, C ("000001010010")),
      (51, C ("000001010011")), (52, C ("000000100100")), (53, C ("000000110111")), (54, C ("000000111000")),
      (55, C ("000000100111")), (56, C ("000000101000")), (57, C ("000001011000")), (58, C ("000001011001")),
      (59, C ("000000101011")), (60, C ("000000101100")), (61, C ("000001011010")), (62, C ("000001100110")),
      (63, C ("000001100111")),
      (64, C ("0000001111")), (128, C ("000011001000")), (192, C ("000011001001")), (256, C ("000001011011")),
      (320, C ("000000110011")), (384, C ("000000110100")), (448, C ("000000110101")),
      (512, C ("0000001101100")), (576, C ("0000001101101")), (640, C ("0000001001010")),
      (704, C ("0000001001011")), (768, C ("0000001001100")), (832, C ("0000001001101")),
      (896, C ("0000001110010")), (960, C ("0000001110011")), (1024, C ("0000001110100")),
      (1088, C ("0000001110101")), (1152, C ("0000001110110")), (1216, C ("0000001110111")),
      (1280, C ("0000001010010")), (1344, C ("0000001010011")), (1408, C ("0000001010100")),
      (1472, C ("0000001010101")), (1536, C ("0000001011010")), (1600, C ("0000001011011")),
      (1664, C ("0000001100100")), (1728, C ("0000001100101"))];

   --  Extended make-up codes shared by both colours (T.4 table 3 bis).
   Extended_Codes : constant Run_Table :=
     [(1792, C ("00000001000")), (1856, C ("00000001100")), (1920, C ("00000001101")),
      (1984, C ("000000010010")), (2048, C ("000000010011")), (2112, C ("000000010100")),
      (2176, C ("000000010101")), (2240, C ("000000010110")), (2304, C ("000000010111")),
      (2368, C ("000000011100")), (2432, C ("000000011101")), (2496, C ("000000011110")),
      (2560, C ("000000011111"))];

   type Mode is (Pass, Horizontal, V0, VR1, VR2, VR3, VL1, VL2, VL3, Extension);

   Mode_Codes : constant array (Mode) of Code_Text :=
     [Pass => C ("0001"), Horizontal => C ("001"), V0 => C ("1"), VR1 => C ("011"), VR2 => C ("000011"),
      VR3 => C ("0000011"), VL1 => C ("010"), VL2 => C ("000010"), VL3 => C ("0000010"),
      Extension => C ("0000001")];

   Max_Code : constant := 13;

   --  Lookup by (length, value); -1 when no code. Built at elaboration.
   type Lookup_Table is array (1 .. Max_Code, 0 .. 2 ** Max_Code - 1) of Integer;

   White_Lookup : Lookup_Table := [others => [others => -1]];
   Black_Lookup : Lookup_Table := [others => [others => -1]];
   Mode_Lookup  : Lookup_Table := [others => [others => -1]];

   function Value_Of (Bits : String) return Natural is
      V : Natural := 0;
   begin
      for Ch of Bits loop
         V := V * 2 + (if Ch = '1' then 1 else 0);
      end loop;
      return V;
   end Value_Of;

   procedure Fill (Table : in out Lookup_Table; Codes : Run_Table) is
   begin
      for Item of Codes loop
         Table (Item.Bits'Length, Value_Of (Item.Bits.all)) := Item.Run;
      end loop;
   end Fill;

   function Prefix_Free (Codes : Run_Table) return Boolean is
   begin
      for I in Codes'Range loop
         for J in Codes'Range loop
            if I /= J and then Codes (I).Bits'Length <= Codes (J).Bits'Length
              and then Codes (J).Bits (Codes (J).Bits'First .. Codes (J).Bits'First + Codes (I).Bits'Length - 1)
                       = Codes (I).Bits.all
            then
               return False;
            end if;
         end loop;
      end loop;
      return True;
   end Prefix_Free;

   function Tables_Are_Prefix_Free return Boolean is
      Modes : Run_Table (1 .. Mode_Codes'Length);
      K     : Positive := 1;
   begin
      for M in Mode loop
         Modes (K) := (Mode'Pos (M), Mode_Codes (M));
         K := K + 1;
      end loop;
      return Prefix_Free (White_Codes & Extended_Codes) and then Prefix_Free (Black_Codes & Extended_Codes)
        and then Prefix_Free (Modes);
   end Tables_Are_Prefix_Free;

   ---------------------------------------------------------------------

   procedure Read_Parameters (Params : Objects.Object; Item : out Parameters; Result : out Status) is
      function Int (Key : String; Default : Long_Long_Integer) return Long_Long_Integer is
        (if Objects.Has_Key (Params, Key) and then Objects.Kind (Objects.Get (Params, Key)) = Objects.Integer_Object
         then Objects.Integer_Value (Objects.Get (Params, Key)) else Default);

      function Bool (Key : String; Default : Boolean) return Boolean is
        (if Objects.Has_Key (Params, Key) and then Objects.Kind (Objects.Get (Params, Key)) = Objects.Boolean_Object
         then Objects.Boolean_Value (Objects.Get (Params, Key)) else Default);

      function Wrong (Key : String; Kind : Objects.Object_Kind) return Boolean is
        (Objects.Has_Key (Params, Key) and then Objects.Kind (Objects.Get (Params, Key)) /= Kind);
   begin
      Item := (others => <>);
      if Objects.Is_Null (Params) then
         Result := Success;
         return;
      end if;
      if Objects.Kind (Params) /= Objects.Dictionary_Object
        or else Wrong ("K", Objects.Integer_Object) or else Wrong ("Columns", Objects.Integer_Object)
        or else Wrong ("Rows", Objects.Integer_Object) or else Wrong ("EndOfLine", Objects.Boolean_Object)
        or else Wrong ("EncodedByteAlign", Objects.Boolean_Object)
        or else Wrong ("EndOfBlock", Objects.Boolean_Object) or else Wrong ("BlackIs1", Objects.Boolean_Object)
        or else Wrong ("DamagedRowsBeforeError", Objects.Integer_Object)
      then
         Result := Invalid_Document;
         return;
      end if;
      if Int ("K", 0) not in -1_000_000 .. 1_000_000 or else Int ("Columns", 1728) not in 1 .. 1_000_000
        or else Int ("Rows", 0) not in 0 .. 1_000_000 or else Int ("DamagedRowsBeforeError", 0) < 0
      then
         Result := Invalid_Document;
         return;
      end if;
      Item := (K                  => Integer (Int ("K", 0)),
               End_Of_Line        => Bool ("EndOfLine", False),
               Encoded_Byte_Align => Bool ("EncodedByteAlign", False),
               Columns            => Positive (Int ("Columns", 1728)),
               Rows               => Natural (Int ("Rows", 0)),
               End_Of_Block       => Bool ("EndOfBlock", True),
               Black_Is_1         => Bool ("BlackIs1", False));
      Result := Success;
   end Read_Parameters;

   ---------------------------------------------------------------------

   type Change_Array is array (Natural range <>) of Natural;
   type Change_Access is access Change_Array;
   procedure Free_Changes is new Ada.Unchecked_Deallocation (Change_Array, Change_Access);
   procedure Free_Row is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);

   procedure Decode
     (Op       : in out Budgets.Operation;
      Input    : Byte_Array;
      Item     : Parameters;
      Max_Rows : Positive;
      Output   : in out Byte_Buffers.Owned;
      Rows     : out Natural;
      Result   : out Status)
   is
      Total_Bits : constant Long_Long_Integer := Long_Long_Integer (Input'Length) * 8;

      --  Index of the last 1 bit (-1 when none): beyond it only fill remains.
      function Find_Last_One return Long_Long_Integer is
      begin
         for K in reverse Input'Range loop
            if Input (K) /= 0 then
               for B in 0 .. 7 loop
                  if (Interfaces.Shift_Right (Input (K), B) and 1) /= 0 then
                     return Long_Long_Integer (K - Input'First) * 8 + Long_Long_Integer (7 - B);
                  end if;
               end loop;
            end if;
         end loop;
         return -1;
      end Find_Last_One;

      Last_One   : constant Long_Long_Integer := Find_Last_One;
      Bit        : Long_Long_Integer := 0;   --  next bit index
      Columns    : constant Positive := Item.Columns;
      Row_Bytes  : constant Positive := (Columns + 7) / 8;
      Builder    : Byte_Buffers.Builder;

      --  Changing elements of a row followed by two Columns sentinels.
      Reference : Change_Access := new Change_Array'(0 .. Columns + 2 => Columns);
      Current   : Change_Access := new Change_Array'(0 .. Columns + 2 => Columns);
      Cur_Count : Natural := 0;
      Row_Data  : Byte_Array_Access := new Byte_Array (1 .. Row_Bytes);

      procedure Clean is
      begin
         Free_Changes (Reference);
         Free_Changes (Current);
         Free_Row (Row_Data);
      end Clean;

      Corrupt : exception;

      function Peek (Offset : Long_Long_Integer := 0) return Natural is
         B : constant Long_Long_Integer := Bit + Offset;
      begin
         if B >= Total_Bits then
            raise Corrupt;
         end if;
         return Natural (Interfaces.Shift_Right
                           (Input (Input'First + Natural (B / 8)), 7 - Natural (B mod 8)) and 1);
      end Peek;

      function Read_Bit return Natural is
         V : constant Natural := Peek;
      begin
         Bit := Bit + 1;
         return V;
      end Read_Bit;

      --  Reads one code from Table (up to 13 bits).
      function Read_Code (Table : Lookup_Table) return Natural is
         Value : Natural := 0;
      begin
         for Length in 1 .. Max_Code loop
            Value := Value * 2 + Read_Bit;
            if Table (Length, Value) >= 0 then
               return Table (Length, Value);
            end if;
         end loop;
         raise Corrupt;
      end Read_Code;

      --  A full run: make-up codes followed by one terminating code.
      function Read_Run (Black : Boolean) return Natural is
         Total : Natural := 0;
         Part  : Natural;
      begin
         loop
            Part := Read_Code (if Black then Black_Lookup else White_Lookup);
            if Total > Columns then
               raise Corrupt;
            end if;
            Total := Total + Part;
            exit when Part < 64;
         end loop;
         return Total;
      end Read_Run;

      --  Skips zero fill up to and including an EOL code when one is next;
      --  returns whether one was consumed.
      function Take_EOL return Boolean is
         Zeros : Long_Long_Integer := 0;
      begin
         while Bit + Zeros < Total_Bits and then Peek (Zeros) = 0 loop
            Zeros := Zeros + 1;
            exit when Zeros > 4096;
         end loop;
         if Zeros >= 11 and then Bit + Zeros < Total_Bits and then Peek (Zeros) = 1 then
            Bit := Bit + Zeros + 1;
            return True;
         end if;
         return False;
      end Take_EOL;

      procedure Align is
      begin
         if Bit mod 8 /= 0 then
            Bit := Bit + (8 - Bit mod 8);
         end if;
      end Align;

      procedure Add_Change (Position : Natural) is
      begin
         if Position > Columns or else (Cur_Count > 0 and then Position < Current (Cur_Count - 1)) then
            raise Corrupt;
         end if;
         Current (Cur_Count) := Position;
         Cur_Count := Cur_Count + 1;
      end Add_Change;

      procedure Decode_1D is
         A0    : Natural := 0;
         Black : Boolean := False;
         Run   : Natural;
      begin
         while A0 < Columns loop
            Run := Read_Run (Black);
            if A0 + Run > Columns then
               raise Corrupt;
            end if;
            A0 := A0 + Run;
            Add_Change (A0);
            Black := not Black;
         end loop;
      end Decode_1D;

      procedure Decode_2D is
         A0    : Integer := -1;
         Black : Boolean := False;   --  colour of a0
         Index : Natural := 0;       --  search position in Reference
         B1, B2 : Natural;

         procedure Find_B1 is
         begin
            --  b1: first changing element right of a0 whose colour is
            --  opposite to a0's (even indices start black runs).
            while Index > 0 and then Reference (Index - 1) > A0 loop
               Index := Index - 1;
            end loop;
            while Reference (Index) < Columns
              and then (Reference (Index) <= A0 or else (Index mod 2 = 0) = Black)
            loop
               Index := Index + 1;
            end loop;
            B1 := Reference (Index);
            B2 := (if B1 < Columns then Reference (Index + 1) else Columns);
         end Find_B1;

         --  Horizontal mode: two runs of opposite colours starting at a0.
         procedure Horizontal_Mode is
            Start : constant Natural := Natural'Max (A0, 0);
            R1    : constant Natural := Read_Run (Black);
            R2    : constant Natural := Read_Run (not Black);
         begin
            if Start + R1 + R2 > Columns then
               raise Corrupt;
            end if;
            Add_Change (Start + R1);
            Add_Change (Start + R1 + R2);
            A0 := Start + R1 + R2;
         end Horizontal_Mode;

         --  Vertical mode V0 .. VL3: a1 lies within three columns of b1.
         procedure Vertical_Mode (Code : Natural) is
            Delta_Value : constant Integer :=
              (case Mode'Val (Code) is
                  when V0 => 0, when VR1 => 1, when VR2 => 2, when VR3 => 3,
                  when VL1 => -1, when VL2 => -2, when others => -3);
            A1 : constant Integer := B1 + Delta_Value;
         begin
            if A1 < 0 or else A1 > Columns or else A1 < A0 then
               raise Corrupt;
            end if;
            Add_Change (A1);
            A0 := A1;
            Black := not Black;
         end Vertical_Mode;

         Code : Natural;
      begin
         while A0 < Columns loop
            Find_B1;
            Code := Read_Code (Mode_Lookup);
            case Mode'Val (Code) is
               when Pass =>
                  A0 := B2;   --  colour unchanged
               when Horizontal =>
                  Horizontal_Mode;
               when V0 .. VL3 =>
                  Vertical_Mode (Code);
               when Extension =>
                  raise Corrupt;   --  uncompressed mode is not supported
            end case;
         end loop;
      end Decode_2D;

      procedure Emit_Row is
         Black  : Boolean := False;
         Pos    : Natural := 0;
         Paint1 : constant Boolean := Item.Black_Is_1;
      begin
         Row_Data.all := [others => (if Paint1 then 16#00# else 16#FF#)];   --  white
         for K in 0 .. Cur_Count loop
            declare
               Stop : constant Natural := (if K < Cur_Count then Current (K) else Columns);
            begin
               if Black then
                  for X in Pos .. Stop - 1 loop
                     declare
                        Index : constant Positive := X / 8 + 1;
                        Mask  : constant Byte := Interfaces.Shift_Left (1, 7 - X mod 8);
                     begin
                        Row_Data (Index) := (if Paint1 then Row_Data (Index) or Mask
                                             else Row_Data (Index) and not Mask);
                     end;
                  end loop;
               end if;
               Pos := Stop;
               Black := not Black;
            end;
         end loop;
         --  Pad bits after the last column stay as filled (white).
         Builder.Append (Row_Data.all, Result);
      end Emit_Row;

      Row_Limit  : constant Natural := (if Item.Rows > 0 then Item.Rows else Max_Rows);
      Seen_EOL   : Boolean;
      End_Marker : Boolean := False;

      --  Whether a row starts on a byte boundary.
      function Aligns_Rows return Boolean is
        (Item.Encoded_Byte_Align and then (Item.K < 0 or else not Item.End_Of_Line));

      --  After an EOL: consumes EOFB or RTC when they follow (setting End_Marker), else rewinds to the EOL's end.
      procedure Check_End_Marker is
         Mark : constant Long_Long_Integer := Bit;
      begin
         if Item.K > 0 then
            if Bit < Total_Bits and then Peek = 1 then
               Bit := Bit + 1;
               End_Marker := Take_EOL;
            end if;
         else
            End_Marker := Take_EOL;
         end if;
         if not End_Marker then
            Bit := Mark;
         end if;
      end Check_End_Marker;

      --  Whether the row is 2-D coded (reading the tag bit when K > 0).
      function Row_Is_2D return Boolean is
        (Item.K < 0 or else (Item.K > 0 and then Read_Bit = 0));

      --  Whether /EndOfLine requires an EOL before this row and none was seen.
      function Missing_EOL return Boolean is
        (Item.End_Of_Line and then Item.K >= 0 and then not Seen_EOL);

      --  Decodes one row's changing elements (1-D or 2-D by the tag) and emits its bits.
      procedure Decode_Row is
         Two_D : constant Boolean := Row_Is_2D;
      begin
         Cur_Count := 0;
         if Two_D then
            Decode_2D;
         else
            Decode_1D;
         end if;
         Emit_Row;
      end Decode_Row;

      --  Consumes end-of-block codes (with their tag bits when K > 0) after the rows.
      procedure Skip_End_Codes is
      begin
         loop
            exit when not Take_EOL;
            if Item.K > 0 and then Bit < Total_Bits then
               Bit := Bit + 1;   --  tag bit after an RTC EOL
            end if;
         end loop;
      end Skip_End_Codes;

      --  Whether the decoded row count contradicts /Rows (or no row was decoded).
      function Wrong_Row_Count return Boolean is
        (Rows = 0 or else (Item.Rows > 0 and then Rows /= Item.Rows));
   begin
      Rows := 0;
      Result := Success;
      if Item.Rows > Max_Rows then
         Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         Clean;
         return;
      end if;
      Builder.Start (Op'Unchecked_Access, Byte_Count (Row_Bytes) * Byte_Count (Row_Limit));
      while Rows < Row_Limit loop
         Op.Charge (Byte_Count (Row_Bytes) + 1, Result);
         if Result /= Success then
            Clean;
            return;
         end if;
         --  Row start: byte alignment, optional EOL and the 1-D/2-D tag bit.
         if Aligns_Rows then
            Align;
         end if;
         exit when Item.Rows = 0 and then Bit > Last_One;   --  only fill remains
         Seen_EOL := Take_EOL;
         if Seen_EOL then
            --  EOFB (EOL EOL) or RTC (EOL repeated; with K > 0 each EOL is
            --  followed by a 1 tag bit) ends the data.
            Check_End_Marker;
         end if;
         exit when End_Marker;
         if Missing_EOL then
            raise Corrupt;
         end if;
         Decode_Row;
         if Result /= Success then
            Clean;
            return;
         end if;
         Reference (0 .. Cur_Count - 1) := Current (0 .. Cur_Count - 1);
         Reference (Cur_Count) := Columns;
         Reference (Cur_Count + 1) := Columns;
         Rows := Rows + 1;
      end loop;
      --  After the rows only end-of-block codes and zero fill may follow.
      Skip_End_Codes;
      if Bit <= Last_One then
         Op.Fail (Diagnostics.Filter_Trailing_Data, Invalid_Document, Result);
         Clean;
         return;
      end if;
      if Wrong_Row_Count then
         raise Corrupt;
      end if;
      Builder.Finish (Output, Result);
      Clean;
   exception
      when Corrupt =>
         Clean;
         Op.Fail (Diagnostics.Filter_Data_Corrupt, Invalid_Document, Result);
   end Decode;

begin
   Fill (White_Lookup, White_Codes);
   Fill (White_Lookup, Extended_Codes);
   Fill (Black_Lookup, Black_Codes);
   Fill (Black_Lookup, Extended_Codes);
   for M in Mode loop
      Mode_Lookup (Mode_Codes (M)'Length, Value_Of (Mode_Codes (M).all)) := Mode'Pos (M);
   end loop;
end Pdflib.Internal.CCITT;
