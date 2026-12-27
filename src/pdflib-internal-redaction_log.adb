package body Pdflib.Internal.Redaction_Log is

   function Placed_Box
     (Matrix : Geometry.Matrix; X0 : Long_Float := 0.0; Y0 : Long_Float := 0.0; X1 : Long_Float := 1.0;
      Y1 : Long_Float := 1.0) return Geometry.Rectangle
   is
      type Corner_List is array (1 .. 4) of Geometry.Point;
      Corners : constant Corner_List :=
        [Geometry.Apply (Matrix, (X0, Y0)), Geometry.Apply (Matrix, (X1, Y0)),
         Geometry.Apply (Matrix, (X1, Y1)), Geometry.Apply (Matrix, (X0, Y1))];
      Box : Geometry.Rectangle := (Corners (1), Corners (1));
   begin
      for P of Corners loop
         Box.Lower_Left := (Long_Float'Min (Box.Lower_Left.X, P.X), Long_Float'Min (Box.Lower_Left.Y, P.Y));
         Box.Upper_Right := (Long_Float'Max (Box.Upper_Right.X, P.X), Long_Float'Max (Box.Upper_Right.Y, P.Y));
      end loop;
      return Box;
   end Placed_Box;

end Pdflib.Internal.Redaction_Log;
