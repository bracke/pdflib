separate (Pdflib.Internal.Render_Engine.Execute)
procedure Paint_Path (Item : DC.Command; Stroking : Boolean; Override : Boolean; Override_Colour : RGB) is
   Pattern_Id : constant Natural := (if Stroking then Item.Stroke_Pattern else Item.Fill_Pattern);
   Alpha      : constant Float := Float (if Stroking then Item.Stroke_Alpha else Item.Fill_Alpha);
   Colour     : constant DC.Colour := (if Stroking then Item.Stroke_Colour else Item.Fill_Colour);
   Mask       : Float_Access;
begin
   Mask_For (Item.Soft_Mask, Mask);
   if Result /= Success then
      return;
   end if;
   Coverage (Item, Stroking, (if Stroking then DC.Nonzero else Item.Rule));
   if Result /= Success then
      return;
   end if;
   if Pattern_Id = 0 then
      Paint_Solid ((if Override then Override_Colour else To_Rgb (Colour)), Alpha, Mask, Item.Blend,
                   Item.Alpha_Is_Shape);
      return;
   end if;
   declare
      P : constant DD.Pattern := Data.Patterns (Pattern_Id);
   begin
      if P.Kind = DD.Shaded then
         Paint_Shaded (Data.Shadings (P.Shading), Geometry.Multiply (P.Matrix, Current), Alpha, Mask,
                       Item.Blend, Item.Alpha_Is_Shape, Use_Background => True, Whole_Clip => False);
         return;
      end if;
      if Touched.Empty then
         return;
      end if;
      --  Tiling: the cells, clipped to the painted shape, form an
      --  isolated group composited with the paint's alpha and mode.
      declare
         Cell_Base : constant Geometry.Matrix := Geometry.Multiply (P.Matrix, Current);
         Inv       : Geometry.Matrix;
         Valid     : Boolean;
         Lo_X, Hi_X, Lo_Y, Hi_Y : Long_Float;
         Box       : constant Scan.Pixel_Box := Touched;
         Cell_Colour : constant RGB := To_Rgb (Colour);
      begin
         Geometry.Invert (Cell_Base, Inv, Valid);
         if not Valid or else not Finite (Cell_Base) then
            return;
         end if;
         --  Pattern-space bounds of the painted device box.
         declare
            Corners : constant array (1 .. 4) of Geometry.Point :=
              [Geometry.Apply (Inv, (Long_Float (Area.X0 + Box.X0), Long_Float (Area.Y0 + Box.Y0))),
               Geometry.Apply (Inv, (Long_Float (Area.X0 + Box.X1 + 1), Long_Float (Area.Y0 + Box.Y0))),
               Geometry.Apply (Inv, (Long_Float (Area.X0 + Box.X1 + 1), Long_Float (Area.Y0 + Box.Y1 + 1))),
               Geometry.Apply (Inv, (Long_Float (Area.X0 + Box.X0), Long_Float (Area.Y0 + Box.Y1 + 1)))];
         begin
            Lo_X := Corners (1).X;
            Hi_X := Corners (1).X;
            Lo_Y := Corners (1).Y;
            Hi_Y := Corners (1).Y;
            for C of Corners loop
               Lo_X := Long_Float'Min (Lo_X, C.X);
               Hi_X := Long_Float'Max (Hi_X, C.X);
               Lo_Y := Long_Float'Min (Lo_Y, C.Y);
               Hi_Y := Long_Float'Max (Hi_Y, C.Y);
            end loop;
         end;
         declare
            --  Cells K with [B0 + K S, B1 + K S] meeting [Lo, Hi].
            procedure Span (B0, B1, S, Lo, Hi : Long_Float; First, Last : out Long_Float) is
            begin
               if S > 0.0 then
                  First := Long_Float'Ceiling ((Lo - B1) / S);
                  Last := Long_Float'Floor ((Hi - B0) / S);
               else
                  First := Long_Float'Ceiling ((Hi - B0) / S);
                  Last := Long_Float'Floor ((Lo - B1) / S);
               end if;
            end Span;
            I0, I1, J0, J1 : Long_Float;
         begin
            Span (P.BBox (1), P.BBox (3), P.X_Step, Lo_X, Hi_X, I0, I1);
            Span (P.BBox (2), P.BBox (4), P.Y_Step, Lo_Y, Hi_Y, J0, J1);
            if I1 < I0 or else J1 < J0 then
               return;
            end if;
            if (I1 - I0 + 1.0) * (J1 - J0 + 1.0)
              > Long_Float (Op.Profile.Pattern_Tiles) - Long_Float (Tiles_Used)
            then
               Limit;
               return;
            end if;
            Tiles_Used := Tiles_Used + Long_Long_Integer ((I1 - I0 + 1.0) * (J1 - J0 + 1.0));
            Push_Scratch_Clip;
            if Result /= Success then
               return;
            end if;
            Push_Layer (True, False, Alpha, Item.Blend, Mask);
            if Result /= Success then
               Drop_Mask;
               return;
            end if;
            for J in Long_Long_Integer (J0) .. Long_Long_Integer (J1) loop
               for I in Long_Long_Integer (I0) .. Long_Long_Integer (I1) loop
                  declare
                     Cell  : constant Geometry.Matrix :=
                       Geometry.Multiply ((1.0, 0.0, 0.0, 1.0, Long_Float (I) * P.X_Step,
                                           Long_Float (J) * P.Y_Step), Cell_Base);
                     Saved : constant Geometry.Matrix := Current;
                  begin
                     Cover_Box (Cell, P.BBox (1), P.BBox (2), P.BBox (3), P.BBox (4));
                     if Result = Success then
                        Push_Scratch_Clip;
                     end if;
                     if Result = Success then
                        Current := Cell;
                        Run (False, P.Program.First, P.Program.Count, P.Uncoloured, Cell_Colour);
                        Current := Saved;
                        Drop_Mask;
                     end if;
                  end;
                  exit when Result /= Success;
               end loop;
               exit when Result /= Success;
            end loop;
            if Result = Success then
               Pop_Layer (Paint => True);
            else
               Pop_Layer (Paint => False);
            end if;
            Drop_Mask;
         end;
      end;
   end;
end Paint_Path;
