separate (Pdflib.Internal.Render_Engine.Execute)
procedure Paint_Mesh
  (S : Shadings.Shading; M : Geometry.Matrix; Alpha : Float; Mask : Float_Access; Mode : DC.Blend_Mode;
   AIS : Boolean; Use_Background : Boolean; Whole_Clip : Boolean; X0, Y0, X1, Y1 : Integer)
is
   Clip       : constant Scan.Mask_Access := Clips.Last_Element;
   Background : constant Boolean := Use_Background and then S.Has_Background;
   BX0        : Integer := X0;
   BY0        : Integer := Y0;
   BX1        : Integer := X1;
   BY1        : Integer := Y1;
   Buffer     : Float_Access;      --  per buffer pixel R, G, B and state (State_None, _Edge, _Centre)
   Covers     : Scan.Mask_Access;  --  per buffer pixel the samples the mesh covers
   Cover_Bytes : Byte_Count := 0;

   State_Edge   : constant Float := 1.0;   --  coloured by a triangle covering samples only
   State_Centre : constant Float := 2.0;   --  coloured by a triangle covering the centre

   function Within (V : Long_Float; Low, High : Integer) return Integer is
     (Integer (Long_Float'Max (Long_Float (Low), Long_Float'Min (Long_Float (High), V))));
