with Ada.Containers.Vectors;
with Pdflib.Display_Commands;
with Pdflib.Geometry;
with Pdflib.Internal.Display_Data;

--  @summary
--  Path flattening, dashing and stroking into polygon sets.
--
--  @description
--  Curves are flattened adaptively by midpoint subdivision. Flatness is
--  measured after the user-to-device transform, so the device error is at
--  most Tolerance pixels whatever the transform. Subdivision is bounded by
--  a depth limit and a segment budget; running out is an error, never an
--  early, coarse approximation. A curve piece whose device control hull lies
--  outside the cull box is replaced by its chord: for points inside the box
--  this changes neither winding numbers nor stroke coverage, and pieces that
--  touch the box are subdivided exactly as without culling, which keeps
--  tiles identical to a whole render.
--
--  Strokes are built as a union of convex pieces (segment bodies, joins,
--  caps), each normalized to one orientation in device space, so filling
--  them with the nonzero rule paints overlapping pieces once. The stroke
--  geometry is constructed in user space and transformed, so nonuniform
--  transforms produce correctly distorted pens; a zero width is a one-pixel
--  device-space hairline.
package Pdflib.Internal.Paths is

   package DC renames Pdflib.Display_Commands;

   package Point_Vectors is new Ada.Containers.Vectors (Positive, Geometry.Point, Geometry."=");

   --  A polyline or polygon: Count points starting at First. Closed
   --  polylines end with an explicit closing segment back to the start.
   type Contour is record
      First  : Positive := 1;
      Count  : Natural := 0;
      Closed : Boolean := False;
   end record;

   package Contour_Vectors is new Ada.Containers.Vectors (Positive, Contour);

   type Polygon_Set is record
      Points   : Point_Vectors.Vector;
      Contours : Contour_Vectors.Vector;
   end record;

   procedure Clear (Item : in out Polygon_Set);

   --  Device-space rectangle, X0 <= X1 and Y0 <= Y1.
   type Box is record
      X0, Y0, X1, Y1 : Long_Float := 0.0;
   end record;

   --  Flattens Count segments starting at First of Data.Segments into
   --  user-space polylines (one contour per subpath; Close_Path sets Closed).
   --  A subpath consisting of a lone Move_To yields a one-point open contour.
   --  @param Data The snapshot holding the segments.
   --  @param Path The command's path range.
   --  @param Measure User-to-device transform for flatness and culling.
   --  @param Tolerance Maximum device distance, pixels.
   --  @param Max_Depth Subdivision depth limit per curve.
   --  @param Cull Whether to replace curve pieces outside Bounds by chords.
   --  @param Bounds Device cull box.
   --  @param Output Receives the polylines (appended).
   --  @param Budget Remaining line segments; decremented.
   --  @param Result Success or Resource_Limit_Exceeded.
   procedure Flatten
     (Data      : Display_Data.Snapshot;
      Path      : DC.Item_Range;
      Measure   : Geometry.Matrix;
      Tolerance : Long_Float;
      Max_Depth : Natural;
      Cull      : Boolean;
      Bounds    : Box;
      Output    : in out Polygon_Set;
      Budget    : in out Natural;
      Result    : out Status);

   --  Transforms every point of Item in place.
   procedure Transform (Item : in out Polygon_Set; By : Geometry.Matrix);

   type Length_List is array (Positive range <>) of Long_Float;

   --  Strokes user-space polylines into device-space closed polygons.
   --  @param Lines Polylines from Flatten.
   --  @param Style Width, caps, join, miter limit and dash phase.
   --  @param Dashes The dash lengths (empty for solid).
   --  @param Measure User-to-device transform.
   --  @param Tolerance Maximum device error of round joins and caps.
   --  @param Output Receives the polygons (appended).
   --  @param Budget Remaining polygon edges; decremented.
   --  @param Result Success or Resource_Limit_Exceeded.
   procedure Stroke
     (Lines     : Polygon_Set;
      Style     : DC.Stroke_Style;
      Dashes    : Length_List;
      Measure   : Geometry.Matrix;
      Tolerance : Long_Float;
      Output    : in out Polygon_Set;
      Budget    : in out Natural;
      Result    : out Status);

   --  Largest singular value of the linear part of Item.
   function Maximum_Scale (Item : Geometry.Matrix) return Long_Float;

end Pdflib.Internal.Paths;
