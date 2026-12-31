with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Pdflib.Cancellation;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Optional_Content;

package Pdflib.Annotation_Copies is

   --  @summary
   --  Copies of a document with added highlight and note annotations.
   --
   --  @description
   --  Write hands the caller the original bytes of an open document, unchanged,
   --  followed by one incremental update (ISO 32000-1 7.5.6) that adds the given
   --  annotations to their pages (SPECIFICATION D41). The library writes no file:
   --  the caller stores what Emit receives, normally as a new file. The update
   --  keeps the source's cross-reference form, so a file whose newest revision ends
   --  with a cross-reference stream gets one too. In an encrypted document the
   --  strings and streams the update adds are encrypted with the document's own key;
   --  a repaired document's update lists every object as the repair found it,
   --  without /Prev, so the copy opens without repair (SPECIFICATION D52). A page
   --  list rebuilt from loose page objects gets a new page tree node, the catalog
   --  names it and every page is written under it with the attributes it inherited
   --  (SPECIFICATION D53).
   --  The same update can carry new values of form fields (SPECIFICATION D42):
   --  the field's /V, a button widget's /AS, and for text and choice fields a new
   --  appearance in Helvetica. When a value has characters WinAnsiEncoding cannot
   --  show, or a widget is rotated, the appearance is left to the reader through
   --  /NeedAppearances.
   --  Drawings (SPECIFICATION D44) are ink, rectangle, ellipse and free text
   --  annotations whose appearances are drawn in canonical page space through
   --  the form's /Matrix, so they show as placed on rotated pages too.

   --  What an added annotation is.
   --  @enum Highlight A /Highlight markup over the given quads, with an appearance stream.
   --  @enum Note A /Text annotation (a note icon) at the anchor.
   --  @enum Ink An /Ink annotation along the strokes.
   --  @enum Square A /Square annotation: a rectangle drawn just inside Box.
   --  @enum Circle A /Circle annotation: an ellipse drawn just inside Box.
   --  @enum Free_Text A /FreeText annotation: Contents set in Helvetica inside Box.
   --  @enum Line A /Line annotation from Anchor to Line_End, with an open arrowhead at the end when Arrow is set.
   --  @enum Polygon A /Polygon annotation: a closed outline through the corners of the one stroke.
   --  @enum Stamp A /Stamp annotation: Box framed with Contents centred in it.
   type Markup_Kind is (Highlight, Note, Ink, Square, Circle, Free_Text, Line, Polygon, Stamp);

   --  A quadrilateral in canonical page space, in the order of Pdflib.Text.Quad:
   --  (1) origin on the descent line, (2) end on the descent line, (3) end on the
   --  ascent line, (4) origin on the ascent line.
   type Quad is array (1 .. 4) of Geometry.Point;

   --  Quads of one highlight.
   package Quad_Vectors is new Ada.Containers.Vectors (Positive, Quad);

   --  The points of one ink stroke, in canonical page space.
   package Point_Vectors is new Ada.Containers.Vectors (Positive, Geometry.Point, Geometry."=");

   --  The strokes of one ink annotation.
   package Stroke_Vectors is new Ada.Containers.Vectors (Positive, Point_Vectors.Vector, Point_Vectors."=");

   --  A colour in DeviceRGB.
   --  @field Red Red component.
   --  @field Green Green component.
   --  @field Blue Blue component.
   type Colour is record
      Red, Green, Blue : Long_Float range 0.0 .. 1.0 := 1.0;
   end record;

   --  One annotation to add.
   --  @field Kind What the annotation is: a highlight, note, drawing, polygon or stamp.
   --  @field Page 1-based page number.
   --  @field Quads Highlight areas in canonical page space; only for highlights.
   --  @field Anchor Note position, or a line's start, in canonical page space.
   --  @field Strokes Ink strokes, or a polygon's one stroke of 3 or more corners; only for ink and polygons.
   --  @field Box The area of a rectangle, ellipse, free text or stamp, in canonical page space.
   --  @field Line_End A line's end in canonical page space, at least a point from Anchor.
   --  @field Arrow Whether a line ends in an open arrowhead (/LE /OpenArrow).
   --  @field Line_Width Stroke width in points for ink, rectangles, ellipses, lines, polygons and stamp frames.
   --  @field Marker Ink drawn like a highlighter pen: half opaque (/CA 0.5) and, in its appearance,
   --  multiplied over the page so text shows through. Only for ink.
   --  @field Font_Size The free text's size in points.
   --  @field Colour Annotation colour (/C).
   --  @field Contents UTF-8 text (/Contents); empty for none. A stamp shows it, and must have some.
   --  @field Name Unique name (/NM), UTF-8; empty for none.
   --  @field Stamp_Name A stamp's standard name (/Name), such as Approved, for text in another language; empty
   --  takes it from Contents when that is a standard name with spaces and case ignored. One that is not a
   --  standard name is Invalid_Argument.
   --  @field Modified UTC time as 14 digits YYYYMMDDHHmmSS (/M); all spaces for none.
   type Markup is record
      Kind     : Markup_Kind := Note;
      Page     : Positive := 1;
      Quads    : Quad_Vectors.Vector;
      Anchor   : Geometry.Point := (0.0, 0.0);
      Strokes  : Stroke_Vectors.Vector;
      Box      : Geometry.Rectangle;
      Line_End : Geometry.Point := (0.0, 0.0);
      Arrow    : Boolean := False;
      Line_Width : Long_Float := 1.0;
      Marker     : Boolean := False;
      Font_Size  : Long_Float := 12.0;
      Colour   : Annotation_Copies.Colour := (others => <>);
      Contents : Ada.Strings.Unbounded.Unbounded_String;
      Name     : Ada.Strings.Unbounded.Unbounded_String;
      Stamp_Name : Ada.Strings.Unbounded.Unbounded_String;
      Modified : String (1 .. 14) := [others => ' '];
   end record;

   --  Annotations of one call.
   package Markup_Vectors is new Ada.Containers.Vectors (Positive, Markup);

   --  At most this many annotations in one call.
   Max_Markups : constant := 4_096;

   --  Text as it is to be shown, left to right: shaped and reordered (SPECIFICATION D65).
   --  @param Text One line, in reading order.
   --  @return The line in the order it is shown.
   type Display_Function is access function (Text : Wide_Wide_String) return Wide_Wide_String;

   --  The font new free texts, stamps and filled fields are drawn in (SPECIFICATION D65).
   --  @field Font_File A TrueType font file, at most Max_Font_File bytes, embedded in the update and drawn in
   --  instead of Helvetica, so the text may hold any character it has; empty for Helvetica.
   --  @field Display With a font: puts each line of text in the order it is shown, as a caller that knows how
   --  to shape and reorder it does; null to draw lines as they are. Only the drawing is reordered: /Contents
   --  and field values keep the text as given.
   type Appearance_Font is record
      Font_File : Ada.Strings.Unbounded.Unbounded_String;
      Display   : Display_Function;
   end record;

   --  Helvetica.
   No_Font : constant Appearance_Font := (others => <>);

   --  The most bytes an appearance font file may have.
   Max_Font_File : constant := 32 * 1_048_576;
   --  At most this many quads in one highlight.
   Max_Quads : constant := 4_096;
   --  At most this many strokes in one ink annotation.
   Max_Strokes : constant := 256;
   --  At most this many points in all strokes of one ink annotation.
   Max_Points : constant := 8_192;
   --  Line widths allowed, in points.
   subtype Line_Widths is Long_Float range 0.25 .. 12.0;
   --  Free text sizes allowed, in points.
   subtype Font_Sizes is Long_Float range 4.0 .. 72.0;
   --  At most this many bytes of UTF-8 in Contents or Name.
   Max_Text_Bytes : constant := 65_536;

   --  Whether Write takes an annotation: its page, geometry, widths, sizes, texts, stamp name and time keep
   --  the rules of Markup and the limits above.
   --  @param Item The annotation.
   --  @param Page_Count The pages of the document it goes into.
   --  @return Whether it is valid.
   function Is_Valid (Item : Markup; Page_Count : Natural) return Boolean;

   --  A new value for a form field.
   --  @field Name The terminal field's fully qualified name, UTF-8, as
   --  Pdflib.Forms gives it.
   --  @field Value UTF-8 text for a text field; an option's export value for a
   --  choice field; for a check box or radio button the appearance state to
   --  turn on, or Off.
   type Field_Fill is record
      Name  : Ada.Strings.Unbounded.Unbounded_String;
      Value : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  Field values of one call.
   package Fill_Vectors is new Ada.Containers.Vectors (Positive, Field_Fill);

   --  At most this many field values in one call.
   Max_Fills : constant := 4_096;

   --  What becomes of an annotation that is already in the document.
   --  @enum Remove The annotation leaves its page's /Annots, and so does its pop-up.
   --  @enum Replace_Contents The annotation keeps every entry but /Contents, which
   --  becomes the edit's text. A free text annotation also loses its appearance
   --  stream, so that readers draw the new text from its /DA.
   --  @enum Keep_Contents The annotation keeps its /Contents; only the frame or
   --  colour the edit sets changes (SPECIFICATION D46).
   type Edit_Action is (Remove, Replace_Contents, Keep_Contents);

   --  A change to an annotation already in the document.
   --  @field Page The annotation's page, 1 .. Pages.Count.
   --  @field Position Its position in the page's /Annots, as Pdflib.Annotations
   --  gives it.
   --  @field Action What becomes of it.
   --  @field Contents UTF-8 text for Replace_Contents; empty text drops /Contents.
   --  @field Reframe Whether the annotation moves to Frame (not with Remove): /Rect
   --  becomes Frame, and /QuadPoints, /Vertices, /L, /CL, /InkList and /RD are
   --  mapped from the old rectangle to the new one; the appearance stays, as
   --  readers fit it to /Rect.
   --  @field Frame The new rectangle in canonical page space, as Pdflib.Annotations
   --  reports rectangles.
   --  @field Recolour Whether the annotation takes Colour as its /C (not with
   --  Remove); it then loses its appearance stream, so readers draw it in the new
   --  colour. Only notes, lines, squares, circles, polygons, polylines, ink, carets
   --  and text markup can be recoloured.
   --  @field Colour The new colour.
   type Annotation_Edit is record
      Page     : Positive := 1;
      Position : Positive := 1;
      Action   : Edit_Action := Remove;
      Contents : Ada.Strings.Unbounded.Unbounded_String;
      Reframe  : Boolean := False;
      Frame    : Geometry.Rectangle := ((0.0, 0.0), (0.0, 0.0));
      Recolour : Boolean := False;
      Colour   : Annotation_Copies.Colour := (0.0, 0.0, 0.0);
   end record;

   --  Edits of one call.
   package Edit_Vectors is new Ada.Containers.Vectors (Positive, Annotation_Edit);

   --  At most this many edits in one call.
   Max_Edits : constant := 4_096;

   --  Emits the document with the annotations added.
   --  @param Doc An open document whose source pdflib can still read (Source_Current).
   --  @param Items One or more annotations.
   --  @param Emit Receives the copy in order, in bounded chunks: first the original
   --  bytes, then the update. Exceptions it raises propagate; what it received is
   --  then incomplete and must be discarded.
   --  @param Result Success; Invalid_Argument for no items, too many, a page outside
   --  1 .. Pages.Count, a highlight without quads or with too many, ink without
   --  strokes, a stroke of fewer than two points or too many points, a box less than
   --  a point wide or high, a line width or font size out of range, a coordinate
   --  that is not finite, text that is not UTF-8 or too long, or a time that is not
   --  14 digits; Invalid_State for a closed document or an untracked source;
   --  Unsupported_Feature for a document that is
   --  encrypted without an authenticated handler, or when a string or stream would
   --  need an unsupported crypt filter; IO_Error when the source changed, cannot be
   --  read, or the operating system gave no random bytes for an AES IV;
   --  Invalid_Document for a page or trailer that cannot be
   --  written back; Cancelled; Resource_Limit_Exceeded. Emit has then received
   --  nothing or an incomplete copy.
   --  @param Cancel Optional cooperative cancellation.
   procedure Write
     (Doc    : Documents.Document;
      Items  : Markup_Vectors.Vector;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null);

   --  Emits the document with the annotations added and the fields filled in.
   --  @param Doc As for the other Write.
   --  @param Items Annotations to add; may be empty when Fills is not.
   --  @param Fills Field values, at most one for each field.
   --  @param Emit As for the other Write.
   --  @param Result As for the other Write, and also Invalid_Argument for no items
   --  and no fills, too many fills, a name given twice, a name or value that is not
   --  UTF-8 or too long, a field that is not in the form, is read only, a password,
   --  signature or push button field, a text value longer than /MaxLen, a choice
   --  value that is not an option of a field that takes no typed text, or a button
   --  state that no widget of the field has; Unsupported_Feature for a field or
   --  widget that is not an indirect object.
   --  @param Cancel Optional cooperative cancellation.
   procedure Write
     (Doc    : Documents.Document;
      Items  : Markup_Vectors.Vector;
      Fills  : Fill_Vectors.Vector;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null);

   --  Emits the document with annotations added, fields filled in and annotations
   --  already in it removed or given new text.
   --  @param Doc As for the other Write.
   --  @param Items Annotations to add; may be empty when Fills or Edits is not.
   --  @param Fills Field values, as for the other Write.
   --  @param Edits Changes to annotations already in the document, at most one for
   --  each annotation.
   --  @param Emit As for the other Write.
   --  @param Result As for the other Write, and also Invalid_Argument for nothing to
   --  do, too many edits, a page outside 1 .. Pages.Count, a position past the end
   --  of the page's /Annots, an annotation edited twice, text that is not UTF-8 or
   --  too long, a widget or pop-up annotation, removing a locked annotation (/F
   --  bit 8) or replacing the text of one whose contents are locked (/F bit 10);
   --  Unsupported_Feature for an annotation that is not an indirect object, or a
   --  font file that is missing, larger than Max_Font_File or not a TrueType font.
   --  @param Cancel Optional cooperative cancellation.
   --  @param Font The font new free texts, stamps and filled fields are drawn in.
   --  @param Layers Layers to start on or off in the copy (SPECIFICATION D72): the update writes the catalog's
   --  /OCProperties again, its /D listing each chosen group in /ON or /OFF and its /AS usage entries leaving the
   --  chosen groups out, so a reader, viewing or printing, shows them as chosen. Choices of objects that are no
   --  group of /OCGs are ignored, and a document without /OCProperties keeps none. With choices, Items, Fills
   --  and Edits may all be empty.
   procedure Write
     (Doc    : Documents.Document;
      Items  : Markup_Vectors.Vector;
      Fills  : Fill_Vectors.Vector;
      Edits  : Edit_Vectors.Vector;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null;
      Font   : Appearance_Font := No_Font;
      Layers : Optional_Content.Layer_Choices := Optional_Content.No_Layer_Choices);

   --  A signature to add to the copy (SPECIFICATION D57).
   --  @field Bundle The signer's PKCS#12 file, its bytes as Latin-1 characters.
   --  @field Password The bundle's password. The library keeps neither once Write returns.
   --  @field Field_Name The new signature field's name, UTF-8 without periods; empty for the first of
   --  Signature1, Signature2 and so on that the form does not use.
   --  @field Reason Why the document is signed, UTF-8; may be empty.
   --  @field Location Where it is signed, UTF-8; may be empty.
   --  @field Time When it is signed, YYYYMMDDHHMMSS in UTC; blanks for now.
   type Signature_Request is record
      Bundle     : Ada.Strings.Unbounded.Unbounded_String;
      Password   : Ada.Strings.Unbounded.Unbounded_String;
      Field_Name : Ada.Strings.Unbounded.Unbounded_String;
      Reason     : Ada.Strings.Unbounded.Unbounded_String;
      Location   : Ada.Strings.Unbounded.Unbounded_String;
      Time       : String (1 .. 14) := [others => ' '];
   end record;

   --  Emits the document with the annotations, values and edits as the other Write does, signed in the same
   --  update (SPECIFICATION D57): an invisible signature field on page 1 whose signature dictionary holds a
   --  detached CMS SignedData (adbe.pkcs7.detached) over every byte of the copy but the signature itself,
   --  made with the bundle's RSA, P-256, P-384, P-521 or Ed25519 key and carrying its certificates.
   --  @param Doc As for the other Write.
   --  @param Items Annotations to add; may be empty.
   --  @param Fills Field values; may be empty.
   --  @param Edits Changes to annotations already in the document; may be empty.
   --  @param Signing The signature.
   --  @param Emit As for the other Write.
   --  @param Result As for the other Write, and also Invalid_Argument for a bundle that does not open with
   --  the password or holds no private key or no certificate for it, a field name that is not UTF-8, is
   --  empty after its periods or is already a field of the form, or a time that is not 14 digits;
   --  Unsupported_Feature for a key of another kind, or a form whose /Fields is not an array. In an
   --  encrypted document the signature's strings are encrypted with the document's key, its /Contents not.
   --  @param Cancel Optional cooperative cancellation.
   --  @param Font As for the other Write.
   procedure Write
     (Doc     : Documents.Document;
      Items   : Markup_Vectors.Vector;
      Fills   : Fill_Vectors.Vector;
      Edits   : Edit_Vectors.Vector;
      Signing : Signature_Request;
      Emit    : not null access procedure (Data : Byte_Array);
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null;
      Font    : Appearance_Font := No_Font);

end Pdflib.Annotation_Copies;
