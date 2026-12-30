with Ada.Containers.Vectors;
with Ada.Strings.Wide_Wide_Unbounded;
with Pdflib.Cancellation;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Security;
private with Ada.Containers.Indefinite_Holders;
private with Ada.Containers.Ordered_Maps;
private with Pdflib.Internal.Objects;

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
   --  stay. A page can be given a new crop box, and the outline can be replaced
   --  by one the caller gives (SPECIFICATION D49). The library writes no file and never changes a source: the caller
   --  stores what Emit receives as a new file. An encrypted source is copied as it was
   --  decrypted, and a repaired one as the repair read it (SPECIFICATION D58). The new
   --  document is encrypted only when a Protection is given, with AES-256 under a new key
   --  (SPECIFICATION D60); a source's own encryption is never carried over.

   --  Which document a page comes from: the first or the second given to Write.
   type Source_Number is range 1 .. 2;

   --  Clockwise quarter turns added to a page's rotation.
   type Quarter_Turns is range 0 .. 3;

   --  One page of the new document.
   --  @field Source The document the page comes from.
   --  @field Page Its one-based page number there.
   --  @field Turn Clockwise quarter turns added to its /Rotate.
   --  @field Cropped Whether Crop replaces the page's crop box.
   --  @field Crop Its new /CropBox in default user space, before any turn; readers clip it to the media box.
   --  @field Blank Whether the page is a new empty page of Size instead, Source, Page, Turn and crop unused
   --  (SPECIFICATION D59).
   --  @field Size A blank page's width and height in points, each from Min_Blank to Max_Blank.
   type Page_Choice is record
      Source  : Source_Number := 1;
      Page    : Positive := 1;
      Turn    : Quarter_Turns := 0;
      Cropped : Boolean := False;
      Crop    : Geometry.Rectangle;
      Blank   : Boolean := False;
      Size    : Geometry.Point := (612.0, 792.0);
   end record;

   --  The smallest side of a blank page, in points (ISO 32000-2 Annex C).
   Min_Blank : constant := 3.0;
   --  The largest side of a blank page, in points.
   Max_Blank : constant := 14_400.0;

   --  The pages of a new document, in order.
   package Choice_Vectors is new Ada.Containers.Vectors (Positive, Page_Choice);

   --  The most pages one new document may have.
   Max_Pages : constant := 10_000;

   --  The most objects one new document may have.
   Max_Objects : constant := 500_000;

   --  The most outline entries read from the sources together, or given.
   Max_Outline_Items : constant := 100_000;

   --  The most characters of a given outline entry's title.
   Max_Title : constant := 1_000;

   --  The most levels of a given outline.
   Max_Outline_Depth : constant := 32;

   --  One entry of an outline the caller gives, in document order (depth first).
   --  @field Title Its title.
   --  @field Level Its depth: 1 at the top, at most one more than the entry before.
   --  @field Page The position in Pages of the page it goes to, or 0 for none.
   --  @field Open Whether its children show.
   type Outline_Entry is record
      Title : Ada.Strings.Wide_Wide_Unbounded.Unbounded_Wide_Wide_String;
      Level : Positive := 1;
      Page  : Natural := 0;
      Open  : Boolean := True;
   end record;

   --  An outline the caller gives.
   package Outline_Vectors is new Ada.Containers.Vectors (Positive, Outline_Entry);

   --  Writes a new document of the chosen pages of First and Second.
   --  @param First An open document, the source of choices with Source 1.
   --  @param Second The source of choices with Source 2; it may be closed when no
   --  choice names it, and may be First itself.
   --  @param Pages The pages of the new document, in order; none may be chosen twice.
   --  @param Emit Receives the new document's bytes in order, in pieces of at most 64 KiB.
   --  @param Result Success; Invalid_Argument for no pages, more than Max_Pages,
   --  a page outside its document, a page chosen twice, a crop box that is empty or
   --  not finite, or a given outline that breaks the rules of Outline_Entry,
   --  Max_Outline_Items, Max_Title or Max_Outline_Depth; Invalid_State when a
   --  named document is closed or not tracked; Unsupported_Feature for a stream
   --  of an encrypted source that names a crypt filter of its own; Encrypted_Document
   --  for one whose encryption cannot be read; IO_Error when a source changed on disk or
   --  the operating system gave no random bytes for Protect; Invalid_Document for an
   --  object that cannot be read; Resource_Limit_Exceeded past Max_Objects, a stream
   --  past the work profile's encoded stream size when it must be decrypted or
   --  encrypted, or the work limit; Cancelled.
   --  @param Cancel Optional cancellation token.
   --  @param Outline The outline that replaces the sources' when Replace_Outline is True.
   --  @param Replace_Outline Whether Outline replaces the outline; an empty Outline then leaves none.
   --  @param Protect When given and set, the password and permissions of the new document.
   procedure Write
     (First  : Documents.Document;
      Second : Documents.Document;
      Pages  : Choice_Vectors.Vector;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null;
      Outline : Outline_Vectors.Vector := Outline_Vectors.Empty_Vector;
      Replace_Outline : Boolean := False;
      Protect : access constant Security.Protection := null);

   --  As Write, with every choice taken from Doc.
   --  @param Doc An open document.
   --  @param Pages The pages of the new document, in order; Source must be 1.
   --  @param Emit Receives the new document's bytes.
   --  @param Result As for Write.
   --  @param Cancel Optional cancellation token.
   --  @param Outline As for Write.
   --  @param Replace_Outline As for Write.
   --  @param Protect As for Write.
   procedure Write
     (Doc    : Documents.Document;
      Pages  : Choice_Vectors.Vector;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null;
      Outline : Outline_Vectors.Vector := Outline_Vectors.Empty_Vector;
      Replace_Outline : Boolean := False;
      Protect : access constant Security.Protection := null);

