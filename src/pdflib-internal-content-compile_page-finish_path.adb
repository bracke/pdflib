separate (Pdflib.Internal.Content.Compile_Page)
procedure Finish_Path (Requested : Paint_Kind; Rule : DC.Fill_Rule; Close : Boolean) is
   Stored : DC.Item_Range;
   Item   : DC.Command;

   --  What is painted of Requested: a side whose space is a /None colorant makes no marks.
   function Painted return Paint_Kind is
      Fills   : constant Boolean := Requested in Fill | Fill_Stroke and then not C.GS.Fill_Space.No_Marks;
      Strokes : constant Boolean := Requested in Stroke | Fill_Stroke and then not C.GS.Stroke_Space.No_Marks;
   begin
      return (if Fills and then Strokes then Fill_Stroke elsif Fills then Fill elsif Strokes then Stroke else None);
   end Painted;

   --  The command that paints Paint (not None).
   function Paint_Command (Paint : Paint_Kind) return DC.Command_Kind is
     (case Paint is
         when Fill => DC.Fill_Path,
         when Stroke => DC.Stroke_Path,
         when others => DC.Fill_And_Stroke_Path);

   Paint   : constant Paint_Kind := Painted;
begin
   if C.Context /= Path_Object then
      Bad_Context;
      return;
   end if;
   if Close and then C.Has_Current then
      Add_Segment ((Kind => DC.Close_Path, others => <>));
      if Result /= Success then
         return;
      end if;
      C.Current := C.Start;
   end if;
   Store_Path (Stored);
   if Result /= Success then
      return;
   end if;
   if Paint /= None then
      declare
         Saved : Graphics_State;
      begin
         Enter_Pattern_State (Paint in Fill | Fill_Stroke, Paint in Stroke | Fill_Stroke, Saved);
         if Result = Success then
            Item := Base_Command (Paint_Command (Paint));
            Item.Path := Stored;
            Item.Rule := Rule;
            Emit (Item);
         end if;
         Leave_Pattern_State (Saved);
         if Result /= Success then
            return;
         end if;
      end;
   end if;
   if C.Pending /= No_Clip then
      Item := Base_Command (DC.Push_Clip);
      Item.Path := Stored;
      Item.Rule := (if C.Pending = Clip_Even_Odd then DC.Even_Odd else DC.Nonzero);
      Emit (Item);
      if Result /= Success then
         return;
      end if;
      C.GS.Clips := C.GS.Clips + 1;
   end if;
   C.Path.Clear;
   C.Pending := No_Clip;
   C.Has_Current := False;
   C.Context := Page_Level;
   Result := Success;
end Finish_Path;
