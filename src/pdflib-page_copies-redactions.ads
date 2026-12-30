with Ada.Containers.Vectors;

--  Copies of a document with areas of its pages redacted (SPECIFICATION D55).
package Pdflib.Page_Copies.Redactions is

   --  @summary
   --  Copies of a document with areas of its pages redacted.
   --
   --  @description
   --  Write hands the caller a complete new PDF of every page of a document, in
   --  which what lies under the given areas is removed rather than covered, and
   --  each area is painted black (SPECIFICATION D55). Removed are: every glyph
   --  whose box meets an area, its place kept so the text around it does not
   --  move; the pixels of an image on the page itself that fall in an area,
   --  turned black (the image is written again as RGB); every image drawn in a
   --  form, inline image and hidden object that may meet an area, whole; and
   --  every annotation that meets an area, with its pop-up and, when none of a
   --  field's widgets is left, the field's value. Nothing of the original
   --  content of a redacted page, nor what only it used, is in the copy. Vector
   --  graphics are kept and painted over. Glyphs drawn by Type3 glyph
   --  procedures inside patterns are not looked into. A page whose content
   --  cannot be read in full is refused, since what it shows could not all be
   --  found. The library writes no file and never changes the source.

   --  An area to redact.
   --  @field Page Its page, from 1.
   --  @field Box Its extent in canonical page space, as Pdflib.Text gives boxes.
   type Area is record
      Page : Positive := 1;
      Box  : Geometry.Rectangle;
   end record;

   --  The areas of one redaction.
   package Area_Vectors is new Ada.Containers.Vectors (Positive, Area);

   --  The most areas one redaction may have.
   Max_Areas : constant := 10_000;

   --  What a redaction removed.
   --  @field Glyphs The glyphs removed.
   --  @field Images The images whose pixels were blacked out.
   --  @field Objects_Removed Images, inline images and hidden objects removed whole.
   --  @field Annotations The annotations removed.
   type Report is record
      Glyphs          : Natural := 0;
      Images          : Natural := 0;
      Objects_Removed : Natural := 0;
      Annotations     : Natural := 0;
   end record;

   --  Writes Doc with Areas redacted.
   --  @param Doc An open document.
   --  @param Areas What to redact; at least one, at most Max_Areas.
   --  @param Emit Receives the new document's bytes in order, in pieces of at most 64 KiB.
   --  @param Result Success; Invalid_Argument for no areas, too many, a page outside the
   --  document or a box that is empty or not finite; Unsupported_Feature for a page whose
   --  content cannot be read in full; otherwise as for Page_Copies.Write. An encrypted
   --  document is redacted as it was decrypted.
   --  @param Removed What was removed.
   --  @param Cancel Optional cancellation token.
   --  @param Protect As for Page_Copies.Write: the new document's password, when set.
   procedure Write
     (Doc     : Documents.Document;
      Areas   : Area_Vectors.Vector;
      Emit    : not null access procedure (Data : Byte_Array);
      Result  : out Status;
      Removed : out Report;
      Cancel  : Cancellation.Token_Access := null;
      Protect : access constant Security.Protection := null);

end Pdflib.Page_Copies.Redactions;
