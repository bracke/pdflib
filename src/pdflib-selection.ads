--  @summary
--  Hit-testing and contiguous selection over extracted text.
--
--  @description
--  Selection works on an Extracted_Text (Pdflib.Text), so it shares its
--  order, inclusion and canonical coordinates: extract a page once, then
--  hit-test and select as often as needed. Rectangular selection is
--  Text.Extract_Region.
--
--  Hit_Test finds the cluster nearest a canonical point: distance 0 inside
--  its oriented quad, else the distance to the quad's nearest edge; ties go
--  to the cluster earlier in the text. The side of the hit is the half of
--  the glyph's quad measured along its advance (Leading is the half where
--  its text begins: the advance's start, or its end for a right-to-left
--  glyph; in vertical text the upper half). Its Position
--  is a caret position: the character index before which a caret stands
--  (1 .. Length + 1).
--
--  A contiguous range runs between two caret positions in text order, so a
--  selection dragged from one column into the next takes the rest of the
--  first column and the start of the next as reading order has them; in
--  right-to-left and vertical text it follows the text, not the page's x
--  axis. A range is widened to whole cluster groups: a ligature or an
--  ActualText span is selected entirely or not at all.

with Pdflib.Geometry;
with Pdflib.Text;

package Pdflib.Selection is

   --  Which half of a glyph a point falls on, in text order.
   --  @enum Leading The half where the glyph's text begins.
   --  @enum Trailing The half where it ends.
   type Edge is (Leading, Trailing);

   --  The result of a hit test.
   --  @field Found Whether a cluster lies within the distance asked.
   --  @field Cluster The cluster's index in the extracted text.
   --  @field Distance Distance from the point to its quad (0 inside).
   --  @field Inside Whether the point is inside the quad.
   --  @field Side The half of the glyph it falls on.
   --  @field Position The caret position: before the cluster's text when
   --  Leading, after it when Trailing.
   type Hit is record
      Found    : Boolean := False;
      Cluster  : Natural := 0;
      Distance : Long_Float := 0.0;
      Inside   : Boolean := False;
      Side     : Edge := Leading;
      Position : Positive := 1;
   end record;

   --  Finds the cluster nearest a point, as described above.
   --  @param Item Extracted text.
   --  @param Point A canonical point.
   --  @param Max_Distance The farthest cluster accepted, in canonical units (points).
   --  @return The nearest cluster's hit, or Found = False.
   function Hit_Test (Item : Text.Extracted_Text; Point : Geometry.Point; Max_Distance : Long_Float := Long_Float'Last)
                      return Hit
   with Pre => Geometry.Is_Finite (Point.X) and then Geometry.Is_Finite (Point.Y);

   --  Oriented quads of clusters, in canonical page coordinates.
   type Quad_List is array (Positive range <>) of Text.Quad;
   --  Cluster indices into an extracted text (1-based).
   type Cluster_List is array (Positive range <>) of Positive;

   --  The characters of a range, after widening to whole groups.
   --  @param Item Extracted text.
   --  @param From A caret position, 1 .. Length + 1.
   --  @param To Another caret position (either order).
   --  @param First First character of the widened range.
   --  @param Last Last character; below First when the range is empty.
   procedure Bounds (Item : Text.Extracted_Text; From, To : Positive; First : out Positive; Last : out Natural)
   with Pre => From <= Text.Length (Item) + 1 and then To <= Text.Length (Item) + 1;

   --  The text of a contiguous range.
   --  @param Item Extracted text.
   --  @param From A caret position.
   --  @param To Another caret position.
   --  @return The widened range's text.
   function Range_Text (Item : Text.Extracted_Text; From, To : Positive) return Wide_Wide_String
   with Pre => From <= Text.Length (Item) + 1 and then To <= Text.Length (Item) + 1;

   --  The clusters of a contiguous range.
   --  @param Item Extracted text.
   --  @param From A caret position.
   --  @param To Another caret position.
   --  @return The clusters whose text lies in the widened range, in text order.
   function Range_Clusters (Item : Text.Extracted_Text; From, To : Positive) return Cluster_List
   with Pre => From <= Text.Length (Item) + 1 and then To <= Text.Length (Item) + 1;

   --  The quads of a contiguous range, for highlighting it.
   --  @param Item Extracted text.
   --  @param From A caret position.
   --  @param To Another caret position.
   --  @return The canonical quads of Range_Clusters.
   function Range_Quads (Item : Text.Extracted_Text; From, To : Positive) return Quad_List
   with Pre => From <= Text.Length (Item) + 1 and then To <= Text.Length (Item) + 1;

end Pdflib.Selection;
