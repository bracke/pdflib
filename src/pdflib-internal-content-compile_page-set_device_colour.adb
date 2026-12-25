separate (Pdflib.Internal.Content.Compile_Page)
procedure Set_Device_Colour (Kind : DC.Colour_Space_Kind; Stroking : Boolean) is
   Space  : CS.Space;
   N      : constant Positive := (case Kind is
                                    when DC.Device_Gray => 1, when DC.Device_RGB => 3, when DC.Device_CMYK => 4);
   Values : CS.Value_Array := [others => 0.0];
   Value  : DC.Colour;
   Before : constant Byte_Count := Functions.Footprint (Target.Functions);
begin
   if not Numbers (N) then
      Bad_Operands;
      return;
   end if;
   if not Colour_Allowed then
      return;
   end if;
   CS.Device_Space (Walk, Kind, C.Resources, Target.Functions, Space, Result);
   if Result /= Success then
      return;
   end if;
   Reserve (Functions.Footprint (Target.Functions) - Before);   --  a Default override's tint transform
   if Result /= Success then
      return;
   end if;
   Flag_Space (Space);
   for K in 1 .. N loop
      Values (K) := Num (K);
   end loop;
   Value := CS.To_Colour (Under_Intent (Space), Target.Functions, Values);
   if Stroking then
      C.GS.Stroke_Space := Space;
      C.GS.Stroke_Colour := Value;
      C.GS.Stroke_Source := (Kind => From_Values, Values => Values, Index => 0);
      C.GS.Stroke_Pattern := 0;
      C.GS.Stroke_Pattern_State := Objects.Null_Value;
   else
      C.GS.Fill_Space := Space;
      C.GS.Fill_Colour := Value;
      C.GS.Fill_Source := (Kind => From_Values, Values => Values, Index => 0);
      C.GS.Fill_Pattern := 0;
      C.GS.Fill_Pattern_State := Objects.Null_Value;
   end if;
   Result := Success;
end Set_Device_Colour;
