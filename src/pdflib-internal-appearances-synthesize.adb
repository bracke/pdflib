separate (Pdflib.Internal.Appearances)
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

   procedure Read_Border is separate;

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
               Saved   : constant Diagnostics.Diagnostic_List := Walk.Op.Messages.all;
               Outcome : Status;
            begin
               --  Simple, Type3 and horizontal Type0 fonts (SPECIFICATION D38); a vertical one is unusable here.
               Fonts.Load (Walk, Font_Dict, Font_Substitutes.None, Faces (1), Outcome);
               if Outcome = Success and then not Fonts.Vertical (Faces (1)) then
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
      Auto_Start : Long_Float := 12.0) is separate;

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

   procedure Line_Annotation is separate;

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
   procedure Markup is separate;

   --  A Redact annotation not yet applied (ISO 32000-2 12.5.6.23): the outline
   --  of each quadrilateral, or of Rect, in /C (red without it), as viewers mark
   --  the regions before redaction (SPECIFICATION D38).
   procedure Redact is separate;

   --  The XObject Place_Icon draws (/I0 of the resources), or null.
   Icon_Resource : Objects.Object := Objects.Null_Value;

   --  Draws the form XObject or image Raw (a reference) in Box, clipped to it,
   --  as the icon fit dictionary Fit places it (SPECIFICATION D38).
   procedure Place_Icon (Raw : Objects.Object; Fit : Objects.Object; Box : Point_Pair) is separate;

   --  A Movie's poster image, or a Screen's /MK background, border and icon (SPECIFICATION D38).
   procedure Media is separate;

   ------------------------------------------------------------------
   --  Text and icon annotations (SPECIFICATION D21)


   procedure Free_Text is separate;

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
   procedure Field_Content (Clip : Point_Pair) is separate;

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

   procedure Widget is separate;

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

   --  Whether appearances of the annotation kind are synthesized.
   function Is_Supported return Boolean is
     (Annotation_Kind in "Link" | "Square" | "Circle" | "Line" | "Polygon" | "PolyLine" | "Ink" | "Highlight"
        | "Underline" | "StrikeOut" | "Squiggly" | "Widget" | "FreeText" | "Text" | "Caret" | "FileAttachment"
        | "Sound" | "Stamp" | "Redact" | "Movie" | "Screen");

   --  /Rect, normalized.
   procedure Read_Rect is
      R : constant Objects.Object := Numbers (Objects.Get (Dict, "Rect"), 4, 4);
      X1 : constant Long_Float := Number (Objects.Element (R, 1));
      Y1 : constant Long_Float := Number (Objects.Element (R, 2));
      X2 : constant Long_Float := Number (Objects.Element (R, 3));
      Y2 : constant Long_Float := Number (Objects.Element (R, 4));
   begin
      Rect := [Long_Float'Min (X1, X2), Long_Float'Min (Y1, Y2), Long_Float'Max (X1, X2), Long_Float'Max (Y1, Y2)];
   end Read_Rect;

   --  The stroke and fill colours, the opacity and the blend mode.
   procedure Read_Paint is
   begin
      Stroke_Op := To_Unbounded_String
        (Colour (Objects.Get (Dict, "C"), True,
                 (if Annotation_Kind = "Link" then "" elsif Annotation_Kind = "Highlight" then "1 1 0 RG"
                  elsif Annotation_Kind = "Redact" then "1 0 0 RG" else "0 G")));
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
   end Read_Paint;

   --  Draws the kinds Draw leaves.
   procedure Draw_Other is
   begin
      if Annotation_Kind = "FreeText" then
         Free_Text;
      elsif Annotation_Kind = "Text" then
         Note_Icon;
      elsif Annotation_Kind in "FileAttachment" | "Sound" then
         Symbol_Icon;
      elsif Annotation_Kind = "Caret" then
         Caret;
      elsif Annotation_Kind = "Stamp" then
         Stamp;
      elsif Annotation_Kind = "Redact" then
         Redact;
      elsif Annotation_Kind in "Movie" | "Screen" then
         Media;
      else
         Markup;
      end if;
   end Draw_Other;

   --  Draws the annotation by its kind.
   procedure Draw is
   begin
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
      else
         Draw_Other;
      end if;
   end Draw;

   --  The content and its resources: the graphics state of the opacity and blend mode, and the font.
   procedure Finish is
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
      if not Objects.Is_Null (Icon_Resource) then
         declare
            Table : Objects.Object;
            B2    : Objects.Dictionary_Builder;
         begin
            B2.Insert ("I0", Icon_Resource, Inserted);
            B2.Finish (Table);
            Builder.Insert ("XObject", Table, Inserted);
         end;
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
   end Finish;
begin
   Content := Null_Unbounded_String;
   Resources := Objects.Null_Value;
   Kind := Drawn;
   Result := Success;
   if not Is_Supported then
      Kind := Unavailable;
      return;
   end if;
   Read_Rect;
   Read_Border;
   Read_Paint;
   Draw;
   if Kind /= Drawn then
      return;
   end if;
   Finish;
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
