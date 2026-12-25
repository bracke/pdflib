with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Generated_Units; use Generated_Units;

--  src/pdflib-internal-word_break_data.ads from the Unicode Character Database files under
--  share/data/unicode (Word_Break, Extended_Pictographic, Script, Line_Break and General_Category),
--  and src/pdflib-internal-dictionary_data.ads from the ICU dictionaries under share/data/icu
--  (Dictionaries, a subunit).
--
--  Every code point gets one class value: its Word_Break value (0 .. 18, in the order of Break_Names),
--  plus 32 when it is Extended_Pictographic, plus 64 times its dictionary (1 Thai, 2 Lao, 3 Khmer,
--  4 Myanmar) when it is in that script and Line_Break=SA (ICU's [[:Thai:]&[:LineBreak=SA:]] and so
--  on), plus 512 when it is such a dictionary character with General_Category M (ICU's mark set).
--  The unit lists the maximal ranges of equal nonzero class values.
separate (Import_Assets)
procedure Word_Breaks is
   Dir : constant String := "share/data/unicode/";
   Max_Code : constant := 16#10FFFF#;

   type Natural_Table is array (0 .. Max_Code) of Natural;
   type Natural_Access is access Natural_Table;
   Value : constant Natural_Access := new Natural_Table'[others => 0];
   Script : constant Natural_Access := new Natural_Table'[others => 0];   --  dictionary script, 0 for others
   Complex : constant Natural_Access := new Natural_Table'[others => 0];  --  1 for Line_Break=SA
   Mark : constant Natural_Access := new Natural_Table'[others => 0];     --  1 for General_Category M*

   --  The Word_Break values, in the order of their class values.
   Break_Names : constant array (0 .. 18) of Unbounded_String :=
     [To_Unbounded_String ("Other"), To_Unbounded_String ("CR"), To_Unbounded_String ("LF"),
      To_Unbounded_String ("Newline"), To_Unbounded_String ("Extend"), To_Unbounded_String ("ZWJ"),
      To_Unbounded_String ("Regional_Indicator"), To_Unbounded_String ("Format"),
      To_Unbounded_String ("Katakana"), To_Unbounded_String ("Hebrew_Letter"), To_Unbounded_String ("ALetter"),
      To_Unbounded_String ("Single_Quote"), To_Unbounded_String ("Double_Quote"),
      To_Unbounded_String ("MidNumLet"), To_Unbounded_String ("MidLetter"), To_Unbounded_String ("MidNum"),
      To_Unbounded_String ("Numeric"), To_Unbounded_String ("ExtendNumLet"), To_Unbounded_String ("WSegSpace")];

   --  The dictionary scripts, in the order of their numbers.
   Script_Names : constant array (1 .. 4) of Unbounded_String :=
     [To_Unbounded_String ("Thai"), To_Unbounded_String ("Lao"), To_Unbounded_String ("Khmer"),
      To_Unbounded_String ("Myanmar")];

   --  The value of the hexadecimal digits Text.
   function Hex (Text : String) return Natural is
      Result : Natural := 0;
   begin
      for C of Text loop
         Result := Result * 16 + (case C is
                                     when '0' .. '9' => Character'Pos (C) - Character'Pos ('0'),
                                     when 'A' .. 'F' => Character'Pos (C) - Character'Pos ('A') + 10,
                                     when 'a' .. 'f' => Character'Pos (C) - Character'Pos ('a') + 10,
                                     when others => raise Constraint_Error with "hex: " & Text);
      end loop;
      return Result;
   end Hex;

   --  Field Number (1-based) of the ';'-separated, '#'-commented line Line, trimmed ("" when absent).
   function Field (Line : String; Number : Positive) return String is
      Stop  : constant Natural :=
        (if Ada.Strings.Fixed.Index (Line, "#") = 0 then Line'Last else Ada.Strings.Fixed.Index (Line, "#") - 1);
      Start : Positive := Line'First;
      Count : Positive := 1;
   begin
      for K in Line'First .. Stop + 1 loop
         if K > Stop or else Line (K) = ';' then
            if Count = Number then
               return Ada.Strings.Fixed.Trim (Line (Start .. K - 1), Ada.Strings.Both);
            end if;
            Count := Count + 1;
            Start := K + 1;
         end if;
      end loop;
      return "";
   end Field;

   --  "First..Last" or "Code".
   procedure Code_Range (Text : String; First, Last : out Natural) is
      Dots : constant Natural := Ada.Strings.Fixed.Index (Text, "..");
   begin
      if Dots = 0 then
         First := Hex (Text);
         Last := First;
      else
         First := Hex (Text (Text'First .. Dots - 1));
         Last := Hex (Text (Dots + 2 .. Text'Last));
      end if;
   end Code_Range;

   --  Sets Table (C) to Number for every code point of the property file Text whose second field is Name.
   procedure Load (Text, Name : String; Table : Natural_Access; Number : Natural) is
      First, Last : Natural;
   begin
      for Line of Lines (Text) loop
         declare
            L : constant String := To_String (Line);
         begin
            if Field (L, 1) /= "" and then Field (L, 2) = Name then
               Code_Range (Field (L, 1), First, Last);
               for C in First .. Last loop
                  Table (C) := Number;
               end loop;
            end if;
         end;
      end loop;
   end Load;

   --  Reads General_Category M* from UnicodeData.txt (no ranges there have category M).
   procedure Load_Marks (Text : String) is
   begin
      for Line of Lines (Text) loop
         declare
            L        : constant String := To_String (Line);
            Category : constant String := Field (L, 3);
         begin
            if Category'Length = 2 and then Category (Category'First) = 'M' then
               Mark (Hex (Field (L, 1))) := 1;
            end if;
         end;
      end loop;
   end Load_Marks;

   --  Value: an Ada based literal for code points, decimal otherwise.
   function Hex_Token (Code : Natural) return String is
      Digits_Text : constant String := "0123456789ABCDEF";
      Hexed : Unbounded_String;
      V     : Natural := Code;
   begin
      loop
         Hexed := Digits_Text (V mod 16 + 1) & Hexed;
         V := V / 16;
         exit when V = 0;
      end loop;
      return "16#" & To_String (Hexed) & "#";
   end Hex_Token;

   W     : Writer;
   Decls : Unbounded_String;

   --  Appends the ranges of equal nonzero class values.
   procedure Put_Classes is
      Firsts, Lasts, Values : Text_Vectors.Vector;
      C : Natural := 0;
   begin
      while C <= Max_Code loop
         if Value (C) /= 0 then
            declare
               Start : constant Natural := C;
            begin
               while C < Max_Code and then Value (C + 1) = Value (Start) loop
                  C := C + 1;
               end loop;
               Firsts.Append (To_Unbounded_String (Hex_Token (Start)));
               Lasts.Append (To_Unbounded_String (Hex_Token (C)));
               Values.Append (To_Unbounded_String (Image (Value (Start))));
            end;
         end if;
         C := C + 1;
      end loop;
      Append (Decls, LF & "   --  Code points with a nonzero class value: ranges, ascending." & LF);
      Add_Array (W, Decls, "Class_First", "Natural_Array", Firsts);
      Append (Decls, LF & "   --  Last code point of each range." & LF);
      Add_Array (W, Decls, "Class_Last", "Natural_Array", Lasts);
      Append (Decls, LF & "   --  The class value of each range (see the unit's description)." & LF);
      Add_Array (W, Decls, "Class_Value", "Natural_Array", Values);
   end Put_Classes;

   --  Generates the dictionary data unit.
   procedure Dictionaries is separate;

   Break_Text   : constant String := Read (Dir & "WordBreakProperty.txt");
   Emoji_Text   : constant String := Read (Dir & "emoji-data.txt");
   Scripts_Text : constant String := Read (Dir & "Scripts.txt");
   Line_Text    : constant String := Read (Dir & "LineBreak.txt");
   Data_Text    : constant String := Read (Dir & "UnicodeData.txt");
   Pictographic : constant Natural_Access := new Natural_Table'[others => 0];
begin
   for K in 1 .. Break_Names'Last loop
      Load (Break_Text, To_String (Break_Names (K)), Value, K);
   end loop;
   Load (Emoji_Text, "Extended_Pictographic", Pictographic, 1);
   for K in Script_Names'Range loop
      Load (Scripts_Text, To_String (Script_Names (K)), Script, K);
   end loop;
   Load (Line_Text, "SA", Complex, 1);
   Load_Marks (Data_Text);
   for C in 0 .. Max_Code loop
      Value (C) := Value (C) + 32 * Pictographic (C);
      if Complex (C) = 1 and then Script (C) /= 0 then
         Value (C) := Value (C) + 64 * Script (C) + 512 * Mark (C);
      end if;
   end loop;
   Start (W, "Pdflib.Internal.Word_Break_Data", "Pdflib.Internal.Word_Break_Parts",
          "   type Natural_Array is array (Positive range <>) of Natural;" & LF);
   Append (Decls, LF & "   Version : constant String := ""17.0.0"";" & LF & LF
           & "   subtype Natural_Array is Pdflib.Internal.Word_Break_Parts.Natural_Array;" & LF);
   Put_Classes;
   Finish (W,
           Header
           & "--  Source: Unicode Character Database 17.0.0, share/data/unicode:" & LF
           & "--  WordBreakProperty.txt " & Hex_Digest (Break_Text) & LF
           & "--  emoji-data.txt " & Hex_Digest (Emoji_Text) & LF
           & "--  Scripts.txt " & Hex_Digest (Scripts_Text) & LF
           & "--  LineBreak.txt " & Hex_Digest (Line_Text) & LF
           & "--  UnicodeData.txt " & Hex_Digest (Data_Text) & LF
           & "--  Copyright Unicode, Inc., Unicode License v3 (share/data/unicode/LICENSE.txt)." & LF
           & "--  Class value: Word_Break (0 Other, 1 CR, 2 LF, 3 Newline, 4 Extend, 5 ZWJ," & LF
           & "--  6 Regional_Indicator, 7 Format, 8 Katakana, 9 Hebrew_Letter, 10 ALetter, 11 Single_Quote," & LF
           & "--  12 Double_Quote, 13 MidNumLet, 14 MidLetter, 15 MidNum, 16 Numeric, 17 ExtendNumLet," & LF
           & "--  18 WSegSpace), + 32 if Extended_Pictographic, + 64 * dictionary (1 Thai, 2 Lao, 3 Khmer," & LF
           & "--  4 Myanmar) for Line_Break=SA characters of that script, + 512 if such a character has" & LF
           & "--  General_Category M." & LF & LF,
           To_String (Decls));
   Dictionaries;
end Word_Breaks;
