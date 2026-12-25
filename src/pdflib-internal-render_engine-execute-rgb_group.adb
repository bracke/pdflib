separate (Pdflib.Internal.Render_Engine.Execute)
procedure Rgb_Group
  (Item : DC.Command; From_Main : Boolean; Index : Natural; Override : Boolean; Override_Colour : RGB;
   Converted : out Float_Access)
is
   Last        : constant Natural := Group_End (From_Main, Index);
   Saved_Pass  : constant Natural := Plate_Pass;
   Saved_Paint : constant DD.Ink := Paint;
   Saved_Black : constant Natural := Black;
begin
   Converted := null;
   if Result /= Success then
      return;
   end if;
   --  The group's content once more, in its own space: isolated, so from a
   --  transparent backdrop; its alpha, blend mode and mask apply when the
   --  group itself is composited on the plates.
   Plate_Pass := 0;
   Paint := DD.Default_Ink;
   Push_Layer (True, Item.Knockout, 1.0, DC.Normal, null, Item.Group_Space);
   if Result = Success then
      In_Converted := In_Converted + 1;
      Run (From_Main, Index + 1, Last - Index - 1, Override, Override_Colour);
      In_Converted := In_Converted - 1;
      Take_Layer (Converted);
   end if;
   Plate_Pass := Saved_Pass;
   Paint := Saved_Paint;
   Black := Saved_Black;
end Rgb_Group;
