--  @summary
--  Unicode text extraction from a built display list.
--
--  @description
--  Extract turns the glyphs a display list shows into validated Unicode text
--  with, for every glyph, its cluster record: canonical oriented quad,
--  baseline, advance, ink bounds, raw code, font and glyph, mapping source,
--  visibility and marked-content linkage. Every character of the text is
--  either part of exactly one cluster group (Cluster_Of) or inserted by
--  the spacing heuristics (Is_Inserted).
--
--  Text of a glyph comes, in order, from /ToUnicode, from the code itself
--  for the predefined Uni... encodings, from the bundled collection map of
--  an Adobe CJK CID font, from the glyph name of a simple font's code, or
--  from the font program's Unicode cmap when exactly one scalar maps to the
--  glyph. A glyph that nothing maps becomes U+FFFD and the result is
--  Incomplete_Text with the Unmapped_Text flag; no text is ever invented.
--  An ActualText span replaces the text of all its glyphs once; its glyphs
--  share one character range. A ligature glyph mapping to several scalars
--  is one cluster over all of them. Selection by clusters therefore has
--  cluster granularity: a ligature or an ActualText span is taken whole.
--
--  Text in hidden optional content is never extracted, nor text in pattern
--  cells and soft-mask groups. Text that paints nothing (render modes 3
--  and 7, such as an OCR layer) is extracted unless excluded by Options.
--
--  Order. Source_Order keeps the order the page shows its glyphs. Heuristic
--  reading order (the default; the result carries Heuristic_Reading_Order,
--  never a claim of exact semantics) groups glyphs by writing direction
--  (directions within 3 degrees form one group, so the lines of a slightly
--  skewed scan are read together), then into lines by baseline, splits lines at gaps wider than 1.5 em into
--  segments, stacks segments that overlap along the line and lie within 2
--  em of each other into blocks (columns), and emits blocks by the line on
--  which they begin, left to right within a line. Vertical text forms
--  columns read right to left. A line segment whose strong characters are
--  all right-to-left (Hebrew, Arabic and related scripts), or that mixes
--  both directions on a page with more right-to-left than left-to-right
--  strong characters, is read right to left, keeping embedded left-to-right
--  and digit runs in their order; in a left-to-right segment each embedded
--  right-to-left run (with the neutrals between its letters) is reversed in
--  place, digit runs inside it kept in order. Spaces are inserted between
--  glyphs further apart than 0.15 em along the line (unless a mapped space
--  is already there) and line breaks between lines; inserted characters
--  belong to no cluster.
--
--  Coordinates are canonical page coordinates (points, origin lower left,
--  y up, page rotation and crop applied), as everywhere in pdflib.
--
--  Extraction is an operation of the list's context: it is cancellable,
--  bounded by Extracted_Characters and the work ceiling, and fails rather
--  than returning partial text. A result is owned and accounted to the
--  context; it stays valid after the document is closed.

with Ada.Strings.UTF_Encoding;
with Interfaces;
with Pdflib.Cancellation;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Geometry;
with Pdflib.Optional_Content;
private with Ada.Containers.Vectors;
private with Ada.Finalization;
private with Pdflib.Internal.Budgets;

