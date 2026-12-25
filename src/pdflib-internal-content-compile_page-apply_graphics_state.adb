separate (Pdflib.Internal.Content.Compile_Page)
procedure Apply_Graphics_State is
   Dict : Objects.Object;
   Raw  : Objects.Object;
begin
   if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.Name_Object then
      Bad_Operands;
      return;
   end if;
   Resource ("ExtGState", Arg (1), Dict, Raw);
   if Result /= Success then
      return;
   end if;
   if Objects.Kind (Dict) /= Objects.Dictionary_Object then
      Fail (Diag.Resource_Invalid);
      return;
   end if;
   Apply_State_Dictionary (Dict);
end Apply_Graphics_State;
