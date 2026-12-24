with Ada.Strings.Unbounded;

package body Pdflib.Testing.ICC_Builder is

   use Ada.Strings.Unbounded;

   function U8 (V : Natural) return String is [1 => Character'Val (V mod 256)];
   function U16 (V : Natural) return String is (U8 (V / 256) & U8 (V));
   function U32 (V : Natural) return String is (U16 (V / 65_536) & U16 (V mod 65_536));

   function S15 (V : Long_Float) return String is
      Fixed : constant Long_Long_Integer := Long_Long_Integer (Long_Float'Rounding (V * 65_536.0));
      Bits  : constant Long_Long_Integer := (if Fixed < 0 then Fixed + 2 ** 32 else Fixed);
   begin
      return U16 (Natural (Bits / 65_536)) & U16 (Natural (Bits mod 65_536));
   end S15;

   function Pad (Data : String) return String is (Data & [1 .. (4 - Data'Length mod 4) mod 4 => Character'Val (0)]);

   function XYZ_Tag (X, Y, Z : Long_Float) return String is ("XYZ " & U32 (0) & S15 (X) & S15 (Y) & S15 (Z));

   function Curve_Tag (Curve : Curve_Kind) return String is
     (case Curve is
         when Linear => "curv" & U32 (0) & U32 (0),
         when Gamma_2 => Pad ("curv" & U32 (0) & U32 (1) & U16 (512)),
         when Quarter => Pad ("curv" & U32 (0) & U32 (3) & U16 (0) & U16 (16_384) & U16 (65_535)),
         when Parametric =>
            "para" & U32 (0) & U16 (3) & U16 (0) & S15 (2.4) & S15 (1.0 / 1.055) & S15 (0.055 / 1.055)
            & S15 (1.0 / 12.92) & S15 (0.040_45));

   type Tag is record
      Name : String (1 .. 4);
      Data : Unbounded_String;
   end record;

   type Tag_List is array (Positive range <>) of Tag;

   function T (Name : String; Data : String) return Tag is ((Name, To_Unbounded_String (Pad (Data))));

   --  A whole profile: header, tag table and tag data.
   function Assemble
     (Class, Space, PCS : String; Tags : Tag_List; Version : Positive := 2; Fault : Defect := Intact) return String
   is
      Table_End : constant Natural := 132 + 12 * Tags'Length;
      Table     : Unbounded_String;
      Body_Data : Unbounded_String;
      At_Data   : Natural := Table_End;
   begin
      for K in Tags'Range loop
         Append (Table, Tags (K).Name
                 & U32 (if Fault = Bad_Offset and then K = Tags'Last then 16#7FFF_0000# else At_Data)
                 & U32 (Length (Tags (K).Data)));
         Append (Body_Data, Tags (K).Data);
         At_Data := At_Data + Length (Tags (K).Data);
      end loop;
      declare
         Whole : constant String :=
           U32 (At_Data) & U32 (0) & U8 (Version) & U8 (16#20#) & U16 (0)
           & (if Fault = Device_Link then "link" else Class) & (if Fault = Lab_Data then "Lab " else Space) & PCS
           & [1 .. 12 => Character'Val (0)] & (if Fault = No_Signature then "xxxx" else "acsp")
           & [1 .. 24 => Character'Val (0)] & U32 (0)
           & S15 (0.9642) & S15 (1.0) & S15 (0.8249) & [1 .. 48 => Character'Val (0)]
           & U32 (Tags'Length) & To_String (Table) & To_String (Body_Data);
      begin
         return (if Fault = Truncated then Whole (Whole'First .. Whole'First + Whole'Length / 2) else Whole);
      end;
   end Assemble;

   function RGB_Matrix (Curve : Curve_Kind := Linear; Fault : Defect := Intact; Version : Positive := 2)
                        return String is
     (Assemble ("mntr", "RGB ", "XYZ ",
                [T ("wtpt", XYZ_Tag (0.9642, 1.0, 0.8249)),
                 T ("rXYZ", XYZ_Tag (0.4361, 0.2225, 0.0139)),
                 T ("gXYZ", XYZ_Tag (0.3851, 0.7169, 0.0971)),
                 T ("bXYZ", XYZ_Tag (0.1431, 0.0606, 0.7141)),
                 T ("rTRC", Curve_Tag (Curve)), T ("gTRC", Curve_Tag (Curve)), T ("bTRC", Curve_Tag (Curve))],
                Version, Fault));

   function Gray (Curve : Curve_Kind := Linear) return String is
     (Assemble ("mntr", "GRAY", "XYZ ", [T ("wtpt", XYZ_Tag (0.9642, 1.0, 0.8249)), T ("kTRC", Curve_Tag (Curve))]));

   function Identity_16 (Count : Positive) return String is
     [for I in 1 .. 4 * Count => Character'Val (if I mod 4 in 1 | 2 then 0 else 255)];

   function CMYK_Lut16 return String is
      Grid : Unbounded_String;
   begin
      --  Points with the last input (K) fastest.
      for C in 0 .. 1 loop
         for M in 0 .. 1 loop
            for Y in 0 .. 1 loop
               for K in 0 .. 1 loop
                  Append (Grid, U16 ((1 - K) * 16#FF00#) & U16 (16#8000#) & U16 (16#8000#));
               end loop;
            end loop;
         end loop;
      end loop;
      return Assemble
        ("prtr", "CMYK", "Lab ",
         [T ("wtpt", XYZ_Tag (0.9642, 1.0, 0.8249)),
          T ("A2B0", "mft2" & U32 (0) & U8 (4) & U8 (3) & U8 (2) & U8 (0)
                     & S15 (1.0) & S15 (0.0) & S15 (0.0) & S15 (0.0) & S15 (1.0) & S15 (0.0) & S15 (0.0) & S15 (0.0)
                     & S15 (1.0) & U16 (2) & U16 (2) & Identity_16 (4) & To_String (Grid) & Identity_16 (3))]);
   end CMYK_Lut16;

   function CMYK_AtoB (Grid : Positive := 2; Claimed : Natural := 0) return String is
      Declared : constant Positive := (if Claimed = 0 then Grid else Claimed);
      Points : constant Natural := Grid ** 4;
      Values : Unbounded_String;
      Linear_Curves : constant String := Curve_Tag (Linear) & Curve_Tag (Linear) & Curve_Tag (Linear);
      Matrix : constant String :=
        S15 (0.9642) & S15 (0.0) & S15 (0.0) & S15 (0.0) & S15 (1.0) & S15 (0.0) & S15 (0.0) & S15 (0.0)
        & S15 (0.8249) & S15 (0.0) & S15 (0.0) & S15 (0.0);
      At_B      : constant Natural := 32;
      At_Matrix : constant Natural := At_B + Linear_Curves'Length;
      At_M      : constant Natural := At_Matrix + Matrix'Length;
      At_Grid   : constant Natural := At_M + Linear_Curves'Length;
      At_A      : constant Natural := At_Grid + 20 + Points * 6;
   begin
      for P in 0 .. Points - 1 loop
         declare
            K     : constant Long_Float := Long_Float (P mod Grid) / Long_Float (Grid - 1);
            Value : constant Natural := Natural (Long_Float'Rounding ((1.0 - K) * 32_768.0));
         begin
            Append (Values, U16 (Value) & U16 (Value) & U16 (Value));
         end;
      end loop;
      return Assemble
        ("prtr", "CMYK", "XYZ ",
         [T ("wtpt", XYZ_Tag (0.9642, 1.0, 0.8249)),
          T ("A2B1", "mAB " & U32 (0) & U8 (4) & U8 (3) & U16 (0) & U32 (At_B) & U32 (At_Matrix) & U32 (At_M)
                     & U32 (At_Grid) & U32 (At_A) & Linear_Curves & Matrix & Linear_Curves
                     & U8 (Declared) & U8 (Declared) & U8 (Declared) & U8 (Declared)
                     & [1 .. 12 => Character'Val (0)]
                     & U8 (2) & U8 (0) & U16 (0) & To_String (Values)
                     & Curve_Tag (Linear) & Curve_Tag (Linear) & Curve_Tag (Linear) & Curve_Tag (Gamma_2))],
         Version => 4);
   end CMYK_AtoB;

   function RGB_Lut8 return String is
      Identity : constant String := [for I in 1 .. 256 => Character'Val (I - 1)];
      Grid     : Unbounded_String;
   begin
      for R in 0 .. 1 loop
         for G in 0 .. 1 loop
            for B in 0 .. 1 loop
               Append (Grid, U8 (255 * R) & U8 (128) & U8 (128));
            end loop;
         end loop;
      end loop;
      return Assemble
        ("mntr", "RGB ", "Lab ",
         [T ("wtpt", XYZ_Tag (0.9642, 1.0, 0.8249)),
          T ("A2B0", "mft1" & U32 (0) & U8 (3) & U8 (3) & U8 (2) & U8 (0)
                     & S15 (1.0) & S15 (0.0) & S15 (0.0) & S15 (0.0) & S15 (1.0) & S15 (0.0) & S15 (0.0) & S15 (0.0)
                     & S15 (1.0) & Identity & Identity & Identity & To_String (Grid)
                     & Identity & Identity & Identity)]);
   end RGB_Lut8;

   function Gray_Intents (Tags : String := "012"; White : Long_Float := 0.8) return String is
      --  A gray lut16 giving L* (version 2 encoding: 100 at 0xFF00) everywhere.
      function Constant_Lut (L : Natural) return String is
         Code : constant String := U16 (L * 16#FF00# / 100) & U16 (16#8000#) & U16 (16#8000#);
      begin
         return "mft2" & U32 (0) & U8 (1) & U8 (3) & U8 (2) & U8 (0)
           & S15 (1.0) & S15 (0.0) & S15 (0.0) & S15 (0.0) & S15 (1.0) & S15 (0.0) & S15 (0.0) & S15 (0.0)
           & S15 (1.0) & U16 (2) & U16 (2) & Identity_16 (1) & Code & Code & Identity_16 (3);
      end Constant_Lut;
      List  : Tag_List (1 .. 1 + Tags'Length);
      Count : Positive := 1;
   begin
      List (1) := T ("wtpt", XYZ_Tag (0.9642 * White, White, 0.8249 * White));
      for Digit of Tags loop
         Count := Count + 1;
         List (Count) :=
           T ("A2B" & Digit, Constant_Lut (case Digit is when '0' => 25, when '1' => 50, when others => 75));
      end loop;
      return Assemble ("mntr", "GRAY", "Lab ", List);
   end Gray_Intents;

   function RGB_Output_Lut (Tags : String := "01"; White : Long_Float := 0.8) return String is
      --  A lut16 from Lab: Perceptual a constant 0.25, else the L* axis on every output.
      function Lut (Constant_Quarter : Boolean) return String is
         Grid : Unbounded_String;
      begin
         for L in 0 .. 1 loop
            for A in 0 .. 1 loop
               for B in 0 .. 1 loop
                  declare
                     V : constant Natural := (if Constant_Quarter then 16#4000# else L * 16#FFFF#);
                  begin
                     Append (Grid, U16 (V) & U16 (V) & U16 (V));
                  end;
               end loop;
            end loop;
         end loop;
         return "mft2" & U32 (0) & U8 (3) & U8 (3) & U8 (2) & U8 (0)
           & S15 (1.0) & S15 (0.0) & S15 (0.0) & S15 (0.0) & S15 (1.0) & S15 (0.0) & S15 (0.0) & S15 (0.0)
           & S15 (1.0) & U16 (2) & U16 (2) & Identity_16 (3) & To_String (Grid) & Identity_16 (3);
      end Lut;
      List  : Tag_List (1 .. 1 + Tags'Length);
      Count : Positive := 1;
   begin
      List (1) := T ("wtpt", XYZ_Tag (0.9642 * White, White, 0.8249 * White));
      for Digit of Tags loop
         Count := Count + 1;
         List (Count) := T ("B2A" & Digit, Lut (Digit = '0'));
      end loop;
      return Assemble ("prtr", "RGB ", "Lab ", List);
   end RGB_Output_Lut;

   function CMYK_Press (Tags : String := "1") return String is
      type Lab is array (1 .. 3) of Long_Float;
      Paper : constant Lab := [95.0, 0.0, -2.0];
      Inks  : constant array (1 .. 4) of Lab :=
        [[-40.0, -37.0, -48.0], [-47.0, 74.0, -1.0], [-6.0, -5.0, 92.0], [-79.0, 0.0, 2.0]];

      --  Version 2 lut16 Lab: L* 100 at 0xFF00, a* and b* 0 at 0x8000.
      function Code (V : Long_Float; Lightness : Boolean) return String is
        (U16 (Natural (Long_Float'Rounding
           (if Lightness then Long_Float'Min (100.0, Long_Float'Max (0.0, V)) * 652.8
            else (Long_Float'Min (127.0, Long_Float'Max (-128.0, V)) + 128.0) * 256.0))));

      function Lut (Shift : Long_Float) return String is
         Grid : Unbounded_String;
      begin
         for C in 0 .. 1 loop
            for M in 0 .. 1 loop
               for Y in 0 .. 1 loop
                  for K in 0 .. 1 loop   --  the last input fastest
                     declare
                        On    : constant array (1 .. 4) of Natural := [C, M, Y, K];
                        Value : Lab := Paper;
                     begin
                        Value (1) := Value (1) - Shift;
                        for Ink in On'Range loop
                           for J in Lab'Range loop
                              Value (J) := Value (J) + Long_Float (On (Ink)) * Inks (Ink) (J);
                           end loop;
                        end loop;
                        Append (Grid, Code (Value (1), True) & Code (Value (2), False) & Code (Value (3), False));
                     end;
                  end loop;
               end loop;
            end loop;
         end loop;
         return "mft2" & U32 (0) & U8 (4) & U8 (3) & U8 (2) & U8 (0)
           & S15 (1.0) & S15 (0.0) & S15 (0.0) & S15 (0.0) & S15 (1.0) & S15 (0.0) & S15 (0.0) & S15 (0.0)
           & S15 (1.0) & U16 (2) & U16 (2) & Identity_16 (4) & To_String (Grid) & Identity_16 (3);
      end Lut;

      List  : Tag_List (1 .. 1 + Tags'Length);
      Count : Positive := 1;
   begin
      List (1) := T ("wtpt", XYZ_Tag (0.9642, 1.0, 0.8249));
      for Digit of Tags loop
         Count := Count + 1;
         List (Count) := T ("A2B" & Digit, Lut (case Digit is when '0' => 20.0, when '1' => 0.0, when others => 40.0));
      end loop;
      return Assemble ("prtr", "CMYK", "Lab ", List);
   end CMYK_Press;

   function RGB_BtoA return String is
      Linear_Curves : constant String := Curve_Tag (Linear) & Curve_Tag (Linear) & Curve_Tag (Linear);
      Values        : Unbounded_String;
      At_B          : constant Natural := 32;
      At_Grid       : constant Natural := At_B + Linear_Curves'Length;
      At_A          : constant Natural := At_Grid + 20 + 8 * 6;
   begin
      for X in 0 .. 1 loop
         for Y in 0 .. 1 loop
            for Z in 0 .. 1 loop
               Append (Values, U16 (Y * 16#FFFF#) & U16 (Y * 16#FFFF#) & U16 (Y * 16#FFFF#));
            end loop;
         end loop;
      end loop;
      return Assemble
        ("mntr", "RGB ", "XYZ ",
         [T ("wtpt", XYZ_Tag (0.9642, 1.0, 0.8249)),
          T ("B2A1", "mBA " & U32 (0) & U8 (3) & U8 (3) & U16 (0) & U32 (At_B) & U32 (0) & U32 (0)
                     & U32 (At_Grid) & U32 (At_A) & Linear_Curves
                     & U8 (2) & U8 (2) & U8 (2) & [1 .. 13 => Character'Val (0)]
                     & U8 (2) & U8 (0) & U16 (0) & To_String (Values) & Linear_Curves)],
         Version => 4);
   end RGB_BtoA;

   function Gray_Parametric (Kind : Natural; Parameters : Parameter_List) return String is
      Values : Unbounded_String;
   begin
      for P of Parameters loop
         Append (Values, S15 (P));
      end loop;
      return Assemble ("mntr", "GRAY", "XYZ ", [T ("wtpt", XYZ_Tag (0.9642, 1.0, 0.8249)),
                                                T ("kTRC", "para" & U32 (0) & U16 (Kind) & U16 (0)
                                                           & To_String (Values))]);
   end Gray_Parametric;

   function RGB_Without_Blue_TRC return String is
     (Assemble ("mntr", "RGB ", "XYZ ",
                [T ("wtpt", XYZ_Tag (0.9642, 1.0, 0.8249)),
                 T ("rXYZ", XYZ_Tag (0.4361, 0.2225, 0.0139)),
                 T ("gXYZ", XYZ_Tag (0.3851, 0.7169, 0.0971)),
                 T ("bXYZ", XYZ_Tag (0.1431, 0.0606, 0.7141)),
                 T ("rTRC", Curve_Tag (Linear)), T ("gTRC", Curve_Tag (Linear))]));

end Pdflib.Testing.ICC_Builder;
