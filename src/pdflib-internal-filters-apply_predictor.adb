separate (Pdflib.Internal.Filters)
--  Undoes a TIFF or PNG predictor (§7.4.4.4) on decoded Input.
procedure Apply_Predictor
  (Op     : in out Budgets.Operation;
   Input  : Byte_Array;
   Params : Objects.Object;
   Output : in out Byte_Buffers.Owned;
   Result : out Status)
is
   Predictor, Colors, Bits, Columns : Long_Long_Integer;
   V1, V2, V3, V4 : Boolean;
   S : Sink;

   --  TIFF predictor 2 on a row of 16-bit samples.
   procedure TIFF_16 (Current : in out Byte_Array) is
      Step : constant Natural := Natural (Colors) * 2;
      K    : Natural := Step + 1;
   begin
      while K + 1 <= Current'Last loop
         declare
            use type Interfaces.Unsigned_16;
            Left : constant Interfaces.Unsigned_16 :=
              Interfaces.Unsigned_16 (Current (K - Step)) * 256
              + Interfaces.Unsigned_16 (Current (K - Step + 1));
            This : constant Interfaces.Unsigned_16 :=
              Interfaces.Unsigned_16 (Current (K)) * 256 + Interfaces.Unsigned_16 (Current (K + 1));
            Sum  : constant Interfaces.Unsigned_16 := Left + This;
         begin
            Current (K) := Byte (Sum / 256);
            Current (K + 1) := Byte (Sum mod 256);
         end;
         K := K + 2;
      end loop;
   end TIFF_16;

   --  TIFF predictor 2 on a row of sub-byte samples: accumulates at sample depth per component.
   procedure TIFF_Sub_Byte (Current : in out Byte_Array) is
      B       : constant Natural := Natural (Bits);
      Mask    : constant Natural := 2 ** B - 1;
      Samples : constant Natural := Natural (Columns) * Natural (Colors);
      Prior   : array (1 .. Natural (Colors)) of Natural := [others => 0];

      function Get (Index : Natural) return Natural is
         Bit_Pos : constant Natural := Index * B;
         Value   : constant Natural := Natural (Current (Bit_Pos / 8 + 1));
         Shift   : constant Natural := 8 - B - Bit_Pos mod 8;
      begin
         return (Value / 2 ** Shift) mod 2 ** B;
      end Get;

      procedure Set (Index : Natural; Sample : Natural) is
         Bit_Pos : constant Natural := Index * B;
         Pos     : constant Positive := Bit_Pos / 8 + 1;
         Shift   : constant Natural := 8 - B - Bit_Pos mod 8;
         Cleared : constant Natural := Natural (Current (Pos)) - (Get (Index) * 2 ** Shift);
      begin
         Current (Pos) := Byte (Cleared + Sample * 2 ** Shift);
      end Set;
   begin
      for Index in 0 .. Samples - 1 loop
         declare
            Component : constant Positive := Index mod Natural (Colors) + 1;
            Value     : constant Natural := (Get (Index) + Prior (Component)) mod (Mask + 1);
         begin
            Set (Index, Value);
            Prior (Component) := Value;
         end;
      end loop;
   end TIFF_Sub_Byte;

   --  TIFF predictor 2 on one row.
   procedure TIFF_Row (Current : in out Byte_Array; Pixel_Bytes : Natural) is
   begin
      if Bits = 8 then
         for K in Pixel_Bytes + 1 .. Current'Last loop
            Current (K) := Current (K) + Current (K - Pixel_Bytes);
         end loop;
      elsif Bits = 16 then
         TIFF_16 (Current);
      else
         TIFF_Sub_Byte (Current);
      end if;
   end TIFF_Row;

   --  PNG Paeth predictor on one row.
   procedure PNG_Paeth (Current : in out Byte_Array; Previous : Byte_Array; Pixel_Bytes : Natural) is
   begin
      for K in Current'Range loop
         declare
            A  : constant Integer := (if K > Pixel_Bytes then Integer (Current (K - Pixel_Bytes))
                                     else 0);
            Bv : constant Integer := Integer (Previous (K));
            C  : constant Integer := (if K > Pixel_Bytes then Integer (Previous (K - Pixel_Bytes))
                                     else 0);
            P  : constant Integer := A + Bv - C;
            PA : constant Integer := abs (P - A);
            PB : constant Integer := abs (P - Bv);
            PC : constant Integer := abs (P - C);
            Predict : constant Integer :=
              (if PA <= PB and then PA <= PC then A elsif PB <= PC then Bv else C);
         begin
            Current (K) := Current (K) + Byte (Predict);
         end;
      end loop;
   end PNG_Paeth;

   --  PNG predictor of tag Kind on one row; Valid is False for an unknown tag.
   procedure PNG_Row
     (Kind : Byte; Current : in out Byte_Array; Previous : Byte_Array; Pixel_Bytes : Natural; Valid : out Boolean)
   is
   begin
      Valid := True;
      case Kind is
         when 0 =>
            null;
         when 1 =>
            for K in Pixel_Bytes + 1 .. Current'Last loop
               Current (K) := Current (K) + Current (K - Pixel_Bytes);
            end loop;
         when 2 =>
            for K in Current'Range loop
               Current (K) := Current (K) + Previous (K);
            end loop;
         when 3 =>
            for K in Current'Range loop
               declare
                  Left : constant Natural :=
                    (if K > Pixel_Bytes then Natural (Current (K - Pixel_Bytes)) else 0);
               begin
                  Current (K) := Current (K) + Byte ((Left + Natural (Previous (K))) / 2);
               end;
            end loop;
         when 4 =>
            PNG_Paeth (Current, Previous, Pixel_Bytes);
         when others =>
            Valid := False;
      end case;
   end PNG_Row;

   --  Undoes the predictor row by row into S, then closes S into Output.
   procedure Predict_Rows (Row_Length : Natural) is
      Pixel_Bytes : constant Natural := Natural'Max (1, Natural ((Colors * Bits + 7) / 8));
      Previous   : Byte_Array (1 .. Row_Length) := [others => 0];
      Current    : Byte_Array (1 .. Row_Length);
      I          : Natural := Input'First;
      Stride     : constant Natural := (if Predictor = 2 then Row_Length else Row_Length + 1);
      Valid      : Boolean;
   begin
      if Input'Length mod Stride /= 0 then
         --  Only complete rows are valid input.
         Corrupt (Op, Result, Input'Length);
         return;
      end if;
      while I <= Input'Last loop
         if Predictor = 2 then
            Current := Input (I .. I + Row_Length - 1);
            TIFF_Row (Current, Pixel_Bytes);
            I := I + Row_Length;
         else
            Current := Input (I + 1 .. I + Row_Length);
            PNG_Row (Input (I), Current, Previous, Pixel_Bytes, Valid);
            if not Valid then
               Corrupt (Op, Result, I - Input'First);
               return;
            end if;
            I := I + Row_Length + 1;
         end if;
         Previous := Current;
         Put (S, Current, Result);
         if Result /= Success then
            return;
         end if;
      end loop;
      Close (S, Output, Result);
   end Predict_Rows;
begin
   Integer_Parameter (Params, "Predictor", 1, Predictor, V1);
   Integer_Parameter (Params, "Colors", 1, Colors, V2);
   Integer_Parameter (Params, "BitsPerComponent", 8, Bits, V3);
   Integer_Parameter (Params, "Columns", 1, Columns, V4);
   if not (V1 and V2 and V3 and V4)
     or else Predictor not in 1 | 2 | 10 .. 15
     or else Colors not in 1 .. 32
     or else Bits not in 1 | 2 | 4 | 8 | 16
     or else Columns < 1 or else Columns > 2 ** 31 - 1
   then
      Bad_Parameters (Op, Result);
      return;
   end if;
   Open (S, Op'Unchecked_Access);
   if Predictor = 1 then
      Put (S, Input, Result);
      if Result = Success then
         Close (S, Output, Result);
      end if;
      return;
   end if;
   declare
      Row : constant CA.Count_Result :=
        CA.Row_Bytes (Byte_Count (Columns), Byte_Count (Colors), Byte_Count (Bits));
   begin
      if not Row.Valid or else Row.Value > Op.Profile.Decoded_Stream_Bytes then
         Bad_Parameters (Op, Result);
         return;
      end if;
      Predict_Rows (Natural (Row.Value));
   end;
end Apply_Predictor;
