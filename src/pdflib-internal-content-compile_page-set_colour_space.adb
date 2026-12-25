separate (Pdflib.Internal.Content.Compile_Page)
procedure Set_Colour_Space (Stroking : Boolean) is
   Space   : CS.Space;
   Pattern : Natural := 0;
begin
   if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.Name_Object then
      Bad_Operands;
      return;
   end if;
   if not Colour_Allowed then
      return;
   end if;
   Resolve_Space (Arg (1), Space, Allow_Pattern => True);
   if Result /= Success then
      return;
   end if;
   Flag_Space (Space);
   if Space.Pattern then
      Pattern := Empty_Pattern;
      if Result /= Success then
         return;
      end if;
   end if;
   if Stroking then
      C.GS.Stroke_Space := Space;
      C.GS.Stroke_Colour := CS.Initial_Colour (Under_Intent (Space), Target.Functions);
      C.GS.Stroke_Source := (others => <>);
      C.GS.Stroke_Pattern := Pattern;
      C.GS.Stroke_Pattern_State := Objects.Null_Value;
   else
      C.GS.Fill_Space := Space;
      C.GS.Fill_Colour := CS.Initial_Colour (Under_Intent (Space), Target.Functions);
      C.GS.Fill_Source := (others => <>);
      C.GS.Fill_Pattern := Pattern;
      C.GS.Fill_Pattern_State := Objects.Null_Value;
   end if;
   Result := Success;
end Set_Colour_Space;
