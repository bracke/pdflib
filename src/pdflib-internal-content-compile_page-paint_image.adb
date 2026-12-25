separate (Pdflib.Internal.Content.Compile_Page)
procedure Paint_Image (Id : Positive) is
   Item    : DC.Command := Base_Command (DC.Draw_Image);
   Stencil : constant Boolean := Image_Cache.Get (Target.Images (Id)).Stencil;
begin
   if C.Hidden_At > 0 then
      Result := Success;
      return;
   end if;
   if not Stencil and then C.Uncoloured > 0 then
      Fail (Diag.Pattern_Invalid);   --  only stencil masks in uncoloured cells
      return;
   elsif not Stencil and then C.Uncoloured_Glyph > 0 then
      Fail (Diag.Font_Invalid);   --  only stencil masks in d1 glyphs
      return;
   end if;
   if (if Stencil then C.GS.Fill_Space.No_Marks else Image_Cache.Get (Target.Images (Id)).No_Marks) then
      Result := Success;   --  a /None colorant makes no marks
      return;
   end if;
   Item.Image := Id;
   if Stencil and then C.GS.Fill_Pattern /= 0 then
      --  Painted with a pattern: the pattern's ExtGState applies (Enter_Pattern_State).
      declare
         Saved : Graphics_State;
      begin
         Enter_Pattern_State (True, False, Saved);
         if Result = Success then
            Item := Base_Command (DC.Draw_Image);
            Item.Image := Id;
            Emit (Item);
         end if;
         Leave_Pattern_State (Saved);
      end;
      return;
   end if;
   Emit (Item);
end Paint_Image;
