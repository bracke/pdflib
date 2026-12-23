with Pdflib.Display_Commands;
with Pdflib.Geometry;
with Pdflib.Internal.Colour_Spaces;
with Pdflib.Internal.Functions;
with Pdflib.Internal.ICC;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;

--  @summary
--  Axial (type 2) and radial (type 3) shadings.
--
--  @description
--  Parse validates ShadingType, ColorSpace (any supported space except
--  Pattern and Indexed), Coords, Domain, Extend, Function (one function of
--  one input with as many outputs as the space has components, or an array of
--  that many one-output functions), BBox and Background. Function-based
--  (type 1) and mesh shadings (types 4 .. 7) are Unsupported_Feature.
--
--  Colour_At evaluates the shading at a point of shading space. Axial: the
--  parameter is the projection on the axis, clamped by Extend. Radial: the
--  largest s with |P - C(s)| = r(s) and r(s) >= 0, where C and r interpolate
--  the two circles and s is limited to [0, 1] unless extended; a point no
--  circle covers is not painted.
package Pdflib.Internal.Shadings is

   package DC renames Pdflib.Display_Commands;

   type Shading_Kind is (Axial, Radial);

   type Coordinate_Array is array (1 .. 6) of Long_Float;
   type Function_List is array (1 .. Functions.Max_Outputs) of Functions.Function_Id;

   type Shading is record
      Kind           : Shading_Kind := Axial;
      Coords         : Coordinate_Array := [others => 0.0];
      T0, T1         : Long_Float := 0.0;
      Extend_Start   : Boolean := False;
      Extend_End     : Boolean := False;
      Function_Count : Positive := 1;   --  1: one function with N outputs; N: N one-output functions
      Funcs          : Function_List := [others => Functions.No_Function];
      Space          : Colour_Spaces.Space;
      Has_BBox       : Boolean := False;
      BBox           : Geometry.Rectangle;
      Has_Background : Boolean := False;
      Background     : DC.Colour := DC.Black;
   end record;

   --  Parses a shading dictionary (or the dictionary of a shading stream).
   --  @param Walk Traversal.
   --  @param Value The shading object.
   --  @param Resources Resources for named colour spaces.
   --  @param Store Function store receiving its functions.
   --  @param Item The shading.
   --  @param Result Success, Invalid_Document, Unsupported_Feature or a limit.
   procedure Parse
     (Walk      : in out Resolver.Traversal;
      Value     : Objects.Object;
      Resources : Objects.Object;
      Store     : in out Functions.Store;
      Item      : out Shading;
      Result    : out Status;
      Intent    : ICC.Intent := ICC.Relative_Colorimetric);

   --  The colour at Point (shading space); Defined is False where the
   --  shading paints nothing.
   procedure Colour_At
     (Item    : Shading;
      Store   : Functions.Store;
      Point   : Geometry.Point;
      Colour  : out DC.Colour;
      Defined : out Boolean);

end Pdflib.Internal.Shadings;
