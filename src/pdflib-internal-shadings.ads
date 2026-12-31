with Ada.Containers.Vectors;
with Interfaces;
with Pdflib.Display_Commands;
with Pdflib.Geometry;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Colour_Spaces.Plates;
with Pdflib.Internal.Functions;
with Pdflib.Internal.ICC;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;

--  @summary
--  Shadings of all seven types (ISO 32000-2 8.7.4.5).
--
--  @description
--  Parse validates ShadingType, ColorSpace (any supported space except
--  Pattern; Indexed only for a mesh without Function), BBox, Background and
--  the entries of each type:
--  type 1 Domain (default [0 1 0 1]), Matrix and a Function of two inputs;
--  types 2 and 3 Coords, Domain, Extend and a Function of one input;
--  types 4 .. 7 (a stream) BitsPerCoordinate (1, 2, 4, 8, 12, 16, 24, 32),
--  BitsPerComponent (1, 2, 4, 8, 12, 16), BitsPerFlag (2, 4, 8; types 4, 6
--  and 7), VerticesPerRow (type 5, at least 2), Decode and an optional
--  Function of one input. A Function is one function with as many outputs as
--  the space has components, or an array of that many one-output functions.
--
--  Mesh data is read bit-packed, high-order bits first; each vertex (types 4
--  and 5) and each patch (types 6 and 7) starts at a byte boundary, as
--  Poppler reads it (SPECIFICATION D29). The decoded triangles and patches
--  are kept with the shading in Mesh: a free-form triangle (type 4, edge
--  flags 0, 1 and 2) or a lattice cell half (type 5) as three vertices; a
--  patch as the sixteen points of a tensor-product patch (a Coons patch,
--  type 6, gets its interior points from ISO 32000-2's formula; flags 1 .. 3
--  share the edge named by the flag with the previous patch) and its four
--  corner colours. Indexed vertex colours are looked up when read, so a mesh
--  always stores values of the base space (or the parametric t when a
--  Function is present).
--
--  Damaged mesh data (truncated, an incomplete triangle or lattice row, an
--  invalid flag, the first vertex or patch not starting fresh) is
--  Invalid_Document, unless Keep_Partial is set (a Best_Effort build): the
--  complete pieces before the damage are kept, Pattern_Invalid is noted as a
--  warning and Partial is True.
--
--  Colour_At evaluates types 1 .. 3 at a point of shading space. Function
--  based: the point mapped by the inverse of Matrix, nothing outside Domain.
--  Axial: the parameter is the projection on the axis, clamped by Extend.
--  Radial: the largest s with |P - C(s)| = r(s) and r(s) >= 0, where C and r
--  interpolate the two circles and s is limited to [0, 1] unless extended; a
--  point no circle covers is not painted.
--
--  Rasterize paints a mesh in device space: triangles in stream order, later
--  ones over earlier ones, colours (or t, then the Function) interpolated
--  barycentrically at pixel centres, and the samples of the antialiasing grid
--  each triangle covers reported per pixel; a patch is drawn as a uniform
--  grid of cells in (u, v), its grid points evaluated once and shared, so the
--  cells tile it without T-junctions (folds included), painted in order of v,
--  then u (where a patch folds, larger v, then larger u, is on top), with
--  counts that keep the surface within Flatness device pixels of the
--  triangles and the colour within 1/255 of each component's Decode range
--  of its bilinear interpolation (cells at most a pixel long), each triangle
--  or grid cell counted against Shading_Pieces.
package Pdflib.Internal.Shadings is

   package DC renames Pdflib.Display_Commands;

   --  Function_Based is type 1, Triangles types 4 and 5, Patches types 6 and 7.
   type Shading_Kind is (Function_Based, Axial, Radial, Triangles, Patches);

   package Float_Vectors is new Ada.Containers.Vectors (Positive, Long_Float);

   --  Values per mesh vertex beyond its coordinates: at most one per component.
   Max_Values : constant := Colour_Spaces.Max_Components;
   type Tolerance_Array is array (1 .. Max_Values) of Long_Float;

   type Coordinate_Array is array (1 .. 6) of Long_Float;
   type Function_List is array (1 .. Functions.Max_Outputs) of Functions.Function_Id;

   --  A parsed shading.
   --  Coords: Coords of types 2 and 3, Domain (x0 x1 y0 y1) of type 1.
   --  Inverse: shading space to the Domain space of type 1.
   --  Parametric: a mesh with a Function (its vertices carry t).
   --  Values: values per mesh vertex (1 when Parametric).
   --  Tolerance: the colour error allowed per value when subdividing patches.
   --  Mesh: Triangles: 3 * (2 + Values) per triangle (x, y, values per vertex);
   --  Patches: 32 + 4 * Values per patch (points p(i, j) at 2 * (4 * i + j)
   --  + 1, then the values of corners (0, 0), (0, 3), (3, 0), (3, 3)).
   type Shading is record
      Kind           : Shading_Kind := Axial;
      Coords         : Coordinate_Array := [others => 0.0];
      Inverse        : Geometry.Matrix := Geometry.Identity;
      Parametric     : Boolean := False;
      Values         : Positive := 1;
      Tolerance      : Tolerance_Array := [others => 0.0];
      Mesh           : Float_Vectors.Vector;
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
      Background_Values : Colour_Spaces.Value_Array := [others => 0.0];   --  its values in Space (base of Indexed)
   end record;

   --  Floats in a mesh triangle and in a mesh patch of Item.
   function Triangle_Stride (Item : Shading) return Positive is (3 * (2 + Item.Values));
   function Patch_Stride (Item : Shading) return Positive is (32 + 4 * Item.Values);

   --  Whether Item is painted by Rasterize rather than Colour_At.
   function Is_Mesh (Item : Shading) return Boolean is (Item.Kind in Triangles | Patches);

   --  The work of one colour of Item beyond that of table functions
   --  (Functions.Extra_Cost of its functions and of its space's tint transform).
   --  @param Item The shading.
   --  @param Store Its functions.
   --  @return The work units to charge for each colour.
   function Extra_Cost (Item : Shading; Store : Functions.Store) return Byte_Count;

   --  Bytes the mesh data of Item holds (for accounting).
   function Mesh_Bytes (Item : Shading) return Byte_Count is (Byte_Count (Item.Mesh.Length) * 8);

   --  Parses a shading dictionary (or the dictionary of a shading stream).
   --  @param Walk Traversal.
   --  @param Value The shading object.
   --  @param Resources Resources for named colour spaces.
   --  @param Store Function store receiving its functions.
   --  @param Item The shading.
   --  @param Partial Whether damaged mesh data was cut (Keep_Partial only).
   --  @param Result Success, Invalid_Document, Unsupported_Feature or a limit.
   --  @param Intent Rendering intent its colours are converted under.
   --  @param Keep_Partial Whether damaged mesh data keeps its complete pieces.
   procedure Parse
     (Walk         : in out Resolver.Traversal;
      Value        : Objects.Object;
      Resources    : Objects.Object;
      Store        : in out Functions.Store;
      Item         : out Shading;
      Partial      : out Boolean;
      Result       : out Status;
      Intent       : ICC.Intent := ICC.Relative_Colorimetric;
      Keep_Partial : Boolean := False);

   --  The colour at Point (shading space) of a shading of type 1 .. 3;
   --  Defined is False where the shading paints nothing. With Clamp, a
   --  type 1 point outside the Domain takes the colour of the nearest
   --  Domain point (its coordinates clamped to the Domain) instead. With a
   --  View other than No_Plates, Colour is the values as the plates of View
   --  (Colour_Spaces.Plates.Plate_Colour) instead of the converted colour.
   procedure Colour_At
     (Item    : Shading;
      Store   : Functions.Store;
      Point   : Geometry.Point;
      Colour  : out DC.Colour;
      Defined : out Boolean;
      Clamp   : Boolean := False;
      View    : Colour_Spaces.Plates.Plate_View := Colour_Spaces.Plates.No_Plates)
   with Pre => not Is_Mesh (Item);

   --  The colour of values Values of Item's space (the parametric t of a mesh
   --  with a Function already evaluated): converted, or as the plates of View.
   --  @param Item The shading.
   --  @param Store Its functions.
   --  @param Values The colour values.
   --  @param View No_Plates, or the plates wanted.
   --  @return The colour.
   function Convert
     (Item : Shading; Store : Functions.Store; Values : Colour_Spaces.Value_Array;
      View : Colour_Spaces.Plates.Plate_View) return DC.Colour;

   --  Device bounds of every mesh point of Item under M (the control points
   --  of a patch bound it); X0 > X1 when the mesh is empty.
   procedure Bounds (Item : Shading; M : Geometry.Matrix; X0, Y0, X1, Y1 : out Long_Float)
   with Pre => Is_Mesh (Item);

   --  Paints a mesh shading into a block of device pixels.
   --  For each triangle in painting order and each pixel (Column, Row of the
   --  block) it touches: Cover receives the samples of the Grid x Grid
   --  lattice of Scan (global positions) the triangle covers inside BBox,
   --  edges included (crossings of each sample row computed from the edge's
   --  end points in a fixed order, the same for both triangles sharing the
   --  edge), unless the pixel's samples are all covered already
   --  (Covered) and its centre painted (Centre_Painted); then Paint receives
   --  the colour at the centre (X0 + Column + 0.5, Y0 + Row + 0.5) with
   --  Centre True when the triangle covers the centre, or, when it covers
   --  only samples and no centre colour is painted yet, the colour at the
   --  centre with the barycentric weights clamped to the triangle and
   --  Centre False. A pixel may be painted more than once.
   --  @param Item A mesh shading.
   --  @param Store Its functions.
   --  @param M Shading space to device space.
   --  @param X0 Device column of the block's first column.
   --  @param Y0 Device row of the block's first row.
   --  @param Columns Columns of the block.
   --  @param Rows Rows of the block.
   --  @param Grid Samples per pixel axis (as Scan.Grid_Size).
   --  @param Flatness Geometric tolerance of patch pieces, device pixels.
   --  @param Max_Depth A patch has at most 2 ** Max_Depth cells along each parameter.
   --  @param Pieces Triangles and patch cells of the render so far.
   --  @param Op Accounting: Shading_Pieces bounds Pieces; work is charged.
   --  @param Result Success, Resource_Limit_Exceeded or Cancelled.
   --  @param View No_Plates, or the plates Paint receives the colours as (as for Colour_At).
   generic
      with function Covered (Column, Row : Natural) return Interfaces.Unsigned_64;
      with function Centre_Painted (Column, Row : Natural) return Boolean;
      with procedure Cover (Column, Row : Natural; Samples : Interfaces.Unsigned_64);
      with procedure Paint (Column, Row : Natural; Colour : DC.Colour; Centre : Boolean);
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
      View      : Colour_Spaces.Plates.Plate_View := Colour_Spaces.Plates.No_Plates)
   with Pre => Is_Mesh (Item) and then Grid <= 8;

end Pdflib.Internal.Shadings;
