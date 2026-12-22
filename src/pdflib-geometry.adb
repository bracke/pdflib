package body Pdflib.Geometry is

   function Is_Finite (Value : Long_Float) return Boolean is
     (Value'Valid and then Value >= Long_Float'First and then Value <= Long_Float'Last);

   function Normalize (X1, Y1, X2, Y2 : Coordinate) return Rectangle is
     (Lower_Left  => (Long_Float'Min (X1, X2), Long_Float'Min (Y1, Y2)),
      Upper_Right => (Long_Float'Max (X1, X2), Long_Float'Max (Y1, Y2)));

   procedure Intersect (Left, Right : Rectangle; Result : out Rectangle; Empty : out Boolean) is
   begin
      Result := (Lower_Left  => (Long_Float'Max (Left.Lower_Left.X, Right.Lower_Left.X),
                                 Long_Float'Max (Left.Lower_Left.Y, Right.Lower_Left.Y)),
                 Upper_Right => (Long_Float'Min (Left.Upper_Right.X, Right.Upper_Right.X),
                                 Long_Float'Min (Left.Upper_Right.Y, Right.Upper_Right.Y)));
      Empty := Result.Upper_Right.X <= Result.Lower_Left.X or else Result.Upper_Right.Y <= Result.Lower_Left.Y;
   end Intersect;

   function Apply (Item : Matrix; Value : Point) return Point is
     ((X => Item.A * Value.X + Item.C * Value.Y + Item.E,
       Y => Item.B * Value.X + Item.D * Value.Y + Item.F));

   function Multiply (First, Second : Matrix) return Matrix is
     ((A => First.A * Second.A + First.B * Second.C,
       B => First.A * Second.B + First.B * Second.D,
       C => First.C * Second.A + First.D * Second.C,
       D => First.C * Second.B + First.D * Second.D,
       E => First.E * Second.A + First.F * Second.C + Second.E,
       F => First.E * Second.B + First.F * Second.D + Second.F));

   procedure Invert (Item : Matrix; Result : out Matrix; Valid : out Boolean) is
      Det : constant Long_Float := Determinant (Item);
   begin
      Result := Identity;
      Valid := False;
      if not Is_Finite (Det) or else abs Det < Long_Float'Model_Small then
         return;
      end if;
      declare
         Candidate : constant Matrix :=
           (A => Item.D / Det,
            B => -Item.B / Det,
            C => -Item.C / Det,
            D => Item.A / Det,
            E => (Item.C * Item.F - Item.D * Item.E) / Det,
            F => (Item.B * Item.E - Item.A * Item.F) / Det);
      begin
         if Is_Finite (Candidate.A) and then Is_Finite (Candidate.B) and then Is_Finite (Candidate.C)
           and then Is_Finite (Candidate.D) and then Is_Finite (Candidate.E) and then Is_Finite (Candidate.F)
         then
            Result := Candidate;
            Valid := True;
         end if;
      end;
   end Invert;

   function Transform_Bounds (Transform : Matrix; Item : Rectangle) return Rectangle is
      P1 : constant Point := Apply (Transform, Item.Lower_Left);
      P2 : constant Point := Apply (Transform, Item.Upper_Right);
      P3 : constant Point := Apply (Transform, (Item.Lower_Left.X, Item.Upper_Right.Y));
      P4 : constant Point := Apply (Transform, (Item.Upper_Right.X, Item.Lower_Left.Y));
   begin
      return (Lower_Left  => (Long_Float'Min (Long_Float'Min (P1.X, P2.X), Long_Float'Min (P3.X, P4.X)),
                              Long_Float'Min (Long_Float'Min (P1.Y, P2.Y), Long_Float'Min (P3.Y, P4.Y))),
              Upper_Right => (Long_Float'Max (Long_Float'Max (P1.X, P2.X), Long_Float'Max (P3.X, P4.X)),
                              Long_Float'Max (Long_Float'Max (P1.Y, P2.Y), Long_Float'Max (P3.Y, P4.Y))));
   end Transform_Bounds;

end Pdflib.Geometry;