package Pdflib.Text is

   --  Order of the extracted text.
   --  @enum Source_Order The order in which the page shows its glyphs.
   --  @enum Reading_Order The heuristic reading order described above.
   type Text_Order is (Source_Order, Reading_Order);

   --  Which clusters a region selects.
   --  @enum Intersecting Clusters whose quad intersects the region.
   --  @enum Center_Inside Clusters whose quad's center lies in the region.
   type Selection_Mode is (Intersecting, Center_Inside);

   --  Where a cluster's text comes from.
   --  @enum Actual_Text An ActualText span replacing the text of its glyphs.
   --  @enum To_Unicode The font's /ToUnicode map.
   --  @enum Unicode_Encoding A predefined Uni... encoding whose codes are UTF-16.
   --  @enum Collection_Map The bundled CID-to-Unicode map of the font's Adobe collection.
   --  @enum Glyph_Name The glyph name of a simple font's code (encoding, Differences, built-in).
   --  @enum Font_Cmap The font program's Unicode cmap, where exactly one scalar maps to the glyph.
   --  @enum Unmapped Nothing maps it: its text is U+FFFD.
   --  @enum Invalid_Mapping Its map gives invalid UTF-16: its text is U+FFFD.
   type Mapping_Source is
     (Actual_Text, To_Unicode, Unicode_Encoding, Collection_Map, Glyph_Name, Font_Cmap, Unmapped, Invalid_Mapping);

   --  How Extract and Extract_Region build the text.
   --  @field Order Source or heuristic reading order.
   --  @field Include_Invisible Whether text that paints nothing is extracted.
   --  @field Insert_Spaces Whether spaces are inserted at gaps.
   --  @field Insert_Line_Breaks Whether line breaks (U+000A) are inserted
   --  between lines (otherwise a space, when Insert_Spaces holds).
   --  @field Max_Characters The most characters accepted, 0 for the
   --  profile's Extracted_Characters (a larger value is capped by it).
   --  @field Optional_Content How usage application sets the state of the
   --  optional content groups it manages (SPECIFICATION D34), as for
   --  Rendering.Render_Options; a zoom of 0.0 (the default) is 1.0. Text of
   --  optional content these settings hide is not extracted. A negative or
   --  non-finite zoom is Invalid_Argument.
   type Extraction_Options is record
      Order              : Text_Order := Reading_Order;
      Include_Invisible  : Boolean := True;
      Insert_Spaces      : Boolean := True;
      Insert_Line_Breaks : Boolean := True;
      Max_Characters     : Natural := 0;
      Optional_Content   : Pdflib.Optional_Content.Usage_Settings := Pdflib.Optional_Content.Default_Settings;
   end record;

   --  Reading order, invisible text included, spaces and line breaks
   --  inserted, the profile's character bound.
   Default_Options : constant Extraction_Options := (others => <>);

   --  An oriented quadrilateral: the glyph box's corners in canonical space,
   --  in the glyph's own orientation: Points (1) at the origin on the
   --  descent line, (2) after the advance width on the descent line, (3)
   --  after the width on the ascent line, (4) at the origin on the ascent
   --  line.
   type Quad is array (1 .. 4) of Geometry.Point;

   --  One glyph of the text.
   --  @field Text_First First character of its text (with Text_Last).
   --  @field Text_Last Last character; below Text_First when it has none.
   --  @field Source_Index Its position among the page's shown glyphs (1-based).
   --  @field Code The raw character code.
   --  @field Code_Length The code's length in bytes (1 to 4).
   --  @field Font The font's number within the display list (1-based).
   --  @field Glyph The glyph index in the font program (0 when not drawn).
   --  @field Box The glyph box: width by the font's ascent and descent.
   --  @field Baseline_Start The glyph origin.
   --  @field Baseline_End The origin moved by the glyph's width.
   --  @field Advance The displacement to the next glyph, spacing included.
   --  @field Ink Bounds of the drawn outline (valid when Has_Ink).
   --  @field Has_Ink Whether the outline was drawn.
   --  @field Visible Whether the glyph paints.
   --  @field Vertical Whether the font writes vertically.
   --  @field Right_To_Left Whether reading order reads it against its advance:
   --  a glyph of a right-to-left segment (heuristic reading order only), so
   --  its text begins at its Baseline_End side.
   --  @field Source Where its text comes from.
   --  @field Marked_Content_Id The MCID of its innermost marked content with one, or -1.
   --  @field Run The Text_Run command of its string in the display list
   --  (Display_Lists.Element: its fill colour and size), 0 when the string
   --  lies in a form, pattern or glyph procedure the list keeps no run for.
   type Text_Cluster is record
      Text_First        : Positive := 1;
      Text_Last         : Natural := 0;
      Source_Index      : Positive := 1;
      Code              : Interfaces.Unsigned_32 := 0;
      Code_Length       : Natural := 0;
      Font              : Natural := 0;
      Glyph             : Natural := 0;
      Box               : Quad := [others => (0.0, 0.0)];
      Baseline_Start    : Geometry.Point := (0.0, 0.0);
      Baseline_End      : Geometry.Point := (0.0, 0.0);
      Advance           : Geometry.Point := (0.0, 0.0);
      Ink               : Geometry.Rectangle := ((0.0, 0.0), (0.0, 0.0));
      Has_Ink           : Boolean := False;
      Visible           : Boolean := True;
      Vertical          : Boolean := False;
      Right_To_Left     : Boolean := False;
      Source            : Mapping_Source := Unmapped;
      Marked_Content_Id : Integer := -1;
      Run               : Natural := 0;
   end record;

   --  A line (or line segment) of the text, without its line break.
   --  @field Text_First First character.
   --  @field Text_Last Last character.
   --  @field Bounds Union of its clusters' quads.
   --  @field Direction Unit vector of its writing direction.
   type Text_Line is record
      Text_First : Positive := 1;
      Text_Last  : Natural := 0;
      Bounds     : Geometry.Rectangle := ((0.0, 0.0), (0.0, 0.0));
      Direction  : Geometry.Point := (1.0, 0.0);
   end record;

   --  A word: a maximal run of non-white-space characters within a line
   --  (no dictionary segmentation, so a run of CJK ideographs is one word).
   --  @field Text_First First character.
   --  @field Text_Last Last character.
   --  @field Bounds Union of the quads of its clusters.
   type Text_Word is record
      Text_First : Positive := 1;
      Text_Last  : Natural := 0;
      Bounds     : Geometry.Rectangle := ((0.0, 0.0), (0.0, 0.0));
   end record;

   --  An owned extraction result.
   type Extracted_Text is tagged limited private;

   --  Extracts the text of a built display list.
   --  @param List A built list.
   --  @param Target Receives the result; cleared first, empty on failure.
   --  @param Messages Diagnostics and quality flags.
   --  @param Result Success; Incomplete_Text when some text is unmapped,
   --  invalid or was lost while building (an unreadable font, a dropped
   --  annotation) — the text is then returned with U+FFFD for unmapped
   --  glyphs; Resource_Limit_Exceeded; Cancelled.
   --  @param Options Order, inclusion and spacing.
   --  @param Cancel Optional cancellation token.
   procedure Extract
     (List     : Display_Lists.Display_List;
      Target   : in out Extracted_Text;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Options  : Extraction_Options := Default_Options;
      Cancel   : Cancellation.Token_Access := null)
   with Pre => List.Is_Built;

   --  Extracts the text of the clusters a canonical rectangle selects.
   --  @param List A built list.
   --  @param Region The rectangle in canonical page coordinates.
   --  @param Mode Which clusters it selects; an ActualText span is taken
   --  whole when any of its glyphs is selected.
   --  @param Target Receives the result.
   --  @param Messages Diagnostics and quality flags.
   --  @param Result As Extract; Invalid_Argument for a non-finite region.
   --  @param Options Order, inclusion and spacing.
   --  @param Cancel Optional cancellation token.
   procedure Extract_Region
     (List     : Display_Lists.Display_List;
      Region   : Geometry.Rectangle;
      Mode     : Selection_Mode;
      Target   : in out Extracted_Text;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Options  : Extraction_Options := Default_Options;
      Cancel   : Cancellation.Token_Access := null)
   with Pre => List.Is_Built;

   --  The extracted text.
   --  @param Item A result.
   --  @return Its text.
   function Text (Item : Extracted_Text) return Wide_Wide_String;

   --  The extracted text encoded as UTF-8.
   --  @param Item A result.
   --  @return Its text in UTF-8.
   function UTF_8 (Item : Extracted_Text) return Ada.Strings.UTF_Encoding.UTF_8_String;

   --  The length of the text.
   --  @param Item A result.
   --  @return Its number of characters.
   function Length (Item : Extracted_Text) return Natural;

   --  The cluster that carries a character of the text.
   --  @param Item A result.
   --  @param Index A character index, 1 .. Length.
   --  @return The first cluster (in Cluster order) whose text holds the
   --  character, or 0 for an inserted character or ActualText that no glyph
   --  carries.
   function Cluster_Of (Item : Extracted_Text; Index : Positive) return Natural
   with Pre => Index <= Length (Item);

   --  Whether a character was inserted rather than taken from a glyph.
   --  @param Item A result.
   --  @param Index A character index, 1 .. Length.
   --  @return Whether the spacing heuristics inserted the character.
   function Is_Inserted (Item : Extracted_Text; Index : Positive) return Boolean
   with Pre => Index <= Length (Item);

   --  The number of clusters (one per extracted glyph).
   --  @param Item A result.
   --  @return Its number of clusters, in output order.
   function Cluster_Count (Item : Extracted_Text) return Natural;

   --  One cluster of the result.
   --  @param Item A result.
   --  @param Index 1 .. Cluster_Count.
   --  @return The cluster.
   function Cluster (Item : Extracted_Text; Index : Positive) return Text_Cluster
   with Pre => Index <= Cluster_Count (Item);

   --  The number of lines (or line segments).
   --  @param Item A result.
   --  @return Its number of lines.
   function Line_Count (Item : Extracted_Text) return Natural;

   --  One line of the result.
   --  @param Item A result.
   --  @param Index 1 .. Line_Count.
   --  @return The line.
   function Line (Item : Extracted_Text; Index : Positive) return Text_Line
   with Pre => Index <= Line_Count (Item);

   --  The number of words.
   --  @param Item A result.
   --  @return Its number of words.
   function Word_Count (Item : Extracted_Text) return Natural;

   --  One word of the result.
   --  @param Item A result.
   --  @param Index 1 .. Word_Count.
   --  @return The word.
   function Word (Item : Extracted_Text; Index : Positive) return Text_Word
   with Pre => Index <= Word_Count (Item);

   --  Whether the extraction was complete.
   --  @param Item A result.
   --  @return Whether every glyph's text is mapped and none was lost.
   function Is_Complete (Item : Extracted_Text) return Boolean;

   --  Releases a result's storage.
   --  @param Item The result; empty afterwards.
   procedure Clear (Item : in out Extracted_Text);

private

   package Character_Vectors is new Ada.Containers.Vectors (Positive, Wide_Wide_Character);
   package Natural_Vectors is new Ada.Containers.Vectors (Positive, Natural);
   package Cluster_Vectors is new Ada.Containers.Vectors (Positive, Text_Cluster);
   package Line_Vectors is new Ada.Containers.Vectors (Positive, Text_Line);
   package Word_Vectors is new Ada.Containers.Vectors (Positive, Text_Word);

   type Extracted_Text is new Ada.Finalization.Limited_Controlled with record
      Characters : Character_Vectors.Vector;
      Owners     : Natural_Vectors.Vector;   --  per character: cluster, 0 none
      Inserted   : Natural_Vectors.Vector;   --  per character: 1 inserted, 0 not
      Clusters   : Cluster_Vectors.Vector;
      Lines      : Line_Vectors.Vector;
      Words      : Word_Vectors.Vector;
      Complete   : Boolean := True;
      Pool       : Internal.Budgets.Pool;
   end record;

   --  Releases the result's storage, as Clear.
   --  @param Item The result being finalized.
   overriding procedure Finalize (Item : in out Extracted_Text);

end Pdflib.Text;
