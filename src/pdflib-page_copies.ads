with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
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
   --  (SPECIFICATION D60); a source's own encryption is never carried over. Text can be
   --  stamped on every page: headers, footers, page and Bates numbers and watermarks
   --  (SPECIFICATION D61).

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

   --  Where a stamp goes on every page, as the page is shown after its rotation and crop box:
   --  a corner or the middle of its top or bottom edge, or across the page's diagonal.
   --  @enum Top_Left The upper left corner.
   --  @enum Top_Center The middle of the top edge.
   --  @enum Top_Right The upper right corner.
   --  @enum Bottom_Left The lower left corner.
   --  @enum Bottom_Center The middle of the bottom edge.
   --  @enum Bottom_Right The lower right corner.
   --  @enum Across Along the diagonal from the lower left corner to the upper right one, centred.
   type Stamp_Place is (Top_Left, Top_Center, Top_Right, Bottom_Left, Bottom_Center, Bottom_Right, Across);

   --  A line of text drawn on every page of the new document in Helvetica, or in the stamping's font,
   --  over the page's content (SPECIFICATION D61, D64). In Text, {page} is the page's number in the new
   --  document, {pages} their count and {bates} its Bates number.
   --  @field Text The text, at most Max_Stamp_Text characters: in Windows-1252 for Helvetica; with a font,
   --  characters it has glyphs for, drawn left to right in the order given.
   --  @field Place Where it goes.
   --  @field Size Its size in points, from Min_Stamp_Size to Max_Stamp_Size; 0.0 across the page
   --  makes it as large as fits.
   --  @field Gray Its colour, from 0.0 black to 1.0 white.
   --  @field Opacity Its opacity, from 0.0 to 1.0.
   type Page_Stamp is record
      Text    : Ada.Strings.Wide_Wide_Unbounded.Unbounded_Wide_Wide_String;
      Place   : Stamp_Place := Bottom_Center;
      Size    : Long_Float := 10.0;
      Gray    : Long_Float := 0.0;
      Opacity : Long_Float := 1.0;
   end record;

   --  The stamps of a new document.
   package Stamp_Vectors is new Ada.Containers.Vectors (Positive, Page_Stamp);

   --  The most stamps of one new document.
   Max_Stamps : constant := 16;
   --  The most characters of a stamp's text.
   Max_Stamp_Text : constant := 256;
   --  The smallest stamp size, in points.
   Min_Stamp_Size : constant := 1.0;
   --  The largest stamp size, in points.
   Max_Stamp_Size : constant := 500.0;
   --  The largest first Bates number.
   Max_Bates : constant := 999_999_999_999;

   --  The digits of a Bates number, zeros filling those it does not need.
   subtype Bates_Width is Positive range 1 .. 12;

   --  The largest font file a stamping may name.
   Max_Stamp_Font : constant := 32 * 1_048_576;

   --  The most pictures of one stamping.
   Max_Stamp_Pictures : constant := 16;
   --  The largest encoded picture.
   Max_Picture_Bytes : constant := 64 * 1_048_576;
   --  The longest side a picture is kept at, in pixels: a larger one is scaled down to it.
   Max_Picture_Side : constant := 4_096;
   --  The largest coordinate of a picture's box, in points.
   Max_Picture_Point : constant := 14_400.0;

   --  A picture drawn on pages of the new document over their content (SPECIFICATION D73), such as a logo or
   --  a scanned signature.
   --  @field Data The encoded picture, in a format Imagelib decodes (PNG, JPEG, GIF, TIFF, WebP and others), at
   --  most Max_Picture_Bytes; its transparency is kept.
   --  @field Page The position in Pages of the one page it goes on, or 0 for every page.
   --  @field X Its box's left edge on the page as shown (after its rotation and crop box), in points from the
   --  shown page's lower left corner (with Y, Width and Height).
   --  @field Y Its box's lower edge.
   --  @field Width Its box's width, more than 0.0.
   --  @field Height Its box's height, more than 0.0.
   --  @field Opacity Its opacity, from 0.0 to 1.0.
   --  The picture is fitted in its box with its proportions kept, centred.
   type Page_Picture is record
      Data    : Ada.Strings.Unbounded.Unbounded_String;
      Page    : Natural := 0;
      X       : Long_Float := 0.0;
      Y       : Long_Float := 0.0;
      Width   : Long_Float := 100.0;
      Height  : Long_Float := 100.0;
      Opacity : Long_Float := 1.0;
   end record;

   --  The pictures of a new document.
   package Picture_Vectors is new Ada.Containers.Vectors (Positive, Page_Picture);

   --  What is stamped on the pages of a new document (SPECIFICATION D61).
   --  @field Stamps The stamps, none for no stamping.
   --  @field Bates_Start The Bates number of the first page; each page after has one more.
   --  @field Bates_Digits The least digits of a Bates number.
   --  @field Font_File A TrueType font file, at most Max_Stamp_Font bytes, to draw every stamp in instead of
   --  Helvetica, embedded whole (D64); empty for Helvetica. Its glyphs are drawn one after the other as the
   --  text gives them, without shaping or reordering: a caller stamping right-to-left text passes it in the
   --  order it is shown, its letters in the forms they are shown in.
   --  @field Pictures The pictures (D73), at most Max_Stamp_Pictures, drawn after the stamps in order; a picture
   --  that does not decode, or a page position past Pages, makes the write Invalid_Argument.
   type Stamping is record
      Stamps       : Stamp_Vectors.Vector;
      Bates_Start  : Long_Long_Integer range 0 .. Max_Bates := 1;
      Bates_Digits : Bates_Width := 6;
      Font_File    : Ada.Strings.Unbounded.Unbounded_String;
      Pictures     : Picture_Vectors.Vector;
   end record;

   --  Writes a new document of the chosen pages of First and Second.
   --  @param First An open document, the source of choices with Source 1.
   --  @param Second The source of choices with Source 2; it may be closed when no
   --  choice names it, and may be First itself.
   --  @param Pages The pages of the new document, in order; none may be chosen twice.
   --  @param Emit Receives the new document's bytes in order, in pieces of at most 64 KiB.
   --  @param Result Success; Invalid_Argument for no pages, more than Max_Pages,
   --  a page outside its document, a page chosen twice, a crop box that is empty or
   --  not finite, a given outline that breaks the rules of Outline_Entry,
   --  Max_Outline_Items, Max_Title or Max_Outline_Depth, or stamps that break the
   --  rules of Page_Stamp or Max_Stamps; Invalid_State when a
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
   --  @param Stamp The text stamped on every page of the new document.
   procedure Write
     (First  : Documents.Document;
      Second : Documents.Document;
      Pages  : Choice_Vectors.Vector;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null;
      Outline : Outline_Vectors.Vector := Outline_Vectors.Empty_Vector;
      Replace_Outline : Boolean := False;
      Protect : access constant Security.Protection := null;
      Stamp   : Stamping := (others => <>));

   --  As Write, with every choice taken from Doc.
   --  @param Doc An open document.
   --  @param Pages The pages of the new document, in order; Source must be 1.
   --  @param Emit Receives the new document's bytes.
   --  @param Result As for Write.
   --  @param Cancel Optional cancellation token.
   --  @param Outline As for Write.
   --  @param Replace_Outline As for Write.
   --  @param Protect As for Write.
   --  @param Stamp As for Write.
   procedure Write
     (Doc    : Documents.Document;
      Pages  : Choice_Vectors.Vector;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null;
      Outline : Outline_Vectors.Vector := Outline_Vectors.Empty_Vector;
      Replace_Outline : Boolean := False;
      Protect : access constant Security.Protection := null;
      Stamp   : Stamping := (others => <>));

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
   --  @param Drop_Form Leave out the interactive form (/AcroForm), for a copy whose fields are part of
   --  its pages (D70).
   procedure Write_Replacing
     (Doc       : Documents.Document;
      Pages     : Choice_Vectors.Vector;
      Replacing : Replacement_Maps.Map;
      Emit      : not null access procedure (Data : Byte_Array);
      Result    : out Status;
      Cancel    : Cancellation.Token_Access := null;
      Protect   : access constant Security.Protection := null;
      Drop_Form : Boolean := False);

end Pdflib.Page_Copies;
