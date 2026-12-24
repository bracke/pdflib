separate (Pdflib.Internal.Render_Engine.Execute)
procedure Pop_Layer (Paint : Boolean := True) is
   L     : Layer := Layers.Last_Element;
   Saved : constant DD.Ink := Execute.Paint;
begin
   Layers.Delete_Last;
   Execute.Paint := DD.Default_Ink;   --  a group paints every plate (ISO 32000-2 Table 146)
   if Paint then
      for Y in 0 .. Area.Height - 1 loop
         Op.Charge (Byte_Count (Area.Width), Result);
         exit when Result /= Success;
         for X in 0 .. Area.Width - 1 loop
            declare
               I    : constant Natural := Y * Area.Width + X;
               Base : constant Natural := I * 4;
               P    : Float_Array renames L.Pixels.all;
               As   : Float;
               C    : RGB;
            begin
               if L.Group_Alpha = null then
                  As := P (Base + 3);
                  if As > 0.0 then
                     C := (Clip_Unit (P (Base) / As), Clip_Unit (P (Base + 1) / As),
                           Clip_Unit (P (Base + 2) / As));
                  end if;
               else
                  --  Non-isolated: remove the backdrop contribution.
                  As := L.Group_Alpha (I);
                  if As > 0.0 then
                     declare
                        An : constant Float := P (Base + 3);
                        A0 : constant Float := L.Initial (Base + 3);
                        F  : constant Float := A0 / As - A0;

                        function Channel (K : Natural) return Float is
                           Cn : constant Float := (if An > 0.0 then P (Base + K) / An else 0.0);
                           C0 : constant Float := (if A0 > 0.0 then L.Initial (Base + K) / A0 else 0.0);
                        begin
                           return Clip_Unit (Cn + (Cn - C0) * F);
                        end Channel;
                     begin
                        C := (Channel (0), Channel (1), Channel (2));
                     end;
                  end if;
               end if;
               if As > 0.0 then
                  Composite (I, 1.0, As * L.Alpha * (if L.Mask = null then 1.0 else L.Mask (I)), C, L.Mode);
               end if;
            end;
         end loop;
      end loop;
   end if;
   Execute.Paint := Saved;
   Dispose (L.Pixels);
   Dispose (L.Initial);
   Dispose (L.Group_Alpha);
end Pop_Layer;