begin
   if not Background then
      --  Only the mesh's own device bounds can be painted.
      declare
         LX, LY, HX, HY : Long_Float;
      begin
         Shadings.Bounds (S, M, LX, LY, HX, HY);
         if LX > HX or else not (Geometry.Is_Finite (LX) and then Geometry.Is_Finite (LY)
                                 and then Geometry.Is_Finite (HX) and then Geometry.Is_Finite (HY))
         then
            return;
         end if;
         BX0 := Within (Long_Float'Floor (LX) - Long_Float (Area.X0), X0, X1 + 1);
         BY0 := Within (Long_Float'Floor (LY) - Long_Float (Area.Y0), Y0, Y1 + 1);
         BX1 := Within (Long_Float'Ceiling (HX) - Long_Float (Area.X0), X0 - 1, X1);
         BY1 := Within (Long_Float'Ceiling (HY) - Long_Float (Area.Y0), Y0 - 1, Y1);
         if BX0 > BX1 or else BY0 > BY1 then
            return;
         end if;
      end;
   end if;
   declare
      Columns : constant Positive := BX1 - BX0 + 3;   --  the block and its ring
      Rows    : constant Positive := BY1 - BY0 + 3;

      function Covered (Column, Row : Natural) return Unsigned_64 is (Covers (Row * Columns + Column));

      function Centre_Painted (Column, Row : Natural) return Boolean is
        (Buffer (4 * (Row * Columns + Column) + 3) = State_Centre);

      procedure Cover (Column, Row : Natural; Samples : Unsigned_64) is
      begin
         Covers (Row * Columns + Column) := Covers (Row * Columns + Column) or Samples;
      end Cover;

      procedure Put (Column, Row : Natural; C : DC.Colour; Centre : Boolean) is
         Base : constant Natural := 4 * (Row * Columns + Column);
         V    : constant RGB := To_Rgb (C);
      begin
         Buffer (Base) := Clip_Unit (V.R);
         Buffer (Base + 1) := Clip_Unit (V.G);
         Buffer (Base + 2) := Clip_Unit (V.B);
         Buffer (Base + 3) := (if Centre then State_Centre else State_Edge);
      end Put;

      procedure Draw is new Shadings.Rasterize (Covered, Centre_Painted, Cover, Put);

      --  Adds to the samples of every coloured buffer pixel those inside
      --  the outline of a patch (its four boundary curves, flattened at
      --  parameters k / N fixed by each curve's own control points, so a
      --  curve shared by two patches gives both the same points), inside
      --  BBox: the triangles of adjacent pieces subdivided to different
      --  depths leave cracks the outline covers.
      procedure Outline_Coverage is
         Stride  : constant Positive := Shadings.Patch_Stride (S);
         Lines   : Paths.Polygon_Set;
         Outline : Scan.Mask_Access;
         Box     : Scan.Pixel_Box;
         Bytes   : constant Byte_Count := Byte_Count (Columns) * Byte_Count (Rows) * 8;
         Inv     : Geometry.Matrix := Geometry.Identity;
         Valid   : Boolean := True;
         Unbounded : Boolean := False;
         K       : Positive := 1;

         --  Appends B (k / N) for k in 0 .. N - 1 of the cubic Q0 .. Q3 with
         --  the terms summed in an order that reversing the curve keeps.
         procedure Curve (Q0, Q1, Q2, Q3 : Geometry.Point) is
            function Second (A, B, C : Geometry.Point) return Long_Float is
              (Long_Float'Max (abs ((A.X + C.X) - 2.0 * B.X), abs ((A.Y + C.Y) - 2.0 * B.Y)));
            D : constant Long_Float := Long_Float'Max (Second (Q0, Q1, Q2), Second (Q1, Q2, Q3));
            N : Positive := 1;
         begin
            if not Geometry.Is_Finite (D) then
               Unbounded := True;   --  such pieces are skipped by Rasterize too
               return;
            end if;
            --  Uniform steps deviate at most 0.75 D / N ** 2 from the curve.
            if D > 0.0 then
               N := Positive (Long_Float'Min (1024.0, Long_Float'Max
                 (1.0, Long_Float'Ceiling (Ada.Numerics.Long_Elementary_Functions.Sqrt (0.75 * D / 0.02)))));
            end if;
            if Budget < N then
               Result := Resource_Limit_Exceeded;
               return;
            end if;
            Budget := Budget - N;
            for J in 0 .. N - 1 loop
               declare
                  T  : constant Long_Float := Long_Float (J) / Long_Float (N);
                  U  : constant Long_Float := Long_Float (N - J) / Long_Float (N);
                  W0 : constant Long_Float := U * U * U;
                  W1 : constant Long_Float := 3.0 * (U * U) * T;
                  W2 : constant Long_Float := 3.0 * (T * T) * U;
                  W3 : constant Long_Float := T * T * T;
               begin
                  Lines.Points.Append
                    (Geometry.Point'((W0 * Q0.X + W3 * Q3.X) + (W1 * Q1.X + W2 * Q2.X),
                      (W0 * Q0.Y + W3 * Q3.Y) + (W1 * Q1.Y + W2 * Q2.Y)));
               end;
            end loop;
         end Curve;
      begin
         if S.Has_BBox then
            Geometry.Invert (M, Inv, Valid);
            if not Valid then
               return;
            end if;
         end if;
         while K + Stride - 1 <= Natural (S.Mesh.Length) loop
            declare
               function P (I, J : Natural) return Geometry.Point is
                 (Geometry.Apply (M, (S.Mesh (K + 2 * (4 * I + J)), S.Mesh (K + 2 * (4 * I + J) + 1))));
               First : constant Positive := Natural (Lines.Points.Length) + 1;
            begin
               Curve (P (0, 0), P (0, 1), P (0, 2), P (0, 3));
               if Result = Success then
                  Curve (P (0, 3), P (1, 3), P (2, 3), P (3, 3));
               end if;
               if Result = Success then
                  Curve (P (3, 3), P (3, 2), P (3, 1), P (3, 0));
               end if;
               if Result = Success then
                  Curve (P (3, 0), P (2, 0), P (1, 0), P (0, 0));
               end if;
               if Result /= Success then
                  Limit;
                  return;
               elsif Unbounded then
                  return;   --  no outline: the triangles alone give the coverage
               end if;
               Lines.Contours.Append
                 (Paths.Contour'(First => First, Count => Natural (Lines.Points.Length) - First + 1,
                                 Closed => True));
            end;
            K := K + Stride;
         end loop;
         Op.Reserve_Work (Bytes, Result);
         if Result /= Success then
            Limit;
            return;
         end if;
         Outline := new Scan.Mask_Array'(0 .. Columns * Rows - 1 => 0);
         Scan.Fill (Lines, DC.Nonzero, (Area.X0 + BX0 - 1, Area.Y0 + BY0 - 1, Columns, Rows), Grid,
                    Outline.all, Box, Op, Result);
         if Result = Success and then not Box.Empty then
            for Row in Box.Y0 .. Box.Y1 loop
               for Column in Box.X0 .. Box.X1 loop
                  declare
                     Cell  : constant Natural := Row * Columns + Column;
                     Extra : Unsigned_64 := Outline (Cell) and not Covers (Cell);
                  begin
                     if Extra /= 0 and then Buffer (4 * Cell + 3) > 0.0 then
                        if S.Has_BBox then
                           for Bit in 0 .. Grid * Grid - 1 loop
                              if (Extra and Shift_Left (1, Bit)) /= 0 then
                                 declare
                                    Q : constant Geometry.Point := Geometry.Apply
                                      (Inv, (Long_Float (Area.X0 + BX0 - 1 + Column)
                                               + (Long_Float (Bit mod Grid) + 0.5) / Long_Float (Grid),
                                             Long_Float (Area.Y0 + BY0 - 1 + Row)
                                               + (Long_Float (Bit / Grid) + 0.5) / Long_Float (Grid)));
                                 begin
                                    if not (Q.X >= S.BBox.Lower_Left.X and then Q.X <= S.BBox.Upper_Right.X
                                            and then Q.Y >= S.BBox.Lower_Left.Y
                                            and then Q.Y <= S.BBox.Upper_Right.Y)
                                    then
                                       Extra := Extra and not Shift_Left (1, Bit);
                                    end if;
                                 end;
                              end if;
                           end loop;
                        end if;
                        Covers (Cell) := Covers (Cell) or Extra;
                     end if;
                  end;
               end loop;
            end loop;
         end if;
         Scan.Free (Outline);
         Op.Release_Work (Bytes);
      end Outline_Coverage;

      procedure Release is
         use type Scan.Mask_Access;
      begin
         Dispose (Buffer);
         if Covers /= null then
            Scan.Free (Covers);
            Op.Release_Work (Cover_Bytes);
            Reserved := Reserved - Cover_Bytes;
         end if;
      end Release;
   begin
      New_Floats (4 * Columns * Rows, Buffer);
      if Result /= Success then
         return;
      end if;
      Cover_Bytes := Byte_Count (Columns) * Byte_Count (Rows) * 8;
      Op.Reserve_Work (Cover_Bytes, Result);
      if Result /= Success then
         Limit;
         Release;
         return;
      end if;
      Reserved := Reserved + Cover_Bytes;
      Covers := new Scan.Mask_Array'(0 .. Columns * Rows - 1 => 0);
      Draw (S, Data.Functions, M, Area.X0 + BX0 - 1, Area.Y0 + BY0 - 1, Columns, Rows, Grid, 0.5, Depth,
            Pieces_Used, Op, Result);
      if Result = Success and then S.Kind in Shadings.Patches and then Grid > 1 then
         Outline_Coverage;
      end if;
      if Result /= Success then
         Release;
         return;
      end if;
      for Y in BY0 .. BY1 loop
         Op.Charge (Byte_Count (Columns) * 4, Result);
         exit when Result /= Success;
         for X in BX0 .. BX1 loop
            declare
               Index : constant Natural := Y * Area.Width + X;
               Bits  : constant Unsigned_64 :=
                 (if Whole_Clip then Clip (Index) else Scratch (Index) and Clip (Index));
               Cell  : constant Natural := (Y - BY0 + 1) * Columns + (X - BX0 + 1);
               Base  : constant Natural := 4 * Cell;
               State : constant Float := Buffer (Base + 3);
               Mesh_Bits : Unsigned_64;
               Shape, Opacity : Float;
               Source : RGB;
            begin
               if Bits /= 0 and then (State > 0.0 or else Background) then
                  --  A pixel whose centre and whose eight neighbours' centres the mesh
                  --  covers is interior and fully covered: cracks between adjacent
                  --  patch pieces never show as seams.
                  Mesh_Bits := Covers (Cell);
                  if State = State_Centre then
                     declare
                        Interior : Boolean := True;
                     begin
                        for DY in -1 .. 1 loop
                           for DX in -1 .. 1 loop
                              if Buffer (4 * (Cell + DY * Columns + DX) + 3) /= State_Centre then
                                 Interior := False;
                              end if;
                           end loop;
                        end loop;
                        if Interior then
                           Mesh_Bits := All_Samples;
                        end if;
                     end;
                  end if;
                  if not Background then
                     Mesh_Bits := Mesh_Bits and Bits;
                     if Mesh_Bits /= 0 then
                        Split (Float (Scan.Population (Mesh_Bits)) / Samples, Alpha, Mask_Value (Mask, Index),
                               AIS, Shape, Opacity);
                        Composite (Index, Shape, Opacity, (Buffer (Base), Buffer (Base + 1), Buffer (Base + 2)),
                                   Mode);
                     end if;
                  else
                     --  The mesh over its Background, by the share of the painted samples it covers.
                     Mesh_Bits := Mesh_Bits and Bits;
                     if State = 0.0 or else Mesh_Bits = 0 then
                        Source := To_Rgb (S.Background);
                     elsif Mesh_Bits = Bits then
                        Source := (Buffer (Base), Buffer (Base + 1), Buffer (Base + 2));
                     else
                        declare
                           F    : constant Float :=
                             Float (Scan.Population (Mesh_Bits)) / Float (Scan.Population (Bits));
                           Back : constant RGB := To_Rgb (S.Background);
                        begin
                           Source := (F * Buffer (Base) + (1.0 - F) * Clip_Unit (Back.R),
                                      F * Buffer (Base + 1) + (1.0 - F) * Clip_Unit (Back.G),
                                      F * Buffer (Base + 2) + (1.0 - F) * Clip_Unit (Back.B));
                        end;
                     end if;
                     Split (Float (Scan.Population (Bits)) / Samples, Alpha, Mask_Value (Mask, Index), AIS,
                            Shape, Opacity);
                     Composite (Index, Shape, Opacity, Source, Mode);
                  end if;
               end if;
            end;
         end loop;
      end loop;
      Release;
   end;
end Paint_Mesh;
