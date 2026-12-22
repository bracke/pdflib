--  @summary
--  Points, rectangles and affine matrices in the PDF convention.
--
--  @description
--  A Matrix (A, B, C, D, E, F) is the PDF array [a b c d e f]; it maps a
--  point (x, y) to (A x + C y + E, B x + D y + F). Multiply (First, Second)
--  is the matrix that applies First and then Second, which is the PDF
--  product First x Second. All values are Long_Float. Values pdflib returns
--  are finite: page boxes, coordinates and matrices are bounded by the limit
--  profile. Invert reports a singular or non-finite inverse through Valid;
--  the arithmetic functions (Apply, Multiply, Determinant, Transform_Bounds)
--  do not check, so a caller passing its own extreme values should test the
--  result with Is_Finite.
package Pdflib.Geometry
  with Preelaborate
is

   --  A coordinate in points or pixels.
   subtype Coordinate is Long_Float;

   --  A point; the coordinate space depends on where it is used.
   --  @field X Horizontal coordinate.
   --  @field Y Vertical coordinate.
   type Point is record
      X : Coordinate := 0.0;
      Y : Coordinate := 0.0;
   end record;

   --  A rectangle with Lower_Left below and left of Upper_Right (normalized).
   --  @field Lower_Left Smallest X and Y.
   --  @field Upper_Right Largest X and Y.
   type Rectangle is record
      Lower_Left  : Point;
      Upper_Right : Point;
   end record;

   --  Width of a rectangle.
   --  @param Item A normalized rectangle.
   --  @return Its width (Upper_Right.X - Lower_Left.X).
   function Width (Item : Rectangle) return Coordinate is (Item.Upper_Right.X - Item.Lower_Left.X);

   --  Height of a rectangle.
   --  @param Item A normalized rectangle.
   --  @return Its height (Upper_Right.Y - Lower_Left.Y).
   function Height (Item : Rectangle) return Coordinate is (Item.Upper_Right.Y - Item.Lower_Left.Y);

   --  Rectangle from two opposite corners in any order.
   --  @param X1 First corner X.
   --  @param Y1 First corner Y.
   --  @param X2 Second corner X.
   --  @param Y2 Second corner Y.
   --  @return The normalized rectangle.
   function Normalize (X1, Y1, X2, Y2 : Coordinate) return Rectangle;

   --  Intersection; Empty is True when the rectangles do not overlap with
   --  positive area.
   --  @param Left First rectangle.
   --  @param Right Second rectangle.
   --  @param Result The intersection when not Empty.
   --  @param Empty Whether the intersection has zero area.
   procedure Intersect (Left, Right : Rectangle; Result : out Rectangle; Empty : out Boolean);

   --  An affine matrix [a b c d e f] (see the package description).
   --  @field A Matrix entry a.
   --  @field B Matrix entry b.
   --  @field C Matrix entry c.
   --  @field D Matrix entry d.
   --  @field E Matrix entry e (translation X).
   --  @field F Matrix entry f (translation Y).
   type Matrix is record
      A, B, C, D, E, F : Long_Float := 0.0;
   end record;

   --  The identity matrix [1 0 0 1 0 0].
   Identity : constant Matrix := (A => 1.0, B => 0.0, C => 0.0, D => 1.0, E => 0.0, F => 0.0);

   --  Maps a point: (A x + C y + E, B x + D y + F).
   --  @param Item The matrix.
   --  @param Value The point.
   --  @return Item applied to Value.
   function Apply (Item : Matrix; Value : Point) return Point;

   --  Composition of two matrices, the PDF product First x Second; no finiteness check.
   --  @param First Applied first.
   --  @param Second Applied second.
   --  @return The composition (First, then Second).
   function Multiply (First, Second : Matrix) return Matrix;

   --  Determinant of the linear part; 0 for a singular matrix.
   --  @param Item The matrix.
   --  @return A D - B C.
   function Determinant (Item : Matrix) return Long_Float is (Item.A * Item.D - Item.B * Item.C);

   --  Inverse matrix.
   --  @param Item The matrix.
   --  @param Result Its inverse when Valid.
   --  @param Valid False when Item is singular or the inverse is not finite.
   procedure Invert (Item : Matrix; Result : out Matrix; Valid : out Boolean);

   --  Smallest rectangle containing the image of Item's four corners.
   --  @param Transform The matrix.
   --  @param Item The rectangle.
   --  @return The bounding box of the transformed corners.
   function Transform_Bounds (Transform : Matrix; Item : Rectangle) return Rectangle;

   --  Finiteness test that is safe for invalid representations.
   --  @param Value Any Long_Float.
   --  @return Whether Value is finite (not NaN or infinite).
   function Is_Finite (Value : Long_Float) return Boolean;

end Pdflib.Geometry;
