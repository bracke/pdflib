with Ada.Containers.Vectors;

--  @summary
--  Unicode case folding, NFC and white-space normalization with origins.
--
--  @description
--  Narrowly scoped Unicode support for search (implementation plan §14),
--  from the pinned Unicode Character Database 17.0.0 compiled into
--  Unicode_Data: full case folding (CaseFolding status C and F, no Turkic
--  special casing), canonical decomposition, canonical ordering and
--  canonical composition (NFD and NFC per UAX #15, Hangul algorithmically),
--  White_Space and a word-character class. Normalize keeps, for every
--  output scalar, the range of input characters it came from, so a match in
--  normalized text maps back to the original characters (and through them to
--  clusters and quads).
package Pdflib.Internal.Unicode is

   --  The Unicode version of the data.
   function Version return String;

   --  A code point of the input or output (0 .. 16#10FFFF#).
   subtype Code_Point is Natural range 0 .. 16#10FFFF#;

   --  @param C A code point.
   --  @return Its canonical combining class (0 for starters).
   function Combining_Class (C : Code_Point) return Natural;

   --  @param C A code point.
   --  @return Whether it has the White_Space property.
   function Is_White (C : Code_Point) return Boolean;

   --  @param C A code point.
   --  @return Whether it is a word character: General_Category L*, M*, N* or Pc.
   function Is_Word (C : Code_Point) return Boolean;

   --  A full case folding: one to three code points.
   type Folding is array (1 .. 3) of Code_Point;

   --  @param C A code point.
   --  @param Into Its full case folding (C itself when it has none).
   --  @param Count The folding's length.
   procedure Fold (C : Code_Point; Into : out Folding; Count : out Positive);

   --  The transformations Normalize applies, in this order: canonical
   --  decomposition (NFC), case folding (Fold, then decomposed again with
   --  NFC), canonical composition (NFC), then each maximal run of
   --  White_Space characters becomes one U+0020 (Whitespace).
   type Transform is record
      Fold       : Boolean := False;
      NFC        : Boolean := False;
      Whitespace : Boolean := False;
   end record;

   --  One output scalar and the input characters (First .. Last, indices
   --  into the input) it came from.
   type Unit is record
      Value : Code_Point := 0;
      First : Positive := 1;
      Last  : Positive := 1;
   end record;

   package Unit_Vectors is new Ada.Containers.Vectors (Positive, Unit);

   --  @param Input Text; characters outside 0 .. 16#10FFFF# are invalid
   --  and never occur in pdflib text.
   --  @param Options The transformations.
   --  @param Output The normalized text with origins; cleared first. Its
   --  length is at most 3 * 18 times the input's (the longest
   --  decomposition is 18 code points, a folding at most 3).
   procedure Normalize (Input : Wide_Wide_String; Options : Transform; Output : out Unit_Vectors.Vector);

end Pdflib.Internal.Unicode;
