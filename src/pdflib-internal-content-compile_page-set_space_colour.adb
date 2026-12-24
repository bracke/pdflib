separate (Pdflib.Internal.Content.Compile_Page)
procedure Set_Space_Colour (Stroking : Boolean; Named : Boolean) is
   Space  : constant CS.Space := Under_Intent (if Stroking then C.GS.Stroke_Space else C.GS.Fill_Space);
   N      : constant Natural := CS.Components (Space);
   Value  : DC.Colour;
   Values : CS.Value_Array := [others => 0.0];
   Source : Colour_Source;
begin
   if not Colour_Allowed then
      return;
   end if;
   if Space.Pattern then
      if not Named or else Count /= N + 1 or else Objects.Kind (Arg (Count)) /= Objects.Name_Object then
         Bad_Operands;
         return;
      end if;
      for K in 1 .. N loop
         if not Objects.Is_Number (Arg (K)) then
            Bad_Operands;
            return;
         end if;
         Values (K) := Num (K);
      end loop;
      Use_Pattern (Arg (Count), Stroking, Values);
      return;
   end if;
   if not Numbers (N) then
      Bad_Operands;
      return;
   end if;
   if Space.Indexed then
      Source := (Kind  => From_Index, Values => <>,
                 Index => Natural (Long_Float'Max (0.0, Long_Float'Min (255.0, Long_Float'Rounding (Num (1))))));
      Value := CS.Lookup_Colour (Space, Target.Functions, Source.Index);
   else
      for K in 1 .. N loop
         Values (K) := Num (K);
      end loop;
      Source := (Kind => From_Values, Values => Values, Index => 0);
      Value := CS.To_Colour (Space, Target.Functions, Values);
   end if;
   if Stroking then
      C.GS.Stroke_Colour := Value;
      C.GS.Stroke_Source := Source;
   else
      C.GS.Fill_Colour := Value;
      C.GS.Fill_Source := Source;
   end if;
   Result := Success;
end Set_Space_Colour;
