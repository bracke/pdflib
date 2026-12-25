with Pdflib.Geometry;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Display_Data;
with Pdflib.Internal.Optional_Content_States;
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
--  constant alpha times the soft mask, and the blend mode mixes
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
--  done by the compiler). The initial clip is the page rectangle. The
--  non-separable blend modes work on the straight RGB colour as a whole.
--  Transfer functions are recorded per pixel while painting and applied
--  by the caller once compositing (and output conversion) is complete.
package Pdflib.Internal.Render_Engine is

   type Float_Array is array (Natural range <>) of Float;
   type Float_Access is access Float_Array;

   procedure Free (Item : in out Float_Access);

   --  Premultiplied colour.
   type Colour is record
      R, G, B, A : Float := 0.0;
   end record;

   --  Per pixel: the transfer function set (Display_Data.Transfers, from 1)
   --  that applies there, 0 for the identity (ISO 32000-2 11.7.5.2).
   type Transfer_Map is array (Natural range <>) of Natural;
   type Transfer_Map_Access is access Transfer_Map;

   procedure Free (Item : in out Transfer_Map_Access);

   --  Passes of the overprint simulation: three plates each (Display_Data.Plate).
   Max_Passes : constant := (Display_Data.Plate_Count + 2) / 3;

   --  Renders Data into Pixels (pre-filled by the caller with Background is
   --  not required: Execute fills it).
   --  @param Data The snapshot.
   --  @param Device Canonical-to-device transform.
   --  @param Area The device region rendered.
   --  @param Grid Samples per pixel axis.
   --  @param Background Initial premultiplied pixel value.
   --  @param Pixels 4 * Width * Height values.
   --  @param Transfers null, or Width * Height entries (or more) that receive
   --  for every pixel the transfer set of the topmost elementary object
   --  painted there if it is fully opaque (alpha 1, Normal, no soft mask, no
   --  image SMask, in groups that are so too), else 0.
   --  @param Conditions The conditions of usage-dependent optional content that
   --  hold (Optional_Content_States.Evaluate): a painting command whose
   --  Visibility does not hold is skipped.
   --  @param Op Accounting, cancellation and diagnostics.
   --  @param Result Success, Cancelled, Resource_Limit_Exceeded or Invalid_Argument.
   --  @param Pass 0 renders RGB; 1 .. Max_Passes render the plates 3 * Pass - 2 ..
   --  3 * Pass of the overprint simulation (Display_Data.Plate) as additive
   --  values in place of red, green and blue (Execute_Plates).
   --  @param Overprint On the plates: whether paints keep the plates their
   --  inks keep (overprint); False knocks every plate out.
   procedure Execute
     (Data       : Display_Data.Snapshot;
      Device     : Geometry.Matrix;
      Area       : Scan.Region;
      Grid       : Scan.Grid_Size;
      Background : Colour;
      Pixels     : in out Float_Array;
      Transfers  : Transfer_Map_Access;
      Conditions : Optional_Content_States.Flags_Access;
      Op         : in out Budgets.Operation;
      Result     : out Status;
      Pass       : Natural := 0;
      Overprint  : Boolean := True)
   with Pre => Pass <= Max_Passes;

   --  Renders Data as Execute does, but composited on ink plates: the
   --  process colorants and the spot plates of its store (SPECIFICATION
   --  D33; for a DeviceCMYK page group, D37), with the overprint parameters
   --  of its inks when Overprint, three plates per
   --  pass in accounted buffers; the plates are then shown in sRGB: the
   --  process plates through the store's DeviceCMYK profile (or naively),
   --  multiplied in linear light with the appearance of every spot plate
   --  and of the background (ISO 32000-2 10.8.3). Approximate_Colour is
   --  flagged. Parameters as Execute; Transfers is recorded by the first
   --  pass (shape is the same on every pass) and applied by the caller to
   --  the RGB result, as on the RGB path.
   --  @param Data The snapshot.
   --  @param Device Canonical-to-device transform.
   --  @param Area The device region rendered.
   --  @param Grid Samples per pixel axis.
   --  @param Background Initial premultiplied pixel value.
   --  @param Pixels 4 * Width * Height values.
   --  @param Transfers As for Execute.
   --  @param Conditions As for Execute.
   --  @param Op Accounting, cancellation and diagnostics.
   --  @param Result Success, Cancelled, Resource_Limit_Exceeded or Invalid_Argument.
   --  @param Overprint Whether inks keep plates (the overprint simulation).
   procedure Execute_Plates
     (Data       : Display_Data.Snapshot;
      Device     : Geometry.Matrix;
      Area       : Scan.Region;
      Grid       : Scan.Grid_Size;
      Background : Colour;
      Pixels     : in out Float_Array;
      Transfers  : Transfer_Map_Access;
      Conditions : Optional_Content_States.Flags_Access;
      Op         : in out Budgets.Operation;
      Result     : out Status;
      Overprint  : Boolean := True);

   --  Applies the transfer sets of Transfers to the straight colour of
   --  premultiplied Pixels (the pixel K of Transfers'First + K at Pixels'First + 4 K).
   procedure Apply_Transfers (Data : Display_Data.Snapshot; Transfers : Transfer_Map; Pixels : in out Float_Array)
   with Pre => Pixels'Length <= 4 * Transfers'Length;

end Pdflib.Internal.Render_Engine;
