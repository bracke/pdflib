--  @summary
--  Tiny font programs built in memory for the font tests.
--
--  @description
--  Every font has units per em 1000 and these glyphs, whose outlines the
--  tests know exactly:
--
--  * glyph 1: a square, (100,0)-(600,500), advance 700;
--  * glyph 2: a triangle (0,0) (500,0) (250,500), advance 600;
--  * glyph 3: a composite (TrueType) of glyph 1 and glyph 2 moved by
--    (700, 0), advance 1300; in CFF a cubic arch over (0,0)-(500,0) drawn
--    by a global subroutine that a global subroutine calls (nesting 2);
--  * glyph 4: a quadratic arch (TrueType) through (250,500) off-curve; in
--    CFF a small square (50,0)-(150,100) named "custom.glyph";
--  * glyph 5: an empty space, advance 250.
--
--  The bytes are returned as a String of Latin-1 characters, as the PDF
--  writer takes stream data.
package Pdflib.Testing.Font_Builder is

   --  Which character maps a TrueType font has.
   --  @value Unicode_And_Mac (3,1) for U+0020 and U+0041 .. U+0044, and (1,0)
   --  for the same codes.
   --  @value Mac_Only Only the (1,0) map.
   --  @value Symbol_Only Only a (3,0) map, for U+F020 and U+F041 .. U+F044.
   --  @value No_Cmap No cmap table at all (as CIDFontType2 programs often are).
   --  @value CJK_Unicode Only (3,1), for U+3042 (glyph 1), U+65E5 (glyph 2),
   --  U+672C (glyph 4) and U+D55C (glyph 1): a stand-in CJK font.
   --  @value Unicode_Trimmed (3,1) format 6 (a trimmed table) for U+0020 and U+0041 .. U+0044.
   --  @value Unicode_Groups One format 12 subtable as both (3,1) and (3,10): U+0020, U+0041 and U+0042 as
   --  Unicode_And_Mac, and U+1F600 and U+1F601 for glyphs 3 and 4.
   --  @value Unicode_Glyph_Array (3,1) format 4 whose segment U+0041 .. U+0045 maps through the glyph
   --  index array (glyphs 1 .. 4, and none for U+0045).
   --  @value Stamp_Unicode One format 12 subtable as both (3,1) and (3,10): U+0020 to glyph 5, the digits U+0030 .. U+0039 each
   --  to glyph 1, U+03A9 (Greek omega) to glyph 2 and U+05D0 (Hebrew alef) to glyph 3: a stand-in font for stamps
   --  in other alphabets.
   type Cmap_Kind is (Unicode_And_Mac, Mac_Only, Symbol_Only, No_Cmap, CJK_Unicode, Unicode_Trimmed, Unicode_Groups,
                      Unicode_Glyph_Array, Stamp_Unicode);

   --  A TrueType (glyf) font.
   --  @param Maps Its character maps.
   --  @param Corrupt_Glyph When nonzero, that glyph's contour end points
   --  decrease (malformed).
   --  @param Vertical_Forms Whether a GSUB table substitutes glyph 2 for
   --  glyph 1 under the 'vert' feature of the DFLT script (a vertical form);
   --  only with a cmap.
   --  @param Language_Forms Whether a GSUB table (taking the place of Vertical_Forms' one) substitutes, under
   --  'vert' of the DFLT script, glyph 1 for glyph 2 in the default language system, glyph 4 in
   --  the JAN language system and glyph 3 in the ZHH one; only with a cmap.
   --  @return The font file.
   function TrueType (Maps : Cmap_Kind := Unicode_And_Mac; Corrupt_Glyph : Natural := 0;
                      Vertical_Forms : Boolean := False; Language_Forms : Boolean := False) return String;

   --  A TrueType collection (.ttc) of two faces, First being face 0.
   --  @param First A font file from this package.
   --  @param Second Another.
   --  @return The collection file.
   function Collection (First, Second : String) return String;

   --  A bare name-keyed CFF font: glyphs .notdef, A, B, C, custom.glyph,
   --  space, with a custom built-in encoding A=65, B=66, C=67, space=32,
   --  custom.glyph=97.
   --  @return The CFF bytes.
   function Name_Keyed_CFF return String;

   --  A bare CID-keyed CFF font (Adobe-Identity-0): glyph 1 is CID 100,
   --  glyph 2 CID 200, glyph 3 CID 300, glyph 4 CID 400, glyph 5 CID 1.
   --  @return The CFF bytes.
   function CID_Keyed_CFF return String;

   --  A Type 1 font as a PDF FontFile stream (clear text, eexec part,
   --  trailer) with the glyphs and built-in encoding of Name_Keyed_CFF; C's
   --  arch is drawn by subroutine 5, which subroutine 6 calls (nesting 2).
   --  @param Hexadecimal Whether the eexec part is hexadecimal.
   --  @return The program.
   function Type1 (Hexadecimal : Boolean := False) return String;

   --  @return The length of Type1's clear text, its /Length1.
   function Type1_Clear_Length return Natural;

   --  Sample values of a PNG image, row by row, channel by channel.
   type Sample_Array is array (Positive range <>) of Natural;

   --  A PNG file: the samples packed at Depth bits, each row filtered with
   --  Filter (0 .. 4; 5 cycles through all five; 6 or more writes that
   --  invalid filter type over unfiltered bytes), Adam7 when Interlaced, the
   --  data in stored deflate blocks split over two IDAT chunks.
   --  @param Width Columns.
   --  @param Height Rows.
   --  @param Colour_Type 0, 2, 3, 4 or 6.
   --  @param Depth Bits per sample.
   --  @param Samples Width * Height * channels values.
   --  @param Palette PLTE's data, or "".
   --  @param Transparency tRNS's data, or "".
   --  @param Interlaced Whether Adam7 is used.
   --  @param Filter The row filter.
   --  @param Extra Chunks put after IHDR.
   --  @return The PNG file.
   function PNG
     (Width, Height, Colour_Type, Depth : Natural; Samples : Sample_Array; Palette : String := "";
      Transparency : String := ""; Interlaced : Boolean := False; Filter : Natural := 0;
      Extra : String := "") return String;

   --  @param Kind A chunk type.
   --  @param Data Its data.
   --  @return The chunk, with its length and CRC.
   function PNG_Chunk (Kind, Data : String) return String;

   --  Where a bitmap font keeps its glyphs.
   --  @enum Coverage_Strike An EBLC/EBDT strike, 1 bit.
   --  @enum CBDT_Strike A CBLC/CBDT strike of RGBA PNG.
   --  @enum Sbix_Strike An sbix strike of a palette PNG, interlaced.
   --  @enum Sbix_Jpeg_Strike An sbix strike of a baseline JPEG (jpeglib's encoder).
   --  @enum Sbix_Tiff_Strike An sbix strike of an uncompressed big-endian RGB TIFF.
   type Bitmap_Kind is (Coverage_Strike, CBDT_Strike, Sbix_Strike, Sbix_Jpeg_Strike, Sbix_Tiff_Strike);

   --  A Width x Height uncompressed 8-bit TIFF, one strip: big-endian RGB, or
   --  little-endian RGBA with unassociated alpha when Alpha. Pixels holds 3
   --  (or 4) bytes per pixel, rows top first. Orientation is the tag's value;
   --  Strip_Past moves the strip past the end of the file; Compression is the tag's value
   --  (the data stays uncompressed).
   function TIFF
     (Width, Height : Positive;
      Pixels        : String;
      Alpha         : Boolean := False;
      Orientation   : Positive := 1;
      Strip_Past    : Boolean := False;
      Compression   : Positive := 1) return String;

   --  A Width x Height baseline JPEG (quality 95) of Pixels, from jpeglib's encoder: Components 1 (grey),
   --  3 (RGB) or 4 (CMYK) bytes per pixel.
   function JPEG (Width, Height : Positive; Pixels : String; Components : Positive := 3) return String;

   --  A bitmap-only TrueType font (no glyf), with the tables and cmap of
   --  TrueType: one strike at 10 ppem in which glyph 1 is a 5 x 5 square
   --  (opaque, or opaque red in colour) with its left edge 1 pixel and its top
   --  5 pixels from the origin, so filling (100,0)-(600,500) in 1000 units;
   --  glyphs 2 .. 5 have no bitmap.
   --  @param Kind Its strike.
   --  @param Corrupt Whether glyph 1's image is cut short (coverage) or its
   --  PNG's CRC is wrong (colour).
   --  @return The font file.
   function Bitmap_Font (Kind : Bitmap_Kind; Corrupt : Boolean := False) return String;

   --  The font of Bitmap_Font's sbix strikes, glyph 1's picture being Picture
   --  with its four-character graphic type Tag.
   function Sbix_Font (Tag, Picture : String) return String;

   --  A CFF2 table with the glyphs of Name_Keyed_CFF (no names, no
   --  encoding): an item variation store with one region, and glyph 1
   --  moves to its start through a blend whose delta the default instance
   --  ignores; glyph 3's arch is drawn by global subroutine 1, which
   --  global subroutine 0 calls (nesting 2).
   --  @return The CFF2 bytes.
   function CFF2 return String;

   --  A CFF2 table wrapped as an OpenType font with a (3,1) cmap.
   --  @param Table A CFF2 table from this package.
   --  @return The OpenType font file.
   function OpenType_CFF2 (Table : String) return String;

   --  The same CFF wrapped as an OpenType font with a (3,1) cmap.
   --  @param CFF A bare CFF from this package.
   --  @return The OpenType font file.
   function OpenType (CFF : String) return String;

end Pdflib.Testing.Font_Builder;
