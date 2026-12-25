with Pdflib.Annotation_Copies;
with Pdflib.Geometry;

--  Appearance content for the ink, rectangle, ellipse and free text annotations
--  that Annotation_Copies adds (SPECIFICATION D44), drawn in canonical page space.
package Pdflib.Internal.Drawings is

   subtype Drawn_Kind is Annotation_Copies.Markup_Kind range Annotation_Copies.Ink .. Annotation_Copies.Free_Text;

   --  The annotation subtype name.
   --  @param Kind A drawn kind.
   --  @return Ink, Square, Circle or FreeText.
   function Subtype_Name (Kind : Drawn_Kind) return String;

   --  The drawing's extent in canonical page space: the box, or the strokes'
   --  bounds widened by half the line width and a point.
   --  @param Item A valid drawn markup.
   --  @return The extent.
   function Bounds (Item : Annotation_Copies.Markup) return Geometry.Rectangle
   with Pre => Item.Kind in Drawn_Kind;

   --  A free text's default appearance string: Helvetica at its size in its colour.
   --  @param Item A free text markup.
   --  @return The string.
   function DA (Item : Annotation_Copies.Markup) return String;

   --  The appearance content stream, in canonical page space.
   --  @param Item A valid drawn markup.
   --  @param Box Its Bounds.
   --  @return The content; a free text character WinAnsiEncoding cannot hold is shown as '?'.
   function Content (Item : Annotation_Copies.Markup; Box : Geometry.Rectangle) return String
   with Pre => Item.Kind in Drawn_Kind;

end Pdflib.Internal.Drawings;
