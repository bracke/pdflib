separate (Pdflib.Internal.Content.Compile_Page)
procedure Enter_Pattern_State (Fills, Strokes : Boolean; Saved : out Graphics_State) is
begin
   Saved := C.GS;
   Result := Success;
   if Fills and then not Objects.Is_Null (C.GS.Fill_Pattern_State) then
      Apply_State_Dictionary (C.GS.Fill_Pattern_State, Fill_Paint);
   end if;
   if Result = Success and then Strokes and then not Objects.Is_Null (C.GS.Stroke_Pattern_State) then
      Apply_State_Dictionary (C.GS.Stroke_Pattern_State, Stroke_Paint);
   end if;
end Enter_Pattern_State;
