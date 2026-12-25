with Ada.Characters.Handling;

package body Pdflib.Internal.Appearance_Text is

   function Is_White (C : Byte) return Boolean is (C in 0 | 9 | 10 | 12 | 13 | 32);

   function Is_Delimiter (C : Byte) return Boolean is
     (Character'Val (C) in '(' | ')' | '<' | '>' | '[' | ']' | '{' | '}' | '/' | '%');

   --  A number in 0 .. 1 with four decimals, as content streams write numbers.
   function Image (Value : Long_Float) return String is
      Scaled   : constant Natural := Natural (Long_Float'Rounding (Value * 10_000.0));
      Fraction : constant String := Natural'Image (Scaled mod 10_000 + 10_000);
   begin
      return Character'Val (Character'Pos ('0') + Scaled / 10_000) & "."
        & Fraction (Fraction'First + 2 .. Fraction'Last);
   end Image;

   procedure Parse_DA (Bytes : Byte_Array; Value : out Default_Appearance; Valid : out Boolean) is
      Max_Operands : constant := 8;
      type Operand_Kind is (Number_Operand, Name_Operand);
      type Operand is record
         Kind   : Operand_Kind := Number_Operand;
         Number : Long_Float := 0.0;
         Name   : Unbounded_String;
      end record;
      Stack : array (1 .. Max_Operands) of Operand;
      Depth : Natural := 0;
      I     : Natural := Bytes'First;

      procedure Push (Item : Operand) is
      begin
         if Depth = Max_Operands then
            Stack (1 .. Max_Operands - 1) := Stack (2 .. Max_Operands);   --  only the last operands matter
            Depth := Max_Operands - 1;
         end if;
         Depth := Depth + 1;
         Stack (Depth) := Item;
      end Push;

      function Numbers_On_Top (N : Positive) return Boolean is
        (Depth >= N and then (for all K in Depth - N + 1 .. Depth => Stack (K).Kind = Number_Operand));

      --  A colour operator with N components on the stack.
      procedure Colour (N : Positive; Fill_Op, Stroke_Op : String) is
         Text : Unbounded_String;
      begin
         if not Numbers_On_Top (N) then
            return;
         end if;
         for K in Depth - N + 1 .. Depth loop
            if Stack (K).Number not in 0.0 .. 1.0 then
               Valid := False;
               return;
            end if;
            Append (Text, Image (Stack (K).Number) & " ");
         end loop;
         Value.Fill := Text & Fill_Op;
         Value.Stroke := Text & Stroke_Op;
      end Colour;

      procedure Run_Operator (Name : String) is
      begin
         if Name = "Tf" then
            if Depth >= 2 and then Stack (Depth).Kind = Number_Operand and then Stack (Depth - 1).Kind = Name_Operand
            then
               if Stack (Depth).Number not in 0.0 .. 10_000.0 then
                  Valid := False;
               else
                  Value.Font_Name := Stack (Depth - 1).Name;
                  Value.Size := Stack (Depth).Number;
               end if;
            end if;
         elsif Name = "g" then
            Colour (1, "g", "G");
         elsif Name = "rg" then
            Colour (3, "rg", "RG");
         elsif Name = "k" then
            Colour (4, "k", "K");
         end if;   --  any other operator is skipped with its operands
         Depth := 0;
      end Run_Operator;

      function Hex_Value (C : Byte) return Integer is
        (case Character'Val (C) is
            when '0' .. '9' => Natural (C) - Character'Pos ('0'),
            when 'A' .. 'F' => Natural (C) - Character'Pos ('A') + 10,
            when 'a' .. 'f' => Natural (C) - Character'Pos ('a') + 10,
            when others => -1);
      --  A name token at I ('/' and the name, #xx escapes decoded), pushed.
      procedure Read_Name is
         Name : Unbounded_String;
      begin
         I := I + 1;
         while I <= Bytes'Last and then not Is_White (Bytes (I)) and then not Is_Delimiter (Bytes (I)) loop
            if Character'Val (Bytes (I)) = '#' and then I + 2 <= Bytes'Last
              and then Hex_Value (Bytes (I + 1)) >= 0 and then Hex_Value (Bytes (I + 2)) >= 0
            then
               Append (Name, Character'Val (16 * Hex_Value (Bytes (I + 1)) + Hex_Value (Bytes (I + 2))));
               I := I + 3;
            else
               Append (Name, Character'Val (Bytes (I)));
               I := I + 1;
            end if;
         end loop;
         Push ((Kind => Name_Operand, Number => 0.0, Name => Name));
      end Read_Name;

      --  Whether the token ends at I: the end of the bytes, white space or a delimiter.
      function Token_Ends return Boolean is
        (I > Bytes'Last or else Is_White (Bytes (I)) or else Is_Delimiter (Bytes (I)));

      --  A number token at I, whose first character is C, pushed.
      procedure Read_Number (C : Byte) is
         Start    : constant Positive := I;
         Digit_Count   : Natural := 0;
         Points   : Natural := 0;
         Whole    : Long_Float := 0.0;
         Scale    : Long_Float := 1.0;
         Negative : constant Boolean := Character'Val (C) = '-';
      begin
         if Character'Val (C) in '+' | '-' then
            I := I + 1;
         end if;
         while I <= Bytes'Last and then Character'Val (Bytes (I)) in '0' .. '9' | '.' loop
            if Character'Val (Bytes (I)) = '.' then
               Points := Points + 1;
            elsif Digit_Count < 12 then
               Digit_Count := Digit_Count + 1;
               Whole := Whole * 10.0 + Long_Float (Natural (Bytes (I)) - Character'Pos ('0'));
               if Points > 0 then
                  Scale := Scale * 10.0;
               end if;
            else
               Valid := False;   --  more digits than any sensible DA needs
            end if;
            I := I + 1;
         end loop;
         if Digit_Count = 0 or else Points > 1 or else not Token_Ends then
            Valid := False;
         end if;
         pragma Assert (I > Start);
         Push ((Kind => Number_Operand, Number => (if Negative then -Whole else Whole) / Scale,
                Name => Null_Unbounded_String));
      end Read_Number;

      --  An operator token at I, run.
      procedure Read_Operator is
         Name : Unbounded_String;
      begin
         while I <= Bytes'Last and then Character'Val (Bytes (I)) in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '*'
           | ''' | '"'
         loop
            Append (Name, Character'Val (Bytes (I)));
            I := I + 1;
         end loop;
         if not Token_Ends then
            Valid := False;
         else
            Run_Operator (To_String (Name));
         end if;
      end Read_Operator;
   begin
      Value := (others => <>);
      Valid := True;
      while I <= Bytes'Last and then Valid loop
         declare
            C : constant Byte := Bytes (I);
         begin
            if Is_White (C) then
               I := I + 1;
            elsif Character'Val (C) = '%' then
               while I <= Bytes'Last and then Bytes (I) not in 10 | 13 loop
                  I := I + 1;
               end loop;
            elsif Character'Val (C) = '/' then
               Read_Name;
            elsif Character'Val (C) in '0' .. '9' | '+' | '-' | '.' then
               Read_Number (C);
            elsif Character'Val (C) in 'A' .. 'Z' | 'a' .. 'z' | '*' | ''' | '"' then
               Read_Operator;
            else
               Valid := False;   --  strings, arrays, dictionaries and other tokens
            end if;
         end;
      end loop;
   end Parse_DA;

   --  The standard 14 font names, by Fonts.Standard_Index: Courier and Helvetica.
   function Courier_Or_Helvetica (Index : Positive) return String is
     (case Index is
         when 1 => "Courier", when 2 => "Courier-Bold", when 3 => "Courier-Oblique",
         when 4 => "Courier-BoldOblique", when 6 => "Helvetica-Bold", when 7 => "Helvetica-Oblique",
         when 8 => "Helvetica-BoldOblique", when others => "Helvetica");

   --  The standard 14 font name of a Fonts.Standard_Index; Helvetica for 0.
   function Font_Name (Index : Natural) return String is
     (case Index is
         when 9 => "Times-Roman", when 10 => "Times-Bold", when 11 => "Times-Italic",
         when 12 => "Times-BoldItalic", when 13 => "Symbol", when 14 => "ZapfDingbats",
         when 1 .. 8 => Courier_Or_Helvetica (Index), when others => "Helvetica");

   --  The conventional AcroForm resource names of the standard fonts (ISO 32000-2 12.7.4.3), with their
   --  Fonts.Standard_Index.
   type Abbreviation is record
      Name  : String (1 .. 4);
      Index : Positive;
   end record;
   Abbreviations : constant array (1 .. 14) of Abbreviation :=
     [("Helv", 5), ("HeBo", 6), ("HeOb", 7), ("HeBO", 8), ("TiRo", 9), ("TiBo", 10), ("TiIt", 11),
      ("TiBI", 12), ("Cour", 1), ("CoBo", 2), ("CoOb", 3), ("CoBO", 4), ("Symb", 13), ("ZaDb", 14)];

   function Standard_Name (Resource_Name : String) return String is
   begin
      for A of Abbreviations loop
         if Resource_Name = A.Name then
            return Font_Name (A.Index);
         end if;
      end loop;
      return Font_Name (Fonts.Standard_Index (Resource_Name));
   end Standard_Name;

   --  The scalar of a numeric character reference's text ("#65", "#x41"); -1 when it is not one of a
   --  valid scalar. Entity starts with '#' and has at least two characters.
   function Numeric_Entity (Entity : Wide_Wide_String) return Integer is
      function Lower (C : Wide_Wide_Character) return Wide_Wide_Character is
        (if C in 'A' .. 'Z' then Wide_Wide_Character'Val (Wide_Wide_Character'Pos (C) + 32) else C);
      Hex_Form : constant Boolean := Lower (Entity (Entity'First + 1)) = 'x';
      Base     : constant Natural := (if Hex_Form then 16 else 10);
      Sum      : Natural := 0;
   begin
      for D of Entity ((if Hex_Form then Entity'First + 2 else Entity'First + 1) .. Entity'Last) loop
         declare
            L : constant Wide_Wide_Character := Lower (D);
            V : constant Integer :=
              (if L in '0' .. '9' then Wide_Wide_Character'Pos (L) - Character'Pos ('0')
               elsif Hex_Form and then L in 'a' .. 'f'
               then Wide_Wide_Character'Pos (L) - Character'Pos ('a') + 10
               else -1);
         begin
            if V < 0 or else Sum > 16#10FFFF# then
               Sum := Natural'Last;
               exit;
            end if;
            Sum := Sum * Base + V;
         end;
      end loop;
      return (if Sum in 1 .. 16#D7FF# | 16#E000# .. 16#10FFFF# then Sum else -1);
   end Numeric_Entity;

   --  The scalar of a character reference's text between '&' and ';'; -1 when it is none.
   function Entity_Value (Entity : Wide_Wide_String) return Integer is
     (if Entity = "amp" then Character'Pos ('&')
      elsif Entity = "lt" then Character'Pos ('<')
      elsif Entity = "gt" then Character'Pos ('>')
      elsif Entity = "quot" then Character'Pos ('"')
      elsif Entity = "apos" then Character'Pos (''')
      elsif Entity'Length >= 2 and then Entity (Entity'First) = '#' then Numeric_Entity (Entity)
      else -1);

   function Plain_Text (Rich : Wide_Wide_String) return Wide_Wide_String is
      LF     : constant Wide_Wide_Character := Wide_Wide_Character'Val (10);
      Output : Wide_Wide_String (1 .. Rich'Length + 1);
      Last   : Natural := 0;
      I      : Natural := Rich'First;

      procedure Put (C : Wide_Wide_Character) is
      begin
         if Last < Output'Last then
            Last := Last + 1;
            Output (Last) := C;
         end if;
      end Put;

      function Lower (C : Wide_Wide_Character) return Wide_Wide_Character is
        (if C in 'A' .. 'Z' then Wide_Wide_Character'Val (Wide_Wide_Character'Pos (C) + 32) else C);

      --  A tag at I ('<'): skipped, a line break put for </p>, </div> and <br>.
      procedure Read_Tag is
         Closing : Boolean := False;
         Name    : Wide_Wide_String (1 .. 8);
         Length  : Natural := 0;
      begin
         I := I + 1;
         if I <= Rich'Last and then Rich (I) = '/' then
            Closing := True;
            I := I + 1;
         end if;
         while I <= Rich'Last and then Lower (Rich (I)) in 'a' .. 'z' | '0' .. '9' | ':' loop
            if Length < Name'Last then
               Length := Length + 1;
               Name (Length) := Lower (Rich (I));
            end if;
            I := I + 1;
         end loop;
         while I <= Rich'Last and then Rich (I) /= '>' loop
            I := I + 1;
         end loop;
         I := I + 1;
         declare
            Tag : constant Wide_Wide_String := Name (1 .. Length);
         begin
            if (Closing and then (Tag = "p" or else Tag = "div")) or else (not Closing and then Tag = "br")
            then
               Put (LF);
            end if;
         end;
      end Read_Tag;

      --  A character reference at I ('&'), put as its scalar; any other '&' is kept as it is.
      procedure Read_Entity is
         Stop  : Natural := I + 1;
         Value : Integer := -1;
      begin
         while Stop <= Rich'Last and then Stop - I <= 10 and then Rich (Stop) /= ';' loop
            Stop := Stop + 1;
         end loop;
         if Stop <= Rich'Last and then Rich (Stop) = ';' then
            Value := Entity_Value (Rich (I + 1 .. Stop - 1));
         end if;
         if Value >= 0 then
            Put (Wide_Wide_Character'Val (Value));
            I := Stop + 1;
         else
            Put ('&');   --  not an entity: kept as it is
            I := I + 1;
         end if;
      end Read_Entity;
   begin
      while I <= Rich'Last loop
         declare
            C : constant Wide_Wide_Character := Rich (I);
         begin
            if C = '<' then
               Read_Tag;
            elsif C = '&' then
               Read_Entity;
            else
               Put ((if Wide_Wide_Character'Pos (C) in 9 | 10 | 13 then ' ' else C));
               I := I + 1;
            end if;
         end;
      end loop;
      --  No breaks at the end: a final paragraph's end tag adds no empty line.
      while Last > 0 and then Output (Last) = LF loop
         Last := Last - 1;
      end loop;
      return Output (1 .. Last);
   end Plain_Text;

   --  The standard stamp names (ISO 32000-2 Table 184).
   function Is_Standard_Stamp (Name : String) return Boolean is
     (Name in "Approved" | "Experimental" | "NotApproved" | "AsIs" | "Expired" | "NotForPublicRelease"
        | "Confidential" | "Final" | "Sold" | "Departmental" | "ForComment" | "TopSecret" | "Draft"
        | "ForPublicRelease");

   function Stamp_Label (Name : String) return String is
      Text : Unbounded_String;
   begin
      if not Is_Standard_Stamp (Name) then
         return Name;
      end if;
      for K in Name'Range loop
         if K > Name'First and then Name (K) in 'A' .. 'Z' then
            Append (Text, ' ');
         end if;
         Append (Text, Ada.Characters.Handling.To_Upper (Name (K)));
      end loop;
      return To_String (Text);
   end Stamp_Label;

   function Stamp_Colour (Name : String) return String is
     (if Name in "NotApproved" | "Expired" | "NotForPublicRelease" | "Confidential" | "TopSecret" then "0.8 0 0"
      elsif Name in "Approved" | "Final" | "ForPublicRelease" then "0 0.5 0"
      else "0 0 0.8");

   --  Records Code (Width, Found) for the character the font maps Glyph to,
   --  unless a code is known for it already (a known one without its glyph
   --  gives way to one with it).
   procedure Note_Code (Item : in out Encoder; Face : Fonts.Font; Glyph : Fonts.Glyph_Code; Code : Natural;
                        Width : Long_Float) is
      Mapping : Fonts.Text_Mapping;
   begin
      Fonts.Map_Text (Face, Glyph, Mapping);
      if Mapping.Count = 1 then
         declare
            Known : constant Code_Maps.Cursor := Item.Codes.Find (Mapping.Scalars (1));
         begin
            if not Code_Maps.Has_Element (Known) then
               Item.Codes.Insert (Mapping.Scalars (1), (Code, Width, Glyph.Found));
            elsif Glyph.Found and then not Code_Maps.Element (Known).Found then
               Item.Codes.Replace_Element (Known, (Code, Width, True));
            end if;
         end;
      end if;
   end Note_Code;

   --  The one-byte codes of a simple font (Next gives every width, Type3 ones too, in thousandths of text space).
   procedure Build_Widths (Item : in out Encoder; Face : Fonts.Font) is
   begin
      for C in Byte loop
         declare
            Glyph    : Fonts.Glyph_Code;
            Position : Natural := 1;
         begin
            Fonts.Next (Face, [1 => C], Position, Glyph);
            Item.Widths (C) := Glyph.Width;
            if not Item.Direct then
               Note_Code (Item, Face, Glyph, Natural (C), Item.Widths (C));
            end if;
         end;
      end loop;
   end Build_Widths;

   --  The two-byte codes of a composite font (one-byte and longer codes of its CMap are not used).
   procedure Build_Wide (Item : in out Encoder; Face : Fonts.Font) is
   begin
      for Code in 0 .. 65_535 loop
         declare
            Glyph    : Fonts.Glyph_Code;
            Position : Natural := 1;
         begin
            Fonts.Next (Face, [Byte (Code / 256), Byte (Code mod 256)], Position, Glyph);
            if Position = 3 and then Glyph.Length = 2 then
               Note_Code (Item, Face, Glyph, Code, Glyph.Width);
            end if;
         end;
      end loop;
   end Build_Wide;

   procedure Build (Item : out Encoder; Face : Fonts.Font) is
   begin
      Item := (Direct => False, Wide => Fonts.Is_Composite (Face), Codes => Code_Maps.Empty_Map,
               Widths => [others => 0.0]);
      if Item.Wide then
         Build_Wide (Item, Face);
      else
         Build_Widths (Item, Face);
      end if;
   end Build;

   procedure Build_Direct (Item : out Encoder; Face : Fonts.Font) is
   begin
      Item := (Direct => True, Wide => False, Codes => Code_Maps.Empty_Map, Widths => [others => 0.0]);
      Build_Widths (Item, Face);
   end Build_Direct;

   procedure Encode
     (Item    : Encoder;
      Text    : Wide_Wide_String;
      Lines   : Boolean;
      Glyphs  : out Glyph_Vectors.Vector;
      Missing : out Boolean)
   is
      Question : constant Code_Maps.Cursor := Item.Codes.Find (Character'Pos ('?'));
      Space_Code : constant Code_Maps.Cursor := Item.Codes.Find (32);
      K : Natural := Text'First;

      procedure Add (Kind : Glyph_Kind; Code : Code_Entry) is
      begin
         Glyphs.Append (Glyph'(Kind => Kind, Code => Code.Code, Wide => Item.Wide, Width => Code.Width));
      end Add;

      --  The glyph of scalar S in a direct (Latin-1 coded) encoder.
      procedure Add_Direct (S : Natural) is
      begin
         if S in 0 .. 255 and then S not in 9 | 10 | 13 then
            Add ((if S = 32 then Space else Normal), (S, Item.Widths (Byte (S)), True));
         elsif S not in 0 .. 31 then
            Missing := True;
         end if;
      end Add_Direct;

      --  The glyph of scalar S through the encoder's code map.
      procedure Add_Mapped (S : Natural) is
         Scalar : constant Natural := (if S in 9 | 10 | 13 then 32 else S);
         Found  : constant Code_Maps.Cursor := Item.Codes.Find (Scalar);
      begin
         if Code_Maps.Has_Element (Found) then
            Add ((if Scalar = 32 then Space else Normal), Code_Maps.Element (Found));
         elsif Scalar = 16#A0# and then Code_Maps.Has_Element (Space_Code) then
            Add (Normal, Code_Maps.Element (Space_Code));   --  a no-break space that does not break
         elsif Scalar < 32 then
            null;   --  other control characters show nothing
         else
            Missing := True;
            if Code_Maps.Has_Element (Question) then
               Add (Normal, Code_Maps.Element (Question));
            end if;
         end if;
      end Add_Mapped;
   begin
      Glyphs.Clear;
      Missing := False;
      while K <= Text'Last loop
         declare
            S : constant Natural := Wide_Wide_Character'Pos (Text (K));
         begin
            if S in 10 | 13 and then Lines then
               Glyphs.Append (Glyph'(Kind => Break, others => <>));
               if S = 13 and then K < Text'Last and then Wide_Wide_Character'Pos (Text (K + 1)) = 10 then
                  K := K + 1;
               end if;
            elsif Item.Direct then
               Add_Direct (S);
            else
               Add_Mapped (S);
            end if;
         end;
         K := K + 1;
      end loop;
   end Encode;

   function Width_Of (Glyphs : Glyph_Vectors.Vector; Item : Line) return Long_Float is
      Sum : Long_Float := 0.0;
   begin
      for K in Item.First .. Item.Last loop
         Sum := Sum + Glyphs (K).Width;
      end loop;
      return Sum;
   end Width_Of;

   function Layout (Glyphs : Glyph_Vectors.Vector; Width : Long_Float; Wrap : Boolean) return Line_Vectors.Vector is
      Lines      : Line_Vectors.Vector;
      N          : constant Natural := Natural (Glyphs.Length);
      Start      : Positive := 1;
      Current    : Long_Float := 0.0;
      Last_Space : Natural := 0;
      I          : Positive := 1;

      --  Start .. Stop without the spaces at its end.
      procedure Add_Trimmed (Stop : Natural) is
         Last : Natural := Stop;
      begin
         while Last >= Start and then Glyphs (Last).Kind = Space loop
            Last := Last - 1;
         end loop;
         Lines.Append (Line'(First => Start, Last => Last));
      end Add_Trimmed;
   begin
      while I <= N loop
         declare
            G : constant Glyph := Glyphs (I);
         begin
            if G.Kind = Break then
               Lines.Append (Line'(First => Start, Last => I - 1));
               Start := I + 1;
               Current := 0.0;
               Last_Space := 0;
               I := I + 1;
            elsif Wrap and then G.Kind = Normal and then I > Start and then Current + G.Width > Width then
               if Last_Space >= Start then
                  Add_Trimmed (Last_Space - 1);
                  Start := Last_Space + 1;
                  Current := Width_Of (Glyphs, (First => Start, Last => I - 1));
               else
                  Lines.Append (Line'(First => Start, Last => I - 1));   --  a word wider than the line
                  Start := I;
                  Current := 0.0;
               end if;
               Last_Space := 0;
            else
               if G.Kind = Space then
                  Last_Space := I;
               end if;
               Current := Current + G.Width;
               I := I + 1;
            end if;
         end;
      end loop;
      Lines.Append (Line'(First => Start, Last => N));
      return Lines;
   end Layout;

   function Hex (Glyphs : Glyph_Vectors.Vector; Item : Line) return String is
      Digit  : constant String := "0123456789ABCDEF";
      Wide   : constant Boolean := Item.Last >= Item.First and then Glyphs (Item.First).Wide;
      Result : String (1 .. (if Wide then 4 else 2) * Natural'Max (0, Item.Last - Item.First + 1) + 2);
      P      : Positive := 2;
   begin
      Result (1) := '<';
      for K in Item.First .. Item.Last loop
         if Wide then
            Result (P) := Digit (Glyphs (K).Code / 4_096 + 1);
            Result (P + 1) := Digit (Glyphs (K).Code / 256 mod 16 + 1);
            P := P + 2;
         end if;
         Result (P) := Digit (Glyphs (K).Code / 16 mod 16 + 1);
         Result (P + 1) := Digit (Glyphs (K).Code mod 16 + 1);
         P := P + 2;
      end loop;
      Result (Result'Last) := '>';
      return Result;
   end Hex;

end Pdflib.Internal.Appearance_Text;
