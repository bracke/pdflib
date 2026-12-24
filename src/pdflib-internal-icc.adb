with Ada.Numerics.Long_Elementary_Functions;

package body Pdflib.Internal.ICC is

   package Math renames Ada.Numerics.Long_Elementary_Functions;

   --  Raised by the reader on bytes that break ISO 15076-1, or a valid
   --  profile it does not read; handled in Read_Profile alone.
   Malformed_Profile   : exception;
   Unsupported_Profile : exception;
   Oversized_Profile   : exception;

   function Clip (X : Long_Float) return Long_Float is (Long_Float'Max (0.0, Long_Float'Min (1.0, X)));

   function Intent_Of (Name : String) return Intent is
     (if Name = "Perceptual" then Perceptual
      elsif Name = "Saturation" then Saturation
      elsif Name = "AbsoluteColorimetric" then Absolute_Colorimetric
      else Relative_Colorimetric);

   --  The tag an intent uses, by the ICC.1 fallbacks: an absent colorimetric or
   --  saturation tag uses the perceptual one; an absent perceptual tag the
   --  colorimetric one, else the saturation one.
   function Slot_For (Present : Presence; Which : Intent) return Tag_Slot is
     (case Which is
         when Perceptual =>
           (if Present (Slot_0) then Slot_0 elsif Present (Slot_1) then Slot_1 else Slot_2),
         when Relative_Colorimetric | Absolute_Colorimetric =>
           (if Present (Slot_1) then Slot_1 elsif Present (Slot_0) then Slot_0 else Slot_2),
         when Saturation =>
           (if Present (Slot_2) then Slot_2 elsif Present (Slot_0) then Slot_0 else Slot_1));

   --  Reads a profile: its transforms in one direction (Output: B2Ax or the
   --  matrix and TRCs to invert; else A2Bx or the TRCs and matrix).
   procedure Read_Profile
     (Data        : Byte_Array;
      Channels    : Positive;
      Max_Samples : Natural;
      Output      : Boolean;
      Floats      : in out Float_Vectors.Vector;
      Lab         : out Boolean;
      Set         : out Transform_Set;
      Present     : out Presence;
      White       : out XYZ;
      Result      : out Outcome)
   is
      Base   : constant Integer := Data'First;   --  byte 0 of the profile
      Length : Natural := 0;                     --  the header's profile size, checked
      T      : Transform;                         --  the transform being read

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
        ([for K in 1 .. 4 => Character'Val (U8 (At_Offset + K - 1))]);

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

         --  A curv curve: identity, a gamma or a table.
         procedure Read_Curv is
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
               Into.First := Natural (Floats.Length) + 1;
               Into.Count := Natural (Count);
               for K in 0 .. Natural (Count) - 1 loop
                  Floats.Append (Long_Float (U16 (At_Offset + 12 + 2 * K)) / 65_535.0);
               end loop;
            end if;
            Next := At_Offset + 12 + 2 * Natural (Count);
         end Read_Curv;

         --  A para curve: one of the five parametric function types.
         procedure Read_Para is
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
         end Read_Para;
      begin
         Into := (others => <>);
         if Kind = "curv" then
            Read_Curv;
         elsif Kind = "para" then
            Read_Para;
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

      --  An XYZ tag's first value, or Absent when the tag is not there.
      function Read_XYZ_Tag (Name : String; Absent : XYZ) return XYZ is
         Tag_Offset, Tag_Size : Natural;
      begin
         Find (Name, Tag_Offset, Tag_Size);
         if Tag_Offset = 0 then
            return Absent;
         end if;
         if Signature (Tag_Offset) /= "XYZ " or else Tag_Size < 20 then
            raise Malformed_Profile;
         end if;
         return [S15_16 (Tag_Offset + 8), S15_16 (Tag_Offset + 12), S15_16 (Tag_Offset + 16)];
      end Read_XYZ_Tag;

      procedure Read_XYZ (Name : String; Column : Positive) is
         Tag_Offset, Tag_Size : Natural;
      begin
         Find (Name, Tag_Offset, Tag_Size);
         if Tag_Offset = 0 then
            raise Unsupported_Profile;
         end if;
         declare
            V : constant XYZ := Read_XYZ_Tag (Name, [0.0, 0.0, 0.0]);
         begin
            for K in 1 .. 3 loop
               T.Colorants (3 * (K - 1) + Column) := V (K);
            end loop;
         end;
      end Read_XYZ;

      --  A table of Count entries of Bytes bytes each at At_Offset, as a curve.
      procedure Table_Curve (At_Offset, Count, Bytes : Natural; Into : out Curve) is
      begin
         Need (Long_Long_Integer (At_Offset), Long_Long_Integer (Count) * Long_Long_Integer (Bytes));
         Keep (Count);
         Into := (Kind => Table, First => Natural (Floats.Length) + 1, Count => Count, others => <>);
         for K in 0 .. Count - 1 loop
            Floats.Append
              (if Bytes = 1 then Long_Float (U8 (At_Offset + K)) / 255.0
               else Long_Float (U16 (At_Offset + 2 * K)) / 65_535.0);
         end loop;
      end Table_Curve;

      --  A grid of Inputs dimensions (sizes in T.Grid) and 3 outputs at At_Offset.
      procedure Read_Grid (At_Offset : Natural; Inputs : Positive; Bytes : Natural) is
         Points : Long_Long_Integer := 1;
      begin
         for K in 1 .. Inputs loop
            if T.Grid (K) < 2 then
               raise Malformed_Profile;
            end if;
            Points := Points * Long_Long_Integer (T.Grid (K));
         end loop;
         if Points * 3 > Long_Long_Integer (Max_Samples) then
            raise Oversized_Profile;
         end if;
         Need (Long_Long_Integer (At_Offset), Points * 3 * Long_Long_Integer (Bytes));
         Keep (Natural (Points) * 3);
         T.Has_Grid := True;
         T.Grid_At := Natural (Floats.Length) + 1;
         for K in 0 .. Natural (Points) * 3 - 1 loop
            Floats.Append
              (if Bytes = 1 then Long_Float (U8 (At_Offset + K)) / 255.0
               else Long_Float (U16 (At_Offset + 2 * K)) / 65_535.0);
         end loop;
      end Read_Grid;

      --  A lookup tag: device to connection space (Inputs = Channels, 3
      --  outputs), or with Output connection space to device (3 inputs,
      --  Channels outputs, which is 3).
      procedure Read_Lut (Tag_Offset : Natural) is
         Kind    : constant String := Signature (Tag_Offset);
         Inputs  : constant Natural := U8 (Tag_Offset + 8);
         Outputs : constant Natural := U8 (Tag_Offset + 9);

         --  The 3 x 3 matrix of an lut8 or lut16 tag.
         procedure Read_Lut_Matrix is
         begin
            T.Lut_Matrix := True;
            for K in 1 .. 9 loop
               T.Mix (K) := S15_16 (Tag_Offset + 12 + 4 * (K - 1));
            end loop;
            T.Mix (10 .. 12) := [others => 0.0];
         end Read_Lut_Matrix;

         --  An lut8 (mft1) or lut16 (mft2) tag.
         procedure Read_Mft is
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
            if not Wide and then not Lab then
               raise Unsupported_Profile;   --  lut8 has no XYZ encoding
            end if;
            T.Lut8 := not Wide;
            T.Legacy := Wide and then Lab;
            --  The 3 x 3 matrix applies to an XYZ connection space on the input side only.
            if Output and then not Lab then
               Read_Lut_Matrix;
            end if;
            for K in 1 .. Inputs loop
               Table_Curve (At_Data, In_N, Bytes, T.A_Curves (K));
               At_Data := At_Data + In_N * Bytes;
               T.Grid (K) := Natural'Max (1, Grid);
            end loop;
            Read_Grid (At_Data, Inputs, Bytes);
            for K in 1 .. Inputs loop
               Points := Points * Grid;
            end loop;
            At_Data := At_Data + Points * 3 * Bytes;
            for K in 1 .. 3 loop
               Table_Curve (At_Data, Out_N, Bytes, T.B_Curves (K));
               At_Data := At_Data + Out_N * Bytes;
            end loop;
         end Read_Mft;

         --  An lutAtoB (mAB) or lutBtoA (mBA) tag.
         procedure Read_Mab is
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
            --  mAB: A curves (Inputs), grid, M curves, matrix, B curves (3). mBA: B curves (3),
            --  matrix, M curves, grid, A curves (Outputs, 3). Both need B curves; A curves need a grid.
            if At_B = 0 or else (At_Grid = 0 and then (At_A /= 0 or else Inputs /= 3))
              or else (At_Matrix /= 0) /= (At_M /= 0)
            then
               raise Malformed_Profile;
            end if;
            T.B_To_A := Output;
            Curves (At_B, 3, T.B_Curves);
            if At_Matrix /= 0 then
               T.Has_Matrix := True;
               for K in 1 .. 12 loop
                  T.Mix (K) := S15_16 (Tag_Offset + At_Matrix + 4 * (K - 1));
               end loop;
               Curves (At_M, 3, T.M_Curves);
            end if;
            if At_Grid /= 0 then
               for K in 1 .. Inputs loop
                  T.Grid (K) := Natural'Max (1, U8 (Tag_Offset + At_Grid + K - 1));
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
               Curves (At_A, (if Output then 3 else Inputs), T.A_Curves);
            end if;
         end Read_Mab;
      begin
         if Outputs /= 3 then
            raise Unsupported_Profile;   --  a connection space, or an RGB device, has three components
         end if;
         if Inputs /= (if Output then 3 else Channels) then
            raise Malformed_Profile;
         end if;
         T.Kind := Lut;
         if Kind = "mft1" or else Kind = "mft2" then
            Read_Mft;
         elsif (Kind = "mAB " and then not Output) or else (Kind = "mBA " and then Output) then
            Read_Mab;
         else
            raise Unsupported_Profile;   --  another tag type (a multiProcessElement)
         end if;
      end Read_Lut;

      Names : constant array (Tag_Slot) of String (1 .. 4) :=
        (if Output then ["B2A0", "B2A1", "B2A2"] else ["A2B0", "A2B1", "A2B2"]);

      --  Whether the header's size, signature and major version are those of a usable profile.
      function Valid_Header (Declared : Long_Long_Integer) return Boolean is
        (not (Declared < 132 or else Declared > Long_Long_Integer (Data'Length) or else Signature (36) /= "acsp"
              or else U8 (8) not in 2 | 4));

      --  Whether the profile class is input, display, output or colour space.
      function Device_Class (Class : String) return Boolean is
        (not (Class /= "scnr" and then Class /= "mntr" and then Class /= "prtr" and then Class /= "spac"));

      --  Whether the data colour space is gray, RGB or CMYK.
      function Device_Space (Space : String) return Boolean is
        (not (Space /= "GRAY" and then Space /= "RGB " and then Space /= "CMYK"));

      --  Whether the data colour space has other than Channels components.
      function Mismatched (Space : String) return Boolean is
        ((Space = "GRAY" and then Channels /= 1) or else (Space = "RGB " and then Channels /= 3)
         or else (Space = "CMYK" and then Channels /= 4));

      --  Whether the connection space is XYZ or Lab.
      function Known_PCS (PCS : String) return Boolean is
        (not (PCS /= "XYZ " and then PCS /= "Lab "));

      --  Whether every component of the media white point is positive.
      function Positive_White return Boolean is
        (not (White (2) <= 0.0 or else White (1) <= 0.0 or else White (3) <= 0.0));

      --  The lookup tags present, by rendering intent.
      procedure Read_Luts is
         Tag_Offset, Tag_Size : Natural;
      begin
         for S in Tag_Slot loop
            Find (Names (S), Tag_Offset, Tag_Size);
            if Tag_Offset /= 0 then
               T := (others => <>);
               Read_Lut (Tag_Offset);
               Set (S) := T;
               Present (S) := True;
            end if;
         end loop;
      end Read_Luts;

      --  Without lookup tags: a gray TRC or an RGB matrix/TRC model for every intent; Supported is False
      --  when the profile has neither.
      procedure Read_Shaper (Space : String; Supported : out Boolean) is
      begin
         Supported := True;
         T := (others => <>);
         if Space = "GRAY" and then not Output then
            T.Kind := Gray_TRC;
            Read_TRC ("kTRC", T.TRC (1));
         elsif Space = "RGB " and then not Lab then
            T.Kind := Matrix_TRC;
            Read_XYZ ("rXYZ", 1);
            Read_XYZ ("gXYZ", 2);
            Read_XYZ ("bXYZ", 3);
            Read_TRC ("rTRC", T.TRC (1));
            Read_TRC ("gTRC", T.TRC (2));
            Read_TRC ("bTRC", T.TRC (3));
         else
            Supported := False;
            return;
         end if;
         Set := [others => T];
         Present := [others => True];
      end Read_Shaper;

      --  The header and tags of a profile of at least 132 bytes; Result is Usable when they convert.
      procedure Read_Tags is
         Declared  : constant Long_Long_Integer := U32 (0);
         Class     : constant String := Signature (12);
         Space     : constant String := Signature (16);
         PCS       : constant String := Signature (20);
         Supported : Boolean := True;
      begin
         if not Valid_Header (Declared) then
            return;
         end if;
         Length := Natural (Declared);
         if not Device_Class (Class) then
            Result := Unsupported;   --  device links, abstract and named-colour profiles
            return;
         end if;
         if not Device_Space (Space) then
            Result := Unsupported;
            return;
         end if;
         if Mismatched (Space) then
            Result := Mismatch;
            return;
         end if;
         if not Known_PCS (PCS) then
            return;
         end if;
         Lab := PCS = "Lab ";
         White := Read_XYZ_Tag ("wtpt", D50);
         if not Positive_White then
            raise Malformed_Profile;
         end if;
         Read_Luts;
         if not (for some P of Present => P) then
            Read_Shaper (Space, Supported);
            if not Supported then
               Result := Unsupported;   --  CMYK needs a lookup table
               return;
            end if;
         end if;
         Result := Usable;
      end Read_Tags;
   begin
      Lab := False;
      Set := [others => <>];
      Present := [others => False];
      White := D50;
      Result := Malformed;
      if Data'Length < 132 then
         return;
      end if;
      Length := Data'Length;
      Read_Tags;
   exception
      when Malformed_Profile =>
         Result := Malformed;
      when Unsupported_Profile =>
         Result := Unsupported;
      when Oversized_Profile =>
         Result := Too_Large;
   end Read_Profile;

   procedure Parse
     (Data        : Byte_Array;
      Channels    : Positive;
      Max_Samples : Natural;
      Item        : out Profile;
      Result      : out Outcome)
   is
   begin
      Item := (others => <>);
      Read_Profile (Data, Channels, Max_Samples, False, Item.Floats, Item.Lab_PCS, Item.Forward, Item.Present,
                    Item.White, Result);
      if Result = Usable then
         Item.Inputs := Channels;
      else
         Item := (others => <>);
      end if;
   end Parse;

   function Channels (Item : Profile) return Positive is (Item.Inputs);

   function Size (Item : Profile) return Natural is (Natural (Item.Floats.Length));

   function Cost (Item : Profile) return Positive is
     (if (for some S in Tag_Slot => Item.Present (S) and then Item.Forward (S).Kind = Lut)
      then 3 * 2 ** Item.Inputs + 16 else 8);

   --  Base ** Exponent, 0 for a base that is not positive.
   function Power (Base, Exponent : Long_Float) return Long_Float is
     (if Base <= 0.0 then 0.0 else Math."**" (Base, Exponent));

   --  A parametric curve of type C.Kind_P at V.
   function Parametric_Value (C : Curve; V : Long_Float) return Long_Float is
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
   end Parametric_Value;

   function Apply (Floats : Float_Vectors.Vector; C : Curve; X : Long_Float) return Long_Float is
      V : constant Long_Float := Clip (X);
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
               A        : constant Long_Float := Floats (C.First + Low);
               B        : constant Long_Float := Floats (C.First + Low + 1);
            begin
               return A + (B - A) * Fraction;
            end;
         when Parametric =>
            return Parametric_Value (C, V);
      end case;
   end Apply;

   --  Multilinear lookup in T's grid of Inputs dimensions at V (each in [0, 1]).
   function Lookup (Floats : Float_Vectors.Vector; T : Transform; Inputs : Positive; V : Channel_Values) return XYZ
   is
      P        : XYZ := [others => 0.0];
      Low      : array (1 .. Max_Channels) of Natural := [others => 0];
      Fraction : Channel_Values := [others => 0.0];
   begin
      for K in 1 .. Inputs loop
         declare
            Position : constant Long_Float := Clip (V (K)) * Long_Float (T.Grid (K) - 1);
         begin
            Low (K) := Natural'Min (Natural (Long_Float'Floor (Position)), T.Grid (K) - 2);
            Fraction (K) := Position - Long_Float (Low (K));
         end;
      end loop;
      for Corner in 0 .. 2 ** Inputs - 1 loop
         declare
            Weight : Long_Float := 1.0;
            Index  : Natural := 0;   --  the grid point, first input slowest
         begin
            for K in 1 .. Inputs loop
               declare
                  Up : constant Boolean := (Corner / 2 ** (K - 1)) mod 2 = 1;
               begin
                  Weight := Weight * (if Up then Fraction (K) else 1.0 - Fraction (K));
                  Index := Index * T.Grid (K) + Low (K) + (if Up then 1 else 0);
               end;
            end loop;
            if Weight /= 0.0 then
               for J in 1 .. 3 loop
                  P (J) := P (J) + Weight * Floats (T.Grid_At + 3 * Index + J - 1);
               end loop;
            end if;
         end;
      end loop;
      return P;
   end Lookup;

   --  M curves then the 3 x 3 matrix with offsets, clipped.
   function Mix_Stage (Floats : Float_Vectors.Vector; T : Transform; P : XYZ) return XYZ is
      M : Matrix renames T.Mix;
      C : XYZ;
      Q : XYZ;
   begin
      for J in 1 .. 3 loop
         C (J) := Apply (Floats, T.M_Curves (J), P (J));
      end loop;
      for J in 1 .. 3 loop
         Q (J) := Clip (M (3 * J - 2) * C (1) + M (3 * J - 1) * C (2) + M (3 * J) * C (3) + M (9 + J));
      end loop;
      return Q;
   end Mix_Stage;

   function To_XYZ
     (Item : Profile; Values : Channel_Values; Which : Intent := Relative_Colorimetric) return XYZ
   is
      T : Transform renames Item.Forward (Slot_For (Item.Present, Which));
      V : Channel_Values := [others => 0.0];

      --  Absolute colorimetric: the colorimetric result scaled by the media white over D50.
      function Placed (C : XYZ) return XYZ is
        (if Which = Absolute_Colorimetric
         then [C (1) * Item.White (1) / D50 (1), C (2) * Item.White (2) / D50 (2), C (3) * Item.White (3) / D50 (3)]
         else C);
   begin
      for K in 1 .. Item.Inputs loop
         V (K) := Clip (Values (K));
      end loop;
      case T.Kind is
         when Gray_TRC =>
            declare
               Y : constant Long_Float := Apply (Item.Floats, T.TRC (1), V (1));
            begin
               return Placed ([D50 (1) * Y, D50 (2) * Y, D50 (3) * Y]);
            end;
         when Matrix_TRC =>
            declare
               R : constant Long_Float := Apply (Item.Floats, T.TRC (1), V (1));
               G : constant Long_Float := Apply (Item.Floats, T.TRC (2), V (2));
               B : constant Long_Float := Apply (Item.Floats, T.TRC (3), V (3));
               M : Matrix renames T.Colorants;
            begin
               return Placed ([M (1) * R + M (2) * G + M (3) * B, M (4) * R + M (5) * G + M (6) * B,
                               M (7) * R + M (8) * G + M (9) * B]);
            end;
         when Lut =>
            null;
      end case;
      --  Lut: A curves, grid, M curves and matrix, B curves.
      declare
         P : XYZ := [others => 0.0];
      begin
         for K in 1 .. Item.Inputs loop
            V (K) := Apply (Item.Floats, T.A_Curves (K), V (K));
         end loop;
         if T.Has_Grid then
            P := Lookup (Item.Floats, T, Item.Inputs, V);
         else
            P := [V (1), V (2), V (3)];
         end if;
         if T.Has_Matrix then
            P := Mix_Stage (Item.Floats, T, P);
         end if;
         for J in 1 .. 3 loop
            P (J) := Apply (Item.Floats, T.B_Curves (J), P (J));
         end loop;
         --  Decode the connection space.
         if Item.Lab_PCS then
            declare
               --  lut16 keeps the version 2 encoding (L* 100 at 0xFF00, a* b* 0 at 0x8000).
               Scale_L : constant Long_Float := (if T.Legacy then 65_535.0 / 65_280.0 * 100.0 else 100.0);
               Scale_A : constant Long_Float := (if T.Legacy then 65_535.0 / 256.0 else 255.0);
               L : constant Long_Float := P (1) * Scale_L;
               A : constant Long_Float := P (2) * Scale_A - 128.0;
               B : constant Long_Float := P (3) * Scale_A - 128.0;

               function F (X : Long_Float) return Long_Float is
                 (if X >= 6.0 / 29.0 then X * X * X else 108.0 / 841.0 * (X - 4.0 / 29.0));
               Fy : constant Long_Float := (L + 16.0) / 116.0;
            begin
               return Placed ([D50 (1) * F (Fy + A / 500.0), D50 (2) * F (Fy), D50 (3) * F (Fy - B / 200.0)]);
            end;
         end if;
         return Placed ([P (1) * 65_535.0 / 32_768.0, P (2) * 65_535.0 / 32_768.0, P (3) * 65_535.0 / 32_768.0]);
      end;
   end To_XYZ;

   ---------------------------------------------------------------------------
   --  Output

   --  The inverse of a 3 x 3 matrix (zero when it is singular).
   function Inverse_Of (M : Matrix) return Matrix is
      A : constant Long_Float := M (5) * M (9) - M (6) * M (8);
      B : constant Long_Float := M (6) * M (7) - M (4) * M (9);
      C : constant Long_Float := M (4) * M (8) - M (5) * M (7);
      D : constant Long_Float := M (1) * A + M (2) * B + M (3) * C;
   begin
      if abs D < 1.0E-12 then
         return [others => 0.0];
      end if;
      return [A / D, (M (3) * M (8) - M (2) * M (9)) / D, (M (2) * M (6) - M (3) * M (5)) / D,
              B / D, (M (1) * M (9) - M (3) * M (7)) / D, (M (3) * M (4) - M (1) * M (6)) / D,
              C / D, (M (2) * M (7) - M (1) * M (8)) / D, (M (1) * M (5) - M (2) * M (4)) / D,
              0.0, 0.0, 0.0];
   end Inverse_Of;

   procedure Parse_Output
     (Data        : Byte_Array;
      Max_Samples : Natural;
      Item        : out Output_Profile;
      Result      : out Outcome)
   is
   begin
      Item := (others => <>);
      Read_Profile (Data, 3, Max_Samples, True, Item.Floats, Item.Lab_PCS, Item.Backward, Item.Present,
                    Item.White, Result);
      if Result = Usable and then Item.Backward (Slot_1).Kind = Matrix_TRC then
         Item.Inverse := Inverse_Of (Item.Backward (Slot_1).Colorants);
         if Item.Inverse = [Matrix'Range => 0.0] then
            Result := Malformed;   --  colorants that span no colour
         end if;
      end if;
      if Result /= Usable then
         Item := (others => <>);
      end if;
   end Parse_Output;

   --  The x in [0, 1] whose curve value is Y: bisection over a curve taken
   --  as monotonic (rising or falling, as its end points say).
   function Invert (Floats : Float_Vectors.Vector; C : Curve; Y : Long_Float) return Long_Float is
      Low    : Long_Float := 0.0;
      High   : Long_Float := 1.0;
      Rising : constant Boolean := Apply (Floats, C, 1.0) >= Apply (Floats, C, 0.0);
   begin
      for Step in 1 .. 40 loop
         declare
            Middle : constant Long_Float := (Low + High) / 2.0;
         begin
            if (Apply (Floats, C, Middle) < Y) = Rising then
               Low := Middle;
            else
               High := Middle;
            end if;
         end;
      end loop;
      return (Low + High) / 2.0;
   end Invert;

   function From_XYZ (Item : Output_Profile; Colour : XYZ; Which : Intent := Relative_Colorimetric) return RGB is
      T : Transform renames Item.Backward (Slot_For (Item.Present, Which));
      --  Absolute colorimetric: back from the media white to D50.
      C : constant XYZ :=
        (if Which = Absolute_Colorimetric
         then [Colour (1) * D50 (1) / Item.White (1), Colour (2) * D50 (2) / Item.White (2),
               Colour (3) * D50 (3) / Item.White (3)]
         else Colour);
   begin
      if T.Kind = Matrix_TRC then
         declare
            M : Matrix renames Item.Inverse;
            Result : RGB;
         begin
            for J in 1 .. 3 loop
               Result (J) := Invert (Item.Floats, T.TRC (J),
                                     Clip (M (3 * J - 2) * C (1) + M (3 * J - 1) * C (2) + M (3 * J) * C (3)));
            end loop;
            return Result;
         end;
      end if;
      declare
         P : XYZ;
         V : Channel_Values := [others => 0.0];
      begin
         --  Encode the connection space.
         if Item.Lab_PCS then
            declare
               function F (X : Long_Float) return Long_Float is
                 (if X > (6.0 / 29.0) ** 3 then Math."**" (X, 1.0 / 3.0) else X * 841.0 / 108.0 + 4.0 / 29.0);
               Fx : constant Long_Float := F (C (1) / D50 (1));
               Fy : constant Long_Float := F (C (2) / D50 (2));
               Fz : constant Long_Float := F (C (3) / D50 (3));
               L  : constant Long_Float := 116.0 * Fy - 16.0;
               A  : constant Long_Float := 500.0 * (Fx - Fy);
               B  : constant Long_Float := 200.0 * (Fy - Fz);
            begin
               if T.Legacy then
                  P := [L / 100.0 * 65_280.0 / 65_535.0, (A + 128.0) * 256.0 / 65_535.0,
                        (B + 128.0) * 256.0 / 65_535.0];
               else
                  P := [L / 100.0, (A + 128.0) / 255.0, (B + 128.0) / 255.0];
               end if;
            end;
         else
            P := [C (1) * 32_768.0 / 65_535.0, C (2) * 32_768.0 / 65_535.0, C (3) * 32_768.0 / 65_535.0];
         end if;
         P := [Clip (P (1)), Clip (P (2)), Clip (P (3))];
         if T.B_To_A then
            --  lutBtoA: B curves, matrix (after its M curves come the grid), A curves.
            for J in 1 .. 3 loop
               P (J) := Apply (Item.Floats, T.B_Curves (J), P (J));
            end loop;
            if T.Has_Matrix then
               declare
                  M : Matrix renames T.Mix;
                  Q : XYZ;
               begin
                  for J in 1 .. 3 loop
                     Q (J) := Clip (M (3 * J - 2) * P (1) + M (3 * J - 1) * P (2) + M (3 * J) * P (3) + M (9 + J));
                  end loop;
                  for J in 1 .. 3 loop
                     P (J) := Apply (Item.Floats, T.M_Curves (J), Q (J));
                  end loop;
               end;
            end if;
            V (1 .. 3) := [P (1), P (2), P (3)];
            if T.Has_Grid then
               P := Lookup (Item.Floats, T, 3, V);
            end if;
            return [Apply (Item.Floats, T.A_Curves (1), P (1)), Apply (Item.Floats, T.A_Curves (2), P (2)),
                    Apply (Item.Floats, T.A_Curves (3), P (3))];
         end if;
         --  lut8 / lut16: matrix (XYZ only), input tables, grid, output tables.
         if T.Lut_Matrix then
            declare
               M : Matrix renames T.Mix;
            begin
               P := [Clip (M (1) * P (1) + M (2) * P (2) + M (3) * P (3)),
                     Clip (M (4) * P (1) + M (5) * P (2) + M (6) * P (3)),
                     Clip (M (7) * P (1) + M (8) * P (2) + M (9) * P (3))];
            end;
         end if;
         for K in 1 .. 3 loop
            V (K) := Apply (Item.Floats, T.A_Curves (K), P (K));
         end loop;
         P := Lookup (Item.Floats, T, 3, V);
         return [Apply (Item.Floats, T.B_Curves (1), P (1)), Apply (Item.Floats, T.B_Curves (2), P (2)),
                 Apply (Item.Floats, T.B_Curves (3), P (3))];
      end;
   end From_XYZ;

end Pdflib.Internal.ICC;
