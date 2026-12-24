with Ada.Numerics.Long_Elementary_Functions;
with Ada.Strings.Wide_Wide_Unbounded;
with Pdflib.Diagnostics;
with Pdflib.Internal.Appearance_Text;
with Pdflib.Internal.Font_Substitutes;
with Pdflib.Internal.Fonts;
with Pdflib.Internal.Text_Strings;

package body Pdflib.Internal.Appearances is

   use Ada.Strings.Unbounded;
   use Ada.Strings.Wide_Wide_Unbounded;
   use type Objects.Object_Kind;
   package Texts renames Pdflib.Internal.Appearance_Text;
   package Math renames Ada.Numerics.Long_Elementary_Functions;

   --  Raised by the readers below; handled in Synthesize alone.
   Malformed_Entry : exception;
   Oversized_Entry : exception;
   Resolve_Failed  : exception;
   Unavailable_Entry : exception;

   Kappa : constant := 0.552_284_749_8;   --  Bezier control distance of a quarter circle

   --  Ancestors searched for inherited field entries.
   Field_Depth : constant := 32;

   type Point is record
      X, Y : Long_Float;
   end record;

   function "+" (A, B : Point) return Point is ((A.X + B.X, A.Y + B.Y));
   function "-" (A, B : Point) return Point is ((A.X - B.X, A.Y - B.Y));
   function "*" (K : Long_Float; A : Point) return Point is ((K * A.X, K * A.Y));

   function Norm (A : Point) return Long_Float is (Math.Sqrt (A.X * A.X + A.Y * A.Y));

   --  A number with four decimals; Value is bounded by the caller's magnitude.
   function Image (Value : Long_Float) return String is
      Scaled   : constant Long_Long_Integer := Long_Long_Integer (Long_Float'Rounding (Value * 10_000.0));
      Whole    : constant String := Long_Long_Integer'Image (abs Scaled / 10_000);
      Fraction : constant String := Long_Long_Integer'Image (abs Scaled mod 10_000 + 10_000);
   begin
      return (if Scaled < 0 then "-" else "") & Whole (Whole'First + 1 .. Whole'Last) & "."
        & Fraction (Fraction'First + 2 .. Fraction'Last);
   end Image;

   function Image (P : Point) return String is (Image (P.X) & " " & Image (P.Y));

   procedure Synthesize
     (Walk            : in out Resolver.Traversal;
      Dict            : Objects.Object;
      Annotation_Kind : String;
      Catalog         : Objects.Object;
      Max_Points      : Natural;
      Max_Magnitude   : Long_Float;
      Content         : out Unbounded_String;
      Resources       : out Objects.Object;
      Kind            : out Outcome;
      Result          : out Status)
   is
      Text   : Unbounded_String;
      Points : Natural := 0;

      procedure Emit (Item : String) is
      begin
         Append (Text, Item);
         Append (Text, ' ');
      end Emit;

      procedure Count (N : Natural) is
      begin
         if N > Max_Points - Natural'Min (Points, Max_Points) then
            raise Oversized_Entry;
         end if;
         Points := Points + N;
      end Count;

      function Direct (Item : Objects.Object) return Objects.Object is
         Value : Objects.Object;
      begin
         Walk.Direct (Item, Value, Result);
         if Result /= Success then
            raise Resolve_Failed;
         end if;
         return Value;
      end Direct;

      function Get (From : Objects.Object; Key : String) return Objects.Object is
        (if Objects.Kind (From) = Objects.Dictionary_Object then Direct (Objects.Get (From, Key))
         else Objects.Null_Value);

      --  The unresolved value of Key, or null when From is not a dictionary.
      function Entry_Of (From : Objects.Object; Key : String) return Objects.Object is
        (if Objects.Kind (From) = Objects.Dictionary_Object then Objects.Get (From, Key) else Objects.Null_Value);

      function Number (Item : Objects.Object) return Long_Float is
         Value : constant Objects.Object := Direct (Item);
      begin
         if not Objects.Is_Number (Value) then
            raise Malformed_Entry;
         end if;
         declare
            V : constant Long_Float := Objects.Number_Value (Value);
         begin
            if abs V > Max_Magnitude then
               raise Oversized_Entry;
            end if;
            return V;
         end;
      end Number;

      --  An optional number entry; Default when absent.
      function Number_Entry (From : Objects.Object; Key : String; Default : Long_Float) return Long_Float is
         Value : constant Objects.Object := Get (From, Key);
      begin
         return (if Objects.Is_Null (Value) then Default else Number (Value));
      end Number_Entry;

      --  An array of numbers (resolved), Min .. Max elements.
      function Numbers (Item : Objects.Object; Min, Max : Natural) return Objects.Object is
         Value : constant Objects.Object := Direct (Item);
      begin
         if Objects.Kind (Value) /= Objects.Array_Object or else Objects.Length (Value) not in Min .. Max then
            raise Malformed_Entry;
         end if;
         return Value;
      end Numbers;

      --  Points of an array of 2N numbers.
      function Point_List (Item : Objects.Object; Min_Points : Positive) return Objects.Object is
         Value : constant Objects.Object := Direct (Item);
      begin
         if Objects.Kind (Value) /= Objects.Array_Object or else Objects.Length (Value) mod 2 /= 0
           or else Objects.Length (Value) < 2 * Min_Points
         then
            raise Malformed_Entry;
         end if;
         Count (Objects.Length (Value) / 2);
         return Value;
      end Point_List;

      function Point_At (List : Objects.Object; Index : Positive) return Point is
        ((Number (Objects.Element (List, 2 * Index - 1)), Number (Objects.Element (List, 2 * Index))));

      --  A colour operator for a /C, /IC or /MK colour array: "" when
      --  transparent (an empty array), Default when the entry is absent.
      function Colour (Item : Objects.Object; Stroke : Boolean; Default : String) return String is
         Value : constant Objects.Object := Direct (Item);

         function Component (K : Positive) return String is
           (Image (Long_Float'Max (0.0, Long_Float'Min (1.0, Number (Objects.Element (Value, K))))));
      begin
         if Objects.Is_Null (Value) then
            return Default;
         end if;
         if Objects.Kind (Value) /= Objects.Array_Object then
            raise Malformed_Entry;
         end if;
         case Objects.Length (Value) is
            when 0 => return "";
            when 1 => return Component (1) & (if Stroke then " G" else " g");
            when 3 =>
               return Component (1) & " " & Component (2) & " " & Component (3) & (if Stroke then " RG" else " rg");
            when 4 =>
               return Component (1) & " " & Component (2) & " " & Component (3) & " " & Component (4)
                 & (if Stroke then " K" else " k");
            when others => raise Malformed_Entry;
         end case;
      end Colour;

      Rect : array (1 .. 4) of Long_Float;   --  normalized: left, bottom, right, top

      --  Border width, style and dash pattern.
      Width : Long_Float := 1.0;
      Style : Character := 'S';
      Dash  : Unbounded_String;

      procedure Read_Border is
         BS : constant Objects.Object := Get (Dict, "BS");

         procedure Read_Dash (Item : Objects.Object) is
            Value : constant Objects.Object := Numbers (Item, 0, 16);
            Sum   : Long_Float := 0.0;
         begin
            Dash := To_Unbounded_String ("[");
            for K in 1 .. Objects.Length (Value) loop
               declare
                  V : constant Long_Float := Number (Objects.Element (Value, K));
               begin
                  if V < 0.0 then
                     raise Malformed_Entry;
                  end if;
                  Sum := Sum + V;
                  Append (Dash, Image (V) & " ");
               end;
            end loop;
            Append (Dash, "] 0 d");
            if Sum = 0.0 then
               Dash := Null_Unbounded_String;   --  all gaps zero: solid
            end if;
         end Read_Dash;
      begin
         Width := 1.0;
         if Objects.Kind (BS) = Objects.Dictionary_Object then
            Width := Number_Entry (BS, "W", 1.0);
            declare
               S : constant Objects.Object := Get (BS, "S");
            begin
               if Objects.Kind (S) = Objects.Name_Object then
                  declare
                     Name : constant String := Objects.Name_Text (S);
                  begin
                     Style := (if Name in "S" | "D" | "B" | "I" | "U" then Name (Name'First) else 'S');
                  end;
               elsif not Objects.Is_Null (S) then
                  raise Malformed_Entry;
               end if;
            end;
            if Style = 'D' then
               if Objects.Is_Null (Get (BS, "D")) then
                  Dash := To_Unbounded_String ("[3] 0 d");
               else
                  Read_Dash (Objects.Get (BS, "D"));
               end if;
            end if;
         elsif not Objects.Is_Null (BS) then
            raise Malformed_Entry;
         else
            declare
               Border : constant Objects.Object := Get (Dict, "Border");
            begin
               if not Objects.Is_Null (Border) then
                  if Objects.Kind (Border) /= Objects.Array_Object or else Objects.Length (Border) not in 3 .. 4 then
                     raise Malformed_Entry;
                  end if;
                  Width := Number (Objects.Element (Border, 3));
                  if Objects.Length (Border) = 4 then
                     Style := 'D';
                     Read_Dash (Objects.Element (Border, 4));
                  end if;
               end if;
            end;
         end if;
         if Width < 0.0 then
            raise Malformed_Entry;
         end if;
      end Read_Border;

      function Stroke_Setup (Colour_Op : String; Line_Width : Long_Float) return String is
        (Image (Line_Width) & " w " & To_String (Dash) & " " & Colour_Op);

      type Point_Pair is record
         Low, High : Point := (0.0, 0.0);
      end record;

      --  The box an RD (rectangle differences) entry leaves of Rect, or Rect.
      function Inner_Box return Point_Pair is
         RD : constant Objects.Object := Get (Dict, "RD");
         Box : Point_Pair := ((Rect (1), Rect (2)), (Rect (3), Rect (4)));
      begin
         if not Objects.Is_Null (RD) then
            declare
               Value : constant Objects.Object := Numbers (RD, 4, 4);
               L : constant Long_Float := Number (Objects.Element (Value, 1));
               T : constant Long_Float := Number (Objects.Element (Value, 2));
               R : constant Long_Float := Number (Objects.Element (Value, 3));
               B : constant Long_Float := Number (Objects.Element (Value, 4));
            begin
               if Long_Float'Min (Long_Float'Min (L, T), Long_Float'Min (R, B)) < 0.0 then
                  raise Malformed_Entry;
               end if;
               Box := ((Rect (1) + L, Rect (2) + B), (Rect (3) - R, Rect (4) - T));
            end;
         end if;
         return Box;
      end Inner_Box;

      function Box_Path (Box : Point_Pair; Inset : Long_Float) return String is
        (Image (Box.Low.X + Inset) & " " & Image (Box.Low.Y + Inset) & " "
         & Image (Box.High.X - Box.Low.X - 2.0 * Inset) & " " & Image (Box.High.Y - Box.Low.Y - 2.0 * Inset) & " re");

      function Fits (Box : Point_Pair; Inset : Long_Float) return Boolean is
        (Box.High.X - Box.Low.X > 2.0 * Inset and then Box.High.Y - Box.Low.Y > 2.0 * Inset);

      function Ellipse_Path (Box : Point_Pair; Inset : Long_Float) return String is
         CX : constant Long_Float := (Box.Low.X + Box.High.X) / 2.0;
         CY : constant Long_Float := (Box.Low.Y + Box.High.Y) / 2.0;
         RX : constant Long_Float := (Box.High.X - Box.Low.X) / 2.0 - Inset;
         RY : constant Long_Float := (Box.High.Y - Box.Low.Y) / 2.0 - Inset;
         KX : constant Long_Float := Kappa * RX;
         KY : constant Long_Float := Kappa * RY;
      begin
         return Image (Point'(CX + RX, CY)) & " m "
           & Image (Point'(CX + RX, CY + KY)) & " " & Image (Point'(CX + KX, CY + RY)) & " "
           & Image (Point'(CX, CY + RY)) & " c "
           & Image (Point'(CX - KX, CY + RY)) & " " & Image (Point'(CX - RX, CY + KY)) & " "
           & Image (Point'(CX - RX, CY)) & " c "
           & Image (Point'(CX - RX, CY - KY)) & " " & Image (Point'(CX - KX, CY - RY)) & " "
           & Image (Point'(CX, CY - RY)) & " c "
           & Image (Point'(CX + KX, CY - RY)) & " " & Image (Point'(CX + RX, CY - KY)) & " "
           & Image (Point'(CX + RX, CY)) & " c h";
      end Ellipse_Path;

      function Paint (Fill, Stroke : Boolean) return String is
        (if Fill and then Stroke then "B" elsif Fill then "f" else "S");

      --  Fill and stroke operators of the annotation's IC and C entries.
      Fill_Op   : Unbounded_String;
      Stroke_Op : Unbounded_String;

      --  The line ending Name at Tip, pointing along the unit vector Along.
      procedure Ending (Name : String; Tip, Along : Point) is
         Size   : constant Long_Float := 3.0 * Long_Float'Max (Width, 1.0);
         Across : constant Point := (-Along.Y, Along.X);
         Can_Fill : constant Boolean := Length (Fill_Op) > 0;

         procedure Closed (Path : String) is
         begin
            Count (4);
            Emit ("[] 0 d " & Path & " " & Paint (Can_Fill, True));
         end Closed;

         procedure Open (Path : String) is
         begin
            Count (3);
            Emit ("[] 0 d " & Path & " S");
         end Open;
      begin
         if Name = "OpenArrow" or else Name = "ROpenArrow" then
            declare
               Back : constant Point :=
                 (if Name = "OpenArrow" then Tip - 2.0 * Size * Along else Tip + 2.0 * Size * Along);
            begin
               Open (Image (Back + Size * Across) & " m " & Image (Tip) & " l " & Image (Back - Size * Across) & " l");
            end;
         elsif Name = "ClosedArrow" or else Name = "RClosedArrow" then
            declare
               Back : constant Point :=
                 (if Name = "ClosedArrow" then Tip - 2.0 * Size * Along else Tip + 2.0 * Size * Along);
            begin
               Closed (Image (Back + Size * Across) & " m " & Image (Tip) & " l " & Image (Back - Size * Across)
                       & " l h");
            end;
         elsif Name = "Butt" then
            Open (Image (Tip + Size * Across) & " m " & Image (Tip - Size * Across) & " l");
         elsif Name = "Slash" then
            declare
               --  Across turned 30 degrees towards Along.
               Slant : constant Point := 0.866_025_403_8 * Across + 0.5 * Along;
            begin
               Open (Image (Tip + Size * Slant) & " m " & Image (Tip - Size * Slant) & " l");
            end;
         elsif Name = "Square" then
            Closed (Image (Tip.X - Size) & " " & Image (Tip.Y - Size) & " " & Image (2.0 * Size) & " "
                    & Image (2.0 * Size) & " re");
         elsif Name = "Diamond" then
            Closed (Image (Tip + Size * Along) & " m " & Image (Tip + Size * Across) & " l "
                    & Image (Tip - Size * Along) & " l " & Image (Tip - Size * Across) & " l h");
         elsif Name = "Circle" then
            Closed (Ellipse_Path (((Tip.X - Size, Tip.Y - Size), (Tip.X + Size, Tip.Y + Size)), 0.0));
         end if;   --  None and unknown names: no ending
      end Ending;

      --  The endings of /LE at the first and last points of a polyline.
      procedure Endings (First, Second, Before_Last, Last : Point) is
         LE : constant Objects.Object := Get (Dict, "LE");

         function Name_At (K : Positive) return String is
            Value : constant Objects.Object := Direct (Objects.Element (LE, K));
         begin
            if Objects.Kind (Value) /= Objects.Name_Object then
               raise Malformed_Entry;
            end if;
            return Objects.Name_Text (Value);
         end Name_At;

         procedure One (Name : String; Tip, From : Point) is
            D : constant Point := Tip - From;
            L : constant Long_Float := Norm (D);
         begin
            if L > 0.0 then
               Ending (Name, Tip, (1.0 / L) * D);
            end if;
         end One;
      begin
         if Objects.Is_Null (LE) then
            return;
         end if;
         if Objects.Kind (LE) /= Objects.Array_Object or else Objects.Length (LE) /= 2 then
            raise Malformed_Entry;
         end if;
         One (Name_At (1), First, Second);
         One (Name_At (2), Last, Before_Last);
      end Endings;

      Opacity : Long_Float := 1.0;
      Blend   : Boolean := False;   --  multiply (Highlight)

      ------------------------------------------------------------------
      --  Text (SPECIFICATION D21)

      Line_Factor : constant := 1.15;   --  baseline distance, in font sizes
      Padding     : constant := 2.0;    --  between a widget's border and its text

      --  A coordinate that the generated content may hold.
      function Checked (Value : Long_Float) return Long_Float is
        (if not Value'Valid or else abs Value > Max_Magnitude then raise Oversized_Entry else Value);

      --  The catalog's /AcroForm, or null.
      function Form return Objects.Object is (Get (Catalog, "AcroForm"));

      --  The decoded text of a text string; "" for other objects.
      function Text_Of (Item : Objects.Object) return Wide_Wide_String is
         Value    : Unbounded_Wide_Wide_String;
         Encoding : Text_Strings.Text_Encoding;
         Valid    : Boolean;
      begin
         if Objects.Kind (Item) /= Objects.String_Object then
            return "";
         end if;
         Text_Strings.Decode (Objects.Bytes (Item), Value, Encoding, Valid);
         return To_Wide_Wide_String (Value);
      end Text_Of;

      --  Latin-1 text of a name.
      function Name_Of (Item : String) return Wide_Wide_String is
        ([for C of Item => Wide_Wide_Character'Val (Character'Pos (C))]);

      --  The default appearance string Item (a string, or null for none).
      function Appearance_Of (Item : Objects.Object) return Texts.Default_Appearance is
         Value : Texts.Default_Appearance;
         Valid : Boolean;
      begin
         if Objects.Is_Null (Item) then
            return Value;
         elsif Objects.Kind (Item) /= Objects.String_Object then
            raise Malformed_Entry;
         end if;
         Texts.Parse_DA (Objects.Bytes (Item), Value, Valid);
         if not Valid then
            raise Malformed_Entry;
         end if;
         return Value;
      end Appearance_Of;

      type Object_Pair is array (1 .. 2) of Objects.Object;

      --  The font of the generated text: Faces (Chosen), shown as /F1 (Font_Resource).
      Faces         : array (1 .. 2) of Fonts.Font;
      Chosen        : Natural := 0;
      Encoder       : Texts.Encoder;
      Font_Resource : Objects.Object := Objects.Null_Value;
      Warned        : Boolean := False;

      --  A standard 14 font dictionary; Latin fonts in WinAnsiEncoding.
      function Standard_Dictionary (Base_Font : String) return Objects.Object is
         Builder : Objects.Dictionary_Builder;
         Value   : Objects.Object;
         Inserted : Boolean;

         function Name (Text : String) return Objects.Object is
           (Objects.Make_Name ([for C of Text => Character'Pos (C)]));
      begin
         Builder.Insert ("Type", Name ("Font"), Inserted);
         Builder.Insert ("Subtype", Name ("Type1"), Inserted);
         Builder.Insert ("BaseFont", Name (Base_Font), Inserted);
         if Base_Font not in "Symbol" | "ZapfDingbats" then
            Builder.Insert ("Encoding", Name ("WinAnsiEncoding"), Inserted);
         end if;
         Builder.Finish (Value);
         return Value;
      end Standard_Dictionary;

      --  Selects standard font Base_Font; Direct_Codes: characters are their own codes.
      procedure Use_Standard (Base_Font : String; Direct_Codes : Boolean := False) is
         Dictionary : constant Objects.Object := Standard_Dictionary (Base_Font);
         Outcome    : Status;
      begin
         --  Widths and codes only: the content compiler draws it from the caller's directory.
         Fonts.Load (Walk, Dictionary, Font_Substitutes.None, Faces (2), Outcome);
         if Outcome /= Success then
            Result := Outcome;
            raise Resolve_Failed;
         end if;
         Chosen := 2;
         Font_Resource := Dictionary;
         if Direct_Codes then
            Texts.Build_Direct (Encoder, Faces (2));
         else
            Texts.Build (Encoder, Faces (2));
         end if;
      end Use_Standard;

      --  Selects the font a DA names: the annotation's /DR, else the form's,
      --  else the standard 14 font the name suggests.
      procedure Choose_Font (Resource_Name : String) is
         Raw : Objects.Object := Objects.Null_Value;
      begin
         if Resource_Name'Length > 0 then
            for Resources_Of of Object_Pair'[Get (Dict, "DR"), Get (Form, "DR")] loop
               declare
                  Font_Table : constant Objects.Object := Get (Resources_Of, "Font");
               begin
                  if Objects.Kind (Font_Table) = Objects.Dictionary_Object
                    and then Objects.Has_Key (Font_Table, Resource_Name)
                  then
                     Raw := Objects.Get (Font_Table, Resource_Name);
                     exit;
                  end if;
               end;
            end loop;
         end if;
         declare
            Font_Dict : constant Objects.Object := Direct (Raw);
         begin
            if Objects.Kind (Font_Dict) = Objects.Dictionary_Object then
               declare
                  Subtype_Name : constant Objects.Object := Get (Font_Dict, "Subtype");
                  Saved        : constant Diagnostics.Diagnostic_List := Walk.Op.Messages.all;
                  Outcome      : Status;
               begin
                  if Objects.Is_Name (Subtype_Name, "Type0") or else Objects.Is_Name (Subtype_Name, "Type3") then
                     raise Unavailable_Entry;   --  two-byte codes and glyph procedures are not generated
                  end if;
                  Fonts.Load (Walk, Font_Dict, Font_Substitutes.None, Faces (1), Outcome);
                  if Outcome = Success and then not Fonts.Is_Composite (Faces (1)) then
                     Chosen := 1;
                     Font_Resource := Raw;
                     Texts.Build (Encoder, Faces (1));
                     return;
                  elsif Outcome not in Success | Unsupported_Feature | Invalid_Document then
                     Result := Outcome;
                     raise Resolve_Failed;
                  end if;
                  --  An unusable /DR font: the standard 14 font its name suggests.
                  Walk.Op.Messages.all := Saved;
                  Walk.Op.Note (Diagnostics.Font_Invalid, Diagnostics.Warning);
               end;
            end if;
         end;
         Use_Standard (Texts.Standard_Name (Resource_Name));
      end Choose_Font;

      --  Text in the chosen font; a character it cannot show is reported once.
      procedure Encode (Text : Wide_Wide_String; Lines : Boolean; Glyphs : out Texts.Glyph_Vectors.Vector) is
         Missing : Boolean;
      begin
         Texts.Encode (Encoder, Text, Lines, Glyphs, Missing);
         if Missing and then not Warned then
            Warned := True;
            Walk.Op.Note (Diagnostics.Glyph_Missing, Diagnostics.Warning);
         end if;
      end Encode;

      function Ascent return Long_Float is (Fonts.Ascent (Faces (Chosen)) / 1_000.0);
      function Descent return Long_Float is (Fonts.Descent (Faces (Chosen)) / 1_000.0);

      --  Shows line Item of Glyphs with its origin at (X, Y), inside BT .. ET.
      procedure Show (Glyphs : Texts.Glyph_Vectors.Vector; Item : Texts.Line; X, Y : Long_Float) is
      begin
         if Item.Last >= Item.First then
            Emit ("1 0 0 1 " & Image (Checked (X)) & " " & Image (Checked (Y)) & " Tm " & Texts.Hex (Glyphs, Item)
                  & " Tj");
         end if;
      end Show;

      --  How Text_Block lays text out.
      type Layout_Kind is (Single_Line, Wrapped, Comb_Cells);

      --  Shows Text in Box in the chosen font: one line centred vertically,
      --  lines wrapped from the top, or Cells comb cells. Size 0 is automatic:
      --  one line fills the box's height or width, wrapped text shrinks from
      --  Auto_Start by half points to 4 points until it fits.
      procedure Text_Block
        (Words      : Wide_Wide_String;
         Box        : Point_Pair;
         Size       : Long_Float;
         Fill       : String;
         Align      : Natural;
         Mode       : Layout_Kind;
         Cells      : Natural := 0;
         Auto_Start : Long_Float := 12.0)
      is
         W      : constant Long_Float := Box.High.X - Box.Low.X;
         H      : constant Long_Float := Box.High.Y - Box.Low.Y;
         Glyphs : Texts.Glyph_Vectors.Vector;
         Lines  : Texts.Line_Vectors.Vector;
         S      : Long_Float := Size;
         Whole  : Texts.Line;

         function Start_X (Line_Width : Long_Float) return Long_Float is
           (case Align is
               when 1 => Box.Low.X + (W - Line_Width) / 2.0,
               when 2 => Box.High.X - Line_Width,
               when others => Box.Low.X);

         function Single_Baseline return Long_Float is
           (Box.Low.Y + (H - (Ascent - Descent) * S) / 2.0 - Descent * S);
      begin
         if W <= 0.0 or else H <= 0.0 then
            return;
         end if;
         Encode (Words, Mode = Wrapped, Glyphs);
         if Glyphs.Is_Empty then
            return;
         end if;
         Whole := (First => 1, Last => Natural (Glyphs.Length));
         case Mode is
            when Single_Line =>
               if S = 0.0 then
                  S := H / Line_Factor;
                  if Texts.Width_Of (Glyphs, Whole) > 0.0 then
                     S := Long_Float'Min (S, W * 1_000.0 / Texts.Width_Of (Glyphs, Whole));
                  end if;
               end if;
            when Comb_Cells =>
               if S = 0.0 then
                  S := H / Line_Factor;
                  for G of Glyphs loop
                     if G.Width > 0.0 then
                        S := Long_Float'Min (S, W / Long_Float (Cells) * 1_000.0 / G.Width);
                     end if;
                  end loop;
               end if;
            when Wrapped =>
               if S = 0.0 then
                  S := Auto_Start;
                  loop
                     Lines := Texts.Layout (Glyphs, W * 1_000.0 / S, Wrap => True);
                     exit when Long_Float (Lines.Length) * Line_Factor * S <= H or else S <= 4.0;
                     S := S - 0.5;
                  end loop;
               else
                  Lines := Texts.Layout (Glyphs, W * 1_000.0 / S, Wrap => True);
               end if;
         end case;
         if S <= 0.0 then
            return;
         end if;
         Emit ("BT /F1 " & Image (Checked (S)) & " Tf " & Fill);
         case Mode is
            when Single_Line =>
               Show (Glyphs, Whole, Start_X (Texts.Width_Of (Glyphs, Whole) * S / 1_000.0), Single_Baseline);
            when Comb_Cells =>
               declare
                  Cell : constant Long_Float := W / Long_Float (Cells);
               begin
                  for K in 1 .. Natural'Min (Cells, Natural (Glyphs.Length)) loop
                     Show (Glyphs, (First => K, Last => K),
                           Box.Low.X + Long_Float (K - 1) * Cell + (Cell - Glyphs (K).Width * S / 1_000.0) / 2.0,
                           Single_Baseline);
                  end loop;
               end;
            when Wrapped =>
               declare
                  Y : Long_Float := Box.High.Y - Ascent * S;
               begin
                  for L of Lines loop
                     exit when Y < Box.Low.Y - S;   --  the rest is clipped away
                     Show (Glyphs, L, Start_X (Texts.Width_Of (Glyphs, L) * S / 1_000.0), Y);
                     Y := Y - Line_Factor * S;
                  end loop;
               end;
         end case;
         Emit ("ET");
      end Text_Block;

      --  The /Q of Item when it is 0, 1 or 2, else 0.
      function Alignment (Item : Objects.Object) return Natural is
        (if Objects.Kind (Item) = Objects.Integer_Object and then Objects.Integer_Value (Item) in 0 .. 2
         then Natural (Objects.Integer_Value (Item)) else 0);

      --  The fill colour of a DA, black when it sets none.
      function Fill_Of (DA : Texts.Default_Appearance) return String is
        (if Length (DA.Fill) > 0 then To_String (DA.Fill) else "0 g");

      function Stroke_Of (DA : Texts.Default_Appearance) return String is
        (if Length (DA.Stroke) > 0 then To_String (DA.Stroke) else "0 G");

      --  The text of /Contents, else the character data of a /RC string.
      function Annotation_Text return Wide_Wide_String is
         Contents : constant Objects.Object := Get (Dict, "Contents");
      begin
         if Objects.Kind (Contents) = Objects.String_Object then
            return Text_Of (Contents);
         end if;
         return Texts.Plain_Text (Text_Of (Get (Dict, "RC")));
      end Annotation_Text;

      --  The DA of a FreeText or Line: its own, else the form's.
      function Annotation_Appearance return Texts.Default_Appearance is
         Own : constant Objects.Object := Get (Dict, "DA");
      begin
         return Appearance_Of (if Objects.Is_Null (Own) then Get (Form, "DA") else Own);
      end Annotation_Appearance;

      procedure Line_Annotation is
         L      : constant Objects.Object := Numbers (Objects.Get (Dict, "L"), 4, 4);
         P1     : constant Point := Point_At (L, 1);
         P2     : constant Point := Point_At (L, 2);
         Along  : constant Point := P2 - P1;
         Length_Of : constant Long_Float := Norm (Along);
         LL     : constant Long_Float := Number_Entry (Dict, "LL", 0.0);
         LLE    : constant Long_Float := Number_Entry (Dict, "LLE", 0.0);
         LLO    : constant Long_Float := Number_Entry (Dict, "LLO", 0.0);
      begin
         Count (2);
         if Length (Stroke_Op) = 0 or else Width = 0.0 then
            Kind := Nothing;
            return;
         end if;
         if LLE < 0.0 or else LLO < 0.0 then
            raise Malformed_Entry;
         end if;
         declare
            --  Left of the line's direction, as Acrobat and PDFBox place a positive LL (above a line drawn
            --  left to right; ISO 32000-2 Table 180 words it as clockwise).
            Normal : constant Point :=
              (if Length_Of > 0.0 then (-Along.Y / Length_Of, Along.X / Length_Of) else (0.0, 0.0));
            Sign   : constant Long_Float := (if LL < 0.0 then -1.0 else 1.0);
            Q1     : constant Point := P1 + LL * Normal;
            Q2     : constant Point := P2 + LL * Normal;
            --  The caption (Cap, CP, CO; SPECIFICATION D21).
            Cap    : constant Objects.Object := Get (Dict, "Cap");
            Words  : constant Wide_Wide_String :=
              (if Objects.Kind (Cap) = Objects.Boolean_Object and then Objects.Boolean_Value (Cap)
               and then Length_Of > 0.0 then Annotation_Text else "");
            Inline : constant Boolean := not Objects.Is_Name (Get (Dict, "CP"), "Top");
            Unit   : constant Point := (if Length_Of > 0.0 then (1.0 / Length_Of) * Along else (1.0, 0.0));
            Glyphs : Texts.Glyph_Vectors.Vector;
            DA     : Texts.Default_Appearance;
            Size   : Long_Float := 9.0;
            Caption_Width : Long_Float := 0.0;
            Shift, Lift   : Long_Float := 0.0;   --  CO: along the line and to its left
         begin
            if Words'Length > 0 then
               DA := Annotation_Appearance;
               if DA.Size > 0.0 then
                  Size := DA.Size;   --  else 9 points, as PDFBox draws captions
               end if;
               Choose_Font (To_String (DA.Font_Name));
               Encode (Words, False, Glyphs);
               if not Glyphs.Is_Empty then
                  Caption_Width := Texts.Width_Of (Glyphs, (1, Natural (Glyphs.Length))) * Size / 1_000.0;
               end if;
               declare
                  CO : constant Objects.Object := Get (Dict, "CO");
               begin
                  if not Objects.Is_Null (CO) then
                     declare
                        Value : constant Objects.Object := Numbers (CO, 2, 2);
                     begin
                        Shift := Number (Objects.Element (Value, 1));
                        Lift := Number (Objects.Element (Value, 2));
                     end;
                  end if;
               end;
            end if;
            Emit (Stroke_Setup (To_String (Stroke_Op), Width) & " " & To_String (Fill_Op));
            declare
               Middle : constant Point := 0.5 * (Q1 + Q2) + Shift * Unit;
               Gap    : constant Long_Float := Caption_Width / 2.0 + 2.0;
            begin
               if Inline and then Caption_Width > 0.0 and then Lift = 0.0 and then 2.0 * Gap < Length_Of then
                  --  An inline caption interrupts the line.
                  Emit (Image (Q1) & " m " & Image (Middle - Gap * Unit) & " l " & Image (Middle + Gap * Unit) & " m "
                        & Image (Q2) & " l S");
               else
                  Emit (Image (Q1) & " m " & Image (Q2) & " l S");
               end if;
               if Caption_Width > 0.0 then
                  declare
                     Up     : constant Point := (-Unit.Y, Unit.X);
                     Raise_By : constant Long_Float :=
                       (if Inline then -(Ascent + Descent) / 2.0 * Size else Width / 2.0 + 1.0 - Descent * Size);
                     Origin : constant Point := Middle - (Caption_Width / 2.0) * Unit + (Lift + Raise_By) * Up;
                  begin
                     Emit ("BT /F1 " & Image (Checked (Size)) & " Tf "
                           & (if Length (DA.Fill) > 0 then To_String (DA.Fill)
                              else Colour (Objects.Get (Dict, "C"), False, "0 g"))
                           & " " & Image (Unit.X) & " " & Image (Unit.Y) & " " & Image (Up.X) & " " & Image (Up.Y) & " "
                           & Image (Checked (Origin.X)) & " " & Image (Checked (Origin.Y)) & " Tm "
                           & Texts.Hex (Glyphs, (1, Natural (Glyphs.Length))) & " Tj ET");
                  end;
               end if;
            end;
            if LL /= 0.0 or else LLE /= 0.0 then
               Count (4);
               Emit ("[] 0 d " & Image (P1 + (Sign * LLO) * Normal) & " m " & Image (P1 + (LL + Sign * LLE) * Normal)
                     & " l " & Image (P2 + (Sign * LLO) * Normal) & " m " & Image (P2 + (LL + Sign * LLE) * Normal)
                     & " l S");
            end if;
            Endings (Q1, Q2, Q1, Q2);
         end;
      end Line_Annotation;

      procedure Polyline (Close : Boolean) is
         V : constant Objects.Object := Point_List (Objects.Get (Dict, "Vertices"), 2);
         N : constant Positive := Objects.Length (V) / 2;
         Fill : constant Boolean := Close and then Length (Fill_Op) > 0;
         Stroke : constant Boolean := Length (Stroke_Op) > 0 and then Width > 0.0;
      begin
         if not Fill and then not Stroke then
            Kind := Nothing;
            return;
         end if;
         Emit (Stroke_Setup (To_String (Stroke_Op), Width) & " " & To_String (Fill_Op));
         Emit (Image (Point_At (V, 1)) & " m");
         for K in 2 .. N loop
            Emit (Image (Point_At (V, K)) & " l");
         end loop;
         Emit ((if Close then "h " else "") & Paint (Fill, Stroke));
         if not Close and then Stroke then
            Endings (Point_At (V, 1), Point_At (V, 2), Point_At (V, N - 1), Point_At (V, N));
         end if;
      end Polyline;

      procedure Ink is
         List : constant Objects.Object := Direct (Objects.Get (Dict, "InkList"));
      begin
         if Objects.Kind (List) /= Objects.Array_Object or else Objects.Length (List) = 0 then
            raise Malformed_Entry;
         end if;
         if Length (Stroke_Op) = 0 or else Width = 0.0 then
            Kind := Nothing;
            return;
         end if;
         Emit ("1 J 1 j " & Stroke_Setup (To_String (Stroke_Op), Width));
         for K in 1 .. Objects.Length (List) loop
            declare
               Path : constant Objects.Object := Point_List (Objects.Element (List, K), 1);
            begin
               Emit (Image (Point_At (Path, 1)) & " m");
               for J in 2 .. Objects.Length (Path) / 2 loop
                  Emit (Image (Point_At (Path, J)) & " l");
               end loop;
               if Objects.Length (Path) = 2 then
                  Emit (Image (Point_At (Path, 1)) & " l");   --  a dot
               end if;
               Emit ("S");
            end;
         end loop;
      end Ink;

      --  Text markup over the quadrilaterals of /QuadPoints, in the corner
      --  order viewers use (upper left, upper right, lower left, lower right).
      procedure Markup is
         Q : constant Objects.Object := Direct (Objects.Get (Dict, "QuadPoints"));
      begin
         if Objects.Kind (Q) /= Objects.Array_Object or else Objects.Length (Q) = 0
           or else Objects.Length (Q) mod 8 /= 0
         then
            raise Malformed_Entry;
         end if;
         Count (Objects.Length (Q) / 2);
         if Length (Stroke_Op) = 0 then
            Kind := Nothing;
            return;
         end if;
         for K in 1 .. Objects.Length (Q) / 8 loop
            declare
               UL : constant Point := Point_At (Q, 4 * K - 3);
               UR : constant Point := Point_At (Q, 4 * K - 2);
               LL : constant Point := Point_At (Q, 4 * K - 1);
               LR : constant Point := Point_At (Q, 4 * K);
               Up     : constant Point := 0.5 * ((UL + UR) - (LL + LR));
               Height : constant Long_Float := Norm (Up);
            begin
               if Height > 0.0 then
                  declare
                     Unit  : constant Point := (1.0 / Height) * Up;
                     Thick : constant Long_Float := Long_Float'Max (Height / 14.0, 0.5);
                  begin
                     if Annotation_Kind = "Highlight" then
                        Emit (Image (LL) & " m " & Image (LR) & " l " & Image (UR) & " l " & Image (UL) & " l h f");
                     elsif Annotation_Kind = "Underline" then
                        Emit (Image (Thick) & " w " & Image (LL + Thick * Unit) & " m " & Image (LR + Thick * Unit)
                              & " l S");
                     elsif Annotation_Kind = "StrikeOut" then
                        Emit (Image (Thick) & " w " & Image (0.5 * (UL + LL)) & " m " & Image (0.5 * (UR + LR))
                              & " l S");
                     else   --  Squiggly: a zigzag along the bottom
                        declare
                           Base   : constant Point := LL + Thick * Unit;
                           Span   : constant Point := LR - LL;
                           Steps  : constant Positive :=
                             Positive'Max (1, Natural'Min (Natural (Long_Float'Floor (Norm (Span) / (Height / 6.0))),
                                                           4_096));
                           Rise   : constant Long_Float := Height / 8.0;
                        begin
                           Count (Steps);
                           Emit (Image (Thick) & " w " & Image (Base) & " m");
                           for S in 1 .. Steps loop
                              Emit (Image (Base + (Long_Float (S) / Long_Float (Steps)) * Span
                                           + (if S mod 2 = 1 then Rise else 0.0) * Unit) & " l");
                           end loop;
                           Emit ("S");
                        end;
                     end if;
                  end;
               end if;
            end;
         end loop;
         if Length (Text) = 0 then
            Kind := Nothing;
            return;
         end if;
         Text := To_Unbounded_String
           ((if Annotation_Kind = "Highlight" then To_String (Fill_Op) else "0 J " & To_String (Stroke_Op)) & " ")
           & Text;
      end Markup;

      ------------------------------------------------------------------
      --  Text and icon annotations (SPECIFICATION D21)


      procedure Free_Text is
         DA       : Texts.Default_Appearance := Annotation_Appearance;
         Box      : constant Point_Pair := Inner_Box;
         Background : constant String := Colour (Objects.Get (Dict, "C"), False, "");
         Border   : constant Boolean := Width > 0.0 and then Fits (Box, Width / 2.0);
         Callout  : constant Boolean := Objects.Is_Name (Get (Dict, "IT"), "FreeTextCallout");
         CL       : constant Objects.Object := Get (Dict, "CL");
         Inset    : constant Long_Float := (if Border then Width else 0.0);
         Words    : constant Wide_Wide_String := Annotation_Text;
      begin
         Count (8);
         --  ISO 32000-2 12.5.6.6 leaves the border colour open: Acrobat and PDFBox use the DA colour.
         Stroke_Op := To_Unbounded_String (Stroke_Of (DA));
         Fill_Op := To_Unbounded_String (Background);   --  closed callout endings are filled with it
         if Background'Length > 0 then
            Emit (Background & " " & Box_Path (Box, 0.0) & " f");
         end if;
         if Border then
            Emit (Stroke_Setup (To_String (Stroke_Op), Width) & " " & Box_Path (Box, Width / 2.0) & " S");
         end if;
         if Callout and then not Objects.Is_Null (CL) then
            declare
               Points : constant Objects.Object := Point_List (CL, 2);
               N      : constant Positive := Objects.Length (Points) / 2;
            begin
               if N > 3 then
                  raise Malformed_Entry;
               end if;
               if Width > 0.0 then
                  Emit (Stroke_Setup (To_String (Stroke_Op), Width) & " " & Image (Point_At (Points, 1)) & " m");
                  for K in 2 .. N loop
                     Emit (Image (Point_At (Points, K)) & " l");
                  end loop;
                  Emit ("S");
                  declare
                     LE : constant Objects.Object := Get (Dict, "LE");
                     D  : constant Point := Point_At (Points, 1) - Point_At (Points, 2);
                  begin
                     if Objects.Kind (LE) = Objects.Name_Object and then Norm (D) > 0.0 then
                        Ending (Objects.Name_Text (LE), Point_At (Points, 1), (1.0 / Norm (D)) * D);
                     elsif not Objects.Is_Null (LE) and then Objects.Kind (LE) /= Objects.Name_Object then
                        raise Malformed_Entry;
                     end if;
                  end;
               end if;
            end;
         end if;
         if Words'Length > 0 then
            if Length (DA.Font_Name) = 0 then
               DA.Size := 10.0;   --  no Tf: Helvetica 10, as PDFBox and pdf.js default
            end if;
            Choose_Font (To_String (DA.Font_Name));
            declare
               Clip : constant Point_Pair := ((Box.Low.X + Inset, Box.Low.Y + Inset),
                                              (Box.High.X - Inset, Box.High.Y - Inset));
            begin
               if Fits (Clip, Padding) then
                  Emit ("q " & Box_Path (Clip, 0.0) & " W n");
                  Text_Block (Words, ((Clip.Low.X + Padding, Clip.Low.Y + Padding),
                                     (Clip.High.X - Padding, Clip.High.Y - Padding)),
                              DA.Size, Fill_Of (DA), Alignment (Get (Dict, "Q")), Wrapped);
                  Emit ("Q");
               end if;
            end;
         end if;
         if Length (Text) = 0 then
            Kind := Nothing;
         end if;
      end Free_Text;

      --  The fixed 20 x 20 icon box at Rect's upper left corner, scaled down to fit a smaller Rect.
      procedure Begin_Icon is
         Scale : constant Long_Float :=
           Long_Float'Min (1.0, Long_Float'Min ((Rect (3) - Rect (1)) / 20.0, (Rect (4) - Rect (2)) / 20.0));
      begin
         if Scale <= 0.0 then
            raise Malformed_Entry;
         end if;
         Emit ("q " & Image (Scale) & " 0 0 " & Image (Scale) & " " & Image (Rect (1)) & " "
               & Image (Rect (4) - 20.0 * Scale) & " cm");
      end Begin_Icon;

      --  Text (note) icons, filled with /C (white when absent, as Acrobat does according to PDFBox) and
      --  outlined in black; unknown names draw the Note icon.
      procedure Note_Icon is
         Fill   : constant String := Colour (Objects.Get (Dict, "C"), False, "1 g");
         Name_E : constant Objects.Object := Get (Dict, "Name");
         Name   : constant String := (if Objects.Kind (Name_E) = Objects.Name_Object then Objects.Name_Text (Name_E)
                                      else "Note");
         Paint_Op : constant String := (if Fill'Length > 0 then "B" else "S");
      begin
         Count (40);
         Begin_Icon;
         Emit ((if Fill'Length > 0 then Fill & " " else "") & "0 G 1 w 1 j");
         if Name = "Comment" then
            Emit ("1 6 m 1 19 l 19 19 l 19 6 l 9 6 l 4 1 l 5 6 l h " & Paint_Op);
            Emit ("4 15 m 16 15 l 4 11 m 13 11 l S");
         elsif Name = "Key" then
            Emit (Ellipse_Path (((1.5, 8.5), (10.5, 17.5)), 0.0) & " " & Paint_Op);
            Emit ("2 w 9.5 10 m 18 2 l 15 5 m 17 7 l 12.5 7.5 m 14.5 9.5 l S");
         elsif Name = "Help" then
            Emit (Ellipse_Path (((1.0, 1.0), (19.0, 19.0)), 0.0) & " " & Paint_Op);
            Emit ("2 w 7 13 m 7 16.5 13 16.5 13 13 c 13 10.5 10 10.5 10 8 c 10 7 l S 0 g 9 3 2 2 re f");
         elsif Name = "NewParagraph" then
            Emit ("10 19 m 17 10 l 3 10 l h " & Paint_Op);
            Emit ("3 1 m 3 7 l 8 1 l 8 7 l 11 1 m 11 7 l 14 7 l 16.5 7 16.5 4 14 4 c 11 4 l S");
         elsif Name = "Paragraph" then
            Emit ("11 19 m 7 19 4 17 4 14 c 4 11 7 9 11 9 c h " & Paint_Op);
            Emit ("2 w 11 19 m 11 1 l 15 19 m 15 1 l 10 19 m 17 19 l S");
         elsif Name = "Insert" then
            Emit ("2 2 m 10 18 l 18 2 l 14 2 l 10 10 l 6 2 l h " & Paint_Op);
         else   --  Note
            Emit ("3 1 m 3 19 l 13 19 l 17 15 l 17 1 l h " & Paint_Op);
            Emit ("13 19 m 13 15 l 17 15 l 5 12 m 15 12 l 5 9 m 15 9 l 5 6 m 15 6 l S");
         end if;
         Emit ("Q");
      end Note_Icon;

      --  FileAttachment and Sound icons: silhouettes in /C (black when absent, the default fill colour
      --  PDFBox leaves its file attachment icons in).
      procedure Symbol_Icon is
         Fill   : constant String := Colour (Objects.Get (Dict, "C"), False, "0 g");
         Line   : constant String := Colour (Objects.Get (Dict, "C"), True, "0 G");
         Name_E : constant Objects.Object := Get (Dict, "Name");
         Name   : constant String := (if Objects.Kind (Name_E) = Objects.Name_Object then Objects.Name_Text (Name_E)
                                      else "");
      begin
         Count (40);
         if Fill'Length = 0 then
            Kind := Nothing;
            return;
         end if;
         Begin_Icon;
         Emit (Fill & " " & Line & " 1.5 w 1 j 1 J");
         if Annotation_Kind = "Sound" then
            if Name = "Mic" then
               Emit ("7 10 m 7 18 l 13 18 l 13 10 l h f 5 11 m 5 4 15 4 15 11 c 10 5 m 10 1 l 6 1 m 14 1 l S");
            else   --  Speaker
               Emit ("2 7 4 6 re f 6 7 m 11 3 l 11 17 l 6 13 l h f");
               Emit ("13 7 m 15 9 15 11 13 13 c 15 4 m 18.5 8 18.5 12 15 16 c S");
            end if;
         elsif Name = "Paperclip" then
            Emit ("7 4 m 7 15 l 7 18.5 13 18.5 13 15 c 13 6 l 13 3.5 10 3.5 10 6 c 10 14 l S");
         elsif Name = "Graph" then
            Emit ("2 2 m 2 18 l 2 2 m 18 2 l S 4 2 3 8 re 9 2 3 13 re 14 2 3 6 re f");
         elsif Name = "Tag" then
            Emit ("2 10 m 8 18 l 18 18 l 18 2 l 8 2 l h f");
         else   --  PushPin
            Emit ("6 15 8 4 re f 4 11 m 16 11 l 13 15 l 7 15 l h f 10 11 m 10 1 l S");
         end if;
         Emit ("Q");
      end Symbol_Icon;

      --  A caret over Rect less /RD, filled with /C (black when absent).
      procedure Caret is
         Box  : constant Point_Pair := Inner_Box;
         Fill : constant String := Colour (Objects.Get (Dict, "C"), False, "0 g");
         Mid  : constant Long_Float := (Box.Low.X + Box.High.X) / 2.0;
      begin
         Count (4);
         if Fill'Length = 0 or else not Fits (Box, 0.0) then
            Kind := Nothing;
            return;
         end if;
         Emit (Fill & " " & Image (Box.Low) & " m " & Image (Point'(Mid, Box.High.Y)) & " l "
               & Image (Point'(Box.High.X, Box.Low.Y)) & " l "
               & Image (Point'(Mid, Box.Low.Y + (Box.High.Y - Box.Low.Y) / 3.0)) & " l h f");
      end Caret;

      --  A Stamp: its label framed in the colour of Texts.Stamp_Colour, in Helvetica-Bold.
      procedure Stamp is
         Name_E : constant Objects.Object := Get (Dict, "Name");
         Name   : constant String := (if Objects.Kind (Name_E) = Objects.Name_Object then Objects.Name_Text (Name_E)
                                      else "Draft");
         Colour_Text : constant String := Texts.Stamp_Colour (Name);
         Box    : constant Point_Pair := ((Rect (1), Rect (2)), (Rect (3), Rect (4)));
         Frame  : constant Long_Float :=
           Long_Float'Max (1.0, Long_Float'Min (Box.High.X - Box.Low.X, Box.High.Y - Box.Low.Y) / 15.0);
      begin
         Count (4);
         if not Fits (Box, 2.0 * Frame) then
            Kind := Nothing;
            return;
         end if;
         Emit (Image (Frame) & " w " & Colour_Text & " RG " & Box_Path (Box, Frame / 2.0) & " S");
         Use_Standard ("Helvetica-Bold");
         declare
            Inner : constant Point_Pair :=
              ((Box.Low.X + 2.0 * Frame, Box.Low.Y + 2.0 * Frame),
               (Box.High.X - 2.0 * Frame, Box.High.Y - 2.0 * Frame));
         begin
            Text_Block (Name_Of (Texts.Stamp_Label (Name)), Inner, 0.0, Colour_Text & " rg", 1, Single_Line);
         end;
      end Stamp;

      ------------------------------------------------------------------
      --  Widgets that show their field (SPECIFICATION D21)

      --  Key of the widget's field, inherited from its ancestors.
      function Inherited (Key : String) return Objects.Object is
         Field : Objects.Object := Dict;
      begin
         for Depth in 1 .. Field_Depth loop
            declare
               Value : constant Objects.Object := Get (Field, Key);
            begin
               if not Objects.Is_Null (Value) then
                  return Value;
               end if;
            end;
            Field := Get (Field, "Parent");
            exit when Objects.Kind (Field) /= Objects.Dictionary_Object;
         end loop;
         return Objects.Null_Value;
      end Inherited;

      Field_Flags : Long_Long_Integer := 0;

      function Flag_Set (Bit : Natural) return Boolean is ((Field_Flags / 2 ** Bit) mod 2 = 1);

      --  The field's content inside Clip (Rect less its border); Round for radio buttons.
      procedure Field_Content (Clip : Point_Pair) is
         Field_Type : constant Objects.Object := Inherited ("FT");
         MK         : constant Objects.Object := Get (Dict, "MK");
         Own_DA     : constant Objects.Object := Inherited ("DA");
         DA         : constant Texts.Default_Appearance :=
           Appearance_Of (if Objects.Is_Null (Own_DA) then Get (Form, "DA") else Own_DA);
         Own_Q      : constant Objects.Object := Inherited ("Q");
         Align      : constant Natural := Alignment (if Objects.Is_Null (Own_Q) then Get (Form, "Q") else Own_Q);
         Inner      : constant Point_Pair :=
           ((Clip.Low.X + Padding, Clip.Low.Y + Padding), (Clip.High.X - Padding, Clip.High.Y - Padding));

         procedure Begin_Clip is
         begin
            Emit ("q " & Box_Path (Clip, 0.0) & " W n");
         end Begin_Clip;

         --  Option K of /Opt: its export value (Export) or the text shown.
         function Option (Opt : Objects.Object; K : Positive; Export : Boolean) return Wide_Wide_String is
            Item : constant Objects.Object := Direct (Objects.Element (Opt, K));
         begin
            if Objects.Kind (Item) = Objects.String_Object then
               return Text_Of (Item);
            elsif Objects.Kind (Item) = Objects.Array_Object and then Objects.Length (Item) = 2 then
               return Text_Of (Direct (Objects.Element (Item, (if Export then 1 else 2))));
            end if;
            raise Malformed_Entry;
         end Option;

         procedure Text_Field is
            Value  : constant Objects.Object := Inherited ("V");
            Max    : constant Objects.Object := Inherited ("MaxLen");
            Comb   : constant Boolean :=
              Flag_Set (24) and then not Flag_Set (12) and then not Flag_Set (20)
              and then Objects.Kind (Max) = Objects.Integer_Object and then Objects.Integer_Value (Max) in 1 .. 10_000;
         begin
            if Flag_Set (13) then
               return;   --  a password field: its value is never drawn
            end if;
            if Objects.Kind (Value) = Objects.Stream_Object then
               raise Unavailable_Entry;   --  a text stream value is not read
            end if;
            declare
               Words : constant Wide_Wide_String :=
                 (if Objects.Kind (Value) = Objects.String_Object then Text_Of (Value)
                  else Texts.Plain_Text (Text_Of (Inherited ("RV"))));
            begin
               if Words'Length = 0 then
                  return;
               end if;
               Choose_Font (To_String (DA.Font_Name));
               Begin_Clip;
               if Comb then
                  Text_Block (Words, ((Clip.Low.X, Inner.Low.Y), (Clip.High.X, Inner.High.Y)), DA.Size, Fill_Of (DA),
                              0, Comb_Cells, Cells => Natural (Objects.Integer_Value (Max)));
               else
                  Text_Block (Words, Inner, DA.Size, Fill_Of (DA), Align,
                              (if Flag_Set (12) then Wrapped else Single_Line));
               end if;
               Emit ("Q");
            end;
         end Text_Field;

         procedure Choice_Field is
            Opt   : constant Objects.Object := Inherited ("Opt");
            Value : constant Objects.Object := Inherited ("V");
            Count_Of : constant Natural :=
              (if Objects.Kind (Opt) = Objects.Array_Object then Objects.Length (Opt)
               elsif Objects.Is_Null (Opt) then 0 else raise Malformed_Entry);

            --  Whether Value (a string or an array of strings) holds Export.
            function Holds (Export : Wide_Wide_String) return Boolean is
            begin
               if Objects.Kind (Value) = Objects.String_Object then
                  return Text_Of (Value) = Export;
               elsif Objects.Kind (Value) = Objects.Array_Object then
                  for K in 1 .. Objects.Length (Value) loop
                     if Text_Of (Direct (Objects.Element (Value, K))) = Export then
                        return True;
                     end if;
                  end loop;
               end if;
               return False;
            end Holds;
         begin
            if Flag_Set (17) then   --  combo box: the value, shown by its option's text
               declare
                  Shown : constant Wide_Wide_String :=
                    (if Objects.Kind (Value) = Objects.String_Object then Text_Of (Value)
                     elsif Objects.Kind (Value) = Objects.Array_Object and then Objects.Length (Value) > 0
                     then Text_Of (Direct (Objects.Element (Value, 1))) else "");

                  function Display return Wide_Wide_String is
                  begin
                     for K in 1 .. Count_Of loop
                        if Option (Opt, K, Export => True) = Shown then
                           return Option (Opt, K, Export => False);
                        end if;
                     end loop;
                     return Shown;
                  end Display;
               begin
                  if Shown'Length = 0 then
                     return;
                  end if;
                  Choose_Font (To_String (DA.Font_Name));
                  Begin_Clip;
                  Text_Block (Display, Inner, DA.Size, Fill_Of (DA), Align, Single_Line);
                  Emit ("Q");
               end;
               return;
            end if;
            --  List box: the options from /TI down, selected ones (/I, else /V) highlighted.
            declare
               TI       : constant Objects.Object := Inherited ("TI");
               Indices  : constant Objects.Object := Inherited ("I");
               First    : constant Natural :=
                 (if Objects.Kind (TI) = Objects.Integer_Object and then Objects.Integer_Value (TI) in 0 .. 1_000_000
                  then Natural (Objects.Integer_Value (TI)) else 0);
               Size     : constant Long_Float := (if DA.Size > 0.0 then DA.Size else 12.0);
               Step     : constant Long_Float := Line_Factor * Size;
               Top      : Long_Float := Inner.High.Y;

               function Selected (K : Positive) return Boolean is
               begin
                  if Objects.Kind (Indices) = Objects.Array_Object then
                     for J in 1 .. Objects.Length (Indices) loop
                        declare
                           E : constant Objects.Object := Direct (Objects.Element (Indices, J));
                        begin
                           if Objects.Kind (E) = Objects.Integer_Object
                             and then Objects.Integer_Value (E) = Long_Long_Integer (K - 1)
                           then
                              return True;
                           end if;
                        end;
                     end loop;
                     return False;
                  end if;
                  return Holds (Option (Opt, K, Export => True));
               end Selected;
            begin
               if Count_Of = 0 then
                  return;
               end if;
               Choose_Font (To_String (DA.Font_Name));
               Begin_Clip;
               for K in First + 1 .. Count_Of loop
                  exit when Top <= Clip.Low.Y;
                  if Selected (K) then
                     --  pdf.js's selection colour; ISO 32000-2 leaves it to the viewer.
                     Emit ("0.6 0.7569 0.8549 rg " & Image (Checked (Clip.Low.X)) & " " & Image (Checked (Top - Step))
                           & " " & Image (Checked (Clip.High.X - Clip.Low.X)) & " " & Image (Checked (Step)) & " re f");
                  end if;
                  Text_Block (Option (Opt, K, Export => False), ((Inner.Low.X, Top - Step), (Inner.High.X, Top)), Size,
                              Fill_Of (DA), Align, Single_Line);
                  Top := Top - Step;
               end loop;
               Emit ("Q");
            end;
         end Choice_Field;

         procedure Button_Field is
         begin
            if Flag_Set (16) then   --  push button: the caption; an icon is not drawn
               if not Objects.Is_Null (Get (MK, "I")) then
                  raise Unavailable_Entry;
               end if;
               declare
                  Caption : constant Wide_Wide_String := Text_Of (Get (MK, "CA"));
               begin
                  if Caption'Length = 0 then
                     return;
                  end if;
                  Choose_Font (To_String (DA.Font_Name));
                  Begin_Clip;
                  Text_Block (Caption, Inner, DA.Size, Fill_Of (DA), 1, Single_Line);
                  Emit ("Q");
               end;
               return;
            end if;
            declare
               State : constant Objects.Object := Get (Dict, "AS");
               On    : constant Objects.Object := (if Objects.Is_Null (State) then Inherited ("V") else State);
               Radio : constant Boolean := Flag_Set (15);
               Mark  : constant Objects.Object := Get (MK, "CA");
               Glyphs : Texts.Glyph_Vectors.Vector;
               W     : constant Long_Float := Clip.High.X - Clip.Low.X;
               H     : constant Long_Float := Clip.High.Y - Clip.Low.Y;
               Size  : constant Long_Float := (if DA.Size > 0.0 then DA.Size else 0.8 * Long_Float'Min (W, H));
            begin
               if Objects.Kind (On) /= Objects.Name_Object or else Objects.Is_Name (On, "Off") or else W <= 0.0
                 or else H <= 0.0
               then
                  return;
               end if;
               --  The /MK /CA character in ZapfDingbats: by default '4' (check mark) or 'l' (filled circle).
               Use_Standard ("ZapfDingbats", Direct_Codes => True);
               Encode ((if Objects.Kind (Mark) = Objects.String_Object and then Text_Of (Mark)'Length > 0
                        then Text_Of (Mark) elsif Radio then "l" else "4"), False, Glyphs);
               if Glyphs.Is_Empty then
                  return;
               end if;
               declare
                  Whole : constant Texts.Line := (First => 1, Last => Natural (Glyphs.Length));
                  Mark_Width : constant Long_Float := Texts.Width_Of (Glyphs, Whole) * Size / 1_000.0;
               begin
                  Begin_Clip;
                  Emit ("BT /F1 " & Image (Checked (Size)) & " Tf " & Fill_Of (DA));
                  --  Centred; ZapfDingbats marks stand about 0.7 of the size high.
                  Show (Glyphs, Whole, (Clip.Low.X + Clip.High.X - Mark_Width) / 2.0,
                        (Clip.Low.Y + Clip.High.Y) / 2.0 - 0.35 * Size);
                  Emit ("ET Q");
               end;
            end;
         end Button_Field;
      begin
         if Objects.Is_Name (Field_Type, "Tx") then
            Text_Field;
         elsif Objects.Is_Name (Field_Type, "Ch") then
            Choice_Field;
         elsif Objects.Is_Name (Field_Type, "Btn") then
            Button_Field;
         end if;
      end Field_Content;

      --  Whether a Widget's field would show something besides its background and border.
      function Shows_Field return Boolean is
         Field_Type : constant Objects.Object := Inherited ("FT");
         Value      : constant Objects.Object := Inherited ("V");
         MK         : constant Objects.Object := Get (Dict, "MK");

         function Non_Empty (Item : Objects.Object) return Boolean is
           (case Objects.Kind (Item) is
               when Objects.String_Object => Objects.Bytes (Item)'Length > 0,
               when Objects.Array_Object => Objects.Length (Item) > 0,
               when Objects.Null_Object => False,
               when Objects.Name_Object => not Objects.Is_Name (Item, "Off"),
               when others => True);
      begin
         if Objects.Is_Name (Field_Type, "Tx") then
            return Non_Empty (Value) or else not Objects.Is_Null (Inherited ("RV"));
         elsif Objects.Is_Name (Field_Type, "Ch") then
            return Non_Empty (Value) or else (not Flag_Set (17) and then Non_Empty (Inherited ("Opt")));
         elsif Objects.Is_Name (Field_Type, "Btn") then
            if Flag_Set (16) then   --  push button: a caption or an icon
               return Non_Empty (Get (MK, "CA")) or else not Objects.Is_Null (Get (MK, "I"));
            end if;
            declare
               State : constant Objects.Object := Get (Dict, "AS");
            begin
               return (if Objects.Is_Null (State) then Non_Empty (Value) else Non_Empty (State));
            end;
         end if;
         return False;
      end Shows_Field;

      procedure Widget is
         MK         : constant Objects.Object := Get (Dict, "MK");
         Background : constant String := Colour (Entry_Of (MK, "BG"), False, "");
         Border     : constant String := Colour (Entry_Of (MK, "BC"), True, "");
         Box        : constant Point_Pair := ((Rect (1), Rect (2)), (Rect (3), Rect (4)));
         Stroke     : constant Boolean := Border'Length > 0 and then Width > 0.0;
         Flags      : constant Objects.Object := Inherited ("Ff");
         Radio      : Boolean;
         Inset      : constant Long_Float := (if Stroke then Width else 0.0);
      begin
         if Objects.Kind (Flags) = Objects.Integer_Object and then Objects.Integer_Value (Flags) >= 0 then
            Field_Flags := Objects.Integer_Value (Flags) mod 2 ** 32;
         end if;
         --  Radio buttons (bit 16 without bit 17) are round, as viewers draw them.
         Radio := Objects.Is_Name (Inherited ("FT"), "Btn") and then Flag_Set (15) and then not Flag_Set (16);
         Count (16);
         if Radio then
            declare
               Side   : constant Long_Float := Long_Float'Min (Rect (3) - Rect (1), Rect (4) - Rect (2));
               Centre : constant Point := ((Rect (1) + Rect (3)) / 2.0, (Rect (2) + Rect (4)) / 2.0);
               Circle : constant Point_Pair := ((Centre.X - Side / 2.0, Centre.Y - Side / 2.0),
                                                (Centre.X + Side / 2.0, Centre.Y + Side / 2.0));
            begin
               if Background'Length > 0 and then Side > 0.0 then
                  Emit (Background & " " & Ellipse_Path (Circle, 0.0) & " f");
               end if;
               if Stroke and then Fits (Circle, Width / 2.0) then
                  Emit (Stroke_Setup (Border, Width) & " " & Ellipse_Path (Circle, Width / 2.0) & " S");
               end if;
            end;
         else
            if Background'Length > 0 then
               Emit (Background & " " & Box_Path (Box, 0.0) & " f");
            end if;
            if Stroke and then Fits (Box, Width / 2.0) then
               Emit (Stroke_Setup (Border, Width));
               if Style = 'U' then
                  Emit (Image (Point'(Rect (1), Rect (2) + Width / 2.0)) & " m "
                        & Image (Point'(Rect (3), Rect (2) + Width / 2.0)) & " l S");
               else
                  Emit (Box_Path (Box, Width / 2.0) & " S");
               end if;
            end if;
         end if;
         if Shows_Field and then Fits (Box, Inset) then
            Field_Content (((Rect (1) + Inset, Rect (2) + Inset), (Rect (3) - Inset, Rect (4) - Inset)));
         end if;
         if Length (Text) = 0 then
            Kind := Nothing;
         end if;
      end Widget;

      procedure Link is
         Box : constant Point_Pair := ((Rect (1), Rect (2)), (Rect (3), Rect (4)));
      begin
         Count (4);
         if Length (Stroke_Op) = 0 or else Width = 0.0 or else not Fits (Box, Width / 2.0) then
            Kind := Nothing;
            return;
         end if;
         Emit (Stroke_Setup (To_String (Stroke_Op), Width));
         if Style = 'U' then
            Emit (Image (Point'(Rect (1), Rect (2) + Width / 2.0)) & " m "
                  & Image (Point'(Rect (3), Rect (2) + Width / 2.0)) & " l S");
         else
            Emit (Box_Path (Box, Width / 2.0) & " S");
         end if;
      end Link;

      procedure Shape (Round : Boolean) is
         Box    : constant Point_Pair := Inner_Box;
         Fill   : constant Boolean := Length (Fill_Op) > 0;
         Stroke : constant Boolean := Length (Stroke_Op) > 0 and then Width > 0.0;
         Inset  : constant Long_Float := (if Stroke then Width / 2.0 else 0.0);
      begin
         Count (13);
         if (not Fill and then not Stroke) or else not Fits (Box, Inset) then
            Kind := Nothing;
            return;
         end if;
         Emit (Stroke_Setup (To_String (Stroke_Op), Width) & " " & To_String (Fill_Op));
         Emit ((if Round then Ellipse_Path (Box, Inset) else Box_Path (Box, Inset)) & " " & Paint (Fill, Stroke));
      end Shape;
   begin
      Content := Null_Unbounded_String;
      Resources := Objects.Null_Value;
      Kind := Drawn;
      Result := Success;
      if Annotation_Kind not in "Link" | "Square" | "Circle" | "Line" | "Polygon" | "PolyLine" | "Ink" | "Highlight"
        | "Underline" | "StrikeOut" | "Squiggly" | "Widget" | "FreeText" | "Text" | "Caret" | "FileAttachment"
        | "Sound" | "Stamp"
      then
         Kind := Unavailable;
         return;
      end if;
      declare
         R : constant Objects.Object := Numbers (Objects.Get (Dict, "Rect"), 4, 4);
         X1 : constant Long_Float := Number (Objects.Element (R, 1));
         Y1 : constant Long_Float := Number (Objects.Element (R, 2));
         X2 : constant Long_Float := Number (Objects.Element (R, 3));
         Y2 : constant Long_Float := Number (Objects.Element (R, 4));
      begin
         Rect := [Long_Float'Min (X1, X2), Long_Float'Min (Y1, Y2), Long_Float'Max (X1, X2), Long_Float'Max (Y1, Y2)];
      end;
      Read_Border;
      Stroke_Op := To_Unbounded_String
        (Colour (Objects.Get (Dict, "C"), True,
                 (if Annotation_Kind = "Link" then "" elsif Annotation_Kind = "Highlight" then "1 1 0 RG" else "0 G")));
      Fill_Op := To_Unbounded_String
        (if Annotation_Kind = "Highlight" then Colour (Objects.Get (Dict, "C"), False, "1 1 0 rg")
         else Colour (Objects.Get (Dict, "IC"), False, ""));
      declare
         CA : constant Objects.Object := Get (Dict, "CA");
      begin
         if Objects.Is_Number (CA) and then Objects.Number_Value (CA) in 0.0 .. 1.0 then
            Opacity := Objects.Number_Value (CA);
         end if;
      end;
      Blend := Annotation_Kind = "Highlight";
      if Annotation_Kind = "Link" then
         Link;
      elsif Annotation_Kind = "Square" then
         Shape (Round => False);
      elsif Annotation_Kind = "Circle" then
         Shape (Round => True);
      elsif Annotation_Kind = "Line" then
         Line_Annotation;
      elsif Annotation_Kind = "Polygon" then
         Polyline (Close => True);
      elsif Annotation_Kind = "PolyLine" then
         Polyline (Close => False);
      elsif Annotation_Kind = "Ink" then
         Ink;
      elsif Annotation_Kind = "Widget" then
         Widget;
      elsif Annotation_Kind = "FreeText" then
         Free_Text;
      elsif Annotation_Kind = "Text" then
         Note_Icon;
      elsif Annotation_Kind in "FileAttachment" | "Sound" then
         Symbol_Icon;
      elsif Annotation_Kind = "Caret" then
         Caret;
      elsif Annotation_Kind = "Stamp" then
         Stamp;
      else
         Markup;
      end if;
      if Kind /= Drawn then
         return;
      end if;
      declare
         Builder  : Objects.Dictionary_Builder;
         Whole    : Objects.Object;
         Inserted : Boolean;
      begin
         if Opacity < 1.0 or else Blend then
            declare
               State, Table : Objects.Object;
               B1, B2 : Objects.Dictionary_Builder;
            begin
               B1.Insert ("CA", Objects.Make_Real (Opacity), Inserted);
               B1.Insert ("ca", Objects.Make_Real (Opacity), Inserted);
               if Blend then
                  B1.Insert ("BM", Objects.Make_Name ([for C of String'("Multiply") => Character'Pos (C)]), Inserted);
               end if;
               B1.Finish (State);
               B2.Insert ("A", State, Inserted);
               B2.Finish (Table);
               Builder.Insert ("ExtGState", Table, Inserted);
            end;
            Content := "/A gs " & Text;
         else
            Content := Text;
         end if;
         if not Objects.Is_Null (Font_Resource) then
            declare
               Table : Objects.Object;
               B2    : Objects.Dictionary_Builder;
            begin
               B2.Insert ("F1", Font_Resource, Inserted);
               B2.Finish (Table);
               Builder.Insert ("Font", Table, Inserted);
            end;
         end if;
         Builder.Finish (Whole);
         Resources := (if Objects.Length (Whole) > 0 then Whole else Objects.Null_Value);
      end;
   exception
      when Malformed_Entry =>
         Content := Null_Unbounded_String;
         Resources := Objects.Null_Value;
         Kind := Malformed;
      when Oversized_Entry =>
         Content := Null_Unbounded_String;
         Resources := Objects.Null_Value;
         Kind := Too_Large;
      when Resolve_Failed =>
         Content := Null_Unbounded_String;
         Resources := Objects.Null_Value;
         Kind := Nothing;
      when Unavailable_Entry =>
         Content := Null_Unbounded_String;
         Resources := Objects.Null_Value;
         Kind := Unavailable;
   end Synthesize;

end Pdflib.Internal.Appearances;
