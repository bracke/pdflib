with Ada.Strings.Unbounded;

--  P15-04: the representative corpus of tests/fixtures/corpus (provenance in
--  tests/fixtures/MANIFEST.md) and its reviewed per-page outcomes.
--
--  Every page of every document is listed, including those pdflib cannot
--  draw or rejects, with the reason. Pixel baselines are grayscale PGM files
--  at Baseline_DPI in corpus/baselines, recorded once from renders reviewed
--  against an independent renderer and frozen; the suite compares, it never
--  records (only Record_Baseline writes, when the suite is run with
--  PDFLIB_CORPUS_RECORD=1, and that run fails on purpose).
package Pdflib.Testing.Corpus is

   use Ada.Strings.Unbounded;

   function "+" (Text : String) return Unbounded_String renames To_Unbounded_String;

   --  @field Document File name in tests/fixtures/corpus.
   --  @field Page Page number.
   --  @field Best Status of a Best_Effort build.
   --  @field Strict Status of a Strict build.
   --  @field Text Status of extraction from the Best_Effort list (when built).
   --  @field Reasons The distinct warning and error diagnostics of the
   --  Best_Effort build, as identifiers separated by spaces, sorted.
   --  @field Lines Text that must appear in reading order, pieces separated by '|'.
   --  @field Review What was reviewed and why the outcome is expected.
   type Page_Outcome is record
      Document : Unbounded_String;
      Page     : Positive := 1;
      Best     : Status := Success;
      Strict   : Status := Success;
      Text     : Status := Success;
      Reasons  : Unbounded_String;
      Lines    : Unbounded_String;
      Review   : Unbounded_String;
   end record;

   type Outcome_List is array (Positive range <>) of Page_Outcome;

   function Outcomes return Outcome_List;

   Baseline_DPI : constant := 24.0;

   --  Largest mean absolute difference (of 255) and largest share of pixels
   --  differing by more than 32 that a render may have from its baseline.
   Mean_Tolerance  : constant := 0.5;
   Pixel_Tolerance : constant := 0.002;

   --  @param Gray A grayscale raster, rows top to bottom.
   --  @param Width Columns.
   --  @param Height Rows.
   --  @return It as a binary PGM file (octets as characters).
   function To_PGM (Gray : String; Width, Height : Natural) return String;

end Pdflib.Testing.Corpus;
