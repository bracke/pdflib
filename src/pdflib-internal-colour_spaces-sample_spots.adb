separate (Pdflib.Internal.Colour_Spaces)
procedure Sample_Spots (Tints : in out Functions.Store; Item : Space) is
   Table : Functions.Spot_Appearance;

   --  Red, green or blue of a colour as the renderer shows it (DeviceCMYK naively).
   function Shown_Channel (Shown : DC.Colour; Channel : Positive) return Long_Float is
     (case Shown.Space is
         when DC.Device_Gray => Shown.Components (1),
         when DC.Device_RGB  => Shown.Components (Channel),
         when DC.Device_CMYK => (1.0 - Shown.Components (Channel)) * (1.0 - Shown.Components (4)));
begin
   --  The colour of the tint alone, every other component 0.
   for K in 1 .. Item.Tinted loop
      if Item.Colorants (K) in First_Spot .. Last_Spot
        and then not Functions.Has_Appearance (Tints, Positive (Item.Colorants (K) - First_Spot + 1))
      then
         for Step in Table'Range (1) loop
            declare
               Values : Value_Array := [others => 0.0];
               Shown  : DC.Colour;
            begin
               Values (K) := Long_Float (Step) / Long_Float (Functions.Appearance_Steps);
               Shown := To_Colour (Item, Tints, Values);
               for Channel in 1 .. 3 loop
                  Table (Step, Channel) := Float (Shown_Channel (Shown, Channel));
               end loop;
            end;
         end loop;
         Functions.Set_Appearance (Tints, Positive (Item.Colorants (K) - First_Spot + 1), Table);
      end if;
   end loop;
end Sample_Spots;
