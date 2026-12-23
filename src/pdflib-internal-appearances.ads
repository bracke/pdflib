with Ada.Strings.Unbounded;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;

--  @summary
--  Appearances drawn from an annotation's own entries when it has no
--  appearance stream (SPECIFICATION D18, D21).
--
--  @description
--  Synthesize turns the entries of an annotation into a content stream in
--  default user space, which the content compiler then runs like any other
--  content (every operator, limit and check applies). Nothing is executed:
--  the stream is built from numbers, colour arrays, names and text.
--
--  Geometry (D18): Link borders (only with a non-empty /C and a positive
--  border width), Square, Circle, Line (with leader lines and line
--  endings), Polygon, PolyLine, Ink, Highlight (multiply-blended),
--  Underline, StrikeOut and Squiggly, and the background and border (/MK
--  /BG, /BC) of Widgets. Border width and style come from /BS (W; S of S,
--  D, U, B or I; D) or else /Border [h v w dash]; the beveled and inset
--  styles are drawn solid, rounded corners square. The annotation's /CA
--  opacity applies. Defaults where ISO 32000-2 leaves colour open: a
--  missing /C strokes black, a Highlight's fills yellow.
--
--  Text and icons (D21): FreeText (DA font, size and colour, Contents or
--  the plain text of RC, Q, RD, the border in the DA colour, the /C
--  background, CL callout lines with their LE ending), Line captions (Cap,
--  CP, CO), fixed icons for Text (by /Name), Caret, FileAttachment and
--  Sound, framed Stamp labels, and Widgets that show a value: text fields
--  (single line, multiline, comb), combo and list boxes, check boxes, radio
--  buttons and push-button captions. A password field's value is never
--  shown. Fonts are the DA font of the annotation's or the form's /DR, else
--  the standard 14 font its name suggests, encoded through the font's own
--  mapping (Pdflib.Internal.Appearance_Text); the standard 14 font is then
--  drawn from the caller's font directory like page text.
--
--  Unavailable (the caller keeps reporting Annotation_Appearance_Missing):
--  Redact and the other subtypes, push-button icons (/MK /I), text field
--  values held in streams, and text in Type0 or Type3 /DR fonts.
package Pdflib.Internal.Appearances is

   --  What Synthesize produced.
   --  @enum Drawn Content holds the appearance.
   --  @enum Nothing The annotation draws nothing (transparent colours, zero width).
   --  @enum Unavailable The appearance needs what is not drawn (see above).
   --  @enum Malformed An entry the appearance needs is malformed; nothing is drawn.
   --  @enum Too_Large More points than Max_Points, or a coordinate beyond Max_Magnitude.
   type Outcome is (Drawn, Nothing, Unavailable, Malformed, Too_Large);

   --  Builds the appearance of an annotation without appearance stream.
   --  @param Walk Resolves the annotation's indirect entries.
   --  @param Dict The annotation dictionary.
   --  @param Annotation_Kind Its /Subtype name.
   --  @param Catalog The document catalog (its /AcroForm gives DA, Q and DR defaults).
   --  @param Max_Points The most path points to emit.
   --  @param Max_Magnitude The largest absolute coordinate.
   --  @param Content The content stream, in default user space (when Drawn).
   --  @param Resources Its resources: null, or an /ExtGState /A for opacity and blending and a /Font /F1
   --  for its text.
   --  @param Kind The outcome.
   --  @param Result Success unless resolving an entry failed (its diagnostics are recorded).
   procedure Synthesize
     (Walk            : in out Resolver.Traversal;
      Dict            : Objects.Object;
      Annotation_Kind : String;
      Catalog         : Objects.Object;
      Max_Points      : Natural;
      Max_Magnitude   : Long_Float;
      Content         : out Ada.Strings.Unbounded.Unbounded_String;
      Resources       : out Objects.Object;
      Kind            : out Outcome;
      Result          : out Status);

end Pdflib.Internal.Appearances;
