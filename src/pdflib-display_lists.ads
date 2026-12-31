with Pdflib.Cancellation;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Optional_Content;

package Pdflib.Display_Lists is

   --  @summary
   --  Immutable, detached display lists of compiled page content.
   --
   --  @description
   --  Build compiles one page's content into typed commands (see
   --  Pdflib.Display_Commands) in paint order. The result is a self-contained
   --  snapshot: it keeps no reference to the document, so it stays valid after
   --  Documents.Close, and its memory is accounted to the document's context
   --  until the Display_List is cleared or finalized. A failed build leaves
   --  the list empty and releases everything it reserved.
   --
   --  In Strict mode (the default) a page that uses a feature not implemented
   --  yet fails with Unsupported_Feature. Best_Effort records or omits such
   --  operations only when the graphics state stays known, returns
   --  Incomplete_Rendering and leaves Is_Complete False; it is never reported
   --  as complete.
   --
   --  Task safety: a built list is immutable; any number of tasks may read or
   --  visit it concurrently. Build and Clear must not run concurrently with
   --  other calls on the same list.

   --  Short name for the command value types.
   package DC renames Pdflib.Display_Commands;

   --  How Build treats content that uses a feature not implemented yet.
   --  @enum Strict The build fails with Unsupported_Feature.
   --  @enum Best_Effort Such operations are recorded or omitted when the graphics state stays known;
   --  the build returns Incomplete_Rendering and the list is not complete.
   type Build_Mode is (Strict, Best_Effort);

   --  Purpose of the build, which selects optional content and annotations.
   --  @enum View Interactive display: optional content for the View event,
   --  annotations without NoView.
   --  @enum Print Printing: optional content for the Print event,
   --  annotations with the Print flag only.
   type Render_Intent is (View, Print);

   --  A display list: empty, or a built snapshot of one page.
   type Display_List is new Pdflib.Display_List_Base with private;

   --  Compiles a page.
   --  @param List The list; previous content is released first.
   --  @param Doc An open document.
   --  @param Page 1-based page number.
   --  @param Messages Diagnostics of the build.
   --  @param Result Success (complete); Incomplete_Rendering (Best_Effort
   --  with omissions); Invalid_Argument (page out of range);
   --  Invalid_Document; Unsupported_Feature; Resource_Limit_Exceeded;
   --  Cancelled; Invalid_State.
   --  @param Mode Strict or Best_Effort.
   --  @param Cancel Optional cancellation token.
   --  @param Intent View or Print (optional content and annotation visibility).
   --  @param Annotations Whether the normal appearances of the page's
   --  annotations are appended after the page content (§15).
   --  @param Image_Resolution 0 (the default) decodes every image in full.
   --  A positive value is the device pixels per canonical unit the list is
   --  meant for (DPI / 72; Rendering.Thumbnail_Resolution for a thumbnail):
   --  a JPEG 2000 image without /SMask or /Mask is then decoded at the
   --  lowest of its resolution levels that still has at least as many
   --  samples as it covers pixels there, which is faster and smaller, and
   --  so is a JPEG image of one or three components at a half, a quarter
   --  or an eighth of its size, unless it is Indexed, colour-keyed or
   --  under an /SMask with a /Matte. The
   --  list renders at any resolution, those images coarser above this one;
   --  Image reports the size decoded and whether it is Reduced. Negative or non-finite values are
   --  Invalid_Argument.
   --  @param Use_Output_Intent True (the default): when the page's own
   --  /OutputIntents (PDF 2.0), else the catalog's, has a usable CMYK
   --  destination profile (the first in array order), DeviceCMYK, wherever it is used and unless a
   --  DefaultCMYK resource replaces it, is converted through that profile
   --  under the current rendering intent to sRGB, so its colours arrive as
   --  DeviceRGB and are not flagged Approximate_Colour; an unusable profile
   --  is a warning and DeviceCMYK stays naive (SPECIFICATION D30). False:
   --  DeviceCMYK stays DeviceCMYK and the renderer converts it naively.
   --  @param Pictures False builds a list to read text from, much faster on
   --  pages with pictures: image XObjects, shadings painted by sh and soft
   --  masks are left out without being decoded. That alone does not make
   --  the list incomplete, but drawn it lacks them.
   --  @param Layers The user's choices of layers to show or hide, which
   --  replace the document's states for those groups (SPECIFICATION D69).
   procedure Build
     (List     : in out Display_List;
      Doc      : Documents.Document;
      Page     : Positive;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Mode     : Build_Mode := Strict;
      Cancel   : Cancellation.Token_Access := null;
      Intent   : Render_Intent := View;
      Annotations : Boolean := True;
      Image_Resolution : Long_Float := 0.0;
      Use_Output_Intent : Boolean := True;
      Pictures : Boolean := True;
      Layers   : Optional_Content.Layer_Choices := Optional_Content.No_Layer_Choices)
   with Pre => Doc.Is_Open;

   --  Releases the snapshot. Idempotent.
   --  @param List The list.
   procedure Clear (List : in out Display_List);

   --  Whether the list holds a snapshot.
   --  @param List The list.
   --  @return Whether it holds a built snapshot.
   function Is_Built (List : Display_List) return Boolean;

   --  Whether the build represented the whole page.
   --  @param List A built list.
   --  @return Whether every operation was represented (Strict builds always).
   function Is_Complete (List : Display_List) return Boolean
   with Pre => Is_Built (List);

   --  The page the list was built from.
   --  @param List A built list.
   --  @return The page number it was built from.
   function Page_Index (List : Display_List) return Positive
   with Pre => Is_Built (List);

   --  Width of the page in canonical page space.
   --  @param List A built list.
   --  @return Canonical page width in points.
   function Page_Width (List : Display_List) return Long_Float
   with Pre => Is_Built (List);

   --  Height of the page in canonical page space.
   --  @param List A built list.
   --  @return Canonical page height in points.
   function Page_Height (List : Display_List) return Long_Float
   with Pre => Is_Built (List);

   --  Number of commands in the list.
   --  @param List A built list.
   --  @return Number of commands.
   function Length (List : Display_List) return Natural
   with Pre => Is_Built (List);

   --  One command, by its position in paint order.
   --  @param List A built list.
   --  @param Index 1 .. Length.
   --  @return The command.
   function Element (List : Display_List; Index : Positive) return DC.Command
   with Pre => Is_Built (List) and then Index <= Length (List);

   --  Segments of a stored path.
   type Segment_Array is array (Positive range <>) of DC.Segment;

   --  The segments of a stored path, in the user space of its command.
   --  @param List A built list.
   --  @param Path A command's Path range.
   --  @return The path's segments in order.
   function Segments (List : Display_List; Path : DC.Item_Range) return Segment_Array
   with Pre => Is_Built (List);

   --  Stored dash lengths.
   type Length_Array is array (Positive range <>) of Long_Float;

   --  The dash lengths of a stroke style, in the user space of its command.
   --  @param List A built list.
   --  @param Dash A Stroke_Style's Dash range.
   --  @return The dash lengths.
   function Dash_Lengths (List : Display_List; Dash : DC.Item_Range) return Length_Array
   with Pre => Is_Built (List);

   --  The bytes of a text run's string.
   --  @param List A built list.
   --  @param Bytes A text run's Bytes range.
   --  @return The raw string bytes.
   function Text_Bytes (List : Display_List; Bytes : DC.Item_Range) return Byte_Array
   with Pre => Is_Built (List);

   --  The text of a stored name.
   --  @param List A built list.
   --  @param Name A stored name identifier.
   --  @return The name's text ("" for No_Name).
   function Name (List : Display_List; Name : DC.Name_Id) return String
   with Pre => Is_Built (List);

   --  How a font of the list looks (SPECIFICATION D68), as its dictionary
   --  describes it: its descriptor's flags, weight and italic angle, and
   --  words of its name. Nothing here is measured from its glyphs.
   --  @field Bold Weight 600 or more, the ForceBold flag, or a bold name.
   --  @field Italic The Italic flag, a nonzero italic angle, or an italic name.
   --  @field Serif The Serif flag, or a serif name.
   --  @field Fixed_Pitch The FixedPitch flag, or a monospaced name.
   type Font_Style is record
      Bold        : Boolean := False;
      Italic      : Boolean := False;
      Serif       : Boolean := False;
      Fixed_Pitch : Boolean := False;
   end record;

   --  Number of fonts the list's glyphs use (Text.Text_Cluster.Font).
   --  @param List A built list.
   --  @return The highest font number of the list.
   function Font_Count (List : Display_List) return Natural
   with Pre => Is_Built (List);

   --  The name of a font of the list.
   --  @param List A built list.
   --  @param Font A glyph's font number.
   --  @return Its /BaseFont (a Type0 font's descendant's) without a subset
   --  prefix, "" when it has none or Font shows no glyph.
   function Font_Name (List : Display_List; Font : Positive) return String
   with Pre => Is_Built (List) and then Font <= Font_Count (List);

   --  How a font of the list looks.
   --  @param List A built list.
   --  @param Font A glyph's font number.
   --  @return Its style (all False when Font shows no glyph).
   function Style (List : Display_List; Font : Positive) return Font_Style
   with Pre => Is_Built (List) and then Font <= Font_Count (List);

   --  Number of images the list references.
   --  @param List A built list.
   --  @return Number of distinct decoded images (Draw_Image identifiers 1 .. Image_Count).
   function Image_Count (List : Display_List) return Natural
   with Pre => Is_Built (List);

   --  Size and kind of a decoded image.
   --  @field Width Samples per row.
   --  @field Height Rows.
   --  @field Stencil Whether the image is a stencil mask painted in the fill colour.
   --  @field Has_Alpha Whether a colour key, Mask or SMask makes parts of it transparent.
   --  @field Interpolate Whether the image is sampled bilinearly.
   --  @field Reduced Whether it was decoded with fewer samples than it has
   --  (Build's Image_Resolution). A list without such an image is as sharp
   --  at any resolution as one built for it.
   type Image_Info is record
      Width       : Positive := 1;
      Height      : Positive := 1;
      Stencil     : Boolean := False;
      Has_Alpha   : Boolean := False;
      Interpolate : Boolean := False;
      Reduced     : Boolean := False;
   end record;

   --  Size and kind of one decoded image of the list.
   --  @param List A built list.
   --  @param Image A Draw_Image command's Image identifier.
   --  @return The image's description.
   function Image (List : Display_List; Image : Positive) return Image_Info
   with Pre => Is_Built (List) and then Image <= Image_Count (List);

   --  Read-only visitor of commands in paint order. Visit holds no lock while
   --  calling it; the list stays valid during the call.
   type Visitor is limited interface;

   --  Called once per command, in order.
   --  @param Self The visitor.
   --  @param List The list being visited.
   --  @param Index Position of Item.
   --  @param Item The command.
   procedure Visit_Command
     (Self : in out Visitor; List : Display_List'Class; Index : Positive; Item : DC.Command) is abstract;

   --  Calls Self.Visit_Command for every command in order.
   --  @param List A built list.
   --  @param Self The visitor.
   procedure Visit (List : Display_List; Self : in out Visitor'Class)
   with Pre => Is_Built (List);

   --  Whether a command is shown under usage settings: True unless it is a
   --  painting command of optional content whose groups usage application
   --  manages and the settings hide it (its Visibility; SPECIFICATION D34).
   --  The renderer and text extraction decide this themselves; a visitor
   --  calls it to see what they show. Each call evaluates the list's
   --  conditions, in time and memory linear in their number.
   --  @param List A built list.
   --  @param Item A command of the list.
   --  @param Settings The usage settings; a zoom of 0.0 is 1.0.
   --  @return Whether the command is shown.
   function Is_Shown
     (List     : Display_List;
      Item     : DC.Command;
      Settings : Optional_Content.Usage_Settings := Optional_Content.Default_Settings) return Boolean
   with Pre => Is_Built (List) and then Settings.Zoom'Valid and then Settings.Zoom >= 0.0;

   --  Point in a command's user space mapped to canonical page space.
   --  @param Item A command.
   --  @param Value A point in its user space.
   --  @return The canonical point.
   function To_Canonical (Item : DC.Command; Value : Geometry.Point) return Geometry.Point is
     (Geometry.Apply (Item.Transform, Value));

private

   type Display_List is new Pdflib.Display_List_Base with null record;

   --  Releases the snapshot, as Clear.
   --  @param List The list.
   overriding procedure Finalize (List : in out Display_List);

end Pdflib.Display_Lists;
