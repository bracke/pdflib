separate (Pdflib.Internal.Content.Compile_Page)
procedure Leave_Pattern_State (Saved : Graphics_State) is
   Clips : constant Natural := C.GS.Clips;
begin
   C.GS := Saved;
   C.GS.Clips := Clips;
end Leave_Pattern_State;
