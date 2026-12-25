with Ada.Containers.Vectors;

--  @summary
--  Unicode case folding, NFC, NFKC and white-space normalization with origins.
--
--  @description
--  Narrowly scoped Unicode support for search (implementation plan §14),
--  from the pinned Unicode Character Database 17.0.0 compiled into
--  Unicode_Data: full case folding (CaseFolding status C and F, optionally
--  with status T for Turkic languages), canonical and compatibility
--  decomposition, canonical ordering and canonical composition (NFD, NFC,
--  NFKD and NFKC per UAX #15, Hangul algorithmically), White_Space and a
--  word-character class. Normalize keeps, for every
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
   --  @param Turkic Whether the CaseFolding status T entries replace the C
   --  and F ones of the same code points (U+0049 to U+0131, U+0130 to U+0069).
   procedure Fold (C : Code_Point; Into : out Folding; Count : out Positive; Turkic : Boolean := False);

   --  The transformations Normalize applies, in this order:
   --  * decomposition (NFC: canonical; NFKC: compatibility, or canonical
   --    when Fold is set too);
   --  * case folding (Fold), each folding decomposed again (canonically with
   --    NFC, by compatibility with NFKC); with NFKC folded and decomposed
   --    twice, so that NFKC and Fold give the compatibility caseless form
   --    NFKD (toCasefold (NFKD (toCasefold (NFD (X))))) of Unicode §3.13
   --    D146, and NFC and Fold the canonical caseless form NFD (toCasefold
   --    (NFD (X))) of D145. With Turkic, status T replaces C and F, and an
   --    I followed by U+0307 with no intervening character of class 0 or 230
   --    folds to i without that dot (the Turkic lowercase mapping of
   --    SpecialCasing), so I + U+0307 and its canonical equivalent U+0130
   --    fold alike;
   --  * canonical ordering, then canonical composition (NFC or NFKC), unless
   --    Decompose_Only is set (the result is then NFD or NFKD);
   --  * each maximal run of White_Space characters becomes one U+0020
   --    (Whitespace).
   --  NFKC includes everything NFC does.
   type Transform is record
      Fold           : Boolean := False;
      NFC            : Boolean := False;
      Whitespace     : Boolean := False;
      NFKC           : Boolean := False;
      Turkic         : Boolean := False;
      Decompose_Only : Boolean := False;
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
   --  @param Output The normalized text with origins; cleared first. Every
   --  step maps one unit to units with its origin, except composition and
   --  white-space collapsing, whose unit covers all the units it replaces,
   --  and the Turkic I + U+0307 rule, whose i covers both. Its length is at
   --  most 18 times the input's (the longest decomposition, U+FDFA; checked
   --  over every code point under every transformation by the tests).
   procedure Normalize (Input : Wide_Wide_String; Options : Transform; Output : out Unit_Vectors.Vector);

end Pdflib.Internal.Unicode;
