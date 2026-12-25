with Ada.Containers.Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Pdflib.Internal.Fonts;

--  @summary
--  Text for appearances drawn from an annotation's entries (SPECIFICATION
--  D21): default appearance strings, plain text, encoding into a simple
--  font and line layout.
--
--  @description
--  Nothing here is executed or interpreted beyond the fixed rules below.
--  A default appearance string (/DA) is read by a strict mini-parser that
--  knows numbers, names and the operators Tf, g, rg and k; any other
--  operator is skipped with its operands, and any other token (strings,
--  arrays, dictionaries) makes the string malformed. Rich text (/RC) is
--  reduced to its character data: tags are dropped, the five predefined
--  XML entities and numeric character references are decoded, the end of a
--  p or div element and a br element break the line; nothing else of the
--  markup is used. Text is encoded into the single-byte codes of a loaded
--  simple font through the font's own code-to-Unicode mapping (ToUnicode,
--  else its encoding's glyph names and the Adobe Glyph List): a character
--  without a code is shown as '?' when the font can show '?', else
--  skipped, and reported. Widths are the font's (its /Widths, else the
--  standard 14 metrics), never guessed.
package Pdflib.Internal.Appearance_Text is

   use Ada.Strings.Unbounded;

   --  What a /DA string sets.
   --  @field Font_Name The resource name of the last Tf ("" when none).
   --  @field Size The font size of the last Tf (0: automatic).
   --  @field Fill The last colour as a fill operator ("" when none), such as "0 0 1 rg".
   --  @field Stroke The same colour as a stroke operator, such as "0 0 1 RG".
   type Default_Appearance is record
      Font_Name : Unbounded_String;
      Size      : Long_Float := 0.0;
      Fill      : Unbounded_String;
      Stroke    : Unbounded_String;
   end record;

   --  Reads a default appearance string.
   --  @param Bytes The string's bytes.
   --  @param Value What it sets (fields keep their defaults when absent).
   --  @param Valid False when it holds a token outside the mini-parser's syntax,
   --  a size outside 0 .. 10_000 or a colour component outside 0 .. 1.
   procedure Parse_DA (Bytes : Byte_Array; Value : out Default_Appearance; Valid : out Boolean);

   --  The standard 14 font a /DA resource name suggests: the Acrobat names
   --  Helv, HeBo, HeOb, HeBO, TiRo, TiBo, TiIt, TiBI, Cour, CoBo, CoOb, CoBO,
   --  Symb and ZaDb, or a standard 14 name or alias itself; else Helvetica.
   --  @param Resource_Name The name.
   --  @return A standard 14 BaseFont name.
   function Standard_Name (Resource_Name : String) return String;

   --  The character data of rich text (see the package description).
   --  @param Rich The decoded rich text string.
   --  @return Its plain text, with line feeds for paragraph and br breaks.
   function Plain_Text (Rich : Wide_Wide_String) return Wide_Wide_String;

   --  The label of a Stamp annotation's icon name.
   --  @param Name The /Name.
   --  @return The uppercase words of a standard stamp name ("NOT APPROVED"), else Name itself.
   function Stamp_Label (Name : String) return String;

   --  The colour of a Stamp annotation's label and frame (SPECIFICATION D21).
   --  @param Name The /Name.
   --  @return Three components "r g b".
   function Stamp_Colour (Name : String) return String;

   --  The codes a font gives Unicode characters, and their widths.
   type Encoder is private;

   --  Builds the encoder of a loaded font: a simple font (Type3 included) or
   --  a horizontal composite font, whose two-byte codes are searched
   --  (SPECIFICATION D38).
   --  @param Item The encoder.
   --  @param Face A loaded font, not vertical.
   procedure Build (Item : out Encoder; Face : Fonts.Font)
   with Pre => not Fonts.Vertical (Face);

   --  Builds an encoder that takes characters below 256 as codes
   --  themselves (check box and radio button marks in ZapfDingbats).
   --  @param Item The encoder.
   --  @param Face A loaded simple font.
   procedure Build_Direct (Item : out Encoder; Face : Fonts.Font)
   with Pre => not Fonts.Is_Composite (Face);

   --  One shown code, a space or a line break.
   --  @enum Normal A code shown.
   --  @enum Space A code shown where a line may break.
   --  @enum Break A forced line break (no code).
   type Glyph_Kind is (Normal, Space, Break);

   --  A glyph of encoded text.
   --  @field Kind Normal, Space or Break.
   --  @field Code The font code (Normal and Space).
   --  @field Wide Whether the code has two bytes (a composite font).
   --  @field Width The advance in thousandths of the font size.
   type Glyph is record
      Kind  : Glyph_Kind := Normal;
      Code  : Natural range 0 .. 65_535 := 0;
      Wide  : Boolean := False;
      Width : Long_Float := 0.0;
   end record;

   package Glyph_Vectors is new Ada.Containers.Vectors (Positive, Glyph);

   --  Encodes text.
   --  @param Item The encoder.
   --  @param Text The text.
   --  @param Lines Whether CR, LF and CR LF break the line (else they are spaces).
   --  @param Glyphs The glyphs.
   --  @param Missing Whether a character had no code (shown as '?' or skipped).
   procedure Encode
     (Item    : Encoder;
      Text    : Wide_Wide_String;
      Lines   : Boolean;
      Glyphs  : out Glyph_Vectors.Vector;
      Missing : out Boolean);

   --  A line of encoded text: Glyphs (First .. Last), Last < First when empty.
   --  @field First The first glyph.
   --  @field Last The last glyph.
   type Line is record
      First : Positive := 1;
      Last  : Natural := 0;
   end record;

   package Line_Vectors is new Ada.Containers.Vectors (Positive, Line);

   --  Breaks glyphs into lines no wider than Width: at forced breaks, and,
   --  when Wrap, at spaces before a word that would overflow (a word wider
   --  than a line is broken between glyphs). Spaces at a wrapped line's
   --  end are left out.
   --  @param Glyphs The glyphs.
   --  @param Width The line width in thousandths of the font size.
   --  @param Wrap Whether lines wrap.
   --  @return The lines.
   function Layout (Glyphs : Glyph_Vectors.Vector; Width : Long_Float; Wrap : Boolean) return Line_Vectors.Vector;

   --  @param Glyphs The glyphs.
   --  @param Item A line of them.
   --  @return Its width in thousandths of the font size.
   function Width_Of (Glyphs : Glyph_Vectors.Vector; Item : Line) return Long_Float;

   --  @param Glyphs The glyphs.
   --  @param Item A line of them.
   --  @return Its codes as a hexadecimal string operand ("<...>").
   function Hex (Glyphs : Glyph_Vectors.Vector; Item : Line) return String;

private

   type Width_Table is array (Byte) of Long_Float;

   use type Byte;

   --  A code that shows one character: its value, width and whether the
   --  font has its glyph (not .notdef).
   type Code_Entry is record
      Code  : Natural range 0 .. 65_535 := 0;
      Width : Long_Float := 0.0;
      Found : Boolean := False;
   end record;

   package Code_Maps is new Ada.Containers.Ordered_Maps (Natural, Code_Entry);

   --  Codes (S) is the lowest code that shows only the character S, one with
   --  its glyph preferred; Direct: characters below 256 are their own codes;
   --  Wide: the codes have two bytes.
   type Encoder is record
      Direct : Boolean := False;
      Wide   : Boolean := False;
      Codes  : Code_Maps.Map;
      Widths : Width_Table := [others => 0.0];
   end record;

end Pdflib.Internal.Appearance_Text;
