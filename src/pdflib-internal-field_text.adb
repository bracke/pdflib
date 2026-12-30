with Ada.Strings.Wide_Wide_Unbounded;
with Ada.Characters.Latin_1;
with Ada.Strings.Unbounded;

package body Pdflib.Internal.Field_Text is

   use Ada.Strings.Unbounded;

   LF : constant Character := Ada.Characters.Latin_1.LF;

   --  Helvetica widths of the printable ASCII characters, from space, in thousandths of the size.
   ASCII_Widths : constant array (32 .. 126) of Natural :=
     [278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, 278,
      556, 556, 556, 556, 556, 556, 556, 556, 556, 556, 278, 278, 584, 584, 584, 556,
      1015, 667, 667, 722, 722, 667, 611, 778, 722, 278, 500, 667, 556, 833, 722, 778,
      667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 278, 278, 278, 469, 556,
      333, 556, 556, 500, 556, 556, 278, 556, 556, 222, 222, 500, 222, 833, 556, 556,
      556, 556, 333, 500, 278, 556, 500, 722, 500, 500, 500, 334, 260, 334, 584];

   --  The width of a WinAnsi byte from 16#A0# on, in thousandths of the size.
   function Latin_Width (Code : Natural) return Natural is
     (case Code is
         when 16#A0# | 16#CC# .. 16#CF# | 16#EC# .. 16#EF# => 278,
         when 16#C0# .. 16#C5# | 16#C8# .. 16#CB# | 16#DD# | 16#DE# => 667,
         when 16#C7# | 16#D0# | 16#D1# | 16#D9# .. 16#DC# => 722,
         when 16#D2# .. 16#D6# | 16#D8# => 778,
         when 16#D7# | 16#F7# => 584,
         when 16#DF# | 16#F8# => 611,
         when 16#C6# => 1_000,
         when 16#E6# => 889,
         when 16#E7# | 16#FD# | 16#FF# => 500,
         when others => 556);

   --  The width of one WinAnsi byte, in thousandths of the size.
   function Glyph_Width (C : Character) return Natural is
      Code : constant Natural := Character'Pos (C);
   begin
      case Code is
         when 32 .. 126 => return ASCII_Widths (Code);
         when 16#85# | 16#97# => return 1_000;
         when 16#91# | 16#92# => return 222;
         when 16#93# | 16#94# => return 333;
         when 16#95# => return 350;
         when 16#A0# .. 16#FF# => return Latin_Width (Code);
         when others => return 556;
      end case;
   end Glyph_Width;

   function Width (Text : String; Size : Long_Float) return Long_Float is
      Total : Natural := 0;
   begin
      for C of Text loop
         Total := Total + Glyph_Width (C);
      end loop;
      return Long_Float (Total) * Size / 1_000.0;
   end Width;

   function Real (Value : Long_Float) return String is
      Scaled : constant Long_Long_Integer := Long_Long_Integer (Value * 100.0);
      Whole : constant String := Long_Long_Integer'Image (abs Scaled / 100);
      Part : constant String := Long_Long_Integer'Image (100 + abs Scaled mod 100);
   begin
      return (if Scaled < 0 then "-" else "") & Whole (Whole'First + 1 .. Whole'Last) & "."
        & Part (Part'Last - 1 .. Part'Last);
   end Real;

   --  Whether a word of a content stream is a number: digits with at most one point and a leading sign.
   function Is_Number (Word : String) return Boolean is
     (Word'Length in 1 .. 32 and then (for all C of Word => C in '0' .. '9' | '.' | '-' | '+')
      and then (for some C of Word => C in '0' .. '9')
      and then (for all I in Word'First + 1 .. Word'Last => Word (I) not in '-' | '+')
      and then (for all I in Word'Range => Word (I) /= '.' or else
                  (for all J in I + 1 .. Word'Last => Word (J) /= '.')));

   --  The value of a word for which Is_Number holds.
   function Number (Word : String) return Long_Float is
      Signed : constant Boolean := Word (Word'First) in '-' | '+';
      Digits_Part : constant String := Word ((if Signed then Word'First + 1 else Word'First) .. Word'Last);
      Whole : constant String := (if Digits_Part (Digits_Part'First) = '.' then "0" & Digits_Part else Digits_Part);
      Full : constant String :=
        (if (for some C of Whole => C = '.') then (if Whole (Whole'Last) = '.' then Whole & "0" else Whole)
         else Whole & ".0");
   begin
      return (if Word (Word'First) = '-' then -Long_Float'Value (Full) else Long_Float'Value (Full));
   end Number;

   function Style_Of (DA : String) return Style is
      Result : Style;
      type Number_Array is array (1 .. 4) of Long_Float;
      Stack : Number_Array := [others => 0.0];
      Count : Natural := 0;
      First : Positive := DA'First;

      procedure Token (Word : String) is
      begin
         if Word = "Tf" and then Count >= 1 then
            Result.Size := Long_Float'Max (0.0, Long_Float'Min (Stack (4), 1_000.0));
         elsif Word = "g" and then Count >= 1 then
            Result := (Result.Size, Stack (4), Stack (4), Stack (4));
         elsif Word = "rg" and then Count >= 3 then
            Result := (Result.Size, Stack (2), Stack (3), Stack (4));
         elsif Word = "k" and then Count >= 4 then
            Result := (Result.Size, (1.0 - Stack (1)) * (1.0 - Stack (4)), (1.0 - Stack (2)) * (1.0 - Stack (4)),
                       (1.0 - Stack (3)) * (1.0 - Stack (4)));
         end if;
         if Is_Number (Word) then
            Stack := [Stack (2), Stack (3), Stack (4), Number (Word)];
            Count := Natural'Min (4, Count + 1);
         else
            Count := 0;
         end if;
      end Token;
   begin
      for I in DA'Range loop
         if DA (I) in ' ' | LF | ASCII.CR | ASCII.HT | ASCII.FF | ASCII.NUL | '/' | '[' | ']' then
            if I > First then
               Token (DA (First .. I - 1));
            end if;
            First := I + 1;
         end if;
      end loop;
      if First <= DA'Last then
         Token (DA (First .. DA'Last));
      end if;
      Result.Red := Long_Float'Max (0.0, Long_Float'Min (1.0, Result.Red));
      Result.Green := Long_Float'Max (0.0, Long_Float'Min (1.0, Result.Green));
      Result.Blue := Long_Float'Max (0.0, Long_Float'Min (1.0, Result.Blue));
      return Result;
   end Style_Of;

   function Win_Ansi (Text : Wide_Wide_String; Lossy : out Boolean) return String is
      Result : String (1 .. Text'Length);
      function Code (C : Wide_Wide_Character) return Character is
         Value : constant Natural := Wide_Wide_Character'Pos (C);
      begin
         case Value is
            when 9 | 10 | 13 | 32 .. 126 | 16#A0# .. 16#FF# => return Character'Val (Value);
            when 16#20AC# => return Character'Val (16#80#);
            when 16#2026# => return Character'Val (16#85#);
            when 16#2018# => return Character'Val (16#91#);
            when 16#2019# => return Character'Val (16#92#);
            when 16#201C# => return Character'Val (16#93#);
            when 16#201D# => return Character'Val (16#94#);
            when 16#2022# => return Character'Val (16#95#);
            when 16#2013# => return Character'Val (16#96#);
            when 16#2014# => return Character'Val (16#97#);
            when others =>
               Lossy := True;
               return '?';
         end case;
      end Code;
   begin
      Lossy := False;
      for I in Text'Range loop
         Result (I - Text'First + 1) := Code (Text (I));
      end loop;
      return Result;
   end Win_Ansi;

   function Literal (Text : String) return String is
      Result : Unbounded_String := To_Unbounded_String ("(");
   begin
      for C of Text loop
         if C in '(' | ')' | '\' then
            Append (Result, '\' & C);
         elsif Character'Pos (C) < 32 then
            declare
               Code : constant Natural := Character'Pos (C);
            begin
               Append (Result, '\' & Character'Val (48 + Code / 64) & Character'Val (48 + Code / 8 mod 8)
                       & Character'Val (48 + Code mod 8));
            end;
         else
            Append (Result, C);
         end if;
      end loop;
      Append (Result, ')');
      return To_String (Result);
   end Literal;

   function Content
     (Text : Wide_Wide_String; DA : String; Width, Height : Long_Float; Quadding : Natural; Multiline : Boolean;
      Lossy : out Boolean; Font : access constant Embedded_Fonts.Face := null;
      Display : Embedded_Fonts.Display_Function := null) return String
     with SPARK_Mode => Off
   is
      use type Embedded_Fonts.Display_Function;
      WLF : constant Wide_Wide_Character := Wide_Wide_Character'Val (10);
      WCR : constant Wide_Wide_Character := Wide_Wide_Character'Val (13);
      WHT : constant Wide_Wide_Character := Wide_Wide_Character'Val (9);
      Look : constant Style := Style_Of (DA);

      --  In Helvetica the text is first made WinAnsi, one character per byte.
      function Prepared return Wide_Wide_String is
      begin
         if Font = null then
            declare
               Bytes : constant String := Win_Ansi (Text, Lossy);
            begin
               return [for C of Bytes => Wide_Wide_Character'Val (Character'Pos (C))];
            end;
         end if;
         Lossy := not Font.Draws ([for C of Text => (if C in WLF | WCR | WHT then ' ' else C)]);
         return Text;
      end Prepared;

      Wide : constant Wide_Wide_String := Prepared;
      Size : constant Long_Float :=
        (if Look.Size > 0.0 then Look.Size
         elsif Multiline then 10.0
         else Long_Float'Min (12.0, Long_Float'Max (4.0, (Height - 4.0) * 0.8)));
      Room : constant Long_Float := Long_Float'Max (1.0, Width - 4.0);
      Leading : constant Long_Float := 1.15 * Size;
      Result : Unbounded_String;
      Baseline : Long_Float :=
        (if Multiline then Height - 2.0 - 0.85 * Size else (Height - 0.925 * Size) / 2.0 + 0.207 * Size);
      Shown : Natural := 0;

      function Bytes_Of (Part : Wide_Wide_String) return String is
        ([for C of Part => Character'Val (Wide_Wide_Character'Pos (C))]);

      function Measure (Part : Wide_Wide_String) return Long_Float is
        (if Font = null then Field_Text.Width (Bytes_Of (Part), Size) else Font.Width (Part) * Size);

      procedure Line (Part : Wide_Wide_String) is
         Drawn : constant Wide_Wide_String :=
           (if Font /= null and then Display /= null then Display (Part) else Part);
         X : constant Long_Float :=
           (case Quadding is
               when 1 => (Width - Measure (Drawn)) / 2.0,
               when 2 => Width - 2.0 - Measure (Drawn),
               when others => 2.0);
      begin
         if Shown > 0 and then Baseline < -Size then
            return;
         end if;
         Append (Result, "1 0 0 1 " & Real (X) & " " & Real (Baseline) & " Tm "
                 & (if Font = null then Literal (Bytes_Of (Drawn)) else Font.Shown (Drawn)) & " Tj" & LF);
         Baseline := Baseline - Leading;
         Shown := Shown + 1;
      end Line;

      --  Breaks a paragraph into lines that fit Room, at spaces when it can.
      procedure Paragraph (Part : Wide_Wide_String) is
         First : Positive := Part'First;
      begin
         if Part'Length = 0 then
            Line ("");
            return;
         end if;
         while First <= Part'Last loop
            declare
               Last : Natural := First;
               Break : Natural := 0;
            begin
               while Last < Part'Last and then Measure (Part (First .. Last + 1)) <= Room loop
                  Last := Last + 1;
                  if Part (Last) = ' ' then
                     Break := Last;
                  end if;
               end loop;
               if Last < Part'Last and then Break > First then
                  Last := Break;
               end if;
               Line (Part (First .. Last));
               First := Last + 1;
            end;
         end loop;
      end Paragraph;
   begin
      Append (Result, "/Tx BMC" & LF & "q" & LF & "1 1 " & Real (Width - 2.0) & " " & Real (Height - 2.0)
              & " re W n" & LF & "BT" & LF & "/Helv " & Real (Size) & " Tf" & LF & Real (Look.Red) & " "
              & Real (Look.Green) & " " & Real (Look.Blue) & " rg" & LF);
      if Multiline then
         declare
            use Ada.Strings.Wide_Wide_Unbounded;
            Normal : Unbounded_Wide_Wide_String;
            First : Positive := 1;
         begin
            for I in Wide'Range loop
               if Wide (I) /= WCR then
                  Append (Normal, Wide (I));
               elsif I = Wide'Last or else Wide (I + 1) /= WLF then
                  Append (Normal, WLF);
               end if;
            end loop;
            declare
               Lines : constant Wide_Wide_String := To_Wide_Wide_String (Normal) & WLF;
            begin
               for I in Lines'Range loop
                  if Lines (I) = WLF then
                     Paragraph (Lines (First .. I - 1));
                     First := I + 1;
                  end if;
               end loop;
            end;
         end;
      else
         Line ([for C of Wide => (if C in WLF | WCR | WHT then ' ' else C)]);
      end if;
      Append (Result, "ET" & LF & "Q" & LF & "EMC" & LF);
      return To_String (Result);
   end Content;

end Pdflib.Internal.Field_Text;
