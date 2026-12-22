package body Pdflib.Internal.Checked_Arithmetic
  with SPARK_Mode
is

   function Add (Left, Right : Byte_Count) return Count_Result is
   begin
      if Left <= Byte_Count'Last - Right then
         return (Valid => True, Value => Left + Right);
      else
         return (Valid => False, Value => 0);
      end if;
   end Add;

   function Subtract (Left, Right : Byte_Count) return Count_Result is
   begin
      if Right <= Left then
         return (Valid => True, Value => Left - Right);
      else
         return (Valid => False, Value => 0);
      end if;
   end Subtract;

   function Multiply (Left, Right : Byte_Count) return Count_Result is
   begin
      if Left = 0 or else Right = 0 then
         return (Valid => True, Value => 0);
      elsif Left <= Byte_Count'Last / Right then
         return (Valid => True, Value => Left * Right);
      else
         return (Valid => False, Value => 0);
      end if;
   end Multiply;

   function Bytes_For_Bits (Bits : Byte_Count) return Byte_Count is
   begin
      return Bits / 8 + (if Bits mod 8 = 0 then 0 else 1);
   end Bytes_For_Bits;

   function Slice_Within (Offset, Length, Limit : Byte_Count) return Boolean is
   begin
      return Offset <= Limit and then Length <= Limit - Offset;
   end Slice_Within;

   function Row_Bytes (Columns, Components, Bits : Byte_Count) return Count_Result is
      Samples : constant Count_Result := Multiply (Columns, Components);
   begin
      if not Samples.Valid then
         return (Valid => False, Value => 0);
      end if;
      declare
         Total_Bits : constant Count_Result := Multiply (Samples.Value, Bits);
      begin
         if not Total_Bits.Valid then
            return (Valid => False, Value => 0);
         end if;
         return (Valid => True, Value => Bytes_For_Bits (Total_Bits.Value));
      end;
   end Row_Bytes;

end Pdflib.Internal.Checked_Arithmetic;
