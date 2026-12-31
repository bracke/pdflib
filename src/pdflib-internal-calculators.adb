with Ada.Numerics.Long_Elementary_Functions;
with Interfaces;

package body Pdflib.Internal.Calculators is

   use type Interfaces.Unsigned_32;

   package Math renames Ada.Numerics.Long_Elementary_Functions;

   --  Integers are 32 bits wide; a larger result becomes a real.
   Low_Integer  : constant := -2.0 ** 31;
   High_Integer : constant := 2.0 ** 31 - 1.0;

   --  Within +/- Largest; 0 for what is no number.
   function Bounded (X : Long_Float) return Long_Float is
     (if X >= Largest then Largest
      elsif X <= -Largest then -Largest
      elsif X > -Largest and then X < Largest then X
      else 0.0);

   procedure Compile (Text : Byte_Array; Steps : in out Step_Vectors.Vector; Result : out Outcome) is
      Before : constant Natural := Natural (Steps.Length);
      Pos    : Positive := Text'First;
      Last   : constant Natural := Text'Last;

      Longest_Word : constant := 32;
      Word   : String (1 .. Longest_Word) := [others => ' '];
      Length : Natural := 0;   --  0 at the end of the text

      function Current return Character is (Character'Val (Text (Pos)));

      function Is_Space (C : Character) return Boolean is
        (Character'Pos (C) in 0 | 9 | 10 | 12 | 13 | 32);

      --  The next brace, number or word; a word that is too long is malformed.
      procedure Next is
      begin
         Length := 0;
         while Pos <= Last loop
            if Current = '%' then
               while Pos <= Last and then Character'Pos (Current) not in 10 | 13 loop
                  Pos := Pos + 1;
               end loop;
            elsif Is_Space (Current) then
               Pos := Pos + 1;
            else
               exit;
            end if;
         end loop;
         while Pos <= Last and then not Is_Space (Current) and then Current /= '%' loop
            exit when Length > 0 and then Current in '{' | '}';
            if Length = Longest_Word then
               Result := Malformed;
               return;
            end if;
            Length := Length + 1;
            Word (Length) := Current;
            Pos := Pos + 1;
            exit when Word (Length) in '{' | '}';
         end loop;
      end Next;

      function Is_Word (Name : String) return Boolean is (Word (1 .. Length) = Name);

      procedure Append (Item : Step) is
      begin
         if Natural (Steps.Length) - Before >= Max_Steps then
            Result := Too_Large;
         else
            Steps.Append (Item);
         end if;
      end Append;

      --  Whether the word is a number: digits with a sign, a point or an exponent; appended.
      function Number return Boolean is
         At_Char  : Positive := 1;
         Digit_Count : Natural := 0;
         Real     : Boolean := False;
         Negative : Boolean := False;
         Value    : Long_Float := 0.0;
         Scale    : Long_Float := 1.0;
         Exponent : Natural := 0;
         Down     : Boolean := False;
      begin
         if Word (1) in '+' | '-' then
            Negative := Word (1) = '-';
            At_Char := 2;
         end if;
         while At_Char <= Length loop
            case Word (At_Char) is
               when '0' .. '9' =>
                  Digit_Count := Digit_Count + 1;
                  Value := Value * 10.0 + Long_Float (Character'Pos (Word (At_Char)) - Character'Pos ('0'));
                  if Real then
                     Scale := Scale * 10.0;
                  end if;
               when '.' =>
                  if Real then
                     return False;
                  end if;
                  Real := True;
               when 'e' | 'E' =>
                  exit;
               when others =>
                  return False;
            end case;
            At_Char := At_Char + 1;
         end loop;
         if Digit_Count = 0 then
            return False;
         end if;
         Value := Value / Scale;
         if At_Char <= Length then
            --  An exponent: at least one digit after an optional sign.
            Real := True;
            At_Char := At_Char + 1;
            if At_Char <= Length and then Word (At_Char) in '+' | '-' then
               Down := Word (At_Char) = '-';
               At_Char := At_Char + 1;
            end if;
            if At_Char > Length then
               return False;
            end if;
            for C of Word (At_Char .. Length) loop
               if C not in '0' .. '9' then
                  return False;
               end if;
               Exponent := Natural'Min (99, Exponent * 10 + Character'Pos (C) - Character'Pos ('0'));
            end loop;
            Value := (if Down then Value / 10.0 ** Exponent else Value * 10.0 ** Exponent);
         end if;
         Value := Bounded (if Negative then -Value else Value);
         Append ((Code   => (if Real or else Value not in Low_Integer .. High_Integer then Push_Real
                             else Push_Integer),
                  Number => Value,
                  Target => 1));
         return True;
      end Number;

      --  The word as an operator of the table; anything else is malformed.
      procedure Operation is
      begin
         if Is_Word ("true") then
            Append ((Push_True, others => <>));
            return;
         elsif Is_Word ("false") then
            Append ((Push_False, others => <>));
            return;
         end if;
         for Code in Op_Abs .. Operator'Last loop
            declare
               Image : constant String := Operator'Image (Code);   --  OP_ and the operator's name
               Same  : Boolean := Image'Length - 3 = Length;
            begin
               for K in 1 .. (if Same then Length else 0) loop
                  --  Operators are written in small letters only.
                  Same := Same and then Word (K) in 'a' .. 'z'
                    and then Character'Pos (Word (K)) - 32 = Character'Pos (Image (Image'First + 2 + K));
               end loop;
               if Same then
                  Append ((Code, others => <>));
                  return;
               end if;
            end;
         end loop;
         Result := Malformed;
      end Operation;

      --  The step after the last one, counted from the program's first.
      function Here return Positive is (Natural (Steps.Length) - Before + 1);

      --  The steps up to the block's closing brace.
      procedure Block (Depth : Positive) is
         Test, Skip : Positive;
      begin
         if Depth > Max_Depth then
            Result := Too_Large;
            return;
         end if;
         loop
            Next;
            exit when Result /= Compiled;
            if Length = 0 then
               Result := Malformed;   --  no closing brace
            elsif Is_Word ("}") then
               return;
            elsif Is_Word ("{") then
               --  { then } if, or { then } { else } ifelse: the test before it, a jump over the rest.
               Test := Natural (Steps.Length) + 1;
               Append ((Jump_Unless, others => <>));
               exit when Result /= Compiled;
               Block (Depth + 1);
               exit when Result /= Compiled;
               Next;
               exit when Result /= Compiled;
               if Is_Word ("if") then
                  Steps.Replace_Element (Test, (Jump_Unless, 0.0, Here));
               elsif Is_Word ("{") then
                  Skip := Natural (Steps.Length) + 1;
                  Append ((Jump, others => <>));
                  exit when Result /= Compiled;
                  Steps.Replace_Element (Test, (Jump_Unless, 0.0, Here));
                  Block (Depth + 1);
                  exit when Result /= Compiled;
                  Next;
                  exit when Result /= Compiled;
                  if Is_Word ("ifelse") then
                     Steps.Replace_Element (Skip, (Jump, 0.0, Here));
                  else
                     Result := Malformed;
                  end if;
               else
                  Result := Malformed;
               end if;
            elsif not Number and then Result = Compiled then
               Operation;
            end if;
            exit when Result /= Compiled;
         end loop;
      end Block;
   begin
      Result := Compiled;
      if Text'Length > Max_Text then
         Result := Too_Large;
         return;
      end if;
      Next;
      if Result = Compiled and then not Is_Word ("{") then
         Result := Malformed;
      end if;
      if Result = Compiled then
         Block (1);
      end if;
      if Result = Compiled then
         Next;
         if Length /= 0 then
            Result := Malformed;   --  something after the program
         end if;
      end if;
      if Result /= Compiled then
         Steps.Set_Length (Ada.Containers.Count_Type (Before));
      end if;
   end Compile;

   procedure Run
     (Steps  : Step_Vectors.Vector;
      First  : Positive;
      Last   : Natural;
      Input  : Value_Array;
      Output : out Value_Array;
      Valid  : out Boolean)
   is
      type Value_Kind is (Whole, Real, Truth);

      type Item is record
         Kind   : Value_Kind := Real;
         Number : Long_Float := 0.0;   --  a truth is 1 or 0
      end record;

      Stack : array (1 .. Max_Stack) of Item;
      Top   : Natural := 0;
      Fault : Boolean := False;

      procedure Push (Kind : Value_Kind; Number : Long_Float) is
      begin
         if Top = Max_Stack then
            Fault := True;
         else
            Top := Top + 1;
            Stack (Top) := (Kind, Bounded (Number));
         end if;
      end Push;

      procedure Push_Truth (Value : Boolean) is
      begin
         Push (Truth, (if Value then 1.0 else 0.0));
      end Push_Truth;

      --  A result of whole numbers: whole while 32 bits hold it.
      procedure Push_Whole (Number : Long_Float) is
      begin
         Push ((if Number in Low_Integer .. High_Integer then Whole else Real), Number);
      end Push_Whole;

      --  A result as whole as what it was made of.
      procedure Push_Like (Is_Whole : Boolean; Number : Long_Float) is
      begin
         if Is_Whole then
            Push_Whole (Number);
         else
            Push (Real, Number);
         end if;
      end Push_Like;

      procedure Pop (Value : out Item) is
      begin
         if Top = 0 then
            Fault := True;
            Value := (Whole, 0.0);
         else
            Value := Stack (Top);
            Top := Top - 1;
         end if;
      end Pop;

      procedure Pop_Number (Value : out Item) is
      begin
         Pop (Value);
         if Value.Kind = Truth then
            Fault := True;
         end if;
      end Pop_Number;

      --  A whole number as an operand of a stack move.
      procedure Pop_Count (Value : out Integer) is
         Taken : Item;
      begin
         Pop (Taken);
         if Taken.Kind /= Whole then
            Fault := True;
            Value := 0;
         else
            Value := Integer (Taken.Number);
         end if;
      end Pop_Count;

      function Bits (Value : Item) return Interfaces.Unsigned_32 is
        (Interfaces.Unsigned_32'Mod (Long_Long_Integer (Value.Number)));

      function Signed (Value : Interfaces.Unsigned_32) return Long_Float is
        (if Value >= 2 ** 31 then Long_Float (Value) - 2.0 ** 32 else Long_Float (Value));

      --  The operators of one number.
      procedure Unary (Code : Operator) is
         A : Item;
         X : Long_Float;
      begin
         Pop_Number (A);
         if Fault then
            return;
         end if;
         X := A.Number;
         case Code is
            when Op_Abs => Push_Like (A.Kind = Whole, abs X);
            when Op_Neg => Push_Like (A.Kind = Whole, -X);
            when Op_Ceiling => Push (A.Kind, Long_Float'Ceiling (X));
            when Op_Floor => Push (A.Kind, Long_Float'Floor (X));
            when Op_Round => Push (A.Kind, Long_Float'Floor (X + 0.5));
            when Op_Truncate => Push (A.Kind, Long_Float'Truncation (X));
            when Op_Cvi =>
               Push (Whole, Long_Float'Max (Low_Integer, Long_Float'Min (High_Integer, Long_Float'Truncation (X))));
            when Op_Cvr => Push (Real, X);
            when Op_Sin => Push (Real, Math.Sin (Long_Float'Remainder (X, 360.0), 360.0));
            when Op_Cos => Push (Real, Math.Cos (Long_Float'Remainder (X, 360.0), 360.0));
            when Op_Sqrt => Push (Real, (if X > 0.0 then Math.Sqrt (X) else 0.0));
            when Op_Ln => Push (Real, (if X > 0.0 then Math.Log (X) else 0.0));
            when Op_Log => Push (Real, (if X > 0.0 then Math.Log (X, 10.0) else 0.0));
            when others => Fault := True;
         end case;
      end Unary;

      --  Base ** Power, 0 where it is undefined.
      function Raised (Base, Power : Long_Float) return Long_Float is
         Odd  : constant Boolean := Long_Float'Remainder (Power, 2.0) /= 0.0;
         Size : Long_Float;
      begin
         if Power = 0.0 then
            return 1.0;
         elsif Base = 0.0 or else (Base < 0.0 and then Power /= Long_Float'Floor (Power)) then
            return 0.0;
         end if;
         Size := Power * Math.Log (abs Base);
         Size := (if Size > 69.0 then Largest elsif Size < -700.0 then 0.0 else Math.Exp (Size));
         return (if Base < 0.0 and then Odd then -Size else Size);
      end Raised;

      --  The operators of two numbers.
      procedure Arithmetic (Code : Operator) is
         A, B  : Item;
         X, Y  : Long_Float;
         Exact : Boolean;
      begin
         Pop_Number (B);
         Pop_Number (A);
         if Fault then
            return;
         end if;
         X := A.Number;
         Y := B.Number;
         Exact := A.Kind = Whole and then B.Kind = Whole;
         case Code is
            when Op_Add => Push_Like (Exact, X + Y);
            when Op_Sub => Push_Like (Exact, X - Y);
            when Op_Mul => Push_Like (Exact, X * Y);
            when Op_Div =>
               Push (Real, (if Y /= 0.0 then X / Y
                            elsif X > 0.0 then Largest
                            elsif X < 0.0 then -Largest
                            else 0.0));
            when Op_Idiv | Op_Mod =>
               if not Exact then
                  Fault := True;
               elsif Y = 0.0 then
                  Push (Whole, 0.0);
               elsif Code = Op_Idiv then
                  Push_Whole (Long_Float'Truncation (X / Y));
               else
                  Push_Whole (X - Y * Long_Float'Truncation (X / Y));
               end if;
            when Op_Exp => Push (Real, Raised (X, Y));
            when Op_Atan =>
               if X = 0.0 and then Y = 0.0 then
                  Push (Real, 0.0);
               else
                  declare
                     Angle : constant Long_Float := Math.Arctan (X, Y, 360.0);
                  begin
                     Push (Real, (if Angle < 0.0 then Angle + 360.0 else Angle));
                  end;
               end if;
            when Op_Ge => Push_Truth (X >= Y);
            when Op_Gt => Push_Truth (X > Y);
            when Op_Le => Push_Truth (X <= Y);
            when Op_Lt => Push_Truth (X < Y);
            when others => Fault := True;
         end case;
      end Arithmetic;

      --  eq and ne: two numbers or two truths.
      procedure Equality (Wanted : Boolean) is
         A, B : Item;
      begin
         Pop (B);
         Pop (A);
         if (A.Kind = Truth) /= (B.Kind = Truth) then
            Fault := True;
         elsif not Fault then
            Push_Truth ((A.Number = B.Number) = Wanted);
         end if;
      end Equality;

      --  and, or, xor: two truths, or the bits of two whole numbers.
      procedure Logic (Code : Operator) is
         A, B : Item;
         X, Y : Interfaces.Unsigned_32;
      begin
         Pop (B);
         Pop (A);
         if Fault or else A.Kind = Real or else A.Kind /= B.Kind then
            Fault := True;
            return;
         end if;
         X := Bits (A);
         Y := Bits (B);
         Push (A.Kind, Signed (case Code is
                                  when Op_And => X and Y,
                                  when Op_Or => X or Y,
                                  when others => X xor Y));
      end Logic;

      procedure Negation is
         A : Item;
      begin
         Pop (A);
         case A.Kind is
            when Truth => Push_Truth (A.Number = 0.0);
            when Whole => Push (Whole, -A.Number - 1.0);
            when Real => Fault := True;
         end case;
      end Negation;

      procedure Shift_Bits is
         Places : Integer;
         A      : Item;
      begin
         Pop_Count (Places);
         Pop (A);
         if Fault or else A.Kind /= Whole then
            Fault := True;
         elsif abs Long_Long_Integer (Places) >= 32 then
            Push (Whole, 0.0);
         elsif Places >= 0 then
            Push (Whole, Signed (Interfaces.Shift_Left (Bits (A), Places)));
         else
            Push (Whole, Signed (Interfaces.Shift_Right (Bits (A), -Places)));
         end if;
      end Shift_Bits;

      --  copy: the topmost values once more.
      procedure Copy_Values is
         Count : Integer;
         Base  : Natural;
      begin
         Pop_Count (Count);
         if Fault or else Count not in 0 .. Top or else Top + Count > Max_Stack then
            Fault := True;
            return;
         end if;
         Base := Top - Count;
         for K in 1 .. Count loop
            Stack (Top + K) := Stack (Base + K);
         end loop;
         Top := Top + Count;
      end Copy_Values;

      procedure Index_Value is
         Back : Integer;
      begin
         Pop_Count (Back);
         if Fault or else Back not in 0 .. Top - 1 then
            Fault := True;
         else
            Push (Stack (Top - Back).Kind, Stack (Top - Back).Number);
         end if;
      end Index_Value;

      --  roll: the topmost Count values moved up by Places, those pushed out coming in below.
      procedure Roll_Values is
         Count, Places : Integer;
      begin
         Pop_Count (Places);
         Pop_Count (Count);
         if Fault or else Count not in 0 .. Top then
            Fault := True;
         elsif Count > 1 then
            declare
               Base  : constant Natural := Top - Count;
               Moved : array (0 .. Count - 1) of Item;
            begin
               for K in Moved'Range loop
                  Moved ((K + Places mod Count) mod Count) := Stack (Base + K + 1);
               end loop;
               for K in Moved'Range loop
                  Stack (Base + K + 1) := Moved (K);
               end loop;
            end;
         end if;
      end Roll_Values;

      At_Step : Positive := First;
      Now     : Step;
      A, B    : Item;
   begin
      Output := [others => 0.0];
      for X of Input loop
         Push (Real, X);
      end loop;
      while At_Step <= Last and then not Fault loop
         Now := Steps.Element (At_Step);
         At_Step := At_Step + 1;
         case Now.Code is
            when Push_Integer => Push (Whole, Now.Number);
            when Push_Real => Push (Real, Now.Number);
            when Push_True => Push_Truth (True);
            when Push_False => Push_Truth (False);
            when Jump => At_Step := First + Now.Target - 1;
            when Jump_Unless =>
               Pop (A);
               if A.Kind /= Truth then
                  Fault := True;
               elsif A.Number = 0.0 then
                  At_Step := First + Now.Target - 1;
               end if;
            when Op_Abs | Op_Neg | Op_Ceiling | Op_Floor | Op_Round | Op_Truncate | Op_Cvi | Op_Cvr | Op_Sin | Op_Cos
               | Op_Sqrt | Op_Ln | Op_Log =>
               Unary (Now.Code);
            when Op_Add | Op_Sub | Op_Mul | Op_Div | Op_Idiv | Op_Mod | Op_Exp | Op_Atan | Op_Ge | Op_Gt | Op_Le
               | Op_Lt =>
               Arithmetic (Now.Code);
            when Op_Eq => Equality (True);
            when Op_Ne => Equality (False);
            when Op_And | Op_Or | Op_Xor => Logic (Now.Code);
            when Op_Not => Negation;
            when Op_Bitshift => Shift_Bits;
            when Op_Copy => Copy_Values;
            when Op_Index => Index_Value;
            when Op_Roll => Roll_Values;
            when Op_Pop => Pop (A);
            when Op_Dup =>
               Pop (A);
               Push (A.Kind, A.Number);
               Push (A.Kind, A.Number);
            when Op_Exch =>
               Pop (B);
               Pop (A);
               Push (B.Kind, B.Number);
               Push (A.Kind, A.Number);
         end case;
      end loop;
      Valid := not Fault and then Top >= Output'Length;
      if Valid then
         for K in 1 .. Output'Length loop
            Valid := Valid and then Stack (Top - Output'Length + K).Kind /= Truth;
         end loop;
      end if;
      if Valid then
         for K in 1 .. Output'Length loop
            Output (Output'First + K - 1) := Stack (Top - Output'Length + K).Number;
         end loop;
      end if;
   end Run;

end Pdflib.Internal.Calculators;
