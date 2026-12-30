with Ada.Characters.Handling;
with Ada.Numerics.Long_Elementary_Functions;
with Ada.Strings.Unbounded;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Pdflib.Internal.Field_Text;

package body Pdflib.Internal.Drawings is

   use Ada.Strings.Unbounded;
   use type Annotation_Copies.Markup_Kind;
   package Math renames Ada.Numerics.Long_Elementary_Functions;

   LF : constant Character := ASCII.LF;

   function R (Value : Long_Float) return String renames Field_Text.Real;

   function Subtype_Name (Kind : Drawn_Kind) return String is
     (case Kind is
         when Annotation_Copies.Ink => "Ink", when Annotation_Copies.Square => "Square",
         when Annotation_Copies.Circle => "Circle", when Annotation_Copies.Free_Text => "FreeText",
         when Annotation_Copies.Line => "Line", when Annotation_Copies.Polygon => "Polygon",
         when Annotation_Copies.Stamp => "Stamp");

   function Arrowhead (Item : Annotation_Copies.Markup) return Head is
      DX : constant Long_Float := Item.Line_End.X - Item.Anchor.X;
      DY : constant Long_Float := Item.Line_End.Y - Item.Anchor.Y;
      Span : constant Long_Float := Math.Sqrt (DX * DX + DY * DY);
      Side : constant Long_Float := 3.0 * Item.Line_Width + 4.0;
      Along : constant Long_Float := Side * Math.Cos (0.5) / Span;
      Across : constant Long_Float := Side * Math.Sin (0.5) / Span;
      E : Geometry.Point renames Item.Line_End;
   begin
      return [(E.X - Along * DX - Across * DY, E.Y - Along * DY + Across * DX),
              (E.X - Along * DX + Across * DY, E.Y - Along * DY - Across * DX)];
   end Arrowhead;

   function Bounds (Item : Annotation_Copies.Markup) return Geometry.Rectangle is
      Half : constant Long_Float := Item.Line_Width / 2.0 + 1.0;
      Low : Geometry.Point := (Long_Float'Last, Long_Float'Last);
      High : Geometry.Point := (Long_Float'First, Long_Float'First);
      procedure Include (P : Geometry.Point) is
      begin
         Low := (Long_Float'Min (Low.X, P.X), Long_Float'Min (Low.Y, P.Y));
         High := (Long_Float'Max (High.X, P.X), Long_Float'Max (High.Y, P.Y));
      end Include;
   begin
      if Item.Kind = Annotation_Copies.Line then
         Include (Item.Anchor);
         Include (Item.Line_End);
         if Item.Arrow then
            for P of Arrowhead (Item) loop
               Include (P);
            end loop;
         end if;
      elsif Item.Kind not in Annotation_Copies.Ink | Annotation_Copies.Polygon then
         return Item.Box;
      end if;
      for S of Item.Strokes loop
         for P of S loop
            Include (P);
         end loop;
      end loop;
      return (Lower_Left => (Low.X - Half, Low.Y - Half), Upper_Right => (High.X + Half, High.Y + Half));
   end Bounds;

   function Colour (Item : Annotation_Copies.Markup) return String is
     (R (Item.Colour.Red) & " " & R (Item.Colour.Green) & " " & R (Item.Colour.Blue));

   function DA (Item : Annotation_Copies.Markup) return String is
     ("/Helv " & R (Item.Font_Size) & " Tf " & Colour (Item) & " rg");

   function Pair (X, Y : Long_Float) return String is (R (X) & " " & R (Y));

   function Standard_Name (Text : String) return String is
      type Names is array (1 .. 14) of Unbounded_String;
      Standard : constant Names :=
        [To_Unbounded_String ("Approved"), To_Unbounded_String ("Experimental"),
         To_Unbounded_String ("NotApproved"), To_Unbounded_String ("AsIs"), To_Unbounded_String ("Expired"),
         To_Unbounded_String ("NotForPublicRelease"), To_Unbounded_String ("Confidential"),
         To_Unbounded_String ("Final"), To_Unbounded_String ("Sold"), To_Unbounded_String ("Departmental"),
         To_Unbounded_String ("ForComment"), To_Unbounded_String ("TopSecret"), To_Unbounded_String ("Draft"),
         To_Unbounded_String ("ForPublicRelease")];
      Plain : Unbounded_String;
   begin
      for C of Text loop
         if C /= ' ' then
            Append (Plain, Ada.Characters.Handling.To_Lower (C));
         end if;
      end loop;
      for N of Standard loop
         if Ada.Characters.Handling.To_Lower (To_String (N)) = To_String (Plain) then
            return To_String (N);
         end if;
      end loop;
      return "";
   end Standard_Name;

   function Stamp_Name (Item : Annotation_Copies.Markup) return String is
     (if Length (Item.Stamp_Name) > 0 then Standard_Name (To_String (Item.Stamp_Name))
      else Standard_Name (To_String (Item.Contents)));

   --  A stamp's text, centred: Helvetica as large as fits the box, at most 72 points and at least 4.
   function Stamp_Text
     (Item : Annotation_Copies.Markup; Box : Geometry.Rectangle; Font : access constant Embedded_Fonts.Face;
      Display : Embedded_Fonts.Display_Function) return String
     with SPARK_Mode => Off
   is
      Text : constant Wide_Wide_String :=
        Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Decode (To_String (Item.Contents));
      Room : constant Long_Float := (Geometry.Width (Box) - 2.0 * Item.Line_Width) / (0.6 * Long_Float (Text'Length));
      Size : constant Long_Float :=
        Long_Float'Max (4.0, Long_Float'Min (72.0, Long_Float'Min (Geometry.Height (Box) * 0.6, Room)));
      Missing : Boolean;
   begin
      return "q 1 0 0 1 " & Pair (Box.Lower_Left.X, Box.Lower_Left.Y) & " cm" & LF
        & Field_Text.Content (Text, "/Helv " & R (Size) & " Tf " & Colour (Item) & " rg", Geometry.Width (Box),
                              Geometry.Height (Box), 1, False, Missing, Font, Display)
        & "Q";
   end Stamp_Text;


   --  An ellipse inside Low .. High from four Bezier curves.
   function Ellipse (Low, High : Geometry.Point) return String is
      K : constant Long_Float := 0.552_284_75;
      CX : constant Long_Float := (Low.X + High.X) / 2.0;
      CY : constant Long_Float := (Low.Y + High.Y) / 2.0;
      RX : constant Long_Float := (High.X - Low.X) / 2.0;
      RY : constant Long_Float := (High.Y - Low.Y) / 2.0;
      function Curve (AX, AY, BX, BY, EX, EY : Long_Float) return String is
        (Pair (AX, AY) & " " & Pair (BX, BY) & " " & Pair (EX, EY) & " c" & LF);
   begin
      return Pair (High.X, CY) & " m" & LF
        & Curve (High.X, CY + K * RY, CX + K * RX, High.Y, CX, High.Y)
        & Curve (CX - K * RX, High.Y, Low.X, CY + K * RY, Low.X, CY)
        & Curve (Low.X, CY - K * RY, CX - K * RX, Low.Y, CX, Low.Y)
        & Curve (CX + K * RX, Low.Y, High.X, CY - K * RY, High.X, CY) & "s" & LF;
   end Ellipse;

   --  A path through a stroke's first and last points that curves through the midpoints between the
   --  others: each inner point pulls a cubic curve, a quadratic one raised, from the midpoint before it
   --  to the midpoint after it. The curve stays inside the points' hull, so the bounds still hold.
   function Smooth (Stroke : Annotation_Copies.Point_Vectors.Vector) return String is
      function Mid (A, B : Geometry.Point) return Geometry.Point is ((A.X + B.X) / 2.0, (A.Y + B.Y) / 2.0);
      function Toward (From, To : Geometry.Point) return Geometry.Point is
        (From.X + 2.0 * (To.X - From.X) / 3.0, From.Y + 2.0 * (To.Y - From.Y) / 3.0);
      Result : Unbounded_String := To_Unbounded_String (Pair (Stroke (1).X, Stroke (1).Y) & " m" & LF);
      Last : constant Natural := Stroke.Last_Index;
   begin
      if Last <= 2 then
         if Last = 2 then
            Append (Result, Pair (Stroke (2).X, Stroke (2).Y) & " l" & LF);
         end if;
         return To_String (Result);
      end if;
      Append (Result, Pair (Mid (Stroke (1), Stroke (2)).X, Mid (Stroke (1), Stroke (2)).Y) & " l" & LF);
      for I in 2 .. Last - 1 loop
         declare
            From : constant Geometry.Point := Mid (Stroke (I - 1), Stroke (I));
            To : constant Geometry.Point := Mid (Stroke (I), Stroke (I + 1));
            A : constant Geometry.Point := Toward (From, Stroke (I));
            B : constant Geometry.Point := Toward (To, Stroke (I));
         begin
            Append (Result, Pair (A.X, A.Y) & " " & Pair (B.X, B.Y) & " " & Pair (To.X, To.Y) & " c" & LF);
         end;
      end loop;
      Append (Result, Pair (Stroke (Last).X, Stroke (Last).Y) & " l" & LF);
      return To_String (Result);
   end Smooth;

   function Content
     (Item : Annotation_Copies.Markup; Box : Geometry.Rectangle;
      Font : access constant Embedded_Fonts.Face := null; Display : Embedded_Fonts.Display_Function := null)
      return String
     with SPARK_Mode => Off
   is
      Half : constant Long_Float := Item.Line_Width / 2.0;
      Pen : constant String := R (Item.Line_Width) & " w 1 J 1 j " & Colour (Item) & " RG" & LF;
      Inner_Low : constant Geometry.Point := (Box.Lower_Left.X + Half, Box.Lower_Left.Y + Half);
      Inner_High : constant Geometry.Point := (Box.Upper_Right.X - Half, Box.Upper_Right.Y - Half);
      Result : Unbounded_String;
   begin
      case Drawn_Kind (Item.Kind) is
         when Annotation_Copies.Ink =>
            Append (Result, Pen);
            for S of Item.Strokes loop
               Append (Result, Smooth (S) & "S" & LF);
            end loop;
         when Annotation_Copies.Square =>
            Append (Result, Pen & Pair (Inner_Low.X, Inner_Low.Y) & " "
                    & Pair (Inner_High.X - Inner_Low.X, Inner_High.Y - Inner_Low.Y) & " re S" & LF);
         when Annotation_Copies.Circle =>
            Append (Result, Pen & Ellipse (Inner_Low, Inner_High));
         when Annotation_Copies.Line =>
            Append (Result, Pen & Pair (Item.Anchor.X, Item.Anchor.Y) & " m " & Pair (Item.Line_End.X, Item.Line_End.Y)
                    & " l S" & LF);
            if Item.Arrow then
               declare
                  Ends : constant Head := Arrowhead (Item);
               begin
                  Append (Result, Pair (Ends (1).X, Ends (1).Y) & " m " & Pair (Item.Line_End.X, Item.Line_End.Y)
                          & " l " & Pair (Ends (2).X, Ends (2).Y) & " l S" & LF);
               end;
            end if;
         when Annotation_Copies.Polygon =>
            Append (Result, Pen);
            for I in 1 .. Item.Strokes (1).Last_Index loop
               Append (Result, Pair (Item.Strokes (1) (I).X, Item.Strokes (1) (I).Y) & (if I = 1 then " m" else " l")
                       & LF);
            end loop;
            Append (Result, "s" & LF);
         when Annotation_Copies.Stamp =>
            Append (Result, Pen & Pair (Inner_Low.X, Inner_Low.Y) & " "
                    & Pair (Inner_High.X - Inner_Low.X, Inner_High.Y - Inner_Low.Y) & " re S" & LF
                    & Stamp_Text (Item, Box, Font, Display));
         when Annotation_Copies.Free_Text =>
            declare
               Missing : Boolean;
            begin
               Append (Result, "q 1 0 0 1 " & Pair (Box.Lower_Left.X, Box.Lower_Left.Y) & " cm" & LF
                       & Field_Text.Content
                           (Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Decode (To_String (Item.Contents)),
                            DA (Item), Geometry.Width (Box), Geometry.Height (Box), 0, True, Missing, Font, Display)
                       & "Q");
            end;
      end case;
      return To_String (Result);
   end Content;

end Pdflib.Internal.Drawings;
