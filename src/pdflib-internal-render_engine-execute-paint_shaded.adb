separate (Pdflib.Internal.Render_Engine.Execute)
procedure Paint_Shaded
  (S : Shadings.Shading; M : Geometry.Matrix; Alpha : Float; Mask : Float_Access; Mode : DC.Blend_Mode;
   AIS : Boolean; Use_Background : Boolean; Whole_Clip : Boolean)
is
   Clip  : constant Scan.Mask_Access := Clips.Last_Element;
   View  : constant CP.Plate_View := Sampled_View;   --  on the plates, the shading's values (D33)
   Inv   : Geometry.Matrix;
   Valid : Boolean;
   Y0, Y1, X0, X1 : Integer;

   --  Paints pixel (X, Y) in the shading's colour at its centre.
   procedure Shade_Pixel (X, Y : Integer) is
      Index : constant Natural := Y * Area.Width + X;
      Bits  : constant Unsigned_64 :=
        (if Whole_Clip then Clip (Index) else Scratch (Index) and Clip (Index));
   begin
      if Bits /= 0 then
         declare
            P       : constant Geometry.Point :=
              Geometry.Apply (Inv, (Long_Float (Area.X0 + X) + 0.5, Long_Float (Area.Y0 + Y) + 0.5));
            C       : DC.Colour;
            Defined : Boolean;
            Shape, Opacity : Float;
         begin
            Shadings.Colour_At (S, Data.Functions, P, C, Defined, View => View);
            if Defined or else (Use_Background and then S.Has_Background) then
               Split (Float (Scan.Population (Bits)) / Samples, Alpha, Mask_Value (Mask, Index), AIS,
                      Shape, Opacity);
               Composite (Index, Shape, Opacity, (if Defined then View_Rgb (C, View) else Background_Rgb (S, View)),
                          Mode);
            end if;
         end;
      end if;
   end Shade_Pixel;
begin
   Geometry.Invert (M, Inv, Valid);
   if not Valid then
      return;   --  a singular space paints nothing
   end if;
   if Whole_Clip then
      Y0 := 0;
      Y1 := Area.Height - 1;
      X0 := 0;
      X1 := Area.Width - 1;
   elsif Touched.Empty then
      return;
   else
      Y0 := Touched.Y0;
      Y1 := Touched.Y1;
      X0 := Touched.X0;
      X1 := Touched.X1;
   end if;
   if Shadings.Is_Mesh (S) then
      Paint_Mesh (S, M, Alpha, Mask, Mode, AIS, Use_Background, Whole_Clip, X0, Y0, X1, Y1);
      return;
   end if;
   if S.Kind in Shadings.Function_Based and then Grid > 1 then
      Paint_Function_Based (S, M, Alpha, Mask, Mode, AIS, Use_Background, Whole_Clip, X0, Y0, X1, Y1);
      return;
   end if;
   for Y in Y0 .. Y1 loop
      Op.Charge (Byte_Count (X1 - X0 + 1) * (4 + Shadings.Extra_Cost (S, Data.Functions)), Result);
      exit when Result /= Success;
      for X in X0 .. X1 loop
         Shade_Pixel (X, Y);
      end loop;
   end loop;
end Paint_Shaded;