private

   package Byte_Holders is new Ada.Containers.Indefinite_Holders (Byte_Array);

   --  An object written in place of the source's object of the same number, or a new object
   --  whose number the source does not use (SPECIFICATION D55).
   --  @field Value The object; a stream's dictionary when Is_Stream, without /Length.
   --  @field Is_Stream Whether the object is a stream whose data is Data.
   --  @field Data The stream's data as written, filtered as Value's /Filter says.
   type Replacement is record
      Value     : Internal.Objects.Object;
      Is_Stream : Boolean := False;
      Data      : Byte_Holders.Holder;
   end record;

   --  Whether two replacements write the same object.
   --  @param Left A replacement.
   --  @param Right Another.
   --  @return Whether their values, kinds and data are equal.
   function "=" (Left, Right : Replacement) return Boolean is
     (Internal.Objects."=" (Left.Value, Right.Value) and then Left.Is_Stream = Right.Is_Stream
      and then Byte_Holders."=" (Left.Data, Right.Data));

   package Replacement_Maps is new Ada.Containers.Ordered_Maps
     (Internal.Objects.Object_Number, Replacement, Internal.Objects."<");

   --  As Write with every choice from Doc, objects of Doc replaced by those in Replacing: what a
   --  replaced object referred to and nothing else replaces it is left out.
   --  @param Doc An open document.
   --  @param Pages The pages of the new document, in order; Source must be 1.
   --  @param Replacing The objects written instead, by number.
   --  @param Emit Receives the new document's bytes.
   --  @param Result As for Write.
   --  @param Cancel Optional cancellation token.
   --  @param Protect As for Write.
   procedure Write_Replacing
     (Doc       : Documents.Document;
      Pages     : Choice_Vectors.Vector;
      Replacing : Replacement_Maps.Map;
      Emit      : not null access procedure (Data : Byte_Array);
      Result    : out Status;
      Cancel    : Cancellation.Token_Access := null;
      Protect   : access constant Security.Protection := null);

end Pdflib.Page_Copies;
