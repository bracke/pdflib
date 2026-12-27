with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Pdflib.Geometry;
with Pdflib.Internal.Objects;

--  @summary
--  What a page compile shows where, for redaction (SPECIFICATION D55).
--
--  @description
--  A page compiled with a log records, for every glyph, image and hidden
--  object of its content and of the forms it runs, the operator that showed
--  it: the stream, by form object number (0 for the page's own content), and
--  the operator's bytes in that stream's decoded data, operands included.
--  Glyphs inside Type3 glyph procedures and pattern cells are not recorded.
--  The decoded data of every stream run is kept, so a redaction can rewrite
--  exactly those operators.
package Pdflib.Internal.Redaction_Log is

   --  What a hit is.
   --  @value Glyph One glyph of a text-showing operator.
   --  @value Image An image XObject painted by Do.
   --  @value Inline_Image An image between BI and EI.
   --  @value Form A form XObject run by Do; its own content is logged under its number.
   --  @value Marked_Text A BDC (Element 1) or DP (Element 0) whose inline properties carry
   --  ActualText, Alt or E, text that a redacted page must not keep.
   --  @value Hidden_Object An XObject that optional content hides, so nothing of it was seen.
   type Hit_Kind is (Glyph, Image, Inline_Image, Form, Marked_Text, Hidden_Object);

   --  One thing a page shows, and the operator that shows it.
   --  @field Kind What it is.
   --  @field Stream The stream holding the operator: 0 for the page content, else the form's object number.
   --  @field Op_First The offset in the stream's decoded data of the operator's first operand, or of
   --  the operator itself when it has none.
   --  @field Op_Last The offset just past the operator; for an inline image, just past EI.
   --  @field Operator The operator's spelling (Tj, TJ, ', ", Do or BI).
   --  @field Element For a glyph, the position of its string among the operator's operands (1 for Tj,
   --  ' and "; the array element for TJ).
   --  @field Code_First For a glyph, the position of its first code byte in that string, from 1.
   --  @field Code_Length For a glyph, its code bytes.
   --  @field Displacement For a glyph, how far it moves the text position along the writing
   --  direction, in unscaled text space: the advance times the font size, plus character and word spacing.
   --  @field Size For a glyph, the font size.
   --  @field Box Its extent in canonical page space.
   --  @field Placement For an image, the matrix from its unit square to canonical page space.
   --  @field Name For an image, a form or a hidden object, its XObject resource name.
   --  @field Ref For an image or a form, its object.
   type Hit is record
      Kind         : Hit_Kind := Glyph;
      Stream       : Natural := 0;
      Op_First     : Natural := 0;
      Op_Last      : Natural := 0;
      Operator     : Ada.Strings.Unbounded.Unbounded_String;
      Element      : Natural := 0;
      Code_First   : Natural := 0;
      Code_Length  : Natural := 0;
      Displacement : Long_Float := 0.0;
      Size         : Long_Float := 0.0;
      Box          : Geometry.Rectangle := ((0.0, 0.0), (0.0, 0.0));
      Placement    : Geometry.Matrix := Geometry.Identity;
      Name         : Ada.Strings.Unbounded.Unbounded_String;
      Ref          : Objects.Reference := (0, 0);
   end record;

   package Hit_Vectors is new Ada.Containers.Vectors (Positive, Hit);

   package Data_Maps is new Ada.Containers.Indefinite_Ordered_Maps (Natural, Byte_Array);

   package Form_Maps is new Ada.Containers.Ordered_Maps (Natural, Objects.Reference, "=" => Objects."=");

   --  What one page compile recorded.
   --  @field Hits Everything shown, in content order.
   --  @field Data The decoded data of each stream run, by stream.
   --  @field Forms The object of each form run, by its number.
   type Log is record
      Hits       : Hit_Vectors.Vector;
      Data       : Data_Maps.Map;
      Forms      : Form_Maps.Map;
   end record;

   type Log_Access is access all Log;

   --  The bounding box of the unit square, or of Corners, through Matrix.
   --  @param Matrix The placement.
   --  @param X0 Left edge before placement.
   --  @param Y0 Bottom edge before placement.
   --  @param X1 Right edge before placement.
   --  @param Y1 Top edge before placement.
   --  @return The box the placed rectangle covers.
   function Placed_Box
     (Matrix : Geometry.Matrix; X0 : Long_Float := 0.0; Y0 : Long_Float := 0.0; X1 : Long_Float := 1.0;
      Y1 : Long_Float := 1.0) return Geometry.Rectangle;

end Pdflib.Internal.Redaction_Log;
