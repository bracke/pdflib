with Pdflib.Geometry;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Display_Data;
with Pdflib.Internal.Scan;

--  @summary
--  Executes a display-list snapshot onto a floating-point region.
--
--  @description
--  Pixels hold premultiplied RGBA in [0, 1], four Float values per pixel in
--  row-major order. Painting composites with the ISO 32000-2 general
--  formula: shape is the fraction of the pixel's samples inside both the
--  painted shape and the current clip (so successive clips intersect per
--  sample and partial coverage is never applied twice), opacity is the
--  constant alpha times the soft mask, and the separable blend mode mixes
--  source and backdrop colour in straight RGB. Transparency groups are
--  layers: isolated groups start transparent, non-isolated groups start
--  from the backdrop, which is removed again when the group is composited;
--  knockout groups composite each object against the group's initial
--  backdrop. Soft masks are rendered lazily, once per mask and transform,
--  into an isolated layer. Shadings are evaluated at pixel centres (mesh
--  shadings are drawn into a colour buffer first, later pieces over earlier
--  ones, counted against Shading_Pieces); tiling
--  pattern cells are replayed for every cell touching the painted area,
--  counted against Pattern_Tiles. Colours arrive in RGB (conversion is
--  done by the compiler). The initial clip is the page rectangle.
package Pdflib.Internal.Render_Engine is

   type Float_Array is array (Natural range <>) of Float;
   type Float_Access is access Float_Array;

   procedure Free (Item : in out Float_Access);

   --  Premultiplied colour.
   type Colour is record
      R, G, B, A : Float := 0.0;
   end record;

   --  Renders Data into Pixels (pre-filled by the caller with Background is
   --  not required: Execute fills it).
   --  @param Data The snapshot.
   --  @param Device Canonical-to-device transform.
   --  @param Area The device region rendered.
   --  @param Grid Samples per pixel axis.
   --  @param Background Initial premultiplied pixel value.
   --  @param Pixels 4 * Width * Height values.
   --  @param Op Accounting, cancellation and diagnostics.
   --  @param Result Success, Cancelled, Resource_Limit_Exceeded or Invalid_Argument.
   procedure Execute
     (Data       : Display_Data.Snapshot;
      Device     : Geometry.Matrix;
      Area       : Scan.Region;
      Grid       : Scan.Grid_Size;
      Background : Colour;
      Pixels     : in out Float_Array;
      Op         : in out Budgets.Operation;
      Result     : out Status);

end Pdflib.Internal.Render_Engine;
