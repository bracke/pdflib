separate (Pdflib.Internal.Render_Engine.Execute)
procedure Paint_Overprint_Group
  (Item : DC.Command; From_Main : Boolean; Override : Boolean; Override_Colour : RGB) is
   Mask  : Float_Access;
   Inner : DC.Command := Item;
begin
   Mask_For (Item.Soft_Mask, Mask);
   if Result /= Success then
      return;
   end if;
   Push_Layer (False, False, Float (Item.Fill_Alpha), Item.Blend, Mask);
   if Result /= Success then
      return;
   end if;
   Inner.Fill_Alpha := 1.0;
   Inner.Stroke_Alpha := 1.0;
   Inner.Blend := DC.Normal;
   Inner.Soft_Mask := 0;
   Inner.Alpha_Is_Shape := False;
   Fill_Then_Stroke (Inner, From_Main, Override, Override_Colour);
   Pop_Layer (Paint => Result = Success);
end Paint_Overprint_Group;
