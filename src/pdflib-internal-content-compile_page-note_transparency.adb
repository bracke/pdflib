separate (Pdflib.Internal.Content.Compile_Page)
procedure Note_Transparency (Item : DC.Command) is
   use type DC.Command_Kind;
   use type DC.Blend_Mode;

   Stroking : constant Boolean := Item.Kind in DC.Stroke_Path | DC.Fill_And_Stroke_Path | DC.Text_Run;
begin
   if Item.Fill_Alpha < 1.0 or else (Stroking and then Item.Stroke_Alpha < 1.0)
     or else (Item.Kind /= DC.End_Group and then (Item.Blend /= DC.Normal or else Item.Soft_Mask /= 0))
     or else (Item.Kind = DC.Begin_Group and then Item.Knockout)
     or else (Item.Kind = DC.Draw_Image and then Item.Image /= 0
              and then Image_Cache.Get (Target.Images (Item.Image)).Alpha /= null)
   then
      Target.Transparent := True;
   end if;
end Note_Transparency;
