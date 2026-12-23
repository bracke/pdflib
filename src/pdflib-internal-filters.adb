with Ada.Streams;
with Interfaces;
with Pdflib.Diagnostics;
with Pdflib.Internal.Checked_Arithmetic;
with Pdflib.Internal.Security;
with Zlib;

package body Pdflib.Internal.Filters is

   use type Interfaces.Unsigned_8;
   use type Objects.Object_Kind;
   use type Ada.Streams.Stream_Element_Offset;

   package Diag renames Pdflib.Diagnostics;
   package CA renames Pdflib.Internal.Checked_Arithmetic;

   function Is_White (Value : Byte) return Boolean is (Value in 0 | 9 | 10 | 12 | 13 | 32);

   ---------------------------------------------------------------------------
   --  Sink: a bounded builder that charges decoded bytes and work as it grows
   ---------------------------------------------------------------------------

   Charge_Step : constant := 4_096;

   type Sink is limited record
      Op       : access Budgets.Operation;
      Out_Buf  : Byte_Buffers.Builder;
      Uncharged : Natural := 0;
   end record;

   procedure Open (Item : in out Sink; Op : not null access Budgets.Operation) is
   begin
      Item.Op := Op;
      Item.Out_Buf.Start (Op, Op.Profile.Decoded_Stream_Bytes);
      Item.Uncharged := 0;
   end Open;

   procedure Settle (Item : in out Sink; Result : out Status) is
   begin
      Result := Success;
      if Item.Uncharged > 0 then
         Item.Op.Charge_Decoded (Byte_Count (Item.Uncharged), Result);
         if Result = Success then
            Item.Op.Charge (Byte_Count (Item.Uncharged) / 256 + 1, Result);
         end if;
         Item.Uncharged := 0;
      end if;
   end Settle;

   procedure Put (Item : in out Sink; Value : Byte; Result : out Status) is
   begin
      Item.Out_Buf.Append (Value, Result);
      if Result = Success then
         Item.Uncharged := Item.Uncharged + 1;
         if Item.Uncharged >= Charge_Step then
            Settle (Item, Result);
         end if;
      end if;
   end Put;

   procedure Put (Item : in out Sink; Values : Byte_Array; Result : out Status) is
   begin
      Item.Out_Buf.Append (Values, Result);
      if Result = Success then
         Item.Uncharged := Item.Uncharged + Values'Length;
         if Item.Uncharged >= Charge_Step then
            Settle (Item, Result);
         end if;
      end if;
   end Put;

   procedure Close (Item : in out Sink; Output : in out Byte_Buffers.Owned; Result : out Status) is
   begin
      Settle (Item, Result);
      if Result = Success then
         Item.Out_Buf.Finish (Output, Result);
      end if;
   end Close;

   procedure Corrupt (Op : in out Budgets.Operation; Result : out Status; Offset : Natural := 0) is
   begin
      Op.Fail (Diag.Filter_Data_Corrupt, Invalid_Document, Result, Long_Long_Integer (Offset));
   end Corrupt;

   procedure Trailing (Op : in out Budgets.Operation; Result : out Status; Offset : Natural) is
   begin
      Op.Fail (Diag.Filter_Trailing_Data, Invalid_Document, Result, Long_Long_Integer (Offset));
   end Trailing;

   procedure Bad_Parameters (Op : in out Budgets.Operation; Result : out Status) is
   begin
      Op.Fail (Diag.Filter_Parameters_Invalid, Invalid_Document, Result);
   end Bad_Parameters;

   --  Only whitespace may follow an end-of-data marker.
   function Only_White (Input : Byte_Array; From : Natural) return Natural is
   begin
      for I in From .. Input'Last loop
         if not Is_White (Input (I)) then
            return I;
         end if;
      end loop;
      return 0;
   end Only_White;

   ---------------------------------------------------------------------------
   --  Names
   ---------------------------------------------------------------------------

   procedure Lookup
     (Name               : String;
      Allow_Abbreviation : Boolean;
      Kind               : out Filter_Kind;
      Known              : out Boolean)
   is
   begin
      Known := True;
      Kind := ASCII_Hex;
      if Name = "ASCIIHexDecode" then
         Kind := ASCII_Hex;
      elsif Name = "ASCII85Decode" then
         Kind := ASCII_85;
      elsif Name = "RunLengthDecode" then
         Kind := Run_Length;
      elsif Name = "FlateDecode" then
         Kind := Flate;
      elsif Name = "LZWDecode" then
         Kind := LZW;
      elsif Name = "CCITTFaxDecode" then
         Kind := CCITT_Fax;
      elsif Name = "DCTDecode" then
         Kind := DCT;
      elsif Name = "JPXDecode" then
         Kind := JPX;
      elsif Name = "JBIG2Decode" then
         Kind := JBIG2;
      elsif Name = "Crypt" then
         Kind := Crypt;
      elsif Allow_Abbreviation and then Name = "AHx" then
         Kind := ASCII_Hex;
      elsif Allow_Abbreviation and then Name = "A85" then
         Kind := ASCII_85;
      elsif Allow_Abbreviation and then Name = "RL" then
         Kind := Run_Length;
      elsif Allow_Abbreviation and then Name = "Fl" then
         Kind := Flate;
      elsif Allow_Abbreviation and then Name = "LZW" then
         Kind := LZW;
      elsif Allow_Abbreviation and then Name = "CCF" then
         Kind := CCITT_Fax;
      elsif Allow_Abbreviation and then Name = "DCT" then
         Kind := DCT;
      else
         Known := False;
      end if;
   end Lookup;

   ---------------------------------------------------------------------------
   --  ASCIIHexDecode (§7.4.2)
   ---------------------------------------------------------------------------

   function Hex (Value : Byte) return Integer is
     (case Value is
         when Character'Pos ('0') .. Character'Pos ('9') => Integer (Value) - Character'Pos ('0'),
         when Character'Pos ('a') .. Character'Pos ('f') => Integer (Value) - Character'Pos ('a') + 10,
         when Character'Pos ('A') .. Character'Pos ('F') => Integer (Value) - Character'Pos ('A') + 10,
         when others => -1);

   procedure ASCII_Hex_Decode
     (Op : in out Budgets.Operation; Input : Byte_Array; Output : in out Byte_Buffers.Owned; Result : out Status)
   is
      S    : Sink;
      High : Integer := -1;
   begin
      Open (S, Op'Unchecked_Access);
      for I in Input'Range loop
         declare
            Value : constant Byte := Input (I);
         begin
            if Value = Character'Pos ('>') then
               if High >= 0 then
                  Put (S, Byte (High * 16), Result);
                  if Result /= Success then
                     return;
                  end if;
               end if;
               declare
                  Bad : constant Natural := Only_White (Input, I + 1);
               begin
                  if Bad /= 0 then
                     Trailing (Op, Result, Bad - Input'First);
                     return;
                  end if;
               end;
               Close (S, Output, Result);
               return;
            elsif not Is_White (Value) then
               declare
                  Digit : constant Integer := Hex (Value);
               begin
                  if Digit < 0 then
                     Corrupt (Op, Result, I - Input'First);
                     return;
                  end if;
                  if High < 0 then
                     High := Digit;
                  else
                     Put (S, Byte (High * 16 + Digit), Result);
                     if Result /= Success then
                        return;
                     end if;
                     High := -1;
                  end if;
               end;
            end if;
         end;
      end loop;
      --  Missing '>' end-of-data marker.
      Corrupt (Op, Result, Input'Length);
   end ASCII_Hex_Decode;

   ---------------------------------------------------------------------------
   --  ASCII85Decode (§7.4.3)
   ---------------------------------------------------------------------------

   procedure ASCII_85_Decode
     (Op : in out Budgets.Operation; Input : Byte_Array; Output : in out Byte_Buffers.Owned; Result : out Status)
   is
      use type Interfaces.Unsigned_64;
      S     : Sink;
      Group : array (1 .. 5) of Interfaces.Unsigned_64 := [others => 0];
      Count : Natural := 0;
      I     : Natural := Input'First;

      procedure Emit (Characters : Positive; Result : out Status) is
         Value : Interfaces.Unsigned_64 := 0;
         Bytes : Byte_Array (1 .. 4);
      begin
         for K in Characters + 1 .. 5 loop
            Group (K) := 84;   --  pad with 'u'
         end loop;
         for K in 1 .. 5 loop
            Value := Value * 85 + Group (K);
         end loop;
         if Value > 16#FFFF_FFFF# then
            Corrupt (Op, Result, I - Input'First);
            return;
         end if;
         for K in 1 .. 4 loop
            Bytes (K) := Byte (Interfaces.Shift_Right (Value, 8 * (4 - K)) and 16#FF#);
         end loop;
         Put (S, Bytes (1 .. Characters - 1), Result);
      end Emit;
   begin
      Open (S, Op'Unchecked_Access);
      while I <= Input'Last loop
         declare
            Value : constant Byte := Input (I);
         begin
            if Is_White (Value) then
               null;
            elsif Value = Character'Pos ('~') then
               if I = Input'Last or else Input (I + 1) /= Character'Pos ('>') then
                  Corrupt (Op, Result, I - Input'First);
                  return;
               end if;
               if Count = 1 then
                  --  A final partial group of one character is invalid.
                  Corrupt (Op, Result, I - Input'First);
                  return;
               elsif Count > 1 then
                  Emit (Count, Result);
                  if Result /= Success then
                     return;
                  end if;
               end if;
               declare
                  Bad : constant Natural := Only_White (Input, I + 2);
               begin
                  if Bad /= 0 then
                     Trailing (Op, Result, Bad - Input'First);
                     return;
                  end if;
               end;
               Close (S, Output, Result);
               return;
            elsif Value = Character'Pos ('z') then
               if Count /= 0 then
                  Corrupt (Op, Result, I - Input'First);
                  return;
               end if;
               Put (S, [0, 0, 0, 0], Result);
               if Result /= Success then
                  return;
               end if;
            elsif Value in 33 .. 117 then
               Count := Count + 1;
               Group (Count) := Interfaces.Unsigned_64 (Value - 33);
               if Count = 5 then
                  Emit (5, Result);
                  if Result /= Success then
                     return;
                  end if;
                  Count := 0;
               end if;
            else
               Corrupt (Op, Result, I - Input'First);
               return;
            end if;
         end;
         I := I + 1;
      end loop;
      Corrupt (Op, Result, Input'Length);
   end ASCII_85_Decode;

   ---------------------------------------------------------------------------
   --  RunLengthDecode (§7.4.5)
   ---------------------------------------------------------------------------

   procedure Run_Length_Decode
     (Op : in out Budgets.Operation; Input : Byte_Array; Output : in out Byte_Buffers.Owned; Result : out Status)
   is
      S : Sink;
      I : Natural := Input'First;
   begin
      Open (S, Op'Unchecked_Access);
      while I <= Input'Last loop
         declare
            Length : constant Natural := Natural (Input (I));
         begin
            if Length = 128 then
               if I < Input'Last then
                  declare
                     Bad : constant Natural := Only_White (Input, I + 1);
                  begin
                     if Bad /= 0 then
                        Trailing (Op, Result, Bad - Input'First);
                        return;
                     end if;
                  end;
               end if;
               Close (S, Output, Result);
               return;
            elsif Length < 128 then
               if Input'Last - I < Length + 1 then
                  Corrupt (Op, Result, I - Input'First);
                  return;
               end if;
               Put (S, Input (I + 1 .. I + Length + 1), Result);
               I := I + Length + 2;
            else
               if I = Input'Last then
                  Corrupt (Op, Result, I - Input'First);
                  return;
               end if;
               Put (S, [1 .. 257 - Length => Input (I + 1)], Result);
               I := I + 2;
            end if;
            if Result /= Success then
               return;
            end if;
         end;
      end loop;
      --  Missing end-of-data byte 128.
      Corrupt (Op, Result, Input'Length);
   end Run_Length_Decode;

   ---------------------------------------------------------------------------
   --  Parameters
   ---------------------------------------------------------------------------

   --  Integer entry of a DecodeParms dictionary, or Default when absent.
   procedure Integer_Parameter
     (Params  : Objects.Object;
      Key     : String;
      Default : Long_Long_Integer;
      Value   : out Long_Long_Integer;
      Valid   : out Boolean)
   is
   begin
      Valid := True;
      Value := Default;
      if Objects.Kind (Params) /= Objects.Dictionary_Object or else not Objects.Has_Key (Params, Key) then
         return;
      end if;
      declare
         Item : constant Objects.Object := Objects.Get (Params, Key);
      begin
         if Objects.Kind (Item) = Objects.Integer_Object then
            Value := Objects.Integer_Value (Item);
         else
            Valid := False;
         end if;
      end;
   end Integer_Parameter;

   function Has_Predictor (Params : Objects.Object) return Boolean is
     (Objects.Kind (Params) = Objects.Dictionary_Object and then Objects.Has_Key (Params, "Predictor"));

   ---------------------------------------------------------------------------
   --  Predictors (§7.4.4.4)
   ---------------------------------------------------------------------------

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
         declare
            Row_Length : constant Natural := Natural (Row.Value);
            Pixel_Bytes : constant Natural := Natural'Max (1, Natural ((Colors * Bits + 7) / 8));
            Previous   : Byte_Array (1 .. Row_Length) := [others => 0];
            Current    : Byte_Array (1 .. Row_Length);
            I          : Natural := Input'First;
            Stride     : constant Natural := (if Predictor = 2 then Row_Length else Row_Length + 1);
         begin
            if Input'Length mod Stride /= 0 then
               --  Only complete rows are valid input.
               Corrupt (Op, Result, Input'Length);
               return;
            end if;
            while I <= Input'Last loop
               if Predictor = 2 then
                  Current := Input (I .. I + Row_Length - 1);
                  if Bits = 8 then
                     for K in Pixel_Bytes + 1 .. Row_Length loop
                        Current (K) := Current (K) + Current (K - Pixel_Bytes);
                     end loop;
                  elsif Bits = 16 then
                     declare
                        Step : constant Natural := Natural (Colors) * 2;
                        K    : Natural := Step + 1;
                     begin
                        while K + 1 <= Row_Length loop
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
                     end;
                  else
                     --  Sub-byte samples: accumulate at sample depth per component.
                     declare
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
                     end;
                  end if;
                  I := I + Row_Length;
               else
                  declare
                     Kind : constant Byte := Input (I);
                  begin
                     Current := Input (I + 1 .. I + Row_Length);
                     case Kind is
                        when 0 =>
                           null;
                        when 1 =>
                           for K in Pixel_Bytes + 1 .. Row_Length loop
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
                        when others =>
                           Corrupt (Op, Result, I - Input'First);
                           return;
                     end case;
                  end;
                  I := I + Row_Length + 1;
               end if;
               Previous := Current;
               Put (S, Current, Result);
               if Result /= Success then
                  return;
               end if;
            end loop;
            Close (S, Output, Result);
         end;
      end;
   end Apply_Predictor;

   --  Applies the predictor of Params to Stage when one is declared.
   procedure Post_Predict
     (Op : in out Budgets.Operation; Params : Objects.Object; Stage : in out Byte_Buffers.Owned;
      Result : out Status)
   is
      Predicted : Byte_Buffers.Owned;
   begin
      Result := Success;
      if Has_Predictor (Params) then
         Apply_Predictor (Op, Stage.Data.all, Params, Predicted, Result);
         if Result = Success then
            Byte_Buffers.Move (Stage, Predicted);
         end if;
      end if;
   end Post_Predict;

   --  Bytes per predicted row including the PNG tag byte, or 0 when Params
   --  declares no usable predictor.
   function Predictor_Stride (Params : Objects.Object) return Natural is
      Predictor, Colors, Bits, Columns : Long_Long_Integer;
      V1, V2, V3, V4 : Boolean;
   begin
      Integer_Parameter (Params, "Predictor", 1, Predictor, V1);
      Integer_Parameter (Params, "Colors", 1, Colors, V2);
      Integer_Parameter (Params, "BitsPerComponent", 8, Bits, V3);
      Integer_Parameter (Params, "Columns", 1, Columns, V4);
      if not (V1 and V2 and V3 and V4) or else Predictor not in 2 | 10 .. 15 or else Colors not in 1 .. 32
        or else Bits not in 1 | 2 | 4 | 8 | 16 or else Columns < 1 or else Columns > 2 ** 31 - 1
      then
         return 0;
      end if;
      declare
         Row : constant CA.Count_Result :=
           CA.Row_Bytes (Byte_Count (Columns), Byte_Count (Colors), Byte_Count (Bits));
      begin
         if not Row.Valid or else Row.Value >= Byte_Count (Natural'Last) then
            return 0;
         end if;
         return Natural (Row.Value) + (if Predictor = 2 then 0 else 1);
      end;
   end Predictor_Stride;

   --  Best_Effort (SPECIFICATION D28): Flate or LZW data stopped being valid
   --  at Offset of the encoded input; what S holds becomes the output, cut to
   --  whole predictor rows, and a Stream_Truncated_Kept warning records it.
   procedure Keep_Partial
     (Op     : in out Budgets.Operation;
      S      : in out Sink;
      Params : Objects.Object;
      Offset : Natural;
      Output : in out Byte_Buffers.Owned;
      Result : out Status)
   is
      Stage : Byte_Buffers.Owned;
   begin
      Close (S, Stage, Result);
      if Result /= Success then
         return;
      end if;
      if Has_Predictor (Params) then
         declare
            Stride : constant Natural := Predictor_Stride (Params);
         begin
            if Stride > 0 and then Stage.Length mod Stride /= 0 then
               Stage.Shorten (Stage.Length - Stage.Length mod Stride, Result);
               if Result /= Success then
                  return;
               end if;
            end if;
         end;
      end if;
      Post_Predict (Op, Params, Stage, Result);
      if Result /= Success then
         return;
      end if;
      Op.Note (Diag.Stream_Truncated_Kept, Diag.Warning, Long_Long_Integer (Offset),
               Arguments => [1 => Long_Long_Integer (Stage.Length)]);
      Byte_Buffers.Move (Output, Stage);
   end Keep_Partial;

   ---------------------------------------------------------------------------
   --  FlateDecode through the native zlib streaming API (strict RFC 1950)
   ---------------------------------------------------------------------------

   procedure Inflate
     (Op     : in out Budgets.Operation;
      Input  : Byte_Array;
      Params : Objects.Object;
      Output : in out Byte_Buffers.Owned;
      Result : out Status;
      Keep   : Boolean;
      Kept   : out Boolean)
   is
      use Ada.Streams;
      Filter   : Zlib.Filter_Type;
      S        : Sink;
      In_Chunk : Stream_Element_Array (1 .. 16_384);
      Out_Data : Stream_Element_Array (1 .. 16_384);
      Next     : Natural := Input'First;
      In_Last  : Stream_Element_Offset;
      Out_Last : Stream_Element_Offset;
      Stage    : Byte_Buffers.Owned;

      procedure Drain (Result : out Status) is
         Count : constant Natural := Natural (Out_Last - Out_Data'First + 1);
         Bytes : Byte_Array (1 .. Count);
      begin
         for K in 1 .. Count loop
            Bytes (K) := Byte (Out_Data (Stream_Element_Offset (K)));
         end loop;
         Put (S, Bytes, Result);
      end Drain;
   begin
      Kept := False;
      Open (S, Op'Unchecked_Access);
      Zlib.Inflate_Init (Filter, Header => Zlib.Zlib_Header);
      loop
         if Next <= Input'Last then
            declare
               Count : constant Natural := Natural'Min (In_Chunk'Length, Input'Last - Next + 1);
            begin
               for K in 1 .. Count loop
                  In_Chunk (Stream_Element_Offset (K)) := Stream_Element (Input (Next + K - 1));
               end loop;
               Zlib.Translate (Filter, In_Chunk (1 .. Stream_Element_Offset (Count)), In_Last, Out_Data, Out_Last);
               Next := Next + Natural (In_Last - In_Chunk'First + 1);
            end;
         else
            --  Input exhausted: Finish raises Zlib_Error on a truncated stream.
            Zlib.Flush (Filter, Out_Data, Out_Last, Zlib.Finish);
         end if;
         Drain (Result);
         if Result /= Success then
            Zlib.Close (Filter, Ignore_Error => True);
            return;
         end if;
         exit when Zlib.Stream_End (Filter);
      end loop;
      Zlib.Close (Filter, Ignore_Error => True);
      --  After the Adler-32 trailer only whitespace may remain.
      declare
         Bad : constant Natural := (if Next <= Input'Last then Only_White (Input, Next) else 0);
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
   exception
      when Zlib.Zlib_Error | Zlib.Status_Error =>
         Zlib.Close (Filter, Ignore_Error => True);
         if Keep then
            Keep_Partial (Op, S, Params, Next - Input'First, Output, Result);
            Kept := Result = Success;
         else
            Corrupt (Op, Result, Next - Input'First);
         end if;
   end Inflate;

   procedure Flate_Decode
     (Op     : in out Budgets.Operation;
      Input  : Byte_Array;
      Params : Objects.Object;
      Output : in out Byte_Buffers.Owned;
      Result : out Status)
   is
      Kept : Boolean;
   begin
      Inflate (Op, Input, Params, Output, Result, Keep => False, Kept => Kept);
   end Flate_Decode;

   ---------------------------------------------------------------------------
   --  LZWDecode (§7.4.4.2)
   ---------------------------------------------------------------------------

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

   procedure LZW_Decode
     (Op     : in out Budgets.Operation;
      Input  : Byte_Array;
      Params : Objects.Object;
      Output : in out Byte_Buffers.Owned;
      Result : out Status)
   is
      Kept : Boolean;
   begin
      Unpack_LZW (Op, Input, Params, Output, Result, Keep => False, Kept => Kept);
   end LZW_Decode;

   ---------------------------------------------------------------------------
   --  Chains
   ---------------------------------------------------------------------------

   procedure Read_Encoded
     (Op     : in out Budgets.Operation;
      Source : in out Sources.Source;
      Stream : Objects.Object;
      Output : in out Byte_Buffers.Owned;
      Result : out Status)
   is
      Builder : Byte_Buffers.Builder;
      Offset  : Byte_Count := Objects.Stream_Offset (Stream);
      Remain  : Byte_Count := Objects.Stream_Length (Stream);
   begin
      if Remain > Op.Profile.Encoded_Stream_Bytes then
         Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      Builder.Start (Op'Unchecked_Access, Op.Profile.Encoded_Stream_Bytes);
      while Remain > 0 loop
         declare
            Count : constant Natural := Natural (Byte_Count'Min (Remain, Sources.Max_Read));
            Chunk : Byte_Array (1 .. Count);
         begin
            Source.Read_At (Offset, Chunk, Result);
            if Result /= Success then
               Op.Fail (Diag.Source_Read_Failed, IO_Error, Result, Long_Long_Integer (Offset));
               return;
            end if;
            Op.Charge (1, Result);
            if Result /= Success then
               return;
            end if;
            Builder.Append (Chunk, Result);
            if Result /= Success then
               return;
            end if;
            Offset := Offset + Byte_Count (Count);
            Remain := Remain - Byte_Count (Count);
         end;
      end loop;
      Builder.Finish (Output, Result);
      if Result /= Success then
         return;
      end if;
      declare
         Guard : constant not null access Security.Handler := Sources.Security (Source'Unchecked_Access);
         Which : Security.Method;
         Clear : Byte_Buffers.Owned;
         Last  : Natural;
      begin
         if not Guard.Active or else Output.Length = 0 then
            return;
         end if;
         Which := Guard.Stream_Method (Objects.Stream_Dictionary (Stream));
         case Which is
            when Security.Identity =>
               null;
            when Security.Unsupported =>
               Op.Fail (Diag.Encryption_Present, Encrypted_Document, Result);
            when Security.RC4 | Security.AES_128 | Security.AES_256 =>
               Clear.Allocate (Op'Unchecked_Access, Output.Length, Result);
               if Result = Success then
                  Guard.Decrypt (Op, Which, Objects.Stream_Number (Stream), Objects.Stream_Generation (Stream),
                                 Output.Data.all, Clear.Data.all, Last, Result);
               end if;
               if Result = Success then
                  Output.Free;
                  Clear.Shorten (Last, Result);
               end if;
               if Result = Success then
                  Byte_Buffers.Move (Output, Clear);
               end if;
         end case;
      end;
   end Read_Encoded;

   procedure Decode_Chain
     (Op                 : in out Budgets.Operation;
      Encoded            : in out Byte_Buffers.Owned;
      Filters            : Objects.Object;
      Params             : Objects.Object;
      Allow_Image        : Boolean;
      Allow_Abbreviation : Boolean;
      Output             : in out Byte_Buffers.Owned;
      Image              : out Image_Stage;
      Result             : out Status;
      Crypt_Applied      : Boolean;
      Keep               : Boolean;
      Truncated          : out Boolean)
   is
      Count : Natural;
      Kept  : Boolean;
   begin
      Image := (others => <>);
      Truncated := False;
      --  Shape validation: Filter is a name or array of names; DecodeParms
      --  is absent, a dictionary (single filter) or an array of equal length.
      case Objects.Kind (Filters) is
         when Objects.Null_Object =>
            Count := 0;
         when Objects.Name_Object =>
            Count := 1;
         when Objects.Array_Object =>
            Count := Objects.Length (Filters);
         when others =>
            Bad_Parameters (Op, Result);
            return;
      end case;
      if Count > Natural (Op.Profile.Filter_Chain_Length) then
         Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      case Objects.Kind (Params) is
         when Objects.Null_Object =>
            null;
         when Objects.Dictionary_Object =>
            if Count /= 1 then
               Bad_Parameters (Op, Result);
               return;
            end if;
         when Objects.Array_Object =>
            if Objects.Length (Params) /= Count then
               Bad_Parameters (Op, Result);
               return;
            end if;
         when others =>
            Bad_Parameters (Op, Result);
            return;
      end case;

      --  Unfiltered data is itself the decoded result and obeys the same
      --  per-stream ceiling.
      if Count = 0 and then Byte_Count (Encoded.Length) > Op.Profile.Decoded_Stream_Bytes then
         Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      Byte_Buffers.Move (Output, Encoded);
      for Index in 1 .. Count loop
         declare
            Name : constant Objects.Object :=
              (if Objects.Kind (Filters) = Objects.Name_Object then Filters else Objects.Element (Filters, Index));
            Stage_Params : constant Objects.Object :=
              (case Objects.Kind (Params) is
                  when Objects.Dictionary_Object => Params,
                  when Objects.Array_Object => Objects.Element (Params, Index),
                  when others => Objects.Null_Value);
            Kind  : Filter_Kind;
            Known : Boolean;
            Next  : Byte_Buffers.Owned;
         begin
            if Objects.Kind (Name) /= Objects.Name_Object
              or else Objects.Kind (Stage_Params) not in Objects.Null_Object | Objects.Dictionary_Object
            then
               Bad_Parameters (Op, Result);
               return;
            end if;
            Lookup (Objects.Name_Text (Name), Allow_Abbreviation, Kind, Known);
            if not Known then
               Op.Fail (Diag.Filter_Unknown, Unsupported_Feature, Result);
               return;
            end if;
            case Kind is
               when ASCII_Hex =>
                  ASCII_Hex_Decode (Op, Output.Data.all, Next, Result);
               when ASCII_85 =>
                  ASCII_85_Decode (Op, Output.Data.all, Next, Result);
               when Run_Length =>
                  Run_Length_Decode (Op, Output.Data.all, Next, Result);
               when Flate =>
                  Inflate (Op, Output.Data.all, Stage_Params, Next, Result, Keep, Kept);
                  Truncated := Truncated or else Kept;
               when LZW =>
                  Unpack_LZW (Op, Output.Data.all, Stage_Params, Next, Result, Keep, Kept);
                  Truncated := Truncated or else Kept;
               when Image_Filter =>
                  if not Allow_Image or else Index /= Count then
                     Op.Fail (Diag.Filter_Unsupported, (if Allow_Image then Invalid_Document else Unsupported_Feature),
                              Result);
                     return;
                  end if;
                  Image := (Present => True, Kind => Kind, Params => Stage_Params);
                  Result := Success;
                  return;
               when Crypt =>
                  if not Crypt_Applied or else Index /= 1 then
                     Op.Fail (Diag.Filter_Unsupported, Unsupported_Feature, Result);
                     return;
                  end if;
                  Result := Success;   --  Read_Encoded decrypted the data
            end case;
            if Result /= Success then
               return;
            end if;
            --  The consumed stage is released before the next one runs.
            if Kind /= Crypt then
               Byte_Buffers.Move (Output, Next);
            end if;
         end;
      end loop;
      Result := Success;
   end Decode_Chain;

   procedure Decode_Bytes
     (Op                 : in out Budgets.Operation;
      Encoded            : in out Byte_Buffers.Owned;
      Filters            : Objects.Object;
      Params             : Objects.Object;
      Allow_Image        : Boolean;
      Allow_Abbreviation : Boolean;
      Output             : in out Byte_Buffers.Owned;
      Image              : out Image_Stage;
      Result             : out Status;
      Crypt_Applied      : Boolean := False)
   is
      Truncated : Boolean;
   begin
      Decode_Chain (Op, Encoded, Filters, Params, Allow_Image, Allow_Abbreviation, Output, Image, Result, Crypt_Applied,
                    Keep => False, Truncated => Truncated);
   end Decode_Bytes;

   procedure Decode_Bytes_Partial
     (Op                 : in out Budgets.Operation;
      Encoded            : in out Byte_Buffers.Owned;
      Filters            : Objects.Object;
      Params             : Objects.Object;
      Allow_Image        : Boolean;
      Allow_Abbreviation : Boolean;
      Output             : in out Byte_Buffers.Owned;
      Image              : out Image_Stage;
      Truncated          : out Boolean;
      Result             : out Status;
      Crypt_Applied      : Boolean := False)
   is
   begin
      Decode_Chain (Op, Encoded, Filters, Params, Allow_Image, Allow_Abbreviation, Output, Image, Result, Crypt_Applied,
                    Keep => True, Truncated => Truncated);
   end Decode_Bytes_Partial;

   procedure Read_And_Decode
     (Op        : in out Budgets.Operation;
      Source    : in out Sources.Source;
      Stream    : Objects.Object;
      Output    : in out Byte_Buffers.Owned;
      Result    : out Status;
      Keep      : Boolean;
      Truncated : out Boolean)
   is
      Encoded : Byte_Buffers.Owned;
      Image   : Image_Stage;
      Dict    : constant Objects.Object := Objects.Stream_Dictionary (Stream);
      Saved   : constant Budgets.Location := Op.Here;
   begin
      --  Diagnostics of the decode name the stream (offsets are then positions in its data).
      if Objects."/=" (Objects.Stream_Number (Stream), 0) then
         Op.Set_Object (Long_Long_Integer (Objects.Stream_Number (Stream)),
                        Long_Long_Integer (Objects.Stream_Generation (Stream)));
      end if;
      Truncated := False;
      Read_Encoded (Op, Source, Stream, Encoded, Result);
      if Result = Success then
         Decode_Chain
           (Op, Encoded, Objects.Get (Dict, "Filter"), Objects.Get (Dict, "DecodeParms"),
            Allow_Image => False, Allow_Abbreviation => False, Output => Output, Image => Image, Result => Result,
            Crypt_Applied => Sources.Security (Source'Unchecked_Access).Active, Keep => Keep, Truncated => Truncated);
      end if;
      Op.Set_Location (Saved);
   end Read_And_Decode;

   procedure Decode_Stream
     (Op     : in out Budgets.Operation;
      Source : in out Sources.Source;
      Stream : Objects.Object;
      Output : in out Byte_Buffers.Owned;
      Result : out Status)
   is
      Truncated : Boolean;
   begin
      Read_And_Decode (Op, Source, Stream, Output, Result, Keep => False, Truncated => Truncated);
   end Decode_Stream;

   procedure Decode_Stream_Partial
     (Op        : in out Budgets.Operation;
      Source    : in out Sources.Source;
      Stream    : Objects.Object;
      Output    : in out Byte_Buffers.Owned;
      Truncated : out Boolean;
      Result    : out Status)
   is
   begin
      Read_And_Decode (Op, Source, Stream, Output, Result, Keep => True, Truncated => Truncated);
   end Decode_Stream_Partial;

end Pdflib.Internal.Filters;
