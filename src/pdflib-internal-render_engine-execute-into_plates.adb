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
   S     : constant Channels := [Source.R, Source.G, Source.B];

   --  The blend mode of plate P: spot colorants take Normal under a mode
   --  that is not separable and white-preserving (ISO 32000-2 11.7.4.2).
   function Plate_Mode (P : DD.Plate) return DC.Blend_Mode is
     (case Mode is
         when DC.Difference | DC.Exclusion | DC.Hue .. DC.Luminosity => (if P > 4 then DC.Normal else Mode),
         when DC.Normal | DC.Multiply | DC.Screen | DC.Overlay | DC.Darken | DC.Lighten | DC.Color_Dodge
            | DC.Color_Burn | DC.Hard_Light | DC.Soft_Light => Mode);

   --  The blend B (Cb, Cs) of the three plates of the pass. Non-separable
   --  modes (11.3.5.3, CMYK): C, M and Y blend together as their
   --  complementary R, G and B (the plate values of pass 1); K is the
   --  backdrop's under Hue, Saturation and Color, the source's under
   --  Luminosity; spot plates take Normal.
   function Blended (Cb, Cs : Channels) return Channels is
   begin
      if Mode in DC.Hue .. DC.Luminosity then
         if Plate_Pass = 1 then
            return Blend (Mode, Cb, Cs);
         end if;
         return [for K in Channels'Range =>
                   (if First + K = 4 and then Mode /= DC.Luminosity then Cb (K) else Cs (K))];
      end if;
      return [for K in Channels'Range => Blend (Plate_Mode (First + K), Cb (K), Cs (K))];
   end Blended;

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

   --  The mixed colours of the plates over backdrop Cb of alpha Ab, the paint of alpha As.
   function Mix (Cb : Channels; Ab, As : Float) return Channels is
      Source : Channels;
      B      : Channels;
   begin
      for K in Channels'Range loop
         Source (K) :=
           (if not Paint.Keep (First + K) then S (K) elsif As <= 0.0 then 1.0 else Kept_Source (Cb (K), Ab, As));
      end loop;
      B := Blended (Cb, Source);
      return [for K in Channels'Range =>
                (if Paint.Keep (First + K) and then Plate_Mode (First + K) = DC.Normal
                 then (1.0 - Ab) + Ab * Cb (K)   --  B (Cb, Cs) = Cb; the unspecified source is 1 (11.7.3)
                 else (1.0 - Ab) * Source (K) + Ab * B (K))];
   end Mix;

   --  The straight colour of premultiplied P at Base with alpha A.
   function Straight (P : Float_Array; A : Float) return Channels is
     ([for K in Channels'Range => (if A > 0.0 then Clip_Unit (P (Base + K) / A) else 0.0)]);
begin
   if not Knock then
      declare
         As : constant Float := Shape * Opacity;
         Ab : constant Float := T (Base + 3);
      begin
         if As <= 0.0 then
            return;
         end if;
         declare
            M : constant Channels := Mix (Straight (T, Ab), Ab, As);
         begin
            for K in Channels'Range loop
               T (Base + K) := (1.0 - As) * T (Base + K) + As * M (K);
            end loop;
         end;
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
         declare
            M : constant Channels := Mix ((if Init = null then [others => 0.0] else Straight (Init.all, A0)), A0, As);
         begin
            for K in Channels'Range loop
               declare
                  P0 : constant Float := (if Init = null then 0.0 else Init (Base + K));
               begin
                  T (Base + K) := (1.0 - Shape) * T (Base + K) + Shape * ((1.0 - As) * P0 + As * M (K));
               end;
            end loop;
         end;
         T (Base + 3) := (1.0 - Shape) * T (Base + 3) + Shape * (A0 + As - A0 * As);
         if Group /= null then
            Group (Index) := (1.0 - Shape) * Group (Index) + Shape * As;
         end if;
      end;
   end if;
end Into_Plates;
