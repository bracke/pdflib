with Ada.Strings.Unbounded;
with Ada.Characters.Conversions;
with Ada.Numerics.Long_Elementary_Functions;
with Pdflib.Internal.Field_Text;

separate (Pdflib.Page_Copies.Write)
function Stamp_Content (Choice : Positive; Width, Height, Unit : Long_Float) return String is
   use Ada.Numerics.Long_Elementary_Functions;
   use Ada.Strings.Wide_Wide_Unbounded;
   LF : constant Character := ASCII.LF;

   --  N in decimal, zeros in front up to Least digits.
   function Decimal (N : Long_Long_Integer; Least : Positive := 1) return Wide_Wide_String is
      Image : constant String := Long_Long_Integer'Image (N);
      Plain : constant String := Image (Image'First + 1 .. Image'Last);
   begin
      return Ada.Characters.Conversions.To_Wide_Wide_String ([1 .. Least - Natural'Min (Least, Plain'Length) => '0']
                                                             & Plain);
   end Decimal;

   --  Text with {page}, {pages} and {bates} replaced.
   function Expanded (Text : Wide_Wide_String) return Wide_Wide_String is
      Done : Unbounded_Wide_Wide_String;
      I : Positive := Text'First;
      function At_Here (Word : Wide_Wide_String) return Boolean is
        (I + Word'Length - 1 <= Text'Last and then Text (I .. I + Word'Length - 1) = Word);
   begin
      while I <= Text'Last loop
         if At_Here ("{pages}") then
            Append (Done, Decimal (Long_Long_Integer (Choices.Length)));
            I := I + 7;
         elsif At_Here ("{page}") then
            Append (Done, Decimal (Long_Long_Integer (Choice)));
            I := I + 6;
         elsif At_Here ("{bates}") then
            Append (Done, Decimal (Stamp.Bates_Start + Long_Long_Integer (Choice) - 1, Stamp.Bates_Digits));
            I := I + 7;
         else
            Append (Done, Text (I));
            I := I + 1;
         end if;
      end loop;
      return To_Wide_Wide_String (Done);
   end Expanded;

   --  Text as the font's glyphs, each four hexadecimal digits (Identity-H), and its width at size 1.
   procedure Glyphs (Text : Wide_Wide_String; Coded : out Ada.Strings.Unbounded.Unbounded_String;
                     Width : out Long_Float)
   is
      Hex : constant String := "0123456789ABCDEF";
      Units : constant Long_Float := Long_Float (Textrender.Fonts.Units_Per_Em (Face));
   begin
      Coded := Ada.Strings.Unbounded.To_Unbounded_String ("<");
      Width := 0.0;
      for C of Text loop
         declare
            G : constant Natural := Glyph_Of (C);
         begin
            Ada.Strings.Unbounded.Append
              (Coded, [Hex (1 + G / 4096 mod 16), Hex (1 + G / 256 mod 16), Hex (1 + G / 16 mod 16),
                       Hex (1 + G mod 16)]);
            Width := Width + Long_Float (Textrender.Fonts.Advance_Width (Face, G)) / Units;
         end;
      end loop;
      Ada.Strings.Unbounded.Append (Coded, ">");
   end Glyphs;

   Margin : constant Long_Float := Long_Float'Min (36.0 / Unit, Long_Float'Min (Width, Height) / 8.0);
   Done : Ada.Strings.Unbounded.Unbounded_String;
begin
   for K in Stamp.Stamps.First_Index .. Stamp.Stamps.Last_Index loop
      declare
         Item : constant Page_Stamp := Stamp.Stamps (K);
         Lossy : Boolean;
         Full : constant Wide_Wide_String := Expanded (To_Wide_Wide_String (Item.Text));
         Text : constant String := (if Embedded then "" else Internal.Field_Text.Win_Ansi (Full, Lossy));
         Coded : Ada.Strings.Unbounded.Unbounded_String;
         One : Long_Float := (if Embedded then 0.0 else Internal.Field_Text.Width (Text, 1.0));
         Diagonal : constant Long_Float := Sqrt (Width * Width + Height * Height);
         Size : Long_Float;
         Wide : Long_Float;
         Cos_A : Long_Float := 1.0;
         Sin_A : Long_Float := 0.0;
         X, Y : Long_Float;
      begin
         if Embedded then
            Glyphs (Full, Coded, One);
         else
            Coded := Ada.Strings.Unbounded.To_Unbounded_String (Internal.Field_Text.Literal (Text));
         end if;
         Size := (if Item.Place = Across and then Item.Size = 0.0 and then One > 0.0
                  then Long_Float'Min (0.8 * Diagonal / One, Long_Float'Min (Width, Height) / 3.0)
                  else Item.Size / Unit);
         Wide := One * Size;
         if Full'Length > 0 then
            case Item.Place is
               when Across =>
                  Cos_A := Width / Diagonal;
                  Sin_A := Height / Diagonal;
                  --  The text's middle, a third of its size above the baseline, at the page's middle.
                  X := Width / 2.0 - Wide / 2.0 * Cos_A + 0.35 * Size * Sin_A;
                  Y := Height / 2.0 - Wide / 2.0 * Sin_A - 0.35 * Size * Cos_A;
               when Top_Left | Bottom_Left => X := Margin;
               when Top_Center | Bottom_Center => X := (Width - Wide) / 2.0;
               when Top_Right | Bottom_Right => X := Width - Margin - Wide;
            end case;
            case Item.Place is
               when Top_Left | Top_Center | Top_Right => Y := Height - Margin - 0.72 * Size;
               when Bottom_Left | Bottom_Center | Bottom_Right => Y := Margin;
               when Across => null;
            end case;
            Ada.Strings.Unbounded.Append (Done, "q" & LF);
            if Item.Opacity < 1.0 then
               Ada.Strings.Unbounded.Append (Done, "/G" & Decimal_Image (K) & " gs" & LF);
            end if;
            Ada.Strings.Unbounded.Append
              (Done, Fixed (Item.Gray) & " g" & LF & "BT /Helv " & Fixed (Size) & " Tf " & Fixed (Cos_A) & " "
               & Fixed (Sin_A) & " " & Fixed (-Sin_A) & " " & Fixed (Cos_A) & " " & Fixed (X) & " " & Fixed (Y)
               & " Tm " & Ada.Strings.Unbounded.To_String (Coded) & " Tj ET" & LF & "Q" & LF);
         end if;
      end;
   end loop;
   return Ada.Strings.Unbounded.To_String (Done);
end Stamp_Content;
