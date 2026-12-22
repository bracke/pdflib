with Interfaces;
with Pdflib.Diagnostics;
with Pdflib.Limits;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Objects;

package body Pdflib.Internal.PNG is

   use type Interfaces.Unsigned_8;
   use type Interfaces.Unsigned_32;

   subtype U32 is Interfaces.Unsigned_32;

   type CRC_Array is array (Byte) of U32;

   function Make_CRC_Table return CRC_Array is
      Table : CRC_Array;
      C     : U32;
   begin
      for N in Byte loop
         C := U32 (N);
         for K in 1 .. 8 loop
            C := (if (C and 1) /= 0 then 16#EDB8_8320# xor Interfaces.Shift_Right (C, 1)
                  else Interfaces.Shift_Right (C, 1));
         end loop;
         Table (N) := C;
      end loop;
      return Table;
   end Make_CRC_Table;

   CRC_Table : constant CRC_Array := Make_CRC_Table;

   function CRC (Data : Byte_Array) return U32 is
      C : U32 := 16#FFFF_FFFF#;
   begin
      for B of Data loop
         C := CRC_Table (Byte (C and 16#FF#) xor B) xor Interfaces.Shift_Right (C, 8);
      end loop;
      return C xor 16#FFFF_FFFF#;
   end CRC;

   function Be32 (Data : Byte_Array; At_Index : Positive) return Long_Long_Integer is
     (Long_Long_Integer (Data (At_Index)) * 16#100_0000# + Long_Long_Integer (Data (At_Index + 1)) * 16#1_0000#
      + Long_Long_Integer (Data (At_Index + 2)) * 16#100# + Long_Long_Integer (Data (At_Index + 3)));

   function Tag (Data : Byte_Array; At_Index : Positive) return String is
     [for K in 1 .. 4 => Character'Val (Data (At_Index + K - 1))];

   --  Adam7 passes: first column and row, column and row steps.
   type Pass is record
      X0, Y0, DX, DY : Natural;
   end record;

   Adam7 : constant array (1 .. 7) of Pass :=
     [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)];

   Whole : constant Pass := (0, 0, 1, 1);

   --  Columns or rows of a pass over Size pixels starting at First, every Step.
   function Count (Size, First, Step : Natural) return Natural is
     (if Size <= First then 0 else (Size - First + Step - 1) / Step);

   procedure Decode
     (Op       : in out Budgets.Operation;
      Data     : Byte_Array;
      Image    : out Images.Image_Access;
      Reserved : out Byte_Count;
      Result   : out Status)
   is
      Signature : constant Byte_Array := [137, 80, 78, 71, 13, 10, 26, 10];
      Profile   : constant Limits.Limit_Profile := Op.Profile;
      P         : Natural;
      Width, Height : Natural := 0;
      Depth, Colour_Type, Interlace : Natural := 0;
      Seen_Header, Seen_Data : Boolean := False;
      Palette       : Byte_Array (1 .. 768) := [others => 0];
      Palette_Count : Natural := 0;
      Palette_Alpha : Byte_Array (1 .. 256) := [others => 255];
      Has_Transparency : Boolean := False;
      Key           : array (1 .. 3) of Natural := [others => 0];
      Compressed    : Byte_Buffers.Builder;
      Packed        : Byte_Buffers.Owned;
      Inflated      : Byte_Buffers.Owned;

      procedure Malformed is
      begin
         Result := Invalid_Document;
      end Malformed;
   begin
      Image := null;
      Reserved := 0;
      Result := Success;
      if Data'Length < 8 or else Data (Data'First .. Data'First + 7) /= Signature then
         Malformed;
         return;
      end if;
      Compressed.Start (Op'Unchecked_Access, Byte_Count (Data'Length));
      P := Data'First + 8;
      --  Chunks: length, type, data, CRC of type and data.
      loop
         if Data'Last - P < 11 then
            Malformed;   --  no IEND
            return;
         end if;
         declare
            Length : constant Long_Long_Integer := Be32 (Data, P);
         begin
            if Length > Long_Long_Integer (Data'Last - P - 11) then
               Malformed;
               return;
            end if;
            declare
               Kind       : constant String := Tag (Data, P + 4);
               First      : constant Positive := P + 8;
               Last       : constant Natural := P + 7 + Natural (Length);
               Chunk      : Byte_Array renames Data (First .. Last);
            begin
               if CRC (Data (P + 4 .. Last)) /= U32 (Be32 (Data, Last + 1)) then
                  Malformed;
                  return;
               end if;
               Op.Charge (Byte_Count (Length) / 64 + 1, Result);
               if Result /= Success then
                  return;
               end if;
               if not Seen_Header and then Kind /= "IHDR" then
                  Malformed;
                  return;
               end if;
               if Kind = "IHDR" then
                  if Seen_Header or else Length /= 13 then
                     Malformed;
                     return;
                  end if;
                  Seen_Header := True;
                  if Be32 (Chunk, First) not in 1 .. 2 ** 31 - 1 or else Be32 (Chunk, First + 4) not in 1 .. 2 ** 31 - 1
                  then
                     Malformed;
                     return;
                  end if;
                  Depth := Natural (Chunk (First + 8));
                  Colour_Type := Natural (Chunk (First + 9));
                  Interlace := Natural (Chunk (First + 12));
                  if not (case Colour_Type is
                             when 0 => Depth in 1 | 2 | 4 | 8 | 16,
                             when 3 => Depth in 1 | 2 | 4 | 8,
                             when 2 | 4 | 6 => Depth in 8 | 16,
                             when others => False)
                    or else Chunk (First + 10) /= 0 or else Chunk (First + 11) /= 0 or else Interlace > 1
                  then
                     Malformed;
                     return;
                  end if;
                  if Be32 (Chunk, First) > Long_Long_Integer (Profile.Image_Width)
                    or else Be32 (Chunk, First + 4) > Long_Long_Integer (Profile.Image_Height)
                    or else Be32 (Chunk, First) * Be32 (Chunk, First + 4) > Long_Long_Integer (Profile.Image_Pixels)
                    or else Be32 (Chunk, First) * Be32 (Chunk, First + 4) * 4
                      > Long_Long_Integer (Profile.Image_Decoded_Bytes)
                  then
                     Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
                     return;
                  end if;
                  Width := Natural (Be32 (Chunk, First));
                  Height := Natural (Be32 (Chunk, First + 4));
               elsif Kind = "PLTE" then
                  if Palette_Count > 0 or else Seen_Data or else Colour_Type in 0 | 4 or else Length mod 3 /= 0
                    or else Length not in 3 .. 768
                    or else (Colour_Type = 3 and then Length / 3 > 2 ** Depth)
                  then
                     Malformed;
                     return;
                  end if;
                  Palette_Count := Natural (Length) / 3;
                  Palette (1 .. Natural (Length)) := Chunk;
               elsif Kind = "tRNS" then
                  case Colour_Type is
                     when 3 =>
                        if Palette_Count = 0 or else Length > Long_Long_Integer (Palette_Count) then
                           Malformed;
                           return;
                        end if;
                        Palette_Alpha (1 .. Natural (Length)) := Chunk;
                     when 0 =>
                        if Length /= 2 then
                           Malformed;
                           return;
                        end if;
                        Key (1) := Natural (Chunk (First)) * 256 + Natural (Chunk (First + 1));
                     when 2 =>
                        if Length /= 6 then
                           Malformed;
                           return;
                        end if;
                        for K in 1 .. 3 loop
                           Key (K) := Natural (Chunk (First + 2 * K - 2)) * 256 + Natural (Chunk (First + 2 * K - 1));
                        end loop;
                     when others =>
                        Malformed;   --  types 4 and 6 have alpha already
                        return;
                  end case;
                  Has_Transparency := True;
               elsif Kind = "IDAT" then
                  Seen_Data := True;
                  Compressed.Append (Chunk, Result);
                  if Result /= Success then
                     return;
                  end if;
               elsif Kind = "IEND" then
                  exit;
               elsif (Character'Pos (Kind (Kind'First)) / 32) mod 2 = 0 then
                  Malformed;   --  an unknown critical chunk
                  return;
               end if;
               P := Last + 5;
            end;
         end;
      end loop;
      if not Seen_Data or else (Colour_Type = 3 and then Palette_Count = 0) then
         Malformed;
         return;
      end if;
      Compressed.Finish (Packed, Result);
      if Result /= Success then
         return;
      elsif Packed.Is_Empty then
         Malformed;   --  no image data at all
         return;
      end if;
      Filters.Flate_Decode (Op, Byte_Buffers.Data (Packed).all, Objects.Null_Value, Inflated, Result);
      Packed.Free;
      if Result /= Success then
         return;
      end if;

      declare
         Channels : constant Natural :=
           (case Colour_Type is when 0 | 3 => 1, when 2 => 3, when 4 => 2, when others => 4);
         Bits     : constant Natural := Channels * Depth;   --  per pixel
         Step     : constant Natural := Natural'Max (1, Bits / 8);   --  filter distance in bytes
         Alpha    : constant Boolean := Colour_Type in 4 | 6 or else Has_Transparency;
         Pixels   : constant Natural := Width * Height;
         Raw      : constant Byte_Array_Access := (if Inflated.Is_Empty then null else Byte_Buffers.Data (Inflated));
         Needed   : Long_Long_Integer := 0;
         Passes   : constant Natural := (if Interlace = 1 then 7 else 1);
         Planes   : constant Byte_Count := Byte_Count (Pixels) * (if Alpha then 4 else 3);
         At_Row   : Natural;

         function Pass_Of (K : Positive) return Pass is (if Interlace = 1 then Adam7 (K) else Whole);
      begin
         for K in 1 .. Passes loop
            declare
               Columns : constant Natural := Count (Width, Pass_Of (K).X0, Pass_Of (K).DX);
               Rows    : constant Natural := Count (Height, Pass_Of (K).Y0, Pass_Of (K).DY);
            begin
               if Columns > 0 then
                  Needed := Needed + Long_Long_Integer (Rows)
                    * (1 + (Long_Long_Integer (Columns) * Long_Long_Integer (Bits) + 7) / 8);
               end if;
            end;
         end loop;
         if Raw = null or else Long_Long_Integer (Raw'Length) < Needed then
            Malformed;   --  less image data than the header describes
            return;
         end if;
         Op.Reserve_Work (Planes, Result);
         if Result /= Success then
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         Reserved := Planes;
         Image := new Images.Image'(Width => Width, Height => Height, Interpolate => True, others => <>);
         Image.Colour := new Byte_Array (1 .. Pixels * 3);
         if Alpha then
            Image.Alpha := new Byte_Array (1 .. Pixels);
         end if;

         At_Row := Raw'First;
         for K in 1 .. Passes loop
            declare
               Geometry : constant Pass := Pass_Of (K);
               Columns  : constant Natural := Count (Width, Geometry.X0, Geometry.DX);
               Rows     : constant Natural := Count (Height, Geometry.Y0, Geometry.DY);
               Length   : constant Natural := (Columns * Bits + 7) / 8;
            begin
               if Columns > 0 then
                  for Y in 0 .. Rows - 1 loop
                     Op.Charge (Byte_Count (Length) + 1, Result);
                     if Result /= Success then
                        Images.Free (Image);
                        Op.Release_Work (Reserved);
                        Reserved := 0;
                        return;
                     end if;
                     declare
                        Filter : constant Byte := Raw (At_Row);
                        Line   : constant Positive := At_Row + 1;   --  this row's bytes
                        Above  : constant Integer := At_Row - Length;   --  the previous row's (when Y > 0)
                        Has_Above : constant Boolean := Y > 0;

                        function Left (I : Natural) return Natural is
                          (if I >= Step then Natural (Raw (Line + I - Step)) else 0);
                        function Up (I : Natural) return Natural is
                          (if Has_Above then Natural (Raw (Above + I)) else 0);
                        function Up_Left (I : Natural) return Natural is
                          (if Has_Above and then I >= Step then Natural (Raw (Above + I - Step)) else 0);

                        function Paeth (A, B, C : Natural) return Natural is
                           Estimate : constant Integer := A + B - C;
                           PA : constant Natural := abs (Estimate - A);
                           PB : constant Natural := abs (Estimate - B);
                           PC : constant Natural := abs (Estimate - C);
                        begin
                           return (if PA <= PB and then PA <= PC then A elsif PB <= PC then B else C);
                        end Paeth;
                     begin
                        if Filter > 4 then
                           Images.Free (Image);
                           Op.Release_Work (Reserved);
                           Reserved := 0;
                           Malformed;
                           return;
                        end if;
                        for I in 0 .. Length - 1 loop
                           Raw (Line + I) := Byte
                             ((Natural (Raw (Line + I))
                               + (case Filter is
                                     when 0 => 0,
                                     when 1 => Left (I),
                                     when 2 => Up (I),
                                     when 3 => (Left (I) + Up (I)) / 2,
                                     when others => Paeth (Left (I), Up (I), Up_Left (I))))
                              mod 256);
                        end loop;
                        --  The row's pixels.
                        for X in 0 .. Columns - 1 loop
                           declare
                              --  Sample C (0-based) of pixel X: its raw value and as 8 bits.
                              function Sample (C : Natural) return Natural is
                                 Bit : constant Natural := (X * Channels + C) * Depth;
                              begin
                                 if Depth = 16 then
                                    return Natural (Raw (Line + Bit / 8)) * 256 + Natural (Raw (Line + Bit / 8 + 1));
                                 elsif Depth = 8 then
                                    return Natural (Raw (Line + Bit / 8));
                                 end if;
                                 return (Natural (Raw (Line + Bit / 8)) / 2 ** (8 - Depth - Bit mod 8))
                                   mod 2 ** Depth;
                              end Sample;

                              function Eight (Value : Natural) return Byte is
                                (Byte (if Depth = 16 then Value / 256 else Value * 255 / (2 ** Depth - 1)));

                              Target : constant Natural :=
                                (Geometry.Y0 + Y * Geometry.DY) * Width + Geometry.X0 + X * Geometry.DX;
                              R, G, B, A : Byte := 255;
                           begin
                              case Colour_Type is
                                 when 0 =>
                                    R := Eight (Sample (0));
                                    G := R;
                                    B := R;
                                    if Has_Transparency and then Sample (0) = Key (1) then
                                       A := 0;
                                    end if;
                                 when 2 =>
                                    R := Eight (Sample (0));
                                    G := Eight (Sample (1));
                                    B := Eight (Sample (2));
                                    if Has_Transparency and then Sample (0) = Key (1) and then Sample (1) = Key (2)
                                      and then Sample (2) = Key (3)
                                    then
                                       A := 0;
                                    end if;
                                 when 3 =>
                                    declare
                                       Index : constant Natural := Sample (0);
                                    begin
                                       if Index >= Palette_Count then
                                          Images.Free (Image);
                                          Op.Release_Work (Reserved);
                                          Reserved := 0;
                                          Malformed;   --  an index past the palette
                                          return;
                                       end if;
                                       R := Palette (3 * Index + 1);
                                       G := Palette (3 * Index + 2);
                                       B := Palette (3 * Index + 3);
                                       A := Palette_Alpha (Index + 1);
                                    end;
                                 when 4 =>
                                    R := Eight (Sample (0));
                                    G := R;
                                    B := R;
                                    A := Eight (Sample (1));
                                 when others =>
                                    R := Eight (Sample (0));
                                    G := Eight (Sample (1));
                                    B := Eight (Sample (2));
                                    A := Eight (Sample (3));
                              end case;
                              Image.Colour (3 * Target + 1) := R;
                              Image.Colour (3 * Target + 2) := G;
                              Image.Colour (3 * Target + 3) := B;
                              if Alpha then
                                 Image.Alpha (Target + 1) := A;
                              end if;
                           end;
                        end loop;
                     end;
                     At_Row := At_Row + Length + 1;
                  end loop;
               end if;
            end;
         end loop;
      end;
      Result := Success;
   end Decode;

end Pdflib.Internal.PNG;
