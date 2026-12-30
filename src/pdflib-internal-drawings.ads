with Pdflib.Internal.Embedded_Fonts;
with Pdflib.Annotation_Copies;
with Pdflib.Geometry;

--  Appearance content for the ink, rectangle, ellipse, free text, line, polygon and stamp annotations
--  that Annotation_Copies adds (SPECIFICATION D44), drawn in canonical page space.
package Pdflib.Internal.Drawings is

   subtype Drawn_Kind is Annotation_Copies.Markup_Kind range Annotation_Copies.Ink .. Annotation_Copies.Stamp;

   --  The two outer points of a line's open arrowhead, behind its end.
   type Head is array (1 .. 2) of Geometry.Point;

   --  The arrowhead of a line: sides three line widths and four points long, half a radian from the line.
   --  @param Item A valid line markup.
   --  @return Its outer points.
   function Arrowhead (Item : Annotation_Copies.Markup) return Head;

   --  The annotation subtype name.
   --  @param Kind A drawn kind.
   --  @return Ink, Square, Circle, FreeText, Line, Polygon or Stamp.
   function Subtype_Name (Kind : Drawn_Kind) return String;

   --  The drawing's extent in canonical page space: the box, or the bounds of
   --  the strokes or of the line and its arrowhead, widened by half the line width and a point.
   --  @param Item A valid drawn markup.
   --  @return The extent.
   function Bounds (Item : Annotation_Copies.Markup) return Geometry.Rectangle
   with Pre => Item.Kind in Drawn_Kind;

   --  A free text's default appearance string: Helvetica at its size in its colour.
   --  @param Item A free text markup.
   --  @return The string.
   function DA (Item : Annotation_Copies.Markup) return String;
   --  A stamp's /Name: its Stamp_Name, or else the standard stamp its text names, ignoring case and spaces,
   --  such as Approved or NotApproved; empty for any other text.
   --  @param Item A stamp markup.
   --  @return The name without its slash, or empty.
   function Stamp_Name (Item : Annotation_Copies.Markup) return String;
   --  The standard stamp name Text is, spaces and case ignored, or "".
   --  @param Text The name or text.
   --  @return The name as PDF spells it, or "".
   function Standard_Name (Text : String) return String;

   --  The appearance content stream, in canonical page space.
   --  @param Item A valid drawn markup.
   --  @param Box Its Bounds.
   --  @param Font A loaded face to draw text in instead of Helvetica (D65); null for Helvetica.
   --  @param Display With Font: puts each line in the order it is shown; null to show lines as they are.
   --  @return The content; in Helvetica, a character WinAnsiEncoding cannot hold is shown as '?'.
   function Content
     (Item : Annotation_Copies.Markup; Box : Geometry.Rectangle;
      Font : access constant Embedded_Fonts.Face := null; Display : Embedded_Fonts.Display_Function := null)
      return String
   with Pre => Item.Kind in Drawn_Kind, SPARK_Mode => Off;

end Pdflib.Internal.Drawings;
