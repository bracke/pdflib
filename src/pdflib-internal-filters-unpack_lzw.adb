separate (Pdflib.Internal.Filters)
--  Decodes LZW data (§7.4.4.2); with Keep, data that turns invalid ends the kept output.
procedure Unpack_LZW
  (Op     : in out Budgets.Operation;
   Input  : Byte_Array;
   Params : Objects.Object;
   Output : in out Byte_Buffers.Owned;
   Result : out Status;
   Keep   : Boolean;
   Kept   : out Boolean)
is
   Clear_Code : constant := 256;
   EOD_Code   : constant := 257;
   Max_Codes  : constant := 4_096;

   type Code_Array is array (0 .. Max_Codes - 1) of Natural;
   type Byte_Table is array (0 .. Max_Codes - 1) of Byte;

   Prefix     : Code_Array := [others => 0];
   Suffix     : Byte_Table := [others => 0];
   First_Byte : Byte_Table := [others => 0];
   Lengths    : Code_Array := [others => 0];
   Early      : Long_Long_Integer;
   Valid      : Boolean;
   Next_Code  : Natural := 258;
   Width      : Natural := 9;
   Bit_Pos    : Natural := 0;
   Total_Bits : constant Natural := Input'Length * 8;
   Previous   : Integer := -1;
   S          : Sink;
   Stage      : Byte_Buffers.Owned;
   Stack      : Byte_Array (1 .. Max_Codes);

   function Read_Code return Natural is
      Value : Natural := 0;
   begin
      for K in 1 .. Width loop
         declare
            Index : constant Natural := Bit_Pos / 8;
            Shift : constant Natural := 7 - Bit_Pos mod 8;
            Bit   : constant Natural := (Natural (Input (Input'First + Index)) / 2 ** Shift) mod 2;
         begin
            Value := Value * 2 + Bit;
            Bit_Pos := Bit_Pos + 1;
         end;
      end loop;
      return Value;
   end Read_Code;

   procedure Emit_Code (Code : Natural; Result : out Status) is
      Length : constant Natural := Lengths (Code);
      Cursor : Natural := Code;
   begin
      for K in reverse 1 .. Length loop
         Stack (K) := Suffix (Cursor);
         Cursor := Prefix (Cursor);
      end loop;
      Put (S, Stack (1 .. Length), Result);
   end Emit_Code;

   --  The data is invalid at Bit_Pos: an error, or (Keep) the end of what is kept.
   procedure Stop is
   begin
      if Keep then
         Keep_Partial (Op, S, Params, Bit_Pos / 8, Output, Result);
         Kept := Result = Success;
      else
         Corrupt (Op, Result, Bit_Pos / 8);
      end if;
   end Stop;

   --  Emits a data code (neither Clear nor EOD) and adds the next table entry. Halt is True when
   --  Unpack_LZW must return (invalid data or a failure).
   procedure Expand_Code (Code : Natural; Halt : out Boolean) is
   begin
      Halt := True;
      if Previous < 0 then
         if Code > 255 then
            Stop;
            return;
         end if;
         Emit_Code (Code, Result);
      elsif Code < Next_Code or else (Code = Next_Code and then Next_Code < Max_Codes) then
         declare
            Known : constant Boolean := Code < Next_Code;
            Head  : constant Byte := (if Known then First_Byte (Code) else First_Byte (Previous));
         begin
            if Next_Code < Max_Codes then
               Prefix (Next_Code) := Previous;
               Suffix (Next_Code) := Head;
               First_Byte (Next_Code) := First_Byte (Previous);
               Lengths (Next_Code) := Lengths (Previous) + 1;
               Next_Code := Next_Code + 1;
            end if;
            Emit_Code (Code, Result);
         end;
      else
         Stop;
         return;
      end if;
      if Result /= Success then
         return;
      end if;
      Previous := Code;
      if Width < 12 and then Next_Code + Natural (Early) >= 2 ** Width then
         Width := Width + 1;
      end if;
      Halt := False;
   end Expand_Code;

   Halt : Boolean;
begin
   Kept := False;
   Integer_Parameter (Params, "EarlyChange", 1, Early, Valid);
   if not Valid or else Early not in 0 | 1 then
      Bad_Parameters (Op, Result);
      return;
   end if;
   for Code in 0 .. 255 loop
      Suffix (Code) := Byte (Code);
      First_Byte (Code) := Byte (Code);
      Lengths (Code) := 1;
   end loop;
   Open (S, Op'Unchecked_Access);
   loop
      if Total_Bits - Bit_Pos < Width then
         --  Ran out of data before the EOD code.
         Stop;
         return;
      end if;
      declare
         Code : constant Natural := Read_Code;
      begin
         if Code = Clear_Code then
            Next_Code := 258;
            Width := 9;
            Previous := -1;
         elsif Code = EOD_Code then
            exit;
         else
            Expand_Code (Code, Halt);
            if Halt then
               return;
            end if;
         end if;
      end;
   end loop;
   --  Only the padding bits of the last byte, then whitespace, may follow EOD.
   declare
      Used : constant Natural := (Bit_Pos + 7) / 8;
      Bad  : constant Natural := (if Used < Input'Length then Only_White (Input, Input'First + Used) else 0);
   begin
      if Bad /= 0 then
         Trailing (Op, Result, Bad - Input'First);
         return;
      end if;
   end;
   Close (S, Stage, Result);
   if Result /= Success then
      return;
   end if;
   Post_Predict (Op, Params, Stage, Result);
   if Result = Success then
      Byte_Buffers.Move (Output, Stage);
   end if;
end Unpack_LZW;
