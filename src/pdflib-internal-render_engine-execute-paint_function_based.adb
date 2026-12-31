separate (Pdflib.Internal.Render_Engine.Execute)
procedure Paint_Function_Based
  (S : Shadings.Shading; M : Geometry.Matrix; Alpha : Float; Mask : Float_Access; Mode : DC.Blend_Mode;
   AIS : Boolean; Use_Background : Boolean; Whole_Clip : Boolean; X0, Y0, X1, Y1 : Integer)
is
   Clip       : constant Scan.Mask_Access := Clips.Last_Element;
   Background : constant Boolean := Use_Background and then S.Has_Background;
   View       : constant CP.Plate_View := Sampled_View;   --  on the plates, the shading's values (D33)
   Back       : constant RGB := (if Background then Background_Rgb (S, View) else (0.0, 0.0, 0.0));
   Inv        : Geometry.Matrix;
   Matrix     : Geometry.Matrix;
   Valid      : Boolean;
   Domain     : Scan.Mask_Access;
   Box        : Scan.Pixel_Box;
   Corners    : Paths.Polygon_Set;

   --  The defined shading colour C over the Background, by the share Inner of the painted samples Bits it
   --  covers.
   function Over_Background (C : DC.Colour; Inner, Bits : Unsigned_64) return RGB is
   begin
      if Inner = Bits then
         return View_Rgb (C, View);
      else
         declare
            F : constant Float := Float (Scan.Population (Inner)) / Float (Scan.Population (Bits));
            V : constant RGB := View_Rgb (C, View);
         begin
            return (F * V.R + (1.0 - F) * Back.R, F * V.G + (1.0 - F) * Back.G,
                    F * V.B + (1.0 - F) * Back.B);
         end;
      end if;
   end Over_Background;

   --  Paints pixel (X, Y): the colour at its centre clamped to the Domain, on the Domain's coverage.
   procedure Paint_Pixel (X, Y : Integer) is
      Index : constant Natural := Y * Area.Width + X;
      Bits  : constant Unsigned_64 :=
        (if Whole_Clip then Clip (Index) else Scratch (Index) and Clip (Index));
      Inner : constant Unsigned_64 := Bits and Domain (Index);
   begin
      if Inner /= 0 or else (Bits /= 0 and then Background) then
         declare
            P       : constant Geometry.Point :=
              Geometry.Apply (Inv, (Long_Float (Area.X0 + X) + 0.5, Long_Float (Area.Y0 + Y) + 0.5));
            C       : DC.Colour;
            Defined : Boolean := False;
            Source  : RGB;
            Shape, Opacity : Float;
         begin
            if Inner /= 0 then
               Shadings.Colour_At (S, Data.Functions, P, C, Defined, Clamp => True, View => View);
            end if;
            if not Background then
               if Defined then
                  Split (Float (Scan.Population (Inner)) / Samples, Alpha, Mask_Value (Mask, Index), AIS,
                         Shape, Opacity);
                  Composite (Index, Shape, Opacity, View_Rgb (C, View), Mode);
               end if;
            else
               --  The shading over its Background, by the share of the painted samples it covers.
               Source := (if Defined then Over_Background (C, Inner, Bits) else Back);
               Split (Float (Scan.Population (Bits)) / Samples, Alpha, Mask_Value (Mask, Index), AIS,
                      Shape, Opacity);
               Composite (Index, Shape, Opacity, Source, Mode);
            end if;
         end;
      end if;
   end Paint_Pixel;
begin
   Geometry.Invert (M, Inv, Valid);
   if Valid then
      Geometry.Invert (S.Inverse, Matrix, Valid);   --  Domain space to shading space
   end if;
   if not Valid then
      return;
   end if;
   declare
      Map : constant Geometry.Matrix := Geometry.Multiply (Matrix, M);
   begin
      if not Finite (Map) then
         Limit;
         return;
      end if;
      Corners.Contours.Append (Paths.Contour'(First => 1, Count => 4, Closed => True));
      Corners.Points.Append (Geometry.Apply (Map, (S.Coords (1), S.Coords (3))));
      Corners.Points.Append (Geometry.Apply (Map, (S.Coords (2), S.Coords (3))));
      Corners.Points.Append (Geometry.Apply (Map, (S.Coords (2), S.Coords (4))));
      Corners.Points.Append (Geometry.Apply (Map, (S.Coords (1), S.Coords (4))));
   end;
   New_Mask (Domain);
   if Result /= Success then
      return;
   end if;
   Scan.Fill (Corners, DC.Nonzero, Area, Grid, Domain.all, Box, Op, Result);
   for Y in Y0 .. Y1 loop
      exit when Result /= Success;
      Op.Charge (Byte_Count (X1 - X0 + 1) * (4 + Shadings.Extra_Cost (S, Data.Functions)), Result);
      exit when Result /= Success;
      for X in X0 .. X1 loop
         Paint_Pixel (X, Y);
      end loop;
   end loop;
   Scan.Free (Domain);
   Op.Release_Work (Mask_Bytes);
   Reserved := Reserved - Mask_Bytes;
end Paint_Function_Based;
