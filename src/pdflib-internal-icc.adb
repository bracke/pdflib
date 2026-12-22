with Ada.Numerics.Long_Elementary_Functions;

package body Pdflib.Internal.ICC is

   package Math renames Ada.Numerics.Long_Elementary_Functions;

   --  Raised by the reader on bytes that break ISO 15076-1, or a valid
   --  profile it does not read; handled in Parse alone.
   Malformed_Profile   : exception;
   Unsupported_Profile : exception;
   Oversized_Profile   : exception;

   function Clip (X : Long_Float) return Long_Float is (Long_Float'Max (0.0, Long_Float'Min (1.0, X)));

   procedure Parse
     (Data        : Byte_Array;
      Channels    : Positive;
      Max_Samples : Natural;
      Item        : out Profile;
      Result      : out Outcome)
   is
      Base   : constant Integer := Data'First;   --  byte 0 of the profile
      Length : Natural := 0;                     --  the header's profile size, checked

      --  Byte offset At (from the profile's start) through At + Count - 1 must lie in the profile.
      procedure Need (At_Offset : Long_Long_Integer; Count : Long_Long_Integer) is
      begin
         if At_Offset < 0 or else Count < 0 or else At_Offset + Count > Long_Long_Integer (Length) then
            raise Malformed_Profile;
         end if;
      end Need;

      function U8 (At_Offset : Natural) return Natural is
      begin
         Need (Long_Long_Integer (At_Offset), 1);
         return Natural (Data (Base + At_Offset));
      end U8;

      function U16 (At_Offset : Natural) return Natural is (U8 (At_Offset) * 256 + U8 (At_Offset + 1));

      function U32 (At_Offset : Natural) return Long_Long_Integer is
        (Long_Long_Integer (U16 (At_Offset)) * 65_536 + Long_Long_Integer (U16 (At_Offset + 2)));

      --  An offset or count, which must fit the profile.
      function Offset (At_Offset : Natural) return Natural is
         V : constant Long_Long_Integer := U32 (At_Offset);
      begin
         if V > Long_Long_Integer (Length) then
            raise Malformed_Profile;
         end if;
         return Natural (V);
      end Offset;

      function S15_16 (At_Offset : Natural) return Long_Float is
         V : constant Long_Long_Integer := U32 (At_Offset);
      begin
         return Long_Float (if V >= 2 ** 31 then V - 2 ** 32 else V) / 65_536.0;
      end S15_16;

      function Signature (At_Offset : Natural) return String is
        [for K in 1 .. 4 => Character'Val (U8 (At_Offset + K - 1))];

      Samples : Natural := 0;   --  table entries kept

      procedure Keep (Count : Natural) is
      begin
         if Count > Max_Samples - Natural'Min (Samples, Max_Samples) then
            raise Oversized_Profile;
         end if;
         Samples := Samples + Count;
      end Keep;

      --  The tag Name's offset and size, or 0 when absent.
      procedure Find (Name : String; Tag_Offset : out Natural; Tag_Size : out Natural) is
         Count : constant Long_Long_Integer := U32 (128);
      begin
         Tag_Offset := 0;
         Tag_Size := 0;
         if Count > Long_Long_Integer ((Length - 132) / 12) then
            raise Malformed_Profile;
         end if;
         for K in 0 .. Natural (Count) - 1 loop
            if Signature (132 + 12 * K) = Name then
               Tag_Offset := Offset (136 + 12 * K);
               Tag_Size := Offset (140 + 12 * K);
               Need (Long_Long_Integer (Tag_Offset), Long_Long_Integer (Tag_Size));
               if Tag_Size < 12 then
                  raise Malformed_Profile;
               end if;
               return;
            end if;
         end loop;
      end Find;

      --  Reads a curv or para curve at At_Offset; Next is the 4-byte aligned offset after it.
      procedure Read_Curve (At_Offset : Natural; Into : out Curve; Next : out Natural) is
         Kind : constant String := Signature (At_Offset);
      begin
         Into := (others => <>);
         if Kind = "curv" then
            declare
               Count : constant Long_Long_Integer := U32 (At_Offset + 8);
            begin
               Need (Long_Long_Integer (At_Offset) + 12, 2 * Count);
               if Count = 0 then
                  Into.Kind := Identity;
               elsif Count = 1 then
                  Into.Kind := Gamma;
                  Into.P (1) := Long_Float (U16 (At_Offset + 12)) / 256.0;
               else
                  Keep (Natural (Count));
                  Into.Kind := Table;
                  Into.First := Natural (Item.Floats.Length) + 1;
                  Into.Count := Natural (Count);
                  for K in 0 .. Natural (Count) - 1 loop
                     Item.Floats.Append (Long_Float (U16 (At_Offset + 12 + 2 * K)) / 65_535.0);
                  end loop;
               end if;
               Next := At_Offset + 12 + 2 * Natural (Count);
            end;
         elsif Kind = "para" then
            declare
               Kind_P : constant Natural := U16 (At_Offset + 8);
               Count  : constant Natural :=
                 (case Kind_P is when 0 => 1, when 1 => 3, when 2 => 4, when 3 => 5, when 4 => 7, when others => 0);
            begin
               if Count = 0 then
                  raise Malformed_Profile;
               end if;
               Into.Kind := Parametric;
               Into.Kind_P := Kind_P;
               for K in 1 .. Count loop
                  declare
                     V : constant Long_Float := S15_16 (At_Offset + 12 + 4 * (K - 1));
                  begin
                     if K <= 4 then
                        Into.P (K) := V;
                     else
                        Into.Q (K - 4) := V;
                     end if;
                  end;
               end loop;
               if Kind_P in 1 | 2 and then Into.P (2) = 0.0 then
                  raise Malformed_Profile;   --  the threshold -b/a needs a /= 0
               end if;
               Next := At_Offset + 12 + 4 * Count;
            end;
         else
            raise Malformed_Profile;
         end if;
         Next := (Next + 3) / 4 * 4;
      end Read_Curve;

      --  Curves of a TRC tag.
      procedure Read_TRC (Name : String; Into : out Curve) is
         Tag_Offset, Tag_Size, Next : Natural;
      begin
         Find (Name, Tag_Offset, Tag_Size);
         if Tag_Offset = 0 then
            raise Unsupported_Profile;   --  no transform
         end if;
         Read_Curve (Tag_Offset, Into, Next);
         if Next > Tag_Offset + Tag_Size + 3 then
            raise Malformed_Profile;
         end if;
      end Read_TRC;

      procedure Read_XYZ (Name : String; Column : Positive) is
         Tag_Offset, Tag_Size : Natural;
      begin
         Find (Name, Tag_Offset, Tag_Size);
         if Tag_Offset = 0 then
            raise Unsupported_Profile;
         end if;
         if Signature (Tag_Offset) /= "XYZ " or else Tag_Size < 20 then
            raise Malformed_Profile;
         end if;
         for K in 1 .. 3 loop
            Item.Colorants (3 * (K - 1) + Column) := S15_16 (Tag_Offset + 8 + 4 * (K - 1));
         end loop;
      end Read_XYZ;

      --  A table of Count entries of Bytes bytes each at At_Offset, as a curve.
      procedure Table_Curve (At_Offset, Count, Bytes : Natural; Into : out Curve) is
      begin
         Need (Long_Long_Integer (At_Offset), Long_Long_Integer (Count) * Long_Long_Integer (Bytes));
         Keep (Count);
         Into := (Kind => Table, First => Natural (Item.Floats.Length) + 1, Count => Count, others => <>);
         for K in 0 .. Count - 1 loop
            Item.Floats.Append
              (if Bytes = 1 then Long_Float (U8 (At_Offset + K)) / 255.0
               else Long_Float (U16 (At_Offset + 2 * K)) / 65_535.0);
         end loop;
      end Table_Curve;

      --  A grid of Inputs dimensions (sizes in Item.Grid) and 3 outputs at At_Offset.
      procedure Read_Grid (At_Offset : Natural; Inputs : Positive; Bytes : Natural) is
         Points : Long_Long_Integer := 1;
      begin
         for K in 1 .. Inputs loop
            if Item.Grid (K) < 2 then
               raise Malformed_Profile;
            end if;
            Points := Points * Long_Long_Integer (Item.Grid (K));
         end loop;
         if Points * 3 > Long_Long_Integer (Max_Samples) then
            raise Oversized_Profile;
         end if;
         Need (Long_Long_Integer (At_Offset), Points * 3 * Long_Long_Integer (Bytes));
         Keep (Natural (Points) * 3);
         Item.Has_Grid := True;
         Item.Grid_At := Natural (Item.Floats.Length) + 1;
         for K in 0 .. Natural (Points) * 3 - 1 loop
            Item.Floats.Append
              (if Bytes = 1 then Long_Float (U8 (At_Offset + K)) / 255.0
               else Long_Float (U16 (At_Offset + 2 * K)) / 65_535.0);
         end loop;
      end Read_Grid;

      procedure Read_Lut (Tag_Offset : Natural) is
         Kind   : constant String := Signature (Tag_Offset);
         Inputs : constant Natural := U8 (Tag_Offset + 8);
      begin
         if U8 (Tag_Offset + 9) /= 3 then
            raise Unsupported_Profile;   --  a connection space has three components
         end if;
         if Inputs /= Channels then
            raise Malformed_Profile;
         end if;
         Item.Kind := Lut;
         if Kind = "mft1" or else Kind = "mft2" then
            declare
               Wide    : constant Boolean := Kind = "mft2";
               Bytes   : constant Natural := (if Wide then 2 else 1);
               Grid    : constant Natural := U8 (Tag_Offset + 10);
               In_N    : constant Natural := (if Wide then U16 (Tag_Offset + 48) else 256);
               Out_N   : constant Natural := (if Wide then U16 (Tag_Offset + 50) else 256);
               At_Data : Natural := Tag_Offset + (if Wide then 52 else 48);
               Points  : Natural := 1;
            begin
               if In_N not in 2 .. 4_096 or else Out_N not in 2 .. 4_096 then
                  raise Malformed_Profile;
               end if;
               if not Wide and then not Item.Lab_PCS then
                  raise Unsupported_Profile;   --  lut8 has no XYZ encoding
               end if;
               Item.Lut8 := not Wide;
               Item.Legacy := Wide and then Item.Lab_PCS;
               for K in 1 .. Inputs loop
                  Table_Curve (At_Data, In_N, Bytes, Item.A_Curves (K));
                  At_Data := At_Data + In_N * Bytes;
                  Item.Grid (K) := Natural'Max (1, Grid);
               end loop;
               Read_Grid (At_Data, Inputs, Bytes);
               for K in 1 .. Inputs loop
                  Points := Points * Grid;
               end loop;
               At_Data := At_Data + Points * 3 * Bytes;
               for K in 1 .. 3 loop
                  Table_Curve (At_Data, Out_N, Bytes, Item.B_Curves (K));
                  At_Data := At_Data + Out_N * Bytes;
               end loop;
            end;
         elsif Kind = "mAB " then
            declare
               At_B      : constant Natural := Offset (Tag_Offset + 12);
               At_Matrix : constant Natural := Offset (Tag_Offset + 16);
               At_M      : constant Natural := Offset (Tag_Offset + 20);
               At_Grid   : constant Natural := Offset (Tag_Offset + 24);
               At_A      : constant Natural := Offset (Tag_Offset + 28);

               procedure Curves (At_Offset : Natural; Count : Positive; Into : out Curve_Set) is
                  At_Curve : Natural := Tag_Offset + At_Offset;
               begin
                  Into := [others => <>];
                  for K in 1 .. Count loop
                     Read_Curve (At_Curve, Into (K), At_Curve);
                  end loop;
               end Curves;
            begin
               if At_B = 0 or else (At_Grid = 0 and then (At_A /= 0 or else Inputs /= 3))
                 or else (At_Matrix /= 0) /= (At_M /= 0)
               then
                  raise Malformed_Profile;   --  the B curves are required; A curves need a grid
               end if;
               Curves (At_B, 3, Item.B_Curves);
               if At_Matrix /= 0 then
                  Item.Has_Matrix := True;
                  for K in 1 .. 12 loop
                     Item.Mix (K) := S15_16 (Tag_Offset + At_Matrix + 4 * (K - 1));
                  end loop;
                  Curves (At_M, 3, Item.M_Curves);
               end if;
               if At_Grid /= 0 then
                  for K in 1 .. Inputs loop
                     Item.Grid (K) := Natural'Max (1, U8 (Tag_Offset + At_Grid + K - 1));
                  end loop;
                  declare
                     Precision : constant Natural := U8 (Tag_Offset + At_Grid + 16);
                  begin
                     if Precision not in 1 | 2 then
                        raise Malformed_Profile;
                     end if;
                     Read_Grid (Tag_Offset + At_Grid + 20, Inputs, Precision);
                  end;
               end if;
               if At_A /= 0 then
                  Curves (At_A, Inputs, Item.A_Curves);
               end if;
            end;
         else
            raise Unsupported_Profile;   --  another tag type (mBA, a multiProcessElement)
         end if;
      end Read_Lut;
   begin
      Item := (others => <>);
      Result := Malformed;
      if Data'Length < 132 then
         return;
      end if;
      Length := Data'Length;
      declare
         Declared : constant Long_Long_Integer := U32 (0);
         Class    : constant String := Signature (12);
         Space    : constant String := Signature (16);
         PCS      : constant String := Signature (20);
         Tag_Offset, Tag_Size : Natural;
      begin
         if Declared < 132 or else Declared > Long_Long_Integer (Data'Length) or else Signature (36) /= "acsp"
           or else U8 (8) not in 2 | 4
         then
            return;
         end if;
         Length := Natural (Declared);
         if Class /= "scnr" and then Class /= "mntr" and then Class /= "prtr" and then Class /= "spac" then
            Result := Unsupported;   --  device links, abstract and named-colour profiles
            return;
         end if;
         if Space /= "GRAY" and then Space /= "RGB " and then Space /= "CMYK" then
            Result := Unsupported;
            return;
         end if;
         if (Space = "GRAY" and then Channels /= 1) or else (Space = "RGB " and then Channels /= 3)
           or else (Space = "CMYK" and then Channels /= 4)
         then
            Result := Mismatch;
            return;
         end if;
         if PCS /= "XYZ " and then PCS /= "Lab " then
            return;
         end if;
         Item.Inputs := Channels;
         Item.Lab_PCS := PCS = "Lab ";
         Find ("A2B1", Tag_Offset, Tag_Size);
         if Tag_Offset = 0 then
            Find ("A2B0", Tag_Offset, Tag_Size);
         end if;
         if Tag_Offset /= 0 then
            Read_Lut (Tag_Offset);
         elsif Space = "GRAY" then
            Item.Kind := Gray_TRC;
            Read_TRC ("kTRC", Item.TRC (1));
         elsif Space = "RGB " and then not Item.Lab_PCS then
            Item.Kind := Matrix_TRC;
            Read_XYZ ("rXYZ", 1);
            Read_XYZ ("gXYZ", 2);
            Read_XYZ ("bXYZ", 3);
            Read_TRC ("rTRC", Item.TRC (1));
            Read_TRC ("gTRC", Item.TRC (2));
            Read_TRC ("bTRC", Item.TRC (3));
         else
            Result := Unsupported;   --  CMYK needs a lookup table
            return;
         end if;
      end;
      Result := Usable;
   exception
      when Malformed_Profile =>
         Item := (others => <>);
         Result := Malformed;
      when Unsupported_Profile =>
         Item := (others => <>);
         Result := Unsupported;
      when Oversized_Profile =>
         Item := (others => <>);
         Result := Too_Large;
   end Parse;

   function Channels (Item : Profile) return Positive is (Item.Inputs);

   function Size (Item : Profile) return Natural is (Natural (Item.Floats.Length));

   function Cost (Item : Profile) return Positive is
     (if Item.Kind = Lut then 3 * 2 ** Item.Inputs + 16 else 8);

   function Apply (Item : Profile; C : Curve; X : Long_Float) return Long_Float is
      V : constant Long_Float := Clip (X);

      function Power (Base, Exponent : Long_Float) return Long_Float is
        (if Base <= 0.0 then 0.0 else Math."**" (Base, Exponent));
   begin
      case C.Kind is
         when Identity =>
            return V;
         when Gamma =>
            return Clip (Power (V, C.P (1)));
         when Table =>
            declare
               Position : constant Long_Float := V * Long_Float (C.Count - 1);
               Low      : constant Natural := Natural'Min (Natural (Long_Float'Floor (Position)), C.Count - 2);
               Fraction : constant Long_Float := Position - Long_Float (Low);
               A        : constant Long_Float := Item.Floats (C.First + Low);
               B        : constant Long_Float := Item.Floats (C.First + Low + 1);
            begin
               return A + (B - A) * Fraction;
            end;
         when Parametric =>
            declare
               G : Long_Float renames C.P (1);
               A : Long_Float renames C.P (2);
               B : Long_Float renames C.P (3);
               D : Long_Float renames C.Q (1);
            begin
               return Clip
                 (case C.Kind_P is
                     when 0 => Power (V, G),
                     when 1 => (if V >= -B / A then Power (A * V + B, G) else 0.0),
                     when 2 => (if V >= -B / A then Power (A * V + B, G) + C.P (4) else C.P (4)),
                     when 3 => (if V >= D then Power (A * V + B, G) else C.P (4) * V),
                     when others => (if V >= D then Power (A * V + B, G) + C.Q (2) else C.P (4) * V + C.Q (3)));
            end;
      end case;
   end Apply;

   function To_XYZ (Item : Profile; Values : Channel_Values) return XYZ is
      V : Channel_Values := [others => 0.0];
   begin
      for K in 1 .. Item.Inputs loop
         V (K) := Clip (Values (K));
      end loop;
      case Item.Kind is
         when Gray_TRC =>
            declare
               Y : constant Long_Float := Apply (Item, Item.TRC (1), V (1));
            begin
               return [D50 (1) * Y, D50 (2) * Y, D50 (3) * Y];
            end;
         when Matrix_TRC =>
            declare
               R : constant Long_Float := Apply (Item, Item.TRC (1), V (1));
               G : constant Long_Float := Apply (Item, Item.TRC (2), V (2));
               B : constant Long_Float := Apply (Item, Item.TRC (3), V (3));
               M : Matrix renames Item.Colorants;
            begin
               return [M (1) * R + M (2) * G + M (3) * B, M (4) * R + M (5) * G + M (6) * B,
                       M (7) * R + M (8) * G + M (9) * B];
            end;
         when Lut =>
            null;
      end case;
      --  Lut: A curves, grid, M curves and matrix, B curves.
      declare
         P : XYZ := [others => 0.0];
      begin
         for K in 1 .. Item.Inputs loop
            V (K) := Apply (Item, Item.A_Curves (K), V (K));
         end loop;
         if Item.Has_Grid then
            declare
               Low      : array (1 .. Max_Channels) of Natural := [others => 0];
               Fraction : Channel_Values := [others => 0.0];
            begin
               for K in 1 .. Item.Inputs loop
                  declare
                     Position : constant Long_Float := V (K) * Long_Float (Item.Grid (K) - 1);
                  begin
                     Low (K) := Natural'Min (Natural (Long_Float'Floor (Position)), Item.Grid (K) - 2);
                     Fraction (K) := Position - Long_Float (Low (K));
                  end;
               end loop;
               for Corner in 0 .. 2 ** Item.Inputs - 1 loop
                  declare
                     Weight : Long_Float := 1.0;
                     Index  : Natural := 0;   --  the grid point, first input slowest
                  begin
                     for K in 1 .. Item.Inputs loop
                        declare
                           Up : constant Boolean := (Corner / 2 ** (K - 1)) mod 2 = 1;
                        begin
                           Weight := Weight * (if Up then Fraction (K) else 1.0 - Fraction (K));
                           Index := Index * Item.Grid (K) + Low (K) + (if Up then 1 else 0);
                        end;
                     end loop;
                     if Weight /= 0.0 then
                        for J in 1 .. 3 loop
                           P (J) := P (J) + Weight * Item.Floats (Item.Grid_At + 3 * Index + J - 1);
                        end loop;
                     end if;
                  end;
               end loop;
            end;
         else
            P := [V (1), V (2), V (3)];
         end if;
         if Item.Has_Matrix then
            declare
               M : Matrix renames Item.Mix;
               Q : XYZ;
            begin
               for J in 1 .. 3 loop
                  P (J) := Apply (Item, Item.M_Curves (J), P (J));
               end loop;
               for J in 1 .. 3 loop
                  Q (J) := Clip (M (3 * J - 2) * P (1) + M (3 * J - 1) * P (2) + M (3 * J) * P (3) + M (9 + J));
               end loop;
               P := Q;
            end;
         end if;
         for J in 1 .. 3 loop
            P (J) := Apply (Item, Item.B_Curves (J), P (J));
         end loop;
         --  Decode the connection space.
         if Item.Lab_PCS then
            declare
               --  lut16 keeps the version 2 encoding (L* 100 at 0xFF00, a* b* 0 at 0x8000).
               Scale_L : constant Long_Float := (if Item.Legacy then 65_535.0 / 65_280.0 * 100.0 else 100.0);
               Scale_A : constant Long_Float := (if Item.Legacy then 65_535.0 / 256.0 else 255.0);
               L : constant Long_Float := P (1) * Scale_L;
               A : constant Long_Float := P (2) * Scale_A - 128.0;
               B : constant Long_Float := P (3) * Scale_A - 128.0;

               function F (T : Long_Float) return Long_Float is
                 (if T >= 6.0 / 29.0 then T * T * T else 108.0 / 841.0 * (T - 4.0 / 29.0));
               Fy : constant Long_Float := (L + 16.0) / 116.0;
            begin
               return [D50 (1) * F (Fy + A / 500.0), D50 (2) * F (Fy), D50 (3) * F (Fy - B / 200.0)];
            end;
         end if;
         return [P (1) * 65_535.0 / 32_768.0, P (2) * 65_535.0 / 32_768.0, P (3) * 65_535.0 / 32_768.0];
      end;
   end To_XYZ;

end Pdflib.Internal.ICC;
