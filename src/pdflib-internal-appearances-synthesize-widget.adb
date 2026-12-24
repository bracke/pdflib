separate (Pdflib.Internal.Appearances.Synthesize)
procedure Widget is
   MK         : constant Objects.Object := Get (Dict, "MK");
   Background : constant String := Colour (Entry_Of (MK, "BG"), False, "");
   Border     : constant String := Colour (Entry_Of (MK, "BC"), True, "");
   Box        : constant Point_Pair := ((Rect (1), Rect (2)), (Rect (3), Rect (4)));
   Stroke     : constant Boolean := Border'Length > 0 and then Width > 0.0;
   Flags      : constant Objects.Object := Inherited ("Ff");
   Radio      : Boolean;
   Inset      : constant Long_Float := (if Stroke then Width else 0.0);

   --  A radio button's background and border: a circle in the box.
   procedure Round_Frame is
      Side   : constant Long_Float := Long_Float'Min (Rect (3) - Rect (1), Rect (4) - Rect (2));
      Centre : constant Point := ((Rect (1) + Rect (3)) / 2.0, (Rect (2) + Rect (4)) / 2.0);
      Circle : constant Point_Pair := ((Centre.X - Side / 2.0, Centre.Y - Side / 2.0),
                                       (Centre.X + Side / 2.0, Centre.Y + Side / 2.0));
   begin
      if Background'Length > 0 and then Side > 0.0 then
         Emit (Background & " " & Ellipse_Path (Circle, 0.0) & " f");
      end if;
      if Stroke and then Fits (Circle, Width / 2.0) then
         Emit (Stroke_Setup (Border, Width) & " " & Ellipse_Path (Circle, Width / 2.0) & " S");
      end if;
   end Round_Frame;

   --  Any other widget's background and border: the box, or its bottom edge when underlined.
   procedure Box_Frame is
   begin
      if Background'Length > 0 then
         Emit (Background & " " & Box_Path (Box, 0.0) & " f");
      end if;
      if Stroke and then Fits (Box, Width / 2.0) then
         Emit (Stroke_Setup (Border, Width));
         if Style = 'U' then
            Emit (Image (Point'(Rect (1), Rect (2) + Width / 2.0)) & " m "
                  & Image (Point'(Rect (3), Rect (2) + Width / 2.0)) & " l S");
         else
            Emit (Box_Path (Box, Width / 2.0) & " S");
         end if;
      end if;
   end Box_Frame;
begin
   if Objects.Kind (Flags) = Objects.Integer_Object and then Objects.Integer_Value (Flags) >= 0 then
      Field_Flags := Objects.Integer_Value (Flags) mod 2 ** 32;
   end if;
   --  Radio buttons (bit 16 without bit 17) are round, as viewers draw them.
   Radio := Objects.Is_Name (Inherited ("FT"), "Btn") and then Flag_Set (15) and then not Flag_Set (16);
   Count (16);
   if Radio then
      Round_Frame;
   else
      Box_Frame;
   end if;
   if Shows_Field and then Fits (Box, Inset) then
      Field_Content (((Rect (1) + Inset, Rect (2) + Inset), (Rect (3) - Inset, Rect (4) - Inset)));
   end if;
   if Length (Text) = 0 then
      Kind := Nothing;
   end if;
end Widget;
