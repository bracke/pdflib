separate (Pdflib.Internal.Shadings)
procedure Rasterize
  (Item      : Shading;
   Store     : Functions.Store;
   M         : Geometry.Matrix;
   X0, Y0    : Integer;
   Columns   : Positive;
   Rows      : Positive;
   Grid      : Positive;
   Flatness  : Long_Float;
   Max_Depth : Natural;
   Pieces    : in out Long_Long_Integer;
   Op        : in out Budgets.Operation;
   Result    : out Status;
   View      : CS.Plates.Plate_View := CS.Plates.No_Plates)
is
   Max_Pieces : constant Long_Long_Integer := Long_Long_Integer (Op.Profile.Shading_Pieces);
   Count      : constant Positive := Item.Values;
   Inv        : Geometry.Matrix := Geometry.Identity;
   Invertible : Boolean := True;
   Extra      : constant Byte_Count := Extra_Cost (Item, Store);   --  per colour

   type Device_Vertex is record
      X, Y : Long_Float := 0.0;
      V    : CS.Value_Array := [others => 0.0];
   end record;

   procedure Count_Piece is
   begin
      if Pieces >= Max_Pieces then
         Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      Pieces := Pieces + 1;
   end Count_Piece;

   function Colour_Of (Values : CS.Value_Array) return DC.Colour is
     (Convert (Item, Store, (if Item.Parametric then Function_Values (Item, Store, [1 => Values (1)]) else Values),
               View));

   --  Paints the pixels whose centres lie in triangle A B C (edges included)
   --  and reports the samples it covers.
   procedure Triangle (A, B, C : Device_Vertex) is
      Area      : constant Long_Float := (B.X - A.X) * (C.Y - A.Y) - (C.X - A.X) * (B.Y - A.Y);
      Eps       : constant := 1.0E-9;
      G         : constant Long_Float := Long_Float (Grid);
      LG        : constant Long_Long_Integer := Long_Long_Integer (Grid);
      Full_Bits : constant Interfaces.Unsigned_64 := Scan.Full (Grid);
      Low_X     : constant Long_Float := Long_Float'Min (A.X, Long_Float'Min (B.X, C.X));
      High_X    : constant Long_Float := Long_Float'Max (A.X, Long_Float'Max (B.X, C.X));
      Low_Y     : constant Long_Float := Long_Float'Min (A.Y, Long_Float'Min (B.Y, C.Y));
      High_Y    : constant Long_Float := Long_Float'Max (A.Y, Long_Float'Max (B.Y, C.Y));

      --  An edge with its end points in a fixed order (lower Y first, then
      --  lower X), so the two triangles sharing it compute the same crossings.
      type Edge_Line is record
         PX, PY, QX, QY : Long_Float;
      end record;

      function Canonical (U, V : Device_Vertex) return Edge_Line is
        (if U.Y < V.Y or else (U.Y = V.Y and then U.X <= V.X) then (U.X, U.Y, V.X, V.Y)
         else (V.X, V.Y, U.X, U.Y));

      Edges : constant array (1 .. 3) of Edge_Line := [Canonical (A, B), Canonical (B, C), Canonical (C, A)];

      --  Per sample row of a pixel row, the global sample columns the triangle spans.
      type Sample_Columns is array (0 .. Grid - 1) of Long_Long_Integer;

      --  First and last block index of the pixels meeting [Low, High] along
      --  an axis of Size cells starting at device pixel Origin.
      procedure Span (Low, High : Long_Float; Origin : Integer; Size : Positive; First, Last : out Integer) is
         F : constant Long_Float := Long_Float'Floor (Low - Long_Float (Origin));
         L : constant Long_Float := Long_Float'Floor (High - Long_Float (Origin));
      begin
         First := Integer (Long_Float'Max (0.0, Long_Float'Min (Long_Float (Size), F)));
         Last := Integer (Long_Float'Max (-1.0, Long_Float'Min (Long_Float (Size - 1), L)));
      end Span;

      --  Global sample columns First .. Last whose positions lie on the
      --  triangle's span of the sample row at YS (ends included); First >
      --  Last when the row misses the triangle.
      procedure Row_Span (YS : Long_Float; First, Last : out Long_Long_Integer) is
         Low   : Long_Float := Long_Float'Last;
         High  : Long_Float := Long_Float'First;
      begin
         First := 1;
         Last := 0;
         for E of Edges loop
            if E.PY <= YS and then YS <= E.QY then
               if E.PY = E.QY then
                  Low := Long_Float'Min (Low, E.PX);
                  High := Long_Float'Max (High, E.QX);
               else
                  declare
                     X : constant Long_Float := E.PX + (YS - E.PY) * (E.QX - E.PX) / (E.QY - E.PY);
                  begin
                     Low := Long_Float'Min (Low, X);
                     High := Long_Float'Max (High, X);
                  end;
               end if;
            end if;
         end loop;
         --  Within the triangle's bounds and the block (so the columns are in range).
         Low := Long_Float'Max (Long_Float'Max (Low, Low_X), Long_Float (X0) - 1.0);
         High := Long_Float'Min (Long_Float'Min (High, High_X), Long_Float (X0 + Columns) + 1.0);
         if Low <= High then
            --  Columns K with Low <= (K + 0.5) / G <= High.
            First := Long_Long_Integer (Long_Float'Ceiling (Low * G - 0.5));
            Last := Long_Long_Integer (Long_Float'Floor (High * G - 0.5));
         end if;
      end Row_Span;

      --  The spans of the sample rows of the pixel row whose top is Top (with more than one sample per row).
      procedure Row_Spans (Top : Long_Float; Firsts, Lasts : in out Sample_Columns) is
      begin
         for J in 0 .. Grid - 1 loop
            if Top + (Long_Float (J) + 0.5) / G >= Low_Y and then Top + (Long_Float (J) + 0.5) / G <= High_Y
            then
               Row_Span (Top + (Long_Float (J) + 0.5) / G, Firsts (J), Lasts (J));
            end if;
         end loop;
      end Row_Spans;

      function In_BBox (PX, PY : Long_Float) return Boolean is
         P : constant Geometry.Point := Geometry.Apply (Inv, (PX, PY));
      begin
         return P.X >= Item.BBox.Lower_Left.X and then P.X <= Item.BBox.Upper_Right.X
           and then P.Y >= Item.BBox.Lower_Left.Y and then P.Y <= Item.BBox.Upper_Right.Y;
      end In_BBox;

      --  The samples of the pixel at Left, Top (its first global sample column Base) inside the triangle
      --  and the BBox.
      function Samples_Of (Firsts, Lasts : Sample_Columns; Base : Long_Long_Integer; Left, Top : Long_Float)
                           return Interfaces.Unsigned_64
      is
         Samples : Interfaces.Unsigned_64 := 0;
      begin
         for J in 0 .. Grid - 1 loop
            declare
               Low  : constant Long_Long_Integer := Long_Long_Integer'Max (Firsts (J), Base);
               High : constant Long_Long_Integer := Long_Long_Integer'Min (Lasts (J), Base + LG - 1);
            begin
               if Low <= High then
                  Samples := Samples or Interfaces.Shift_Left
                    (Interfaces.Shift_Left (1, Natural (High - Low) + 1) - 1,
                     J * Grid + Natural (Low - Base));
               end if;
            end;
         end loop;
         if Samples /= 0 and then Item.Has_BBox then
            for Bit in 0 .. Grid * Grid - 1 loop
               if (Samples and Interfaces.Shift_Left (1, Bit)) /= 0
                 and then not In_BBox (Left + (Long_Float (Bit mod Grid) + 0.5) / G,
                                       Top + (Long_Float (Bit / Grid) + 0.5) / G)
               then
                  Samples := Samples and not Interfaces.Shift_Left (1, Bit);
               end if;
            end loop;
         end if;
         return Samples;
      end Samples_Of;

      --  Paints the pixel at (Column, Row) with the colour at weights WA, WB, WC (Centre: of its centre).
      procedure Paint_Weighted (Column, Row : Integer; WA, WB, WC : Long_Float) is
         Values : CS.Value_Array := [others => 0.0];
      begin
         for K in 1 .. Count loop
            Values (K) := WA * A.V (K) + WB * B.V (K) + WC * C.V (K);
         end loop;
         Paint (Column, Row, Colour_Of (Values), Centre => True);
      end Paint_Weighted;

      --  Paints the pixel at (Column, Row) with the colour of its centre clamped into the triangle:
      --  negative weights dropped.
      procedure Paint_Clamped (Column, Row : Integer; WA, WB, WC : Long_Float) is
         CA     : constant Long_Float := Long_Float'Max (0.0, WA);
         CB     : constant Long_Float := Long_Float'Max (0.0, WB);
         CC     : constant Long_Float := Long_Float'Max (0.0, WC);
         Sum    : constant Long_Float := CA + CB + CC;
         Values : CS.Value_Array := [others => 0.0];
      begin
         for K in 1 .. Count loop
            Values (K) := (CA * A.V (K) + CB * B.V (K) + CC * C.V (K)) / Sum;
         end loop;
         Paint (Column, Row, Colour_Of (Values), Centre => False);
      end Paint_Clamped;

      --  The block pixel (Column, Row) of the pixel row with top Top and sample spans Firsts, Lasts.
      procedure Pixel (Column, Row : Integer; Top : Long_Float; Firsts, Lasts : Sample_Columns) is
         PY      : constant Long_Float := Top + 0.5;
         Left    : constant Long_Float := Long_Float (X0 + Column);
         PX      : constant Long_Float := Left + 0.5;
         Base    : constant Long_Long_Integer := Long_Long_Integer (X0 + Column) * LG;
         WA      : constant Long_Float := ((B.X - PX) * (C.Y - PY) - (C.X - PX) * (B.Y - PY)) / Area;
         WB      : constant Long_Float := ((C.X - PX) * (A.Y - PY) - (A.X - PX) * (C.Y - PY)) / Area;
         WC      : constant Long_Float := 1.0 - WA - WB;
         Centre  : Boolean := WA >= -Eps and then WB >= -Eps and then WC >= -Eps;
         Samples : Interfaces.Unsigned_64 := 0;
         Settled : Boolean := False;   --  all samples covered, centre painted
      begin
         if Centre and then Item.Has_BBox then
            Centre := In_BBox (PX, PY);
         end if;
         if Grid = 1 then
            Samples := (if Centre then 1 else 0);   --  the only sample is the centre
         elsif Covered (Column, Row) = Full_Bits and then Centre_Painted (Column, Row) then
            Settled := True;
         else
            Samples := Samples_Of (Firsts, Lasts, Base, Left, Top);
         end if;
         if Samples /= 0 then
            Cover (Column, Row, Samples);
         end if;
         if Centre then
            Paint_Weighted (Column, Row, WA, WB, WC);
         elsif Samples /= 0 and then not Settled and then not Centre_Painted (Column, Row) then
            Paint_Clamped (Column, Row, WA, WB, WC);
         end if;
      end Pixel;

      C0, C1, R0, R1 : Integer;
   begin
      if not Geometry.Is_Finite (Area) or else abs Area < 1.0E-12 then
         return;   --  a degenerate triangle covers no pixel centre or sample
      end if;
      Span (Low_X, High_X, X0, Columns, C0, C1);
      Span (Low_Y, High_Y, Y0, Rows, R0, R1);
      if C0 > C1 then
         return;
      end if;
      for Row in R0 .. R1 loop
         Op.Charge (Byte_Count (C1 - C0 + 1) * (Byte_Count (Grid) + Extra), Result);
         exit when Result /= Success;
         declare
            Top        : constant Long_Float := Long_Float (Y0 + Row);
            Firsts     : Sample_Columns := [others => 1];
            Lasts      : Sample_Columns := [others => 0];
         begin
            if Grid > 1 then
               Row_Spans (Top, Firsts, Lasts);
            end if;
            for Column in C0 .. C1 loop
               Pixel (Column, Row, Top, Firsts, Lasts);
            end loop;
         end;
      end loop;
   end Triangle;

   type Point_Row is array (Natural range <>) of Geometry.Point;
   type Row_Access is access Point_Row;
   procedure Free is new Ada.Unchecked_Deallocation (Point_Row, Row_Access);

   type Weights is array (0 .. 3) of Long_Float;

   --  The cubic Bernstein weights at K / N, both T and 1 - T from integers.
   function Bernstein (K, N : Natural) return Weights is
      T : constant Long_Float := Long_Float (K) / Long_Float (N);
      S : constant Long_Float := Long_Float (N - K) / Long_Float (N);
   begin
      return [S * S * S, 3.0 * (S * S) * T, 3.0 * (T * T) * S, T * T * T];
   end Bernstein;

   function Distance (A, B : Geometry.Point) return Long_Float is
     (Math.Sqrt ((A.X - B.X) ** 2 + (A.Y - B.Y) ** 2));

   --  Draws a patch (device space) as a uniform grid of N_U x N_V cells
   --  in (u, v), each grid point evaluated once and shared by the cells
   --  around it, so the cells tile the patch without T-junctions (folds
   --  included); cells in order of v, then u, both ascending (later over
   --  earlier: where the patch folds, larger v, then larger u, is on top).
   --  N_U and N_V keep the surface within Flatness of the triangles and
   --  the colour within Tolerance of its bilinear interpolation:
   --  0.75 D_U / N_U ** 2 + 0.75 D_V / N_V ** 2 + 2.25 D_UV / (N_U N_V)
   --  bounds the geometric error (D_U, D_V the largest second differences
   --  of the control net along u and v, D_UV its largest mixed difference),
   --  each term held to a third of Flatness, and the colour twist of a cell
   --  is that of the patch divided by N_U N_V; neither count exceeds the
   --  patch's control polygon length along it (cells at most a pixel long)
   --  or 2 ** Max_Depth.
   procedure Patch (P : Patch_Points; C : Corner_Values) is
      Huge                 : constant := 1.0E18;
      Third                : constant Long_Float := Flatness / 3.0;
      Second_U, Second_V   : Long_Float := 0.0;
      Twist                : Long_Float := 0.0;
      Length_U, Length_V   : Long_Float := 0.0;
      Colour_Need          : Long_Float := 0.0;
      Lo_X, Lo_Y           : Long_Float := Long_Float'Last;
      Hi_X, Hi_Y           : Long_Float := Long_Float'First;

      function Norm (X, Y : Long_Float) return Long_Float is (Math.Sqrt (X * X + Y * Y));

      --  The bounds, second differences and polygon lengths of the control net along u and v.
      procedure Measure_Net is
      begin
         for A in 0 .. 3 loop
            declare
               Along_U, Along_V : Long_Float := 0.0;
            begin
               for B in 0 .. 3 loop
                  Lo_X := Long_Float'Min (Lo_X, P (A, B).X);
                  Lo_Y := Long_Float'Min (Lo_Y, P (A, B).Y);
                  Hi_X := Long_Float'Max (Hi_X, P (A, B).X);
                  Hi_Y := Long_Float'Max (Hi_Y, P (A, B).Y);
               end loop;
               for B in 0 .. 1 loop
                  Second_U := Long_Float'Max
                    (Second_U, Norm (P (B, A).X - 2.0 * P (B + 1, A).X + P (B + 2, A).X,
                                     P (B, A).Y - 2.0 * P (B + 1, A).Y + P (B + 2, A).Y));
                  Second_V := Long_Float'Max
                    (Second_V, Norm (P (A, B).X - 2.0 * P (A, B + 1).X + P (A, B + 2).X,
                                     P (A, B).Y - 2.0 * P (A, B + 1).Y + P (A, B + 2).Y));
               end loop;
               for B in 0 .. 2 loop
                  Along_U := Along_U + Distance (P (B, A), P (B + 1, A));
                  Along_V := Along_V + Distance (P (A, B), P (A, B + 1));
               end loop;
               Length_U := Long_Float'Max (Length_U, Along_U);
               Length_V := Long_Float'Max (Length_V, Along_V);
            end;
         end loop;
      end Measure_Net;

      --  The largest mixed difference of the control net, and the cells the colour twist needs.
      procedure Measure_Twists is
      begin
         for A in 0 .. 2 loop
            for B in 0 .. 2 loop
               Twist := Long_Float'Max
                 (Twist, Norm (P (A, B).X - P (A + 1, B).X - P (A, B + 1).X + P (A + 1, B + 1).X,
                               P (A, B).Y - P (A + 1, B).Y - P (A, B + 1).Y + P (A + 1, B + 1).Y));
            end loop;
         end loop;
         for K in 1 .. Count loop
            declare
               D : constant Long_Float := 0.25 * abs (C (0, 0) (K) - C (1, 0) (K) - C (0, 1) (K) + C (1, 1) (K));
            begin
               if D > Item.Tolerance (K) then
                  Colour_Need := Long_Float'Max
                    (Colour_Need, (if Item.Tolerance (K) > 0.0 then Long_Float'Min (Huge, D / Item.Tolerance (K))
                                   else Huge));
               end if;
            end;
         end loop;
      end Measure_Twists;

      --  Whether a measure is not finite, or the control points (which bound the patch) lie outside the block.
      function Skipped return Boolean is
        (not (Geometry.Is_Finite (Lo_X) and then Geometry.Is_Finite (Lo_Y)
              and then Geometry.Is_Finite (Hi_X) and then Geometry.Is_Finite (Hi_Y)
              and then Geometry.Is_Finite (Second_U) and then Geometry.Is_Finite (Second_V)
              and then Geometry.Is_Finite (Twist)
              and then Geometry.Is_Finite (Length_U) and then Geometry.Is_Finite (Length_V))
         or else Hi_X < Long_Float (X0) or else Lo_X > Long_Float (X0 + Columns)
         or else Hi_Y < Long_Float (Y0) or else Lo_Y > Long_Float (Y0 + Rows));

      --  Whether the cell A B E F meets the block (cells outside it cover none of its pixels).
      function In_Block (A, B, E, F : Geometry.Point) return Boolean is
        (Long_Float'Max (Long_Float'Max (A.X, B.X), Long_Float'Max (E.X, F.X)) >= Long_Float (X0)
         and then Long_Float'Min (Long_Float'Min (A.X, B.X), Long_Float'Min (E.X, F.X))
                  <= Long_Float (X0 + Columns)
         and then Long_Float'Max (Long_Float'Max (A.Y, B.Y), Long_Float'Max (E.Y, F.Y))
                  >= Long_Float (Y0)
         and then Long_Float'Min (Long_Float'Min (A.Y, B.Y), Long_Float'Min (E.Y, F.Y))
                  <= Long_Float (Y0 + Rows));

      --  Draws the patch as Steps_U x Steps_V cells, two triangles each.
      procedure Draw_Cells (Steps_U, Steps_V : Positive) is
         Bytes    : constant Byte_Count := 2 * Byte_Count (Steps_U + 1) * 16;
         Low_Row  : Row_Access;
         High_Row : Row_Access;

         --  The grid points of row K (v = K / Steps_V).
         procedure Evaluate (K : Natural; Into : out Point_Row) is
            W : constant Weights := Bernstein (K, Steps_V);
            Q : array (0 .. 3) of Geometry.Point;
         begin
            for I in 0 .. 3 loop
               Q (I) := ((W (0) * P (I, 0).X + W (3) * P (I, 3).X) + (W (1) * P (I, 1).X + W (2) * P (I, 2).X),
                         (W (0) * P (I, 0).Y + W (3) * P (I, 3).Y) + (W (1) * P (I, 1).Y + W (2) * P (I, 2).Y));
            end loop;
            for Column in 0 .. Steps_U loop
               declare
                  WU : constant Weights := Bernstein (Column, Steps_U);
               begin
                  Into (Column) :=
                    ((WU (0) * Q (0).X + WU (3) * Q (3).X) + (WU (1) * Q (1).X + WU (2) * Q (2).X),
                     (WU (0) * Q (0).Y + WU (3) * Q (3).Y) + (WU (1) * Q (1).Y + WU (2) * Q (2).Y));
               end;
            end loop;
         end Evaluate;

         --  The grid point (Column, K) of Row with its bilinear colour.
         function Grid_Vertex (Row : Point_Row; Column, K : Natural) return Device_Vertex is
            U  : constant Long_Float := Long_Float (Column) / Long_Float (Steps_U);
            V  : constant Long_Float := Long_Float (K) / Long_Float (Steps_V);
            R  : Device_Vertex;
         begin
            R.X := Row (Column).X;
            R.Y := Row (Column).Y;
            for N in 1 .. Count loop
               R.V (N) := (C (0, 0) (N) * (1.0 - U) + C (1, 0) (N) * U) * (1.0 - V)
                 + (C (0, 1) (N) * (1.0 - U) + C (1, 1) (N) * U) * V;
            end loop;
            return R;
         end Grid_Vertex;

         --  The cells of the band between grid rows K and K + 1.
         procedure Draw_Band (K : Natural) is
         begin
            for Column in 0 .. Steps_U - 1 loop
               if In_Block (Low_Row (Column), Low_Row (Column + 1), High_Row (Column + 1), High_Row (Column)) then
                  declare
                     VA : constant Device_Vertex := Grid_Vertex (Low_Row.all, Column, K);
                     VC : constant Device_Vertex := Grid_Vertex (High_Row.all, Column + 1, K + 1);
                  begin
                     Triangle (VA, Grid_Vertex (Low_Row.all, Column + 1, K), VC);
                     exit when Result /= Success;
                     Triangle (VA, VC, Grid_Vertex (High_Row.all, Column, K + 1));
                     exit when Result /= Success;
                  end;
               end if;
            end loop;
         end Draw_Band;

         Swap : Row_Access;
      begin
         Op.Reserve_Work (Bytes, Result);
         if Result /= Success then
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         Low_Row := new Point_Row (0 .. Steps_U);
         High_Row := new Point_Row (0 .. Steps_U);
         Evaluate (0, Low_Row.all);
         for K in 0 .. Steps_V - 1 loop
            Op.Charge (Byte_Count (Steps_U + 1) * 4, Result);
            exit when Result /= Success;
            Evaluate (K + 1, High_Row.all);
            Draw_Band (K);
            exit when Result /= Success;
            Swap := Low_Row;
            Low_Row := High_Row;
            High_Row := Swap;
         end loop;
         Free (Low_Row);
         Free (High_Row);
         Op.Release_Work (Bytes);
      end Draw_Cells;
   begin
      Measure_Net;
      Measure_Twists;
      if Skipped then
         Count_Piece;   --  outside the block (the control points bound the patch)
         return;
      end if;
      declare
         Cap     : constant Long_Float := 2.0 ** Natural'Min (Max_Depth, 60);
         Small   : constant Boolean := Hi_X - Lo_X <= 1.0 and then Hi_Y - Lo_Y <= 1.0;
         Cap_U   : constant Long_Float :=
           (if Small then 1.0 else Long_Float'Min (Cap, Long_Float'Max (1.0, Long_Float'Ceiling (Length_U))));
         Cap_V   : constant Long_Float :=
           (if Small then 1.0 else Long_Float'Min (Cap, Long_Float'Max (1.0, Long_Float'Ceiling (Length_V))));
         Product : constant Long_Float := Long_Float'Max (2.25 * Twist / Third, Colour_Need);
         N_U     : Long_Float := Long_Float'Max (1.0, Long_Float'Ceiling (Math.Sqrt (0.75 * Second_U / Third)));
         N_V     : Long_Float := Long_Float'Max (1.0, Long_Float'Ceiling (Math.Sqrt (0.75 * Second_V / Third)));
      begin
         if N_U * N_V < Product then
            --  More cells for the twists, shared in proportion to the lengths.
            N_U := Long_Float'Max (N_U, Long_Float'Ceiling (Math.Sqrt
              (Product * Long_Float'Max (1.0, Length_U) / Long_Float'Max (1.0, Length_V))));
            N_V := Long_Float'Max (N_V, Long_Float'Ceiling (Product / N_U));
         end if;
         N_U := Long_Float'Min (N_U, Cap_U);
         N_V := Long_Float'Min (N_V, Cap_V);
         if Long_Float (Pieces) + N_U * N_V > Long_Float (Max_Pieces) then
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         Pieces := Pieces + Long_Long_Integer (N_U * N_V);
         Draw_Cells (Positive (N_U), Positive (N_V));
      end;
   end Patch;

   --  Types 4 and 5: the mesh's triangles.
   procedure Draw_Triangles is
      Stride : constant Positive := Triangle_Stride (Item);
      Width  : constant Positive := 2 + Count;
      K      : Positive := 1;

      function Corner (Base : Positive) return Device_Vertex is
         R : Device_Vertex;
         P : constant Geometry.Point := Geometry.Apply (M, (Item.Mesh (Base), Item.Mesh (Base + 1)));
      begin
         R.X := P.X;
         R.Y := P.Y;
         for V in 1 .. Count loop
            R.V (V) := Item.Mesh (Base + 1 + V);
         end loop;
         return R;
      end Corner;
   begin
      while Result = Success and then K + Stride - 1 <= Natural (Item.Mesh.Length) loop
         Count_Piece;
         exit when Result /= Success;
         Triangle (Corner (K), Corner (K + Width), Corner (K + 2 * Width));
         K := K + Stride;
      end loop;
   end Draw_Triangles;

   --  Types 6 and 7: the mesh's patches.
   procedure Draw_Patches is
      Stride    : constant Positive := Patch_Stride (Item);
      Points    : Patch_Points;
      Values_At : Corner_Values;
      K         : Positive := 1;

      --  The corner colours of the patch at K.
      procedure Read_Corners is
      begin
         for S in 0 .. 3 loop
            declare
               Values : CS.Value_Array := [others => 0.0];
            begin
               for V in 1 .. Count loop
                  Values (V) := Item.Mesh (K + 32 + S * Count + V - 1);
               end loop;
               Values_At (S / 2, S mod 2) := Values;
            end;
         end loop;
      end Read_Corners;
   begin
      while Result = Success and then K + Stride - 1 <= Natural (Item.Mesh.Length) loop
         for I in 0 .. 3 loop
            for J in 0 .. 3 loop
               Points (I, J) := Geometry.Apply
                 (M, (Item.Mesh (K + 2 * (4 * I + J)), Item.Mesh (K + 2 * (4 * I + J) + 1)));
            end loop;
         end loop;
         Read_Corners;
         Patch (Points, Values_At);
         K := K + Stride;
      end loop;
   end Draw_Patches;
begin
   Result := Success;
   if Item.Space.No_Marks then
      return;   --  a /None colorant never marks the page
   end if;
   if Item.Has_BBox then
      Geometry.Invert (M, Inv, Invertible);
      if not Invertible then
         return;
      end if;
   end if;
   case Item.Kind is
      when Triangles =>
         Draw_Triangles;
      when Patches =>
         Draw_Patches;
      when Function_Based | Axial | Radial =>
         null;   --  excluded by the precondition
   end case;
end Rasterize;
