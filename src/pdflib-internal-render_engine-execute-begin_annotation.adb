separate (Pdflib.Internal.Render_Engine.Execute)
procedure Begin_Annotation (Item : DC.Command; From_Main : Boolean) is
begin
   if Item.Fixed_Size and then From_Main and then not In_Fixed then
      declare
         Zoom : constant Long_Float :=
           Ada.Numerics.Long_Elementary_Functions.Sqrt
             (abs (Device.A * Device.D - Device.B * Device.C));
      begin
         if Zoom > 0.0 then
            declare
               F : constant Long_Float := 1.0 / Zoom;
               S : constant Geometry.Matrix :=
                 (A => F, B => 0.0, C => 0.0, D => F,
                  E => Item.Anchor.X * (1.0 - F), F => Item.Anchor.Y * (1.0 - F));
            begin
               Unzoomed := Current;
               Current := Geometry.Multiply (S, Current);
               In_Fixed := True;
            end;
         end if;
      end;
   end if;
end Begin_Annotation;
