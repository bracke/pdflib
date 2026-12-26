with Ada.Containers.Vectors;
with Pdflib.Cancellation;
with Pdflib.Documents;

--  New documents made of chosen pages of one or two open documents (SPECIFICATION D47).
package Pdflib.Page_Copies is

   --  @summary
   --  New documents made of chosen pages of one or two open documents.
   --
   --  @description
   --  Write hands the caller a complete new PDF whose pages are the chosen pages,
   --  in the order given (SPECIFICATION D47). Choosing fewer pages deletes the
   --  others, choosing them in another order reorders them, and choosing pages of
   --  a second document merges the two. Each chosen page is copied with every
   --  object it reaches, its content streams byte for byte, and the attributes it
   --  inherits written into it. A reference to a page that is not chosen, or to a
   --  page tree node, is written as null, so links to left-out pages go nowhere.
   --  The interactive forms of the sources are kept, their fields combined. A
   --  page can be turned by quarter turns (SPECIFICATION D48). Each page keeps its
   --  label, the outline keeps the entries whose pages are kept, those of a merged
   --  document following the first's, and the first source's named destinations
   --  stay. The library writes no file and never changes a source: the caller
   --  stores what Emit receives as a new file. Encrypted and repaired documents
   --  are refused.

   --  Which document a page comes from: the first or the second given to Write.
   type Source_Number is range 1 .. 2;

   --  Clockwise quarter turns added to a page's rotation.
   type Quarter_Turns is range 0 .. 3;

   --  One page of the new document.
   --  @field Source The document the page comes from.
   --  @field Page Its one-based page number there.
   --  @field Turn Clockwise quarter turns added to its /Rotate.
   type Page_Choice is record
      Source : Source_Number := 1;
      Page   : Positive := 1;
      Turn   : Quarter_Turns := 0;
   end record;

   --  The pages of a new document, in order.
   package Choice_Vectors is new Ada.Containers.Vectors (Positive, Page_Choice);

   --  The most pages one new document may have.
   Max_Pages : constant := 10_000;

   --  The most objects one new document may have.
   Max_Objects : constant := 500_000;

   --  The most outline entries read from the sources together.
   Max_Outline_Items : constant := 100_000;

   --  Writes a new document of the chosen pages of First and Second.
   --  @param First An open document, the source of choices with Source 1.
   --  @param Second The source of choices with Source 2; it may be closed when no
   --  choice names it, and may be First itself.
   --  @param Pages The pages of the new document, in order; none may be chosen twice.
   --  @param Emit Receives the new document's bytes in order, in pieces of at most 64 KiB.
   --  @param Result Success; Invalid_Argument for no pages, more than Max_Pages,
   --  a page outside its document or a page chosen twice; Invalid_State when a
   --  named document is closed or not tracked; Unsupported_Feature for an
   --  encrypted or repaired source; IO_Error when a source changed on disk;
   --  Invalid_Document for an object that cannot be read; Resource_Limit_Exceeded
   --  past Max_Objects or the work limit; Cancelled.
   --  @param Cancel Optional cancellation token.
   procedure Write
     (First  : Documents.Document;
      Second : Documents.Document;
      Pages  : Choice_Vectors.Vector;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null);

   --  As Write, with every choice taken from Doc.
   --  @param Doc An open document.
   --  @param Pages The pages of the new document, in order; Source must be 1.
   --  @param Emit Receives the new document's bytes.
   --  @param Result As for Write.
   --  @param Cancel Optional cancellation token.
   procedure Write
     (Doc    : Documents.Document;
      Pages  : Choice_Vectors.Vector;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null);

end Pdflib.Page_Copies;
