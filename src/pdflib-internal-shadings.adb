with Ada.Unchecked_Deallocation;
with Ada.Numerics.Long_Elementary_Functions;
with Pdflib.Diagnostics;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Scan;

package body Pdflib.Internal.Shadings is

   use type Objects.Object_Kind;
   use type Interfaces.Unsigned_8;
   use type Interfaces.Unsigned_64;

   package CS renames Pdflib.Internal.Colour_Spaces;
   package Math renames Ada.Numerics.Long_Elementary_Functions;

   Ceiling : constant := 1.0E7;

   --  The numbers of a Decode array: 4 for the coordinates, 2 per value.
   type Number_List is array (1 .. 4 + 2 * Max_Values) of Long_Float;

   type Vertex is record
      X, Y : Long_Float := 0.0;
      V    : CS.Value_Array := [others => 0.0];
   end record;

   --  Boundary points of a patch in stream order (ISO 32000-2 8.7.4.5.7),
   --  as (i, j) of p(i, j), then the interior points of a tensor patch.
   type Index_Pair is record
      I, J : Natural range 0 .. 3;
   end record;

   Boundary : constant array (0 .. 11) of Index_Pair :=
     [(0, 0), (0, 1), (0, 2), (0, 3), (1, 3), (2, 3), (3, 3), (3, 2), (3, 1), (3, 0), (2, 0), (1, 0)];
   Interior : constant array (0 .. 3) of Index_Pair := [(1, 1), (1, 2), (2, 2), (2, 1)];

   type Vertex_List is array (1 .. 3) of Vertex;
   type Position_List is array (1 .. 4) of Natural range 0 .. 3;
   type Value_Quad is array (0 .. 3) of CS.Value_Array;

   type Patch_Points is array (0 .. 3, 0 .. 3) of Geometry.Point;
   type Corner_Values is array (0 .. 1, 0 .. 1) of CS.Value_Array;   --  at (3 i, 3 j)

   function Extra_Cost (Item : Shading; Store : Functions.Store) return Byte_Count is
      Total : Byte_Count := Functions.Extra_Cost (Store, Item.Space.Tint);
   begin
      for Id of Item.Funcs loop
         Total := Total + Functions.Extra_Cost (Store, Id);
      end loop;
      return Total;
   end Extra_Cost;

   --  The colour values of Item's function(s) at Input.
   function Function_Values (Item : Shading; Store : Functions.Store; Input : Functions.Value_Array)
                             return CS.Value_Array
   is
      N      : constant Positive := CS.Value_Components (Item.Space);
      Values : CS.Value_Array := [others => 0.0];
   begin
      if Item.Function_Count = 1 then
         declare
            Out_Values : Functions.Value_Array (1 .. N);
         begin
            Functions.Evaluate (Store, Item.Funcs (1), Input, Out_Values);
            for K in 1 .. N loop
               Values (K) := Out_Values (K);
            end loop;
         end;
      else
         for K in 1 .. N loop
            declare
               One : Functions.Value_Array (1 .. 1);
            begin
               Functions.Evaluate (Store, Item.Funcs (K), Input, One);
               Values (K) := One (1);
            end;
         end loop;
      end if;
      return Values;
   end Function_Values;

   procedure Parse
     (Walk         : in out Resolver.Traversal;
      Value        : Objects.Object;
      Resources    : Objects.Object;
      Store        : in out Functions.Store;
      Item         : out Shading;
      Partial      : out Boolean;
      Result       : out Status;
      Intent       : ICC.Intent := ICC.Relative_Colorimetric;
      Keep_Partial : Boolean := False) is separate;

   --  Whether Point lies outside the shading's BBox.
   function Outside_BBox (Item : Shading; Point : Geometry.Point) return Boolean is
     (Item.Has_BBox
      and then (Point.X < Item.BBox.Lower_Left.X or else Point.X > Item.BBox.Upper_Right.X
                or else Point.Y < Item.BBox.Lower_Left.Y or else Point.Y > Item.BBox.Upper_Right.Y));

   --  Type 1: the colour at Point (in shading space), Defined inside the Domain (or clamped into it).
   procedure Function_Based_Colour
     (Item    : Shading;
      Store   : Functions.Store;
      Point   : Geometry.Point;
      Clamp   : Boolean;
      View    : CS.Plates.Plate_View;
      Colour  : in out DC.Colour;
      Defined : in out Boolean)
   is
      P : Geometry.Point := Geometry.Apply (Item.Inverse, Point);
   begin
      if P.X < Item.Coords (1) or else P.X > Item.Coords (2)
        or else P.Y < Item.Coords (3) or else P.Y > Item.Coords (4)
      then
         if not Clamp or else not (Geometry.Is_Finite (P.X) and then Geometry.Is_Finite (P.Y)) then
            return;   --  nothing is painted outside the Domain
         end if;
         P := (Long_Float'Max (Item.Coords (1), Long_Float'Min (Item.Coords (2), P.X)),
               Long_Float'Max (Item.Coords (3), Long_Float'Min (Item.Coords (4), P.Y)));
      end if;
      Colour := Convert (Item, Store, Function_Values (Item, Store, [P.X, P.Y]), View);
      Defined := True;
   end Function_Based_Colour;

   --  Type 2: the parameter S of Point along the axis, Found unless outside an unextended end.
   procedure Axial_Parameter (Item : Shading; Point : Geometry.Point; S : in out Long_Float; Found : out Boolean) is
      DX : constant Long_Float := Item.Coords (3) - Item.Coords (1);
      DY : constant Long_Float := Item.Coords (4) - Item.Coords (2);
      L2 : constant Long_Float := DX * DX + DY * DY;
   begin
      Found := False;
      if L2 = 0.0 then
         return;   --  a degenerate axis paints nothing
      end if;
      S := ((Point.X - Item.Coords (1)) * DX + (Point.Y - Item.Coords (2)) * DY) / L2;
      if S < 0.0 then
         if not Item.Extend_Start then
            return;
         end if;
         S := 0.0;
      elsif S > 1.0 then
         if not Item.Extend_End then
            return;
         end if;
         S := 1.0;
      end if;
      Found := True;
   end Axial_Parameter;

   --  Type 3: the parameter S of the largest circle through Point, Found when one is valid.
   procedure Radial_Parameter (Item : Shading; Point : Geometry.Point; S : in out Long_Float; Found : out Boolean)
   is
      X0 : constant Long_Float := Item.Coords (1);
      Y0 : constant Long_Float := Item.Coords (2);
      R0 : constant Long_Float := Item.Coords (3);
      DX : constant Long_Float := Item.Coords (4) - X0;
      DY : constant Long_Float := Item.Coords (5) - Y0;
      DR : constant Long_Float := Item.Coords (6) - R0;
      PX : constant Long_Float := Point.X - X0;
      PY : constant Long_Float := Point.Y - Y0;
      A  : constant Long_Float := DX * DX + DY * DY - DR * DR;
      B  : constant Long_Float := PX * DX + PY * DY + R0 * DR;
      C  : constant Long_Float := PX * PX + PY * PY - R0 * R0;

      function Valid (T : Long_Float) return Boolean is
        (R0 + T * DR >= 0.0
         and then (T >= 0.0 or else Item.Extend_Start) and then (T <= 1.0 or else Item.Extend_End));

      --  The quadratic case: the larger valid root.
      procedure Quadratic is
         Disc : constant Long_Float := B * B - A * C;
      begin
         if Disc >= 0.0 then
            declare
               Root  : constant Long_Float := Math.Sqrt (Disc);
               First : constant Long_Float := (B + Root) / A;
               Other : constant Long_Float := (B - Root) / A;
               Big   : constant Long_Float := Long_Float'Max (First, Other);
               Small : constant Long_Float := Long_Float'Min (First, Other);
            begin
               if Valid (Big) then
                  S := Big;
                  Found := True;
               elsif Valid (Small) then
                  S := Small;
                  Found := True;
               end if;
            end;
         end if;
      end Quadratic;
   begin
      Found := False;
      if abs A < 1.0E-12 then
         --  Linear case: 2 B s = C.
         if B /= 0.0 then
            declare
               T : constant Long_Float := C / (2.0 * B);
            begin
               if Valid (T) then
                  S := T;
                  Found := True;
               end if;
            end;
         end if;
      else
         Quadratic;
      end if;
      if Found then
         S := Long_Float'Max (0.0, Long_Float'Min (1.0, S));
      end if;
   end Radial_Parameter;

   function Convert
     (Item : Shading; Store : Functions.Store; Values : CS.Value_Array; View : CS.Plates.Plate_View)
      return DC.Colour is
     (if View.First > 0 then CS.Plates.Plate_Colour (View, Values, CS.Value_Components (Item.Space))
      else CS.To_Colour (Item.Space, Store, Values));

   procedure Colour_At
     (Item    : Shading;
      Store   : Functions.Store;
      Point   : Geometry.Point;
      Colour  : out DC.Colour;
      Defined : out Boolean;
      Clamp   : Boolean := False;
      View    : CS.Plates.Plate_View := CS.Plates.No_Plates)
   is
      S     : Long_Float := 0.0;   --  parameter in [0, 1] (or beyond when extended)
      Found : Boolean;
   begin
      Colour := DC.Black;
      Defined := False;
      if Outside_BBox (Item, Point) then
         return;
      end if;
      if Item.Space.No_Marks then
         return;   --  a /None colorant never marks the page
      end if;
      case Item.Kind is
         when Function_Based =>
            Function_Based_Colour (Item, Store, Point, Clamp, View, Colour, Defined);
            return;
         when Axial =>
            Axial_Parameter (Item, Point, S, Found);
         when Radial =>
            Radial_Parameter (Item, Point, S, Found);
         when Triangles | Patches =>
            return;   --  excluded by the precondition
      end case;
      if not Found then
         return;
      end if;
      Colour := Convert (Item, Store, Function_Values (Item, Store, [1 => Item.T0 + S * (Item.T1 - Item.T0)]), View);
      Defined := True;
   end Colour_At;

   procedure Bounds (Item : Shading; M : Geometry.Matrix; X0, Y0, X1, Y1 : out Long_Float) is
      Stride : constant Positive := (if Item.Kind = Triangles then 2 + Item.Values else Patch_Stride (Item));
      Points : constant Positive := (if Item.Kind = Triangles then 1 else 16);
      K      : Positive := 1;
   begin
      X0 := Long_Float'Last;
      Y0 := Long_Float'Last;
      X1 := Long_Float'First;
      Y1 := Long_Float'First;
      while K + Stride - 1 <= Natural (Item.Mesh.Length) loop
         for P in 0 .. Points - 1 loop
            declare
               D : constant Geometry.Point :=
                 Geometry.Apply (M, (Item.Mesh (K + 2 * P), Item.Mesh (K + 2 * P + 1)));
            begin
               X0 := Long_Float'Min (X0, D.X);
               Y0 := Long_Float'Min (Y0, D.Y);
               X1 := Long_Float'Max (X1, D.X);
               Y1 := Long_Float'Max (Y1, D.Y);
            end;
         end loop;
         K := K + Stride;
      end loop;
   end Bounds;

   procedure Rasterize
     (Item      : Shading;
      Store     : Functions.Store;
      M         : Geometry.Matrix;
      X0, Y0    : Integer;
      Columns   : Positive;
      Rows      : Positive;
      Grid      : Positive;
      Flatness  : Long_Float;
      Max_Depth : Natural;
      Pieces    : in out Long_Long_Integer;
      Op        : in out Budgets.Operation;
      Result    : out Status;
      View      : CS.Plates.Plate_View := CS.Plates.No_Plates) is separate;

end Pdflib.Internal.Shadings;
