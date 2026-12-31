--  Copies of a document whose annotations and form fields are part of its pages (SPECIFICATION D70).
package Pdflib.Page_Copies.Flattenings is

   --  @summary
   --  Flattened copies of a document.
   --
   --  @description
   --  Write hands the caller a complete new PDF of every page of a document
   --  in which each annotation other than a link is drawn into its page's
   --  content and taken off the page (SPECIFICATION D70). An annotation is
   --  drawn with its normal appearance (/AP /N, the state /AS names when it
   --  has several), placed as ISO 32000-2 12.5.5 says: the appearance's
   --  bounding box, transformed by its matrix, fitted to the annotation's
   --  rectangle. Hidden (flag 2) and NoView (flag 6) annotations, pop-ups and
   --  annotations without an appearance are taken off without being drawn.
   --  The page's own content is drawn first, unchanged, inside a saved and
   --  restored graphics state. When the document has an interactive form it
   --  is left out, so its fields are part of the pages and no longer filled
   --  in; digital signatures are not valid in the copy. Links stay. What no
   --  page, outline entry or link uses any more is left out, as in every
   --  page copy. The library writes no file and never changes the source.

   --  What a copy changed.
   --  @field Annotations The annotations taken off the pages, widgets included.
   --  @field Drawn Those drawn into their pages.
   --  @field Fields The form field widgets among them.
   --  @field Form Whether the document's form was left out.
   type Report is record
      Annotations : Natural := 0;
      Drawn       : Natural := 0;
      Fields      : Natural := 0;
      Form        : Boolean := False;
   end record;

   --  Writes a flattened copy of Doc.
   --  @param Doc An open document.
   --  @param Emit Receives the new document's bytes in order, in pieces of at most 64 KiB.
   --  @param Result Success, otherwise as for Page_Copies.Write. An encrypted document is
   --  flattened as it was decrypted.
   --  @param Done What was changed.
   --  @param Cancel Optional cancellation token.
   --  @param Protect As for Page_Copies.Write: the new document's password, when set.
   procedure Write
     (Doc     : Documents.Document;
      Emit    : not null access procedure (Data : Byte_Array);
      Result  : out Status;
      Done    : out Report;
      Cancel  : Cancellation.Token_Access := null;
      Protect : access constant Security.Protection := null);

end Pdflib.Page_Copies.Flattenings;
