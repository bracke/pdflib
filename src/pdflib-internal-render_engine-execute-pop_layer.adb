separate (Pdflib.Internal.Render_Engine.Execute)
procedure Pop_Layer (Paint : Boolean := True) is
   L     : Layer := Layers.Last_Element;
   Saved : constant DD.Ink := Execute.Paint;

   --  The process plates of this pass from the group composited in RGB or
   --  gray (SPECIFICATION D39): its colour converted to CMYK, DeviceGray
   --  as black only (10.4.2.3), RGB with the BG and UCR in effect at Do
   --  (10.4.2.4); the spot plates and the alpha stay as composited here.
   procedure Take_Process (Item : in out Layer) is
      First       : constant DD.Plate := 3 * (Plate_Pass - 1) + 1;
      Saved_Black : constant Natural := Black;
   begin
      Black := Item.Black;
      for Y in 0 .. Area.Height - 1 loop
         Op.Charge (Byte_Count (Area.Width), Result);
         exit when Result /= Success;
         for I in Y * Area.Width .. Y * Area.Width + Area.Width - 1 loop
            declare
               A       : constant Float := Item.Pixels (4 * I + 3);
               Ac      : constant Float := Item.Converted (4 * I + 3);
               R, G, B : Float := 1.0;
            begin
               if A > 0.0 then
                  if Ac > 0.0 then
                     R := Clip_Unit (Item.Converted (4 * I) / Ac);
                     G := Clip_Unit (Item.Converted (4 * I + 1) / Ac);
                     B := Clip_Unit (Item.Converted (4 * I + 2) / Ac);
                  end if;
                  declare
                     Tints : constant DD.Plate_Tints :=
                       (if Item.Space = DC.Blend_Gray then [4 => 1.0 - R, others => 0.0] else Rgb_Tints (R, G, B));
                  begin
                     for K in 0 .. 2 loop
                        if First + K <= 4 then
                           Item.Pixels (4 * I + K) := (1.0 - Tints (First + K)) * A;
                        end if;
                     end loop;
                  end;
               end if;
            end;
         end loop;
      end loop;
      Black := Saved_Black;
   end Take_Process;
begin
   Layers.Delete_Last;
   Execute.Paint := DD.Default_Ink;   --  a group paints every plate (ISO 32000-2 Table 146)
   if L.Converted /= null and then Plate_Pass > 0 and then Paint then
      Take_Process (L);
   end if;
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
   Dispose (L.Converted);
   Dispose (L.Pixels);
   Dispose (L.Initial);
   Dispose (L.Group_Alpha);
end Pop_Layer;
