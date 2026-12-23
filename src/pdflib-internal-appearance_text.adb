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
               declare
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
               end;
            elsif Character'Val (C) in '0' .. '9' | '+' | '-' | '.' then
               declare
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
                  if Digit_Count = 0 or else Points > 1 or else (I <= Bytes'Last and then not Is_White (Bytes (I))
                                                            and then not Is_Delimiter (Bytes (I)))
                  then
                     Valid := False;
                  end if;
                  pragma Assert (I > Start);
                  Push ((Kind => Number_Operand, Number => (if Negative then -Whole else Whole) / Scale,
                         Name => Null_Unbounded_String));
               end;
            elsif Character'Val (C) in 'A' .. 'Z' | 'a' .. 'z' | '*' | ''' | '"' then
               declare
                  Name : Unbounded_String;
               begin
                  while I <= Bytes'Last and then Character'Val (Bytes (I)) in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '*'
                    | ''' | '"'
                  loop
                     Append (Name, Character'Val (Bytes (I)));
                     I := I + 1;
                  end loop;
                  if I <= Bytes'Last and then not Is_White (Bytes (I)) and then not Is_Delimiter (Bytes (I)) then
                     Valid := False;
                  else
                     Run_Operator (To_String (Name));
                  end if;
               end;
            else
               Valid := False;   --  strings, arrays, dictionaries and other tokens
            end if;
         end;
      end loop;
   end Parse_DA;

   function Standard_Name (Resource_Name : String) return String is
   begin
      if Resource_Name = "Helv" then
         return "Helvetica";
      elsif Resource_Name = "HeBo" then
         return "Helvetica-Bold";
      elsif Resource_Name = "HeOb" then
         return "Helvetica-Oblique";
      elsif Resource_Name = "HeBO" then
         return "Helvetica-BoldOblique";
      elsif Resource_Name = "TiRo" then
         return "Times-Roman";
      elsif Resource_Name = "TiBo" then
         return "Times-Bold";
      elsif Resource_Name = "TiIt" then
         return "Times-Italic";
      elsif Resource_Name = "TiBI" then
         return "Times-BoldItalic";
      elsif Resource_Name = "Cour" then
         return "Courier";
      elsif Resource_Name = "CoBo" then
         return "Courier-Bold";
      elsif Resource_Name = "CoOb" then
         return "Courier-Oblique";
      elsif Resource_Name = "CoBO" then
         return "Courier-BoldOblique";
      elsif Resource_Name = "Symb" then
         return "Symbol";
      elsif Resource_Name = "ZaDb" then
         return "ZapfDingbats";
      end if;
      case Fonts.Standard_Index (Resource_Name) is
         when 1 => return "Courier";
         when 2 => return "Courier-Bold";
         when 3 => return "Courier-Oblique";
         when 4 => return "Courier-BoldOblique";
         when 6 => return "Helvetica-Bold";
         when 7 => return "Helvetica-Oblique";
         when 8 => return "Helvetica-BoldOblique";
         when 9 => return "Times-Roman";
         when 10 => return "Times-Bold";
         when 11 => return "Times-Italic";
         when 12 => return "Times-BoldItalic";
         when 13 => return "Symbol";
         when 14 => return "ZapfDingbats";
         when others => return "Helvetica";
      end case;
   end Standard_Name;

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
   begin
      while I <= Rich'Last loop
         declare
            C : constant Wide_Wide_Character := Rich (I);
         begin
            if C = '<' then
               declare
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
               end;
            elsif C = '&' then
               declare
                  Stop  : Natural := I + 1;
                  Value : Integer := -1;
               begin
                  while Stop <= Rich'Last and then Stop - I <= 10 and then Rich (Stop) /= ';' loop
                     Stop := Stop + 1;
                  end loop;
                  if Stop <= Rich'Last and then Rich (Stop) = ';' then
                     declare
                        Entity : constant Wide_Wide_String := Rich (I + 1 .. Stop - 1);
                     begin
                        if Entity = "amp" then
                           Value := Character'Pos ('&');
                        elsif Entity = "lt" then
                           Value := Character'Pos ('<');
                        elsif Entity = "gt" then
                           Value := Character'Pos ('>');
                        elsif Entity = "quot" then
                           Value := Character'Pos ('"');
                        elsif Entity = "apos" then
                           Value := Character'Pos (''');
                        elsif Entity'Length >= 2 and then Entity (Entity'First) = '#' then
                           declare
                              Hex_Form : constant Boolean := Lower (Entity (Entity'First + 1)) = 'x';
                              Base     : constant Natural := (if Hex_Form then 16 else 10);
                              Sum      : Natural := 0;
                           begin
                              for D of Entity ((if Hex_Form then Entity'First + 2 else Entity'First + 1)
                                               .. Entity'Last)
                              loop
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
                              if Sum in 1 .. 16#D7FF# | 16#E000# .. 16#10FFFF# then
                                 Value := Sum;
                              end if;
                           end;
                        end if;
                     end;
                  end if;
                  if Value >= 0 then
                     Put (Wide_Wide_Character'Val (Value));
                     I := Stop + 1;
                  else
                     Put (C);   --  not an entity: kept as it is
                     I := I + 1;
                  end if;
               end;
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
               declare
                  Mapping : Fonts.Text_Mapping;
               begin
                  Fonts.Map_Text (Face, Glyph, Mapping);
                  if Mapping.Count = 1 and then not Item.Codes.Contains (Mapping.Scalars (1)) then
                     Item.Codes.Insert (Mapping.Scalars (1), C);
                  end if;
               end;
            end if;
         end;
      end loop;
   end Build_Widths;

   procedure Build (Item : out Encoder; Face : Fonts.Font) is
   begin
      Item := (Direct => False, Codes => Code_Maps.Empty_Map, Widths => [others => 0.0]);
      Build_Widths (Item, Face);
   end Build;

   procedure Build_Direct (Item : out Encoder; Face : Fonts.Font) is
   begin
      Item := (Direct => True, Codes => Code_Maps.Empty_Map, Widths => [others => 0.0]);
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

      procedure Add (Kind : Glyph_Kind; Code : Byte) is
      begin
         Glyphs.Append (Glyph'(Kind => Kind, Code => Code, Width => Item.Widths (Code)));
      end Add;
   begin
      Glyphs.Clear;
      Missing := False;
      while K <= Text'Last loop
         declare
            S : constant Natural := Wide_Wide_Character'Pos (Text (K));
         begin
            if S in 10 | 13 and then Lines then
               Glyphs.Append (Glyph'(Kind => Break, Code => 0, Width => 0.0));
               if S = 13 and then K < Text'Last and then Wide_Wide_Character'Pos (Text (K + 1)) = 10 then
                  K := K + 1;
               end if;
            elsif Item.Direct then
               if S in 0 .. 255 and then S not in 9 | 10 | 13 then
                  Add ((if S = 32 then Space else Normal), Byte (S));
               elsif S not in 0 .. 31 then
                  Missing := True;
               end if;
            else
               declare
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
               end;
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
      Result : String (1 .. 2 * Natural'Max (0, Item.Last - Item.First + 1) + 2);
      P      : Positive := 2;
   begin
      Result (1) := '<';
      for K in Item.First .. Item.Last loop
         Result (P) := Digit (Natural (Glyphs (K).Code) / 16 + 1);
         Result (P + 1) := Digit (Natural (Glyphs (K).Code) mod 16 + 1);
         P := P + 2;
      end loop;
      Result (Result'Last) := '>';
      return Result;
   end Hex;

end Pdflib.Internal.Appearance_Text;
