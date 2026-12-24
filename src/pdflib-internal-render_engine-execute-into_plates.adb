separate (Pdflib.Internal.Render_Engine.Execute)
procedure Into_Plates
  (T      : in out Float_Array;
   Index  : Natural;
   Init   : Float_Access;
   Group  : Float_Access;
   Knock  : Boolean;
   Shape  : Float;
   Opacity : Float;
   Source : RGB;
   Mode   : DC.Blend_Mode)
is
   Base  : constant Natural := Index * 4;
   First : constant DD.Plate := 3 * (Plate_Pass - 1) + 1;
   S     : constant array (0 .. 2) of Float := [Source.R, Source.G, Source.B];

   --  The blend mode of plate P: spot colorants take Normal under a mode
   --  that is not white-preserving (ISO 32000-2 11.7.4.2).
   function Plate_Mode (P : DD.Plate) return DC.Blend_Mode is
     (case Mode is
         when DC.Difference | DC.Exclusion => (if P > 4 then DC.Normal else Mode),
         when DC.Normal | DC.Multiply | DC.Screen | DC.Overlay | DC.Darken | DC.Lighten | DC.Color_Dodge
            | DC.Color_Burn | DC.Hard_Light | DC.Soft_Light => Mode);

   --  The colour of a kept plate after the implicit non-isolated,
   --  non-knockout group of 11.7.4.3 (the object alone, with the compatible
   --  mode, over backdrop Cb of alpha Ab), the backdrop removed again (11.4.8):
   --  the source of the blend with the current mode.
   function Kept_Source (Cb, Ab, As : Float) return Float is
      A1 : constant Float := Ab + As - Ab * As;
      Cn : constant Float := (Ab * Cb + As * (1.0 - Ab)) / A1;
   begin
      return Clip_Unit (Cn + (Cn - Cb) * (Ab / As - Ab));
   end Kept_Source;

   --  The mixed colour of plate First + K over backdrop Cb of alpha Ab, the paint of alpha As.
   function Mix (K : Natural; Cb, Ab, As : Float) return Float is
      P : constant DD.Plate := First + K;
      M : constant DC.Blend_Mode := Plate_Mode (P);
   begin
      if not Paint.Keep (P) then
         return (1.0 - Ab) * S (K) + Ab * Blend (M, Cb, S (K));
      elsif M = DC.Normal then
         return (1.0 - Ab) + Ab * Cb;   --  B (Cb, Cs) = Cb; the unspecified source is 1 (11.7.3)
      elsif As <= 0.0 then
         return 1.0;
      else
         declare
            Cs : constant Float := Kept_Source (Cb, Ab, As);
         begin
            return (1.0 - Ab) * Cs + Ab * Blend (M, Cb, Cs);
         end;
      end if;
   end Mix;
begin
   if not Knock then
      declare
         As : constant Float := Shape * Opacity;
         Ab : constant Float := T (Base + 3);
      begin
         if As <= 0.0 then
            return;
         end if;
         for K in 0 .. 2 loop
            T (Base + K) :=
              (1.0 - As) * T (Base + K)
              + As * Mix (K, (if Ab > 0.0 then Clip_Unit (T (Base + K) / Ab) else 0.0), Ab, As);
         end loop;
         T (Base + 3) := Ab + As - Ab * As;
         if Group /= null then
            Group (Index) := Group (Index) + As - Group (Index) * As;
         end if;
      end;
   else
      --  Knockout: against the group's initial backdrop, replacing earlier group content by the shape.
      declare
         A0 : constant Float := (if Init = null then 0.0 else Init (Base + 3));
         As : constant Float := Opacity;
      begin
         if Shape <= 0.0 then
            return;
         end if;
         for K in 0 .. 2 loop
            declare
               P0 : constant Float := (if Init = null then 0.0 else Init (Base + K));
               C0 : constant Float := (if A0 > 0.0 then Clip_Unit (P0 / A0) else 0.0);
               P1 : constant Float := (1.0 - As) * P0 + As * Mix (K, C0, A0, As);
            begin
               T (Base + K) := (1.0 - Shape) * T (Base + K) + Shape * P1;
            end;
         end loop;
         T (Base + 3) := (1.0 - Shape) * T (Base + 3) + Shape * (A0 + As - A0 * As);
         if Group /= null then
            Group (Index) := (1.0 - Shape) * Group (Index) + Shape * As;
         end if;
      end;
   end if;
end Into_Plates;
