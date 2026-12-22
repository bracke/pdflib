with Interfaces;
with Pdflib.Display_Commands;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Paths;

--  @summary
--  Deterministic scan conversion into per-pixel sample masks.
--
--  @description
--  Every pixel carries Grid x Grid sample points at global device positions
--  ((I + 0.5) / Grid, (J + 0.5) / Grid) for integer sample indices I, J. A
--  sample is inside a polygon set when its winding number satisfies the fill
--  rule. Edges are half-open in Y (a sample row at an edge's lower end is
--  included, at its upper end not) and spans are half-open in X, so shared
--  edges never paint a sample twice or drop it. Sample positions depend only
--  on global indices, so any region (a tile) produces exactly the masks of
--  the same pixels in a whole render. A mask bit is J * Grid + I for the
--  sample in column I and row J of its pixel.
package Pdflib.Internal.Scan is

   subtype Grid_Size is Positive range 1 .. 8;

   type Mask_Array is array (Natural range <>) of Interfaces.Unsigned_64;
   type Mask_Access is access Mask_Array;

   procedure Free (Item : in out Mask_Access);

   --  Pixel rectangle in the global device grid.
   type Region is record
      X0, Y0        : Integer := 0;
      Width, Height : Positive := 1;
   end record;

   --  Bounding box of touched pixels, local to the region (inclusive).
   type Pixel_Box is record
      Empty          : Boolean := True;
      X0, Y0, X1, Y1 : Natural := 0;
   end record;

   --  All samples of one pixel set.
   function Full (Grid : Grid_Size) return Interfaces.Unsigned_64;

   --  Number of set bits.
   function Population (Bits : Interfaces.Unsigned_64) return Natural;

   --  Scan converts device-space closed contours into Target (which must
   --  be zero outside Touched on return of the previous use; Touched is
   --  zeroed first and then set to the new bounding box).
   --  @param Polygons Device-space contours, implicitly closed.
   --  @param Rule Nonzero or even-odd.
   --  @param Area The region.
   --  @param Grid Samples per pixel axis.
   --  @param Target Mask storage of Area.Width * Area.Height entries.
   --  @param Touched In: box to clear; out: box of the new coverage.
   --  @param Op Charged per sample row.
   --  @param Result Success, Cancelled or a limit status.
   procedure Fill
     (Polygons : Paths.Polygon_Set;
      Rule     : Pdflib.Display_Commands.Fill_Rule;
      Area     : Region;
      Grid     : Grid_Size;
      Target   : in out Mask_Array;
      Touched  : in out Pixel_Box;
      Op       : in out Budgets.Operation;
      Result   : out Status);

end Pdflib.Internal.Scan;
