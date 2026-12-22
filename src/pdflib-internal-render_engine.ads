with Pdflib.Geometry;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Display_Data;
with Pdflib.Internal.Scan;

--  @summary
--  Executes a display-list snapshot onto a floating-point region.
--
--  @description
--  Pixels hold premultiplied RGBA in [0, 1], four Float values per pixel in
--  row-major order. Painting is source-over with coverage times constant
--  alpha; coverage is the fraction of the pixel's samples inside both the
--  painted shape and the current clip, so successive clips intersect per
--  sample and partial coverage is never applied twice. The initial clip is
--  the page rectangle. Device colours convert to RGB: gray is neutral, CMYK
--  uses the documented naive conversion R = (1 - C)(1 - K) and flags
--  Approximate_Colour.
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
