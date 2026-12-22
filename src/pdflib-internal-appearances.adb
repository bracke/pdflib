with Ada.Numerics.Long_Elementary_Functions;

package body Pdflib.Internal.Appearances is

   use Ada.Strings.Unbounded;
   use type Objects.Object_Kind;
   package Math renames Ada.Numerics.Long_Elementary_Functions;

   --  Raised by the readers below; handled in Synthesize alone.
   Malformed_Entry : exception;
   Oversized_Entry : exception;
   Resolve_Failed  : exception;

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
         begin
            Emit (Stroke_Setup (To_String (Stroke_Op), Width) & " " & To_String (Fill_Op));
            Emit (Image (Q1) & " m " & Image (Q2) & " l S");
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

      --  Whether a Widget's field would show something besides its background and border.
      function Shows_Field return Boolean is
         Field_Type, Flags, Value : Objects.Object := Objects.Null_Value;
         Field : Objects.Object := Dict;
         MK    : constant Objects.Object := Get (Dict, "MK");

         function Has_Bit (Bit : Long_Long_Integer) return Boolean is
           (Objects.Kind (Flags) = Objects.Integer_Object and then Objects.Integer_Value (Flags) >= 0
            and then (Objects.Integer_Value (Flags) / Bit) mod 2 = 1);

         function Non_Empty (Item : Objects.Object) return Boolean is
           (case Objects.Kind (Item) is
               when Objects.String_Object => Objects.Bytes (Item)'Length > 0,
               when Objects.Array_Object => Objects.Length (Item) > 0,
               when Objects.Null_Object => False,
               when Objects.Name_Object => not Objects.Is_Name (Item, "Off"),
               when others => True);
      begin
         for Depth in 1 .. Field_Depth loop
            if Objects.Is_Null (Field_Type) then
               Field_Type := Get (Field, "FT");
            end if;
            if Objects.Is_Null (Flags) then
               Flags := Get (Field, "Ff");
            end if;
            if Objects.Is_Null (Value) then
               Value := Get (Field, "V");
            end if;
            Field := Get (Field, "Parent");
            exit when Objects.Kind (Field) /= Objects.Dictionary_Object;
         end loop;
         if Objects.Is_Name (Field_Type, "Tx") then
            return Non_Empty (Value) or else not Objects.Is_Null (Get (Dict, "RV"));
         elsif Objects.Is_Name (Field_Type, "Ch") then
            return Non_Empty (Value) or else (not Has_Bit (2 ** 17) and then Non_Empty (Get (Dict, "Opt")));
         elsif Objects.Is_Name (Field_Type, "Btn") then
            if Has_Bit (2 ** 16) then   --  push button: a caption or an icon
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
      begin
         if Shows_Field then
            Kind := Unavailable;
            return;
         end if;
         Count (8);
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
        | "Underline" | "StrikeOut" | "Squiggly" | "Widget"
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
      else
         Markup;
      end if;
      if Kind /= Drawn then
         return;
      end if;
      if Opacity < 1.0 or else Blend then
         declare
            State, Table, Whole : Objects.Object;
            B1, B2, B3 : Objects.Dictionary_Builder;
            Inserted : Boolean;
         begin
            B1.Insert ("CA", Objects.Make_Real (Opacity), Inserted);
            B1.Insert ("ca", Objects.Make_Real (Opacity), Inserted);
            if Blend then
               B1.Insert ("BM", Objects.Make_Name ([for C of String'("Multiply") => Character'Pos (C)]), Inserted);
            end if;
            B1.Finish (State);
            B2.Insert ("A", State, Inserted);
            B2.Finish (Table);
            B3.Insert ("ExtGState", Table, Inserted);
            B3.Finish (Whole);
            Resources := Whole;
         end;
         Content := "/A gs " & Text;
      else
         Content := Text;
      end if;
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
   end Synthesize;

end Pdflib.Internal.Appearances;
