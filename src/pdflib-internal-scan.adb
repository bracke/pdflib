with Ada.Containers.Generic_Array_Sort;
with Ada.Unchecked_Deallocation;
with Pdflib.Geometry;

package body Pdflib.Internal.Scan is

   use Interfaces;
   use type Pdflib.Display_Commands.Fill_Rule;

   procedure Free_Mask is new Ada.Unchecked_Deallocation (Mask_Array, Mask_Access);

   procedure Free (Item : in out Mask_Access) is
   begin
      Free_Mask (Item);
   end Free;

   function Full (Grid : Grid_Size) return Unsigned_64 is
     (if Grid = 8 then Unsigned_64'Last else Shift_Left (1, Grid * Grid) - 1);

   function Population (Bits : Unsigned_64) return Natural is
      V : Unsigned_64 := Bits;
   begin
      V := V - (Shift_Right (V, 1) and 16#5555_5555_5555_5555#);
      V := (V and 16#3333_3333_3333_3333#) + (Shift_Right (V, 2) and 16#3333_3333_3333_3333#);
      V := (V + Shift_Right (V, 4)) and 16#0F0F_0F0F_0F0F_0F0F#;
      return Natural (Shift_Right (V * 16#0101_0101_0101_0101#, 56));
   end Population;

   type Edge is record
      X0, Y0, X1, Y1 : Long_Float;   --  Y0 < Y1
      Direction      : Integer;      --  +1 downward in source order, -1 upward
      First_Row      : Long_Long_Integer;
      Last_Row       : Long_Long_Integer;
   end record;

   type Edge_Array is array (Positive range <>) of Edge;
   type Edge_Array_Access is access Edge_Array;
   procedure Free_Edges is new Ada.Unchecked_Deallocation (Edge_Array, Edge_Array_Access);

   type Crossing is record
      X         : Long_Float;
      Direction : Integer;
   end record;

   type Crossing_Array is array (Positive range <>) of Crossing;
   type Crossing_Array_Access is access Crossing_Array;
   procedure Free_Crossings is new Ada.Unchecked_Deallocation (Crossing_Array, Crossing_Array_Access);

   function Before (L, R : Edge) return Boolean is (L.First_Row < R.First_Row);
   function Before (L, R : Crossing) return Boolean is
     (L.X < R.X or else (L.X = R.X and then L.Direction < R.Direction));

   type Index_Array is array (Positive range <>) of Positive;
   type Index_Array_Access is access Index_Array;
   procedure Free_Indices is new Ada.Unchecked_Deallocation (Index_Array, Index_Array_Access);

   --  Division rounding toward negative infinity.
   function Floor_Div (Value, Divisor : Long_Long_Integer) return Long_Long_Integer is
     (if Value >= 0 then Value / Divisor else -((-Value + Divisor - 1) / Divisor));

   procedure Sort_Edges is new Ada.Containers.Generic_Array_Sort (Positive, Edge, Edge_Array, Before);

   --  Smallest integer >= Value, with Value clamped to [Low, High] first.
   function Ceiling_Clamped (Value : Long_Float; Low, High : Long_Long_Integer) return Long_Long_Integer is
   begin
      if not (Value > Long_Float (Low)) then
         return Low;
      elsif Value > Long_Float (High) then
         return High;
      else
         return Long_Long_Integer (Long_Float'Ceiling (Value));
      end if;
   end Ceiling_Clamped;

   procedure Fill
     (Polygons : Paths.Polygon_Set;
      Rule     : Pdflib.Display_Commands.Fill_Rule;
      Area     : Region;
      Grid     : Grid_Size;
      Target   : in out Mask_Array;
      Touched  : in out Pixel_Box;
      Op       : in out Budgets.Operation;
      Result   : out Status)
   is
      G         : constant Long_Float := Long_Float (Grid);
      LG        : constant Long_Long_Integer := Long_Long_Integer (Grid);
      Row_Low   : constant Long_Long_Integer := Long_Long_Integer (Area.Y0) * LG;
      Row_High  : constant Long_Long_Integer :=
        (Long_Long_Integer (Area.Y0) + Long_Long_Integer (Area.Height)) * LG - 1;
      Col_Low   : constant Long_Long_Integer := Long_Long_Integer (Area.X0) * LG;
      Col_High  : constant Long_Long_Integer := (Long_Long_Integer (Area.X0) + Long_Long_Integer (Area.Width)) * LG;
      Edges     : Edge_Array_Access;
      Crossings : Crossing_Array_Access;
      Active    : Index_Array_Access;
      Count     : Natural := 0;
      Reserved  : Byte_Count := 0;
      New_Box   : Pixel_Box;

      procedure Clean is
      begin
         Free_Edges (Edges);
         Free_Crossings (Crossings);
         Free_Indices (Active);
         if Reserved > 0 then
            Op.Release_Work (Reserved);
            Reserved := 0;
         end if;
      end Clean;

      procedure Add_Edge (A, B : Geometry.Point) is
         E : Edge;
      begin
         if A.Y = B.Y then
            return;   --  horizontal edges cross no sample row
         end if;
         if A.Y < B.Y then
            E := (A.X, A.Y, B.X, B.Y, 1, 0, 0);
         else
            E := (B.X, B.Y, A.X, A.Y, -1, 0, 0);
         end if;
         --  Rows R with Y0 <= (R + 0.5) / G < Y1.
         E.First_Row := Ceiling_Clamped (E.Y0 * G - 0.5, Row_Low, Row_High + 1);
         E.Last_Row := Ceiling_Clamped (E.Y1 * G - 0.5, Row_Low, Row_High + 1) - 1;
         if E.Last_Row < E.First_Row then
            return;
         end if;
         Count := Count + 1;
         Edges (Count) := E;
      end Add_Edge;


      --  Clears the coverage of the previous fill.
      procedure Clear_Touched is
      begin
         if not Touched.Empty then
            for Y in Touched.Y0 .. Touched.Y1 loop
               Target (Y * Area.Width + Touched.X0 .. Y * Area.Width + Touched.X1) := [others => 0];
            end loop;
         end if;
         Touched := (Empty => True, others => 0);
      end Clear_Touched;

      --  The number of edges of the contours with at least two points.
      function Count_Edges return Natural is
         Total : Natural := 0;
      begin
         for C of Polygons.Contours loop
            if C.Count >= 2 then
               Total := Total + C.Count;
            end if;
         end loop;
         return Total;
      end Count_Edges;

      --  Adds the edges of every contour with at least two points.
      procedure Build_Edges is
      begin
         for C of Polygons.Contours loop
            if C.Count >= 2 then
               for K in C.First .. C.First + C.Count - 1 loop
                  Add_Edge (Polygons.Points (K),
                            Polygons.Points (if K = C.First + C.Count - 1 then C.First else K + 1));
               end loop;
            end if;
         end loop;
      end Build_Edges;

      --  Covers the sample columns First .. Stop - 1 of sample row Bit_Row in pixel row Pixel_Row.
      --  Both lie within Col_Low .. Col_High, so that they count from the area's left edge.
      procedure Cover_Span (First, Stop : Long_Long_Integer; Pixel_Row, Bit_Row : Natural) is
         --  The samples Low .. High - 1 of a pixel's row.
         function Samples (Low, High : Natural) return Unsigned_64 is
           (Shift_Left (Shift_Left (Unsigned_64'(1), High - Low) - 1, Bit_Row + Low));
      begin
         if Stop <= First then
            return;
         end if;
         declare
            From   : constant Natural := Natural (First - Col_Low);
            Last   : constant Natural := Natural (Stop - 1 - Col_Low);
            Left   : constant Natural := From / Grid;
            Right  : constant Natural := Last / Grid;
            Start  : constant Natural := Pixel_Row * Area.Width;
            Low    : constant Natural := From - Left * Grid;
            High   : constant Natural := Last - Right * Grid + 1;
            Across : constant Unsigned_64 := Samples (0, Grid);
         begin
            if Left = Right then
               Target (Start + Left) := Target (Start + Left) or Samples (Low, High);
            else
               Target (Start + Left) := Target (Start + Left) or Samples (Low, Grid);
               --  The pixels between are covered from side to side.
               for Pixel of Target (Start + Left + 1 .. Start + Right - 1) loop
                  Pixel := Pixel or Across;
               end loop;
               Target (Start + Right) := Target (Start + Right) or Samples (0, High);
            end if;
            if New_Box.Empty then
               New_Box := (False, Left, Pixel_Row, Right, Pixel_Row);
            else
               New_Box.X0 := Natural'Min (New_Box.X0, Left);
               New_Box.X1 := Natural'Max (New_Box.X1, Right);
               New_Box.Y0 := Natural'Min (New_Box.Y0, Pixel_Row);
               New_Box.Y1 := Natural'Max (New_Box.Y1, Pixel_Row);
            end if;
         end;
      end Cover_Span;

      --  Fills sample row Row from the Live active edges.
      procedure Fill_Row (Row : Long_Long_Integer; Live : Natural) is
         Y_Sample  : constant Long_Float := (Long_Float (Row) + 0.5) / G;
         N         : Natural := 0;
         Winding   : Integer := 0;
         Pixel_Row : constant Natural := Natural (Floor_Div (Row, LG) - Long_Long_Integer (Area.Y0));
         Bit_Row   : constant Natural := Natural (Row mod LG) * Grid;
      begin
         for K in 1 .. Live loop
            declare
               E : Edge renames Edges (Active (K));
            begin
               N := N + 1;
               Crossings (N) :=
                 (X => E.X0 + (Y_Sample - E.Y0) * (E.X1 - E.X0) / (E.Y1 - E.Y0), Direction => E.Direction);
            end;
         end loop;
         --  Insertion sort: crossing lists are short and nearly sorted.
         for I in 2 .. N loop
            declare
               Item : constant Crossing := Crossings (I);
               J    : Natural := I - 1;
            begin
               while J >= 1 and then Before (Item, Crossings (J)) loop
                  Crossings (J + 1) := Crossings (J);
                  J := J - 1;
               end loop;
               Crossings (J + 1) := Item;
            end;
         end loop;
         for I in 1 .. N - 1 loop
            Winding := Winding + Crossings (I).Direction;
            if (if Rule = Pdflib.Display_Commands.Nonzero then Winding /= 0 else Winding mod 2 /= 0) then
               --  Columns C with Xa <= (C + 0.5) / G < Xb.
               Cover_Span (Ceiling_Clamped (Crossings (I).X * G - 0.5, Col_Low, Col_High),
                           Ceiling_Clamped (Crossings (I + 1).X * G - 0.5, Col_Low, Col_High),
                           Pixel_Row, Bit_Row);
            end if;
         end loop;
      end Fill_Row;

      --  Scans the sorted edges row by row. On failure the work is released.
      procedure Scan_Rows is
         Next   : Positive := 1;
         Live   : Natural := 0;
         Row    : Long_Long_Integer := (if Count > 0 then Edges (1).First_Row else Row_High + 1);
      begin
         while Row <= Row_High and then (Live > 0 or else Next <= Count) loop
            if Live = 0 and then Next <= Count and then Edges (Next).First_Row > Row then
               Row := Edges (Next).First_Row;   --  skip empty rows
               exit when Row > Row_High;
            end if;
            --  Activate and retire edges.
            while Next <= Count and then Edges (Next).First_Row <= Row loop
               Live := Live + 1;
               Active (Live) := Next;
               Next := Next + 1;
            end loop;
            declare
               Kept : Natural := 0;
            begin
               for K in 1 .. Live loop
                  if Edges (Active (K)).Last_Row >= Row then
                     Kept := Kept + 1;
                     Active (Kept) := Active (K);
                  end if;
               end loop;
               Live := Kept;
            end;
            Op.Charge (Byte_Count (Live) + 1, Result);
            if Result /= Success then
               Clean;
               return;
            end if;
            Fill_Row (Row, Live);
            Row := Row + 1;
         end loop;
      end Scan_Rows;

      Total_Edges : Natural := 0;
   begin
      Result := Success;
      --  Clear the previous coverage.
      Clear_Touched;
      Total_Edges := Count_Edges;
      if Total_Edges = 0 then
         return;
      end if;
      Op.Reserve_Work (Byte_Count (Total_Edges) * (Edge'Size / 8 + Crossing'Size / 8 + 4), Result);
      if Result /= Success then
         return;
      end if;
      Reserved := Byte_Count (Total_Edges) * (Edge'Size / 8 + Crossing'Size / 8 + 4);
      Edges := new Edge_Array (1 .. Total_Edges);
      Crossings := new Crossing_Array (1 .. Total_Edges);
      Active := new Index_Array (1 .. Total_Edges);
      Build_Edges;
      Sort_Edges (Edges (1 .. Count));
      Scan_Rows;
      if Result /= Success then
         return;
      end if;
      Touched := New_Box;
      Clean;
   end Fill;

end Pdflib.Internal.Scan;
