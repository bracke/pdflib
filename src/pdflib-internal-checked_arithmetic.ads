--  @summary
--  Overflow-checked arithmetic on byte counts, proved free of run-time errors.
--
--  @description
--  Every size, offset, stride and allocation computation in pdflib goes
--  through these functions before the value is used. Each returns Valid =
--  False instead of overflowing; the result value is then 0.
package Pdflib.Internal.Checked_Arithmetic
  with SPARK_Mode, Preelaborate
is

   --  Result of a checked operation.
   --  @field Valid False when the exact result is not representable.
   --  @field Value The exact result when Valid, otherwise 0.
   type Count_Result is record
      Valid : Boolean := False;
      Value : Byte_Count := 0;
   end record;

   --  Checked Left + Right.
   function Add (Left, Right : Byte_Count) return Count_Result
   with
     Post =>
       (if Left <= Byte_Count'Last - Right
        then Add'Result.Valid and then Add'Result.Value = Left + Right
        else not Add'Result.Valid and then Add'Result.Value = 0);

   --  Checked Left - Right; invalid when Right > Left.
   function Subtract (Left, Right : Byte_Count) return Count_Result
   with
     Post =>
       (if Right <= Left
        then Subtract'Result.Valid and then Subtract'Result.Value = Left - Right
        else not Subtract'Result.Valid);

   --  Checked Left * Right.
   function Multiply (Left, Right : Byte_Count) return Count_Result
   with
     Post =>
       (if Left = 0 or else Right = 0 then Multiply'Result.Valid and then Multiply'Result.Value = 0
        elsif Left <= Byte_Count'Last / Right then Multiply'Result.Valid and then Multiply'Result.Value = Left * Right
        else not Multiply'Result.Valid);

   --  Ceiling of Bits / 8 for a bit count, used for packed row sizes.
   function Bytes_For_Bits (Bits : Byte_Count) return Byte_Count
   with Post => Bytes_For_Bits'Result = (Bits + 7) / 8 and then Bytes_For_Bits'Result <= Bits / 8 + 1;

   --  True when the slice [Offset, Offset + Length) lies within [0, Limit).
   function Slice_Within (Offset, Length, Limit : Byte_Count) return Boolean
   with Post => Slice_Within'Result = (Offset <= Limit and then Length <= Limit - Offset);

   --  Packed row bytes: ceil (Columns * Components * Bits / 8), checked.
   --  @param Columns Samples per row (pixels).
   --  @param Components Components per sample.
   --  @param Bits Bits per component.
   function Row_Bytes (Columns, Components, Bits : Byte_Count) return Count_Result;

end Pdflib.Internal.Checked_Arithmetic;
