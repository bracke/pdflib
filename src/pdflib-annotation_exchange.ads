with Pdflib.Annotation_Copies;
with Pdflib.Documents;

package Pdflib.Annotation_Exchange is

   --  @summary
   --  Comments exchanged with other PDF readers as XFDF or FDF files.
   --
   --  @description
   --  Write turns annotations of the kinds Annotation_Copies adds into an XFDF
   --  file (ISO 19444-1) or an FDF file (ISO 32000-1 12.7.8) that belongs to an
   --  open document; Read takes annotations of those kinds back from either, so
   --  a reader can show them or Annotation_Copies can write them into a copy
   --  (SPECIFICATION D62). Points are in canonical page space on this side, as
   --  Annotation_Copies has them, and in each page's default user space in the
   --  file. The library writes and reads no file: the caller stores what Emit
   --  receives and gives the bytes it read.

   --  An exchange file's format.
   --  @enum XFDF XML Forms Data Format, ISO 19444-1.
   --  @enum FDF Forms Data Format, PDF syntax.
   type Format is (XFDF, FDF);

   --  The most bytes Read takes.
   Max_Exchange_Bytes : constant := 16 * 1_048_576;

   --  Writes Markups as an exchange file of Kind for Doc.
   --  @param Doc The open document the comments belong to: their pages' geometry.
   --  @param Markups The annotations, valid as Annotation_Copies.Write requires.
   --  @param Kind The file's format.
   --  @param File_Name The document's file name, UTF-8, as the file names it (XFDF's f href, FDF's /F); "" for none.
   --  @param Emit Receives the file's bytes in order, in pieces of at most 64 KiB.
   --  @param Result Success; Invalid_State when Doc is closed; Invalid_Argument
   --  for more than Annotation_Copies.Max_Markups, a page outside Doc, or text
   --  that is not UTF-8; Invalid_Document for a page whose geometry is invalid.
   procedure Write
     (Doc       : Documents.Document;
      Markups   : Annotation_Copies.Markup_Vectors.Vector;
      Kind      : Format;
      File_Name : String;
      Emit      : not null access procedure (Data : Byte_Array);
      Result    : out Status);

   --  Reads the annotations of an XFDF or FDF file for Doc, telling the formats
   --  apart by their first bytes. Highlights, notes, ink, squares, circles, free
   --  text, lines, polygons and stamps on Doc's pages are taken; others, those on
   --  pages Doc does not have, those whose geometry Annotation_Copies would
   --  refuse, and those past Annotation_Copies.Max_Markups are counted in Skipped.
   --  Line widths and font sizes are brought into Annotation_Copies' ranges.
   --  @param Doc The open document the comments belong to.
   --  @param Data The file's bytes.
   --  @param Markups The annotations taken, in the file's order.
   --  @param Skipped How many annotations were not taken.
   --  @param Result Success; Invalid_State when Doc is closed; Resource_Limit_Exceeded
   --  past Max_Exchange_Bytes or the work profile; Unsupported_Feature for XML
   --  that is not UTF-8; Invalid_Document for data that is neither format, or
   --  XML or PDF syntax that cannot be read.
   procedure Read
     (Doc     : Documents.Document;
      Data    : Byte_Array;
      Markups : out Annotation_Copies.Markup_Vectors.Vector;
      Skipped : out Natural;
      Result  : out Status);

   --  The document's own annotations of the kinds Write writes, as markups in canonical page space, page by page in
   --  /Annots order, with Edits applied as Annotation_Copies.Write applies them to a copy: a removed annotation
   --  is left out, a replaced text, colour or frame taken, and a reframed annotation's points moved and
   --  stretched from its rectangle to the new one (D63). Pop-ups, links and form widgets are not comments and
   --  are not counted; with these markups, Write puts a document's comments, changed as in a tab, in a file.
   --  @param Doc An open document.
   --  @param Edits Changes to the document's annotations, at most Annotation_Copies.Max_Edits, on its pages.
   --  @param Markups Receives the annotations, at most Annotation_Copies.Max_Markups.
   --  @param Skipped Receives how many annotations of other kinds, or with geometry Write does not take, or
   --  past the limit, were left out.
   --  @param Result Success; Invalid_Argument for an edit past the pages or too many edits; Invalid_State for a
   --  closed document; Invalid_Document or Resource_Limit_Exceeded when a page or annotation cannot be read,
   --  Markups then empty.
   procedure Document_Markups
     (Doc     : Documents.Document;
      Edits   : Annotation_Copies.Edit_Vectors.Vector;
      Markups : out Annotation_Copies.Markup_Vectors.Vector;
      Skipped : out Natural;
      Result  : out Status);

end Pdflib.Annotation_Exchange;
