--  @summary
--  Unicode text search over pages, with the quads of every match.
--
--  @description
--  Find searches the text of a page range (each page built and its text
--  extracted with the options' order and inclusion, see Pdflib.Text) or of
--  one built display list. The query and the page text are compared after
--  the same optional transformations, in this order: canonical
--  decomposition (compatibility decomposition with Normalize_NFKC), full
--  Unicode case folding (Unicode 17.0.0 CaseFolding status C and F, not
--  locale-dependent unless Turkic_Folding selects the status T dotless-i
--  entries), canonical composition (NFC, or NFKC), and white-space
--  normalization, which turns
--  every run of White_Space characters, including the line breaks
--  extraction inserts between lines, into one space. Without any option the
--  comparison is literal and case-sensitive. A match never crosses a page;
--  it crosses a line only through white-space normalization.
--
--  Matching is linear (Knuth-Morris-Pratt over the normalized page) and
--  leftmost, non-overlapping. Whole_Word requires that a match start and
--  end on word boundaries of the page's original text and cover its
--  original characters wholly (a match of half of a folded or decomposed
--  character is not whole). The boundaries are those of the UAX #29
--  default rules (Unicode 17.0.0), which keep "can't", "3.14", "e.g" and
--  "foo.bar" one word and put a boundary around every Han ideograph and
--  Hiragana (Katakana runs stay one word); runs of Thai, Lao, Khmer and
--  Myanmar are divided into words with ICU's dictionaries, as ICU 79.1
--  does.
--
--  Every match keeps the original characters it covers (each normalized
--  scalar maps back to the characters it came from), and through them the
--  quads of every cluster carrying those characters, so a match inside a
--  ligature or an ActualText span reports that whole cluster group.
--
--  Results are bounded by Max_Matches (and the profile's Search_Matches).
--  When the bound stops a search before its range ends, the result is
--  Truncated and Next is a cursor from which a new Find continues exactly
--  where it stopped: text extraction is deterministic, so the same document
--  and options give the same continuation.

with Pdflib.Cancellation;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Text;

private with Ada.Containers.Vectors;
private with Ada.Finalization;
private with Pdflib.Internal.Budgets;

package Pdflib.Search is

   --  The longest query accepted, in characters.
   Max_Query_Length : constant := 1_024;

   --  How Find compares, orders and bounds; every comparison option is off by default.
   --  @field Case_Fold Compare under full Unicode case folding.
   --  @field Normalize_NFC Compare canonically equivalent text as equal.
   --  @field Normalize_NFKC Compare compatibility-equivalent text (UAX #15
   --  NFKC: ligatures, full-width and superscript forms, compatibility jamo,
   --  squared units such as U+338F as their plain letters) as equal; implies
   --  Normalize_NFC. With Case_Fold the comparison is compatibility caseless
   --  matching (Unicode §3.13 D146).
   --  @field Turkic_Folding With Case_Fold, fold I to dotless i and I with
   --  dot above (or I followed by U+0307) to i, as CaseFolding status T
   --  specifies for Turkish and Azerbaijani; no effect without Case_Fold.
   --  @field Normalize_Whitespace Compare every white-space run as one space.
   --  @field Whole_Word Accept only matches that start and end on word boundaries.
   --  @field Order Text order of the searched text (reading order by default).
   --  @field Include_Invisible Whether text that paints nothing (an OCR
   --  layer) is searched. Hidden optional content is never searched.
   --  @field Max_Matches The most matches returned, 0 for the profile's
   --  Search_Matches (a larger value is capped by it).
   --  @field Mode How each page of a document is built.
   type Search_Options is record
      Case_Fold            : Boolean := False;
      Normalize_NFC        : Boolean := False;
      Normalize_NFKC       : Boolean := False;
      Turkic_Folding       : Boolean := False;
      Normalize_Whitespace : Boolean := False;
      Whole_Word           : Boolean := False;
      Order                : Text.Text_Order := Text.Reading_Order;
      Include_Invisible    : Boolean := True;
      Max_Matches          : Natural := 0;
      Mode                 : Display_Lists.Build_Mode := Display_Lists.Best_Effort;
   end record;

   --  Literal, case-sensitive comparison in reading order, invisible text
   --  included, the profile's match bound, Best_Effort builds.
   Default_Options : constant Search_Options := (others => <>);

   --  Where a search continues: page and the character position (in that
   --  page's extracted text) after which matches are taken.
   --  @field Page The page, 0 for the start of the range.
   --  @field After Matches beginning after this character are taken.
   type Search_Cursor is record
      Page  : Natural := 0;
      After : Natural := 0;
   end record;

   --  The start of the range.
   From_Start : constant Search_Cursor := (Page => 0, After => 0);

   --  One match.
   --  @field Page The page.
   --  @field Text_First First character of the match in the page's text
   --  (extracted with the search's order and inclusion).
   --  @field Text_Last Last character.
   type Match is record
      Page       : Positive := 1;
      Text_First : Positive := 1;
      Text_Last  : Natural := 0;
   end record;

   --  An owned search result.
   type Search_Result is tagged limited private;

   --  Searches the pages First_Page .. Last_Page of Doc.
   --  @param Doc An open document.
   --  @param Query The text searched for, 1 .. Max_Query_Length characters.
   --  @param First_Page First page searched.
   --  @param Last_Page Last page searched.
   --  @param Target Receives the matches; cleared first, empty on failure.
   --  @param Messages Diagnostics of the search and of the pages' builds
   --  and extractions (bounded).
   --  @param Result Success; Incomplete_Text when some searched text is
   --  unmapped or was lost (the matches found are returned); Invalid_Argument
   --  for an empty or too long query, a page range outside the document or
   --  a cursor outside the range; any failure of a page's build or
   --  extraction; Resource_Limit_Exceeded; Cancelled.
   --  @param Options Comparison, order and bounds.
   --  @param From Where to continue (From_Start, or a result's Next).
   --  @param Cancel Optional cancellation token.
   procedure Find
     (Doc        : Documents.Document;
      Query      : Wide_Wide_String;
      First_Page : Positive;
      Last_Page  : Positive;
      Target     : in out Search_Result;
      Messages   : out Diagnostics.Diagnostic_List;
      Result     : out Status;
      Options    : Search_Options := Default_Options;
      From       : Search_Cursor := From_Start;
      Cancel     : Cancellation.Token_Access := null)
   with Pre => Doc.Is_Open;

   --  Searches the text of one built display list (its page).
   --  @param List A built list.
   --  @param Query The text searched for.
   --  @param Target Receives the matches.
   --  @param Messages Diagnostics.
   --  @param Result As the document form.
   --  @param Options Comparison, order and bounds (Mode is not used).
   --  @param From Where to continue: page 0 or the list's page.
   --  @param Cancel Optional cancellation token.
   procedure Find
     (List     : Display_Lists.Display_List;
      Query    : Wide_Wide_String;
      Target   : in out Search_Result;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Options  : Search_Options := Default_Options;
      From     : Search_Cursor := From_Start;
      Cancel   : Cancellation.Token_Access := null)
   with Pre => List.Is_Built;

   --  The number of matches found.
   --  @param Item A result.
   --  @return Its number of matches.
   function Match_Count (Item : Search_Result) return Natural;

   --  One match, in the order found (by page, then text position).
   --  @param Item A result.
   --  @param Index 1 .. Match_Count.
   --  @return The match.
   function Get (Item : Search_Result; Index : Positive) return Match
   with Pre => Index <= Match_Count (Item);

   --  The text a match covers.
   --  @param Item A result.
   --  @param Index 1 .. Match_Count.
   --  @return The original text the match covers.
   function Matched_Text (Item : Search_Result; Index : Positive) return Wide_Wide_String
   with Pre => Index <= Match_Count (Item);

   --  The number of quads of a match.
   --  @param Item A result.
   --  @param Index 1 .. Match_Count.
   --  @return The number of clusters (and quads) the match covers.
   function Quad_Count (Item : Search_Result; Index : Positive) return Natural
   with Pre => Index <= Match_Count (Item);

   --  One quad of a match, in canonical page coordinates.
   --  @param Item A result.
   --  @param Index 1 .. Match_Count.
   --  @param Part 1 .. Quad_Count, in text order.
   --  @return The canonical quad of that cluster.
   function Quad (Item : Search_Result; Index, Part : Positive) return Text.Quad
   with Pre => Index <= Match_Count (Item) and then Part <= Quad_Count (Item, Index);

   --  The cluster behind one quad of a match.
   --  @param Item A result.
   --  @param Index 1 .. Match_Count.
   --  @param Part 1 .. Quad_Count.
   --  @return The cluster's index in the page's extracted text.
   function Cluster_Index (Item : Search_Result; Index, Part : Positive) return Positive
   with Pre => Index <= Match_Count (Item) and then Part <= Quad_Count (Item, Index);

   --  Whether the result was cut off by the match bound.
   --  @param Item A result.
   --  @return Whether the match bound stopped the search before its range ended.
   function Truncated (Item : Search_Result) return Boolean;

   --  Where a truncated search continues.
   --  @param Item A truncated result.
   --  @return The cursor to continue from.
   function Next (Item : Search_Result) return Search_Cursor
   with Pre => Truncated (Item);

   --  Whether the searched text was complete.
   --  @param Item A result.
   --  @return Whether all searched text was mapped and none was lost.
   function Is_Complete (Item : Search_Result) return Boolean;

   --  Releases a result's storage.
   --  @param Item The result; empty afterwards.
   procedure Clear (Item : in out Search_Result);

private

   type Match_Record is record
      Value      : Match;
      Chars_First : Positive := 1;   --  in Characters
      Chars_Count : Natural := 0;
      Parts_First : Positive := 1;   --  in Quads and Clusters
      Parts_Count : Natural := 0;
   end record;

   package Match_Vectors is new Ada.Containers.Vectors (Positive, Match_Record);
   package Character_Vectors is new Ada.Containers.Vectors (Positive, Wide_Wide_Character);
   package Quad_Vectors is new Ada.Containers.Vectors (Positive, Text.Quad, Text."=");
   package Natural_Vectors is new Ada.Containers.Vectors (Positive, Natural);

   type Search_Result is new Ada.Finalization.Limited_Controlled with record
      Matches    : Match_Vectors.Vector;
      Characters : Character_Vectors.Vector;
      Quads      : Quad_Vectors.Vector;
      Clusters   : Natural_Vectors.Vector;
      Cut        : Boolean := False;
      Resume     : Search_Cursor;
      Complete   : Boolean := True;
      Pool       : Internal.Budgets.Pool;
   end record;

   --  Releases the result's storage, as Clear.
   --  @param Item The result being finalized.
   overriding procedure Finalize (Item : in out Search_Result);

end Pdflib.Search;
