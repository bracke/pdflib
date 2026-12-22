with Ada.Numerics;
with Ada.Numerics.Long_Elementary_Functions;

package body Pdflib.Internal.Paths is

   use Ada.Numerics.Long_Elementary_Functions;
   use type DC.Segment_Kind;
   use type DC.Line_Cap;
   use type DC.Line_Join;
   use type Geometry.Point;

   subtype Point is Geometry.Point;

   function "+" (L, R : Point) return Point is ((L.X + R.X, L.Y + R.Y));
   function "-" (L, R : Point) return Point is ((L.X - R.X, L.Y - R.Y));
   function "*" (L : Point; S : Long_Float) return Point is ((L.X * S, L.Y * S));
   function Dot (L, R : Point) return Long_Float is (L.X * R.X + L.Y * R.Y);
   function Cross (L, R : Point) return Long_Float is (L.X * R.Y - L.Y * R.X);
   function Norm (P : Point) return Long_Float is (Sqrt (Dot (P, P)));
   function Mid (L, R : Point) return Point is (((L.X + R.X) * 0.5, (L.Y + R.Y) * 0.5));

   --  Linear part of a matrix applied to a vector.
   function Linear (M : Geometry.Matrix; V : Point) return Point is ((M.A * V.X + M.C * V.Y, M.B * V.X + M.D * V.Y));

   procedure Clear (Item : in out Polygon_Set) is
   begin
      Item.Points.Clear;
      Item.Contours.Clear;
   end Clear;

   procedure Start_Contour (Item : in out Polygon_Set; Closed : Boolean := False) is
   begin
      Item.Contours.Append (Contour'(First => Natural (Item.Points.Length) + 1, Count => 0, Closed => Closed));
   end Start_Contour;

   procedure Add (Item : in out Polygon_Set; P : Point) is
      Last : Contour := Item.Contours.Last_Element;
   begin
      Item.Points.Append (P);
      Last.Count := Last.Count + 1;
      Item.Contours.Replace_Element (Item.Contours.Last_Index, Last);
   end Add;

   function Maximum_Scale (Item : Geometry.Matrix) return Long_Float is
      T : constant Long_Float := Item.A ** 2 + Item.B ** 2 + Item.C ** 2 + Item.D ** 2;
      D : constant Long_Float := Item.A * Item.D - Item.B * Item.C;
      Q : constant Long_Float := Long_Float'Max (0.0, T * T - 4.0 * D * D);
   begin
      return Sqrt (Long_Float'Max (0.0, (T + Sqrt (Q)) * 0.5));
   end Maximum_Scale;

   procedure Transform (Item : in out Polygon_Set; By : Geometry.Matrix) is
   begin
      for K in Item.Points.First_Index .. Item.Points.Last_Index loop
         Item.Points.Replace_Element (K, Geometry.Apply (By, Item.Points (K)));
      end loop;
   end Transform;

   ---------------------------------------------------------------------
   --  Flattening

   procedure Flatten
     (Data      : Display_Data.Snapshot;
      Path      : DC.Item_Range;
      Measure   : Geometry.Matrix;
      Tolerance : Long_Float;
      Max_Depth : Natural;
      Cull      : Boolean;
      Bounds    : Box;
      Output    : in out Polygon_Set;
      Budget    : in out Natural;
      Result    : out Status)
   is
      Current : Point := (0.0, 0.0);
      Start   : Point := (0.0, 0.0);
      Open    : Boolean := False;   --  a contour is being built

      procedure Line (P : Point) is
      begin
         if Budget = 0 then
            Result := Resource_Limit_Exceeded;
            return;
         end if;
         Budget := Budget - 1;
         Add (Output, P);
         Current := P;
      end Line;

      --  Ensures a contour exists after a Close_Path (implicit moveto).
      procedure Ensure_Open is
      begin
         if not Open then
            Start_Contour (Output);
            Add (Output, Current);
            Start := Current;
            Open := True;
         end if;
      end Ensure_Open;

      type Cubic is record
         P0, P1, P2, P3 : Point;
         Depth          : Natural;
      end record;

      procedure Curve (P1, P2, P3 : Point) is
         Stack : array (1 .. Max_Depth + 2) of Cubic;
         Top   : Natural := 1;
         Limit : constant Long_Float := 16.0 * Tolerance * Tolerance;
      begin
         Stack (1) := (Current, P1, P2, P3, 0);
         while Top > 0 loop
            declare
               C  : constant Cubic := Stack (Top);
               D0 : constant Point := Geometry.Apply (Measure, C.P0);
               D1 : constant Point := Geometry.Apply (Measure, C.P1);
               D2 : constant Point := Geometry.Apply (Measure, C.P2);
               D3 : constant Point := Geometry.Apply (Measure, C.P3);
               UX : constant Long_Float :=
                 Long_Float'Max ((3.0 * D1.X - 2.0 * D0.X - D3.X) ** 2, (3.0 * D2.X - D0.X - 2.0 * D3.X) ** 2);
               UY : constant Long_Float :=
                 Long_Float'Max ((3.0 * D1.Y - 2.0 * D0.Y - D3.Y) ** 2, (3.0 * D2.Y - D0.Y - 2.0 * D3.Y) ** 2);
               Outside : constant Boolean :=
                 Cull and then
                   (Long_Float'Max (Long_Float'Max (D0.X, D1.X), Long_Float'Max (D2.X, D3.X)) < Bounds.X0
                    or else Long_Float'Min (Long_Float'Min (D0.X, D1.X), Long_Float'Min (D2.X, D3.X)) > Bounds.X1
                    or else Long_Float'Max (Long_Float'Max (D0.Y, D1.Y), Long_Float'Max (D2.Y, D3.Y)) < Bounds.Y0
                    or else Long_Float'Min (Long_Float'Min (D0.Y, D1.Y), Long_Float'Min (D2.Y, D3.Y)) > Bounds.Y1);
            begin
               Top := Top - 1;
               if UX + UY <= Limit or else Outside then
                  Line (C.P3);
                  if Result /= Success then
                     return;
                  end if;
               elsif C.Depth >= Max_Depth then
                  Result := Resource_Limit_Exceeded;   --  never approximate early
                  return;
               else
                  declare
                     P01  : constant Point := Mid (C.P0, C.P1);
                     P12  : constant Point := Mid (C.P1, C.P2);
                     P23  : constant Point := Mid (C.P2, C.P3);
                     P012 : constant Point := Mid (P01, P12);
                     P123 : constant Point := Mid (P12, P23);
                     M    : constant Point := Mid (P012, P123);
                  begin
                     --  Right half below the left half: the left is emitted first.
                     Stack (Top + 1) := (M, P123, P23, C.P3, C.Depth + 1);
                     Stack (Top + 2) := (C.P0, P01, P012, M, C.Depth + 1);
                     Top := Top + 2;
                  end;
               end if;
            end;
         end loop;
      end Curve;

   begin
      Result := Success;
      for K in Path.First .. Path.First + Path.Count - 1 loop
         declare
            S : constant DC.Segment := Data.Segments (K);
         begin
            case S.Kind is
               when DC.Move_To =>
                  Start_Contour (Output);
                  Add (Output, S.P1);
                  Current := S.P1;
                  Start := S.P1;
                  Open := True;
               when DC.Line_To =>
                  Ensure_Open;
                  Line (S.P1);
               when DC.Curve_To =>
                  Ensure_Open;
                  Curve (S.P1, S.P2, S.P3);
               when DC.Close_Path =>
                  if Open then
                     declare
                        Last : Contour := Output.Contours.Last_Element;
                     begin
                        Last.Closed := True;
                        Output.Contours.Replace_Element (Output.Contours.Last_Index, Last);
                     end;
                     Open := False;
                     Current := Start;
                  end if;
            end case;
            if Result /= Success then
               return;
            end if;
         end;
      end loop;
   end Flatten;

   ---------------------------------------------------------------------
   --  Stroking

   procedure Stroke
     (Lines     : Polygon_Set;
      Style     : DC.Stroke_Style;
      Dashes    : Length_List;
      Measure   : Geometry.Matrix;
      Tolerance : Long_Float;
      Output    : in out Polygon_Set;
      Budget    : in out Natural;
      Result    : out Status)
   is
      Hairline : constant Boolean := Style.Width <= 0.0;
      --  Construction space: user space, or device space for hairlines.
      To_Device : constant Geometry.Matrix := (if Hairline then (1.0, 0.0, 0.0, 1.0, 0.0, 0.0) else Measure);
      Half      : constant Long_Float := (if Hairline then 0.5 else Style.Width * 0.5);
      Scale     : constant Long_Float := Maximum_Scale (To_Device);

      --  Emits one convex polygon in construction space, oriented
      --  positively in device space; zero-area polygons are dropped.
      procedure Emit (Pts : Point_Vectors.Vector) is
         Area : Long_Float := 0.0;
         N    : constant Natural := Natural (Pts.Length);
         Dev  : Point_Vectors.Vector;
      begin
         if N < 3 then
            return;
         end if;
         if Budget < N then
            Result := Resource_Limit_Exceeded;
            return;
         end if;
         Budget := Budget - N;
         for P of Pts loop
            Dev.Append (Geometry.Apply (To_Device, P));
         end loop;
         for K in 1 .. N loop
            Area := Area + Cross (Dev (K), Dev (if K = N then 1 else K + 1));
         end loop;
         if Area = 0.0 then
            return;
         end if;
         Start_Contour (Output, Closed => True);
         if Area > 0.0 then
            for K in 1 .. N loop
               Add (Output, Dev (K));
            end loop;
         else
            for K in reverse 1 .. N loop
               Add (Output, Dev (K));
            end loop;
         end if;
      end Emit;

      procedure Emit (A, B, C : Point) is
         V : Point_Vectors.Vector;
      begin
         V.Append (A);
         V.Append (B);
         V.Append (C);
         Emit (V);
      end Emit;

      procedure Emit (A, B, C, D : Point) is
         V : Point_Vectors.Vector;
      begin
         V.Append (A);
         V.Append (B);
         V.Append (C);
         V.Append (D);
         Emit (V);
      end Emit;

      --  A full circle (round join or cap) around Center.
      procedure Circle (Center : Point) is
         R     : constant Long_Float := Half * Scale;   --  device radius
         Count : Natural := 8;
         V     : Point_Vectors.Vector;
      begin
         if R > Tolerance then
            declare
               Step : constant Long_Float := Arccos (Long_Float'Max (-1.0, 1.0 - Tolerance / R));
            begin
               if Step > 0.0 then
                  Count := Natural (Long_Float'Min
                    (1024.0, Long_Float'Max (8.0, Long_Float'Ceiling (Ada.Numerics.Pi / Step))));
               end if;
            end;
         end if;
         for K in 0 .. Count - 1 loop
            declare
               Angle : constant Long_Float := 2.0 * Ada.Numerics.Pi * Long_Float (K) / Long_Float (Count);
            begin
               V.Append (Point'(Center.X + Half * Cos (Angle), Center.Y + Half * Sin (Angle)));
            end;
         end loop;
         Emit (V);
      end Circle;

      --  Unit direction of a vector known to be nonzero.
      function Unit (V : Point) return Point is (V * (1.0 / Norm (V)));

      function Normal (D : Point) return Point is ((-D.Y * Half, D.X * Half));

      procedure Join (V, D_In, D_Out : Point) is
         Turn : constant Long_Float := Cross (D_In, D_Out);
         Cos  : constant Long_Float := Dot (D_In, D_Out);
         Side : constant Long_Float := (if Turn > 0.0 then -1.0 else 1.0);   --  outer side
         N1   : constant Point := Normal (D_In) * Side;
         N2   : constant Point := Normal (D_Out) * Side;
      begin
         if abs Turn <= 1.0E-12 and then Cos > 0.0 then
            return;   --  collinear continuation
         end if;
         case Style.Join is
            when DC.Round_Join =>
               Circle (V);
            when DC.Bevel_Join =>
               Emit (V, V + N1, V + N2);
            when DC.Miter_Join =>
               if Cos > -1.0 + 1.0E-12 and then Sqrt (2.0 / (1.0 + Cos)) <= Style.Miter_Limit then
                  declare
                     Bisector : constant Point := N1 + N2;
                     Ratio    : constant Long_Float := Sqrt (2.0 / (1.0 + Cos));
                     Tip      : constant Point := V + Unit (Bisector) * (Half * Ratio);
                  begin
                     Emit (V, V + N1, Tip, V + N2);
                  end;
               else
                  Emit (V, V + N1, V + N2);   --  miter limit exceeded: bevel
               end if;
         end case;
      end Join;

      procedure Cap (P, D : Point; At_Start : Boolean) is
         N   : constant Point := Normal (D);
         Out_Dir : constant Point := (if At_Start then D * (-Half) else D * Half);
      begin
         case Style.Cap is
            when DC.Butt_Cap => null;
            when DC.Round_Cap => Circle (P);
            when DC.Projecting_Square_Cap => Emit (P + N, P - N, P - N + Out_Dir, P + N + Out_Dir);
         end case;
      end Cap;

      --  Strokes one polyline in construction space. Hint is the path
      --  direction for zero-length dash pieces ((0, 0) when unknown).
      procedure Piece (Raw : Point_Vectors.Vector; Closed : Boolean; Hint : Point) is
         Pts : Point_Vectors.Vector;
      begin
         for P of Raw loop
            if Pts.Is_Empty or else Pts.Last_Element /= P then
               Pts.Append (P);
            end if;
         end loop;
         if Closed and then Natural (Pts.Length) > 1 and then Pts.Last_Element = Pts.First_Element then
            Pts.Delete_Last;
         end if;
         if Pts.Is_Empty then
            return;
         end if;
         if Natural (Pts.Length) = 1 then
            --  Degenerate subpath: painted as a dot only with round caps; a
            --  zero-length dash with square caps is a square along the path.
            if Style.Cap = DC.Round_Cap then
               Circle (Pts (1));
            elsif Style.Cap = DC.Projecting_Square_Cap and then Hint /= (0.0, 0.0) then
               declare
                  N : constant Point := Normal (Hint);
                  D : constant Point := Hint * Half;
                  P : constant Point := Pts (1);
               begin
                  Emit (P + N - D, P - N - D, P - N + D, P + N + D);
               end;
            end if;
            return;
         end if;
         declare
            N        : constant Natural := Natural (Pts.Length);
            Segments : constant Natural := (if Closed then N else N - 1);
            function Pt (K : Positive) return Point is (Pts (if K > N then K - N else K));
            function Dir (K : Positive) return Point is (Unit (Pt (K + 1) - Pt (K)));
         begin
            for K in 1 .. Segments loop
               declare
                  A  : constant Point := Pt (K);
                  B  : constant Point := Pt (K + 1);
                  Nn : constant Point := Normal (Dir (K));
               begin
                  Emit (A + Nn, B + Nn, B - Nn, A - Nn);
                  if Result /= Success then
                     return;
                  end if;
               end;
            end loop;
            if Closed then
               for K in 1 .. N loop
                  Join (Pt (K), Dir (if K = 1 then N else K - 1), Dir (K));
                  if Result /= Success then
                     return;
                  end if;
               end loop;
            else
               for K in 2 .. N - 1 loop
                  Join (Pt (K), Dir (K - 1), Dir (K));
                  if Result /= Success then
                     return;
                  end if;
               end loop;
               Cap (Pt (1), Dir (1), True);
               Cap (Pt (N), Dir (N - 1), False);
            end if;
         end;
      end Piece;

      --  Construction-space copy of a user-space point.
      function Local (P : Point) return Point is (if Hairline then Geometry.Apply (Measure, P) else P);

      Total : Long_Float := 0.0;
   begin
      Result := Success;
      for L of Dashes loop
         Total := Total + L;
      end loop;
      for C of Lines.Contours loop
         declare
            Pts : Point_Vectors.Vector;
         begin
            for K in C.First .. C.First + C.Count - 1 loop
               Pts.Append (Lines.Points (K));
            end loop;
            if Dashes'Length = 0 or else Total <= 0.0 then
               if C.Count > 1 or else C.Closed then
                  declare
                     Local_Pts : Point_Vectors.Vector;
                  begin
                     for P of Pts loop
                        Local_Pts.Append (Local (P));
                     end loop;
                     Piece (Local_Pts, C.Closed, (0.0, 0.0));
                  end;
               end if;
            elsif C.Count > 1 or else C.Closed then
               --  Dash in user space along the polyline (with closing segment).
               declare
                  Index   : Positive := Dashes'First;
                  Left    : Long_Float;
                  On      : Boolean := True;
                  Phase   : Long_Float := Style.Dash_Phase - Long_Float'Floor (Style.Dash_Phase / Total) * Total;
                  Current : Point_Vectors.Vector;
                  Last_Dir : Point := (0.0, 0.0);
                  Count   : constant Natural := (if C.Closed then C.Count + 1 else C.Count);
                  function Pt (K : Positive) return Point is (Pts (if K > C.Count then 1 else K));
               begin
                  --  Position the pattern at the phase.
                  while Phase > 0.0 and then Phase >= Dashes (Index) loop
                     Phase := Phase - Dashes (Index);
                     On := not On;
                     Index := (if Index = Dashes'Last then Dashes'First else Index + 1);
                  end loop;
                  Left := Dashes (Index) - Phase;
                  if On then
                     Current.Append (Local (Pt (1)));
                  end if;
                  for K in 1 .. Count - 1 loop
                     declare
                        A       : constant Point := Pt (K);
                        B       : constant Point := Pt (K + 1);
                        Seg_Len : constant Long_Float := Norm (B - A);
                        Pos     : Long_Float := 0.0;
                     begin
                        if Seg_Len > 0.0 then
                           if Hairline then
                              declare
                                 V : constant Point := Linear (Measure, B - A);
                              begin
                                 Last_Dir := (if Norm (V) > 0.0 then Unit (V) else (0.0, 0.0));
                              end;
                           else
                              Last_Dir := Unit (B - A);
                           end if;
                           while Seg_Len - Pos > Left loop
                              Pos := Pos + Left;
                              declare
                                 P : constant Point := A + (B - A) * (Pos / Seg_Len);
                              begin
                                 if On then
                                    Current.Append (Local (P));
                                    Piece (Current, False, Last_Dir);
                                    Current.Clear;
                                 else
                                    Current.Append (Local (P));
                                 end if;
                              end;
                              if Result /= Success then
                                 return;
                              end if;
                              On := not On;
                              Index := (if Index = Dashes'Last then Dashes'First else Index + 1);
                              Left := Dashes (Index);
                              if Budget = 0 then
                                 Result := Resource_Limit_Exceeded;
                                 return;
                              end if;
                              Budget := Budget - 1;
                           end loop;
                           Left := Left - (Seg_Len - Pos);
                           if On then
                              Current.Append (Local (B));
                           end if;
                        end if;
                     end;
                  end loop;
                  if On and then not Current.Is_Empty then
                     Piece (Current, False, Last_Dir);
                  end if;
               end;
            end if;
            if Result /= Success then
               return;
            end if;
         end;
      end loop;
   end Stroke;

end Pdflib.Internal.Paths;
