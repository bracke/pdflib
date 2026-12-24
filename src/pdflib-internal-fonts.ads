with Interfaces;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Geometry;
with Pdflib.Internal.CMaps;
with Pdflib.Internal.Font_Substitutes;
with Pdflib.Internal.Image_Cache;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;
private with Ada.Containers.Ordered_Maps;
private with Ada.Containers.Vectors;
private with Ada.Finalization;
private with Pdflib.Internal.Budgets;
private with Pdflib.Internal.Glyph_Names;
private with Textrender.Fonts;

--  @summary
--  PDF fonts: font dictionaries, glyph selection, widths and outlines.
--
--  @description
--  A Font is loaded from a font dictionary (ISO 32000-2 §9.6, §9.7) and maps
--  the character codes of shown strings to glyphs of a font program read by
--  textrender from bounded memory:
--
--  * Simple fonts (Type1, MMType1, TrueType): one-byte codes through
--    /Encoding (a base encoding and /Differences) or the program's built-in
--    encoding; TrueType glyphs through the font's (3,1), (1,0) or (3,0) cmap
--    following §9.6.5.4; widths from /Widths, else the standard 14 metrics,
--    else /MissingWidth.
--  * Composite fonts (Type0): codes through the /Encoding CMap (Identity-H/V,
--    a bundled predefined map or an embedded stream), CIDs to glyphs through
--    /CIDToGIDMap (CIDFontType2) or the CFF charset (CIDFontType0), widths
--    from /W and /DW, vertical metrics from /W2 and /DW2.
--
--  Embedded programs: FontFile (Type 1, read by textrender's Load_Type1 with
--  the stream's /Length1; no PostScript is run), FontFile2 (TrueType),
--  FontFile3 /Type1C, /CIDFontType0C and /OpenType. A TrueType or OpenType
--  program with bitmaps and no outlines (EBLC/EBDT, CBDT/CBLC or sbix) is a
--  bitmap font: its glyphs come through the cmap as TrueType glyphs do, and
--  are drawn as images (Is_Bitmap, Bitmap). A simple font with no embedded
--  program uses a substitute from the caller's standard font directory (the
--  URW base35 OpenType files under their own names); the substitute's glyphs
--  are placed by the PDF's widths. A CID font with no embedded program uses
--  the caller's font for its collection and style (SPECIFICATION D31): a
--  CID's glyph is the substitute's glyph for the CID's Unicode value (the
--  Adobe-*-UCS2 collection map, else /ToUnicode, else a Uni... encoding's
--  code), stretched horizontally to the PDF's width (Glyph_Code.Stretch).
--  The document never chooses a path.
--
--  Type3 fonts: a code's glyph is the /CharProcs procedure its /Encoding
--  names; the content compiler runs that procedure (Is_Type3, Procedure_Of,
--  Type3_Resources, Font_Matrix). Their widths are in glyph space.
--
--  A font whose glyphs cannot be drawn (a Type 1 program in a composite font, no substitute) still loads
--  without a program (Has_Program is False): its codes, widths and text
--  mapping work, so text is placed and extracted, and the caller reports
--  the glyphs it cannot draw.
--
--  Text mapping (Map_Text), in order: /ToUnicode; the code itself for the
--  predefined Uni...-UCS2/-UTF16 encodings; the bundled collection map of an
--  Adobe-GB1/CNS1/Japan1/Korea1 CID font; the glyph name of a simple font's
--  code; the program's own (3,1)/(3,10) cmap inverted, where exactly one
--  scalar maps to the glyph. Nothing else is guessed.
package Pdflib.Internal.Fonts is

   type Font is tagged limited private;

   --  Loads a font dictionary.
   --  @param Walk Resolver and operation (charged for decoding and tables).
   --  @param Dictionary The font dictionary.
   --  @param Substitutes The caller's substitute fonts.
   --  @param Item The font, which must not be loaded yet. It holds a work
   --  reservation of Walk's operation and must be finalized before that
   --  operation finishes.
   --  @param Result Success; Unsupported_Feature with Font_Unsupported (a
   --  font with neither a drawable program nor a substitute)
   --  or CMap_Invalid (a predefined CMap that is not bundled);
   --  Invalid_Document with Font_Invalid or CMap_Invalid; a limit, I/O or
   --  cancellation status.
   procedure Load
     (Walk           : in out Resolver.Traversal;
      Dictionary     : Objects.Object;
      Substitutes    : Font_Substitutes.Settings;
      Item           : in out Font;
      Result         : out Status);

   --  @param Item A loaded font.
   --  @return Whether its glyphs come from a substitute program.
   function Substituted (Item : Font) return Boolean;

   --  @param Item A loaded font.
   --  @return Whether it is a composite font with a vertical CMap (WMode 1).
   function Vertical (Item : Font) return Boolean;

   --  What of a language matters to a loaded font (SPECIFICATION D31): for
   --  a CJK substitute whose collection the language rules chose, the
   --  language's collection (and, in vertical writing, whether it is of
   --  Hong Kong); for a CNS1 substitute in vertical writing, whether the
   --  language is that of Hong Kong; for every other font nothing. A font
   --  loaded with Settings of one language looks the same under another
   --  exactly when their keys are equal.
   --  @param Item A loaded font.
   --  @param Language A language.
   --  @return Its key: No_Language when nothing of it matters.
   function Language_Key
     (Item : Font; Language : Font_Substitutes.Language_Choice) return Font_Substitutes.Language_Choice;

   --  @param Item A loaded font.
   --  @return Whether it is a composite font.
   function Is_Composite (Item : Font) return Boolean;

   --  @param Item A loaded font.
   --  @return Whether its glyphs can be drawn.
   function Has_Program (Item : Font) return Boolean;

   --  @param Item A loaded font without a program.
   --  @return Why it has none (Font_Unsupported).
   function Missing_Program (Item : Font) return Diagnostics.Code;

   --  @param Item A loaded font.
   --  @return Whether it is a Type3 font, whose glyphs are content streams.
   function Is_Type3 (Item : Font) return Boolean;

   --  @param Item A loaded Type3 font.
   --  @param Code A character code.
   --  @return The code's glyph procedure: a reference to a stream, or null when /CharProcs has none.
   function Procedure_Of (Item : Font; Code : Natural) return Objects.Object
   with Pre => Is_Type3 (Item) and then Code <= 255;

   --  @param Item A loaded Type3 font.
   --  @return Its /Resources dictionary, or null (the procedures then use the resources of the content).
   function Type3_Resources (Item : Font) return Objects.Object
   with Pre => Is_Type3 (Item);

   --  @param Item A loaded font.
   --  @return Its glyph space to text space matrix (a Type3 font's /FontMatrix).
   function Font_Matrix (Item : Font) return Geometry.Matrix;

   --  @param Item A loaded font.
   --  @return The ascent in thousandths of text space (above the baseline).
   function Ascent (Item : Font) return Long_Float;

   --  @param Item A loaded font.
   --  @return The descent in thousandths of text space (negative: below).
   function Descent (Item : Font) return Long_Float;

   --  One character code of a shown string and its glyph.
   --  @field Code The code's value.
   --  @field Length Its length in bytes.
   --  @field Glyph The glyph index in the font program.
   --  @field Found Whether the code selects a glyph other than .notdef.
   --  @field Width Horizontal displacement w0 in thousandths of text space.
   --  @field Vertical_Advance Vertical displacement w1 (thousandths; negative is down).
   --  @field Origin_X Vertical writing: position vector x (thousandths).
   --  @field Origin_Y Vertical writing: position vector y (thousandths).
   --  @field CID Composite fonts: the code's CID.
   --  @field Stretch Horizontal scale of the glyph's outline: the PDF's width
   --  over a CJK substitute's advance, else 1.
   type Glyph_Code is record
      Code             : Interfaces.Unsigned_32 := 0;
      Length           : CMaps.Code_Length := 1;
      Glyph            : Natural := 0;
      Found            : Boolean := False;
      Width            : Long_Float := 0.0;
      Vertical_Advance : Long_Float := -1000.0;
      Origin_X         : Long_Float := 0.0;
      Origin_Y         : Long_Float := 880.0;
      CID              : Natural := 0;
      Stretch          : Long_Float := 1.0;
   end record;

   --  Reads the next code of a shown string.
   --  @param Item A loaded font.
   --  @param Bytes The string.
   --  @param Position Its first unread byte; advanced past the code.
   --  @param Glyph The code and its glyph.
   procedure Next
     (Item     : Font;
      Bytes    : Byte_Array;
      Position : in out Natural;
      Glyph    : out Glyph_Code)
   with Pre => Position in Bytes'Range;

   --  Where the text of a code comes from.
   --  @value From_To_Unicode The font's /ToUnicode map.
   --  @value From_Unicode_Encoding A predefined Uni... encoding: the code is UTF-16BE.
   --  @value From_Collection The bundled collection-to-Unicode map of the CID's collection.
   --  @value From_Glyph_Name The glyph name of the code (encoding, Differences, built-in).
   --  @value From_Font_Cmap The program's Unicode cmap, where exactly one scalar maps to the glyph.
   --  @value No_Text Nothing maps the code.
   --  @value Invalid_Text The map gives invalid UTF-16 (an unpaired surrogate).
   type Text_Source is
     (From_To_Unicode, From_Unicode_Encoding, From_Collection, From_Glyph_Name, From_Font_Cmap, No_Text,
      Invalid_Text);

   Max_Text : constant := 16;

   type Scalar_List is array (1 .. Max_Text) of Natural;

   --  The text of one code: Scalars (1 .. Count), all valid scalars.
   type Text_Mapping is record
      Source  : Text_Source := No_Text;
      Count   : Natural range 0 .. Max_Text := 0;
      Scalars : Scalar_List := [others => 0];
   end record;

   --  The text of a code read by Next.
   --  @param Item A loaded font.
   --  @param Glyph What Next gave.
   --  @param Mapping Its text; Count is 0 for No_Text and Invalid_Text.
   procedure Map_Text (Item : Font; Glyph : Glyph_Code; Mapping : out Text_Mapping);

   --  Why a glyph outline is not whole.
   --  @value Complete Every segment was emitted.
   --  @value Missing The program has no such glyph.
   --  @value Budget_Exhausted Glyph_Outline_Points ran out.
   --  @value Limit_Exceeded A structural bound of the outline reader.
   --  @value Malformed The glyph's data is invalid.
   type Outline_Result is (Complete, Missing, Budget_Exhausted, Limit_Exceeded, Malformed);

   --  Emits a glyph's outline in the space Placement maps text space to.
   --  @param Item A loaded font.
   --  @param Glyph The glyph index.
   --  @param Placement Text space (one unit an em) to the target space.
   --  @param Budget Points that may still be read; reduced.
   --  @param Emit Receives Move_To, Line_To, Curve_To and Close_Path segments.
   --  @param Outcome Whether the outline is whole.
   procedure Outline
     (Item      : Font;
      Glyph     : Natural;
      Placement : Geometry.Matrix;
      Budget    : in out Natural;
      Emit      : not null access procedure (Segment : Display_Commands.Segment);
      Outcome   : out Outline_Result);

   --  @param Item A loaded font.
   --  @return Whether its program has bitmaps and no outlines.
   function Is_Bitmap (Item : Font) return Boolean;

   --  A bitmap glyph: its image, and the box it fills in text space (one
   --  unit an em), from the strike's metrics. A coverage bitmap (EBDT) is a
   --  stencil painted in the text's colour; a colour bitmap (CBDT, sbix) is
   --  an RGB image with alpha.
   --  @field Image The decoded image.
   --  @field Left The box's left edge.
   --  @field Bottom The box's bottom edge.
   --  @field Width The box's width.
   --  @field Height The box's height.
   type Bitmap_Glyph is record
      Image  : Image_Cache.Handle;
      Left   : Long_Float := 0.0;
      Bottom : Long_Float := 0.0;
      Width  : Long_Float := 0.0;
      Height : Long_Float := 0.0;
   end record;

   --  A bitmap font's glyph, from its largest strike holding the glyph (a
   --  display list has no resolution; rendering scales the image), decoded
   --  once and kept with the font.
   --  @param Item A loaded bitmap font.
   --  @param Glyph The glyph index.
   --  @param Glyph_Image The glyph, when Outcome is Complete.
   --  @param Outcome Complete; Missing (no strike holds the glyph); Malformed
   --  (its bitmap or PNG cannot be read).
   --  @param Result Success, or a limit or cancellation status (with its
   --  diagnostic recorded).
   procedure Bitmap
     (Item        : in out Font;
      Glyph       : Natural;
      Glyph_Image : out Bitmap_Glyph;
      Outcome     : out Outline_Result;
      Result      : out Status)
   with Pre => Is_Bitmap (Item);

   --  Standard 14 font names, in the order of the bundled metrics.
   function Standard_Index (Base_Font : String) return Natural;

   --  The substitute file name of standard font Index (1 .. 14).
   function Substitute_File (Index : Positive) return String
   with Pre => Index <= 14;

private

   type Holder is new Ada.Finalization.Limited_Controlled with record
      Face     : Textrender.Fonts.Font;
      Op       : access Budgets.Operation;
      Reserved : Byte_Count := 0;
   end record;

   overriding procedure Finalize (Item : in out Holder);

   type Program_Kind is (No_Program, TrueType_Program, CFF_Program, Type1_Program, Type3_Program, Bitmap_Program);

   --  A decoded bitmap glyph, or why there is none.
   type Bitmap_Entry is record
      Outcome : Outline_Result := Missing;
      Glyph   : Bitmap_Glyph;
   end record;

   package Bitmap_Maps is new Ada.Containers.Ordered_Maps (Natural, Bitmap_Entry);

   type Glyph_Table is array (Byte) of Natural;
   type Flag_Table is array (Byte) of Boolean;
   type Width_Table is array (Byte) of Long_Float;
   type Name_Text is record
      Count  : Natural := 0;
      Values : Glyph_Names.Scalar_Array := [others => 0];
   end record;

   type Name_Text_Table is array (Byte) of Name_Text;

   type Procedure_Table is array (Byte) of Objects.Object;

   --  The Adobe collections with a bundled collection-to-Unicode map.
   type Ordering is (No_Ordering, GB1, CNS1, Japan1, Korea1);

   --  What of the language a font depends on: see Language_Key.
   type Language_Dependence is (Independent, By_Region, By_Language);

   function To_Ordering (Registry, Name : String) return Ordering is
     (if Registry /= "Adobe" then No_Ordering
      elsif Name = "GB1" then GB1 elsif Name = "CNS1" then CNS1 elsif Name = "Japan1" then Japan1
      elsif Name = "Korea1" then Korea1 else No_Ordering);

   function Ordering_Text (Item : Ordering) return String is
     (case Item is
         when No_Ordering => "", when GB1 => "GB1", when CNS1 => "CNS1", when Japan1 => "Japan1",
         when Korea1 => "Korea1");

   --  W: CIDs First .. Last have Width.
   type Width_Range is record
      First, Last : Natural := 0;
      Width       : Long_Float := 0.0;
   end record;

   --  W2: CIDs First .. Last have vertical advance W1 and position (Vx, Vy).
   type Vertical_Range is record
      First, Last : Natural := 0;
      W1, Vx, Vy  : Long_Float := 0.0;
   end record;

   package Width_Vectors is new Ada.Containers.Vectors (Positive, Width_Range);
   package Vertical_Vectors is new Ada.Containers.Vectors (Positive, Vertical_Range);
   package Natural_Vectors is new Ada.Containers.Vectors (Natural, Natural);
   package Integer_Vectors is new Ada.Containers.Vectors (Natural, Integer);

   type Font is tagged limited record
      Loaded        : Boolean := False;
      Program       : Holder;
      Kind          : Program_Kind := No_Program;
      Composite     : Boolean := False;
      Substitute    : Boolean := False;
      No_Cmap       : Boolean := False;   --  the TrueType program had no cmap (an empty one was added)
      Bitmaps       : Bitmap_Maps.Map;    --  bitmap glyphs decoded so far
      Bounds        : Textrender.Fonts.Charstring_Bounds;   --  Glyph_Operations, Glyph_Subroutine_Depth
      Matrix        : Geometry.Matrix := (0.001, 0.0, 0.0, 0.001, 0.0, 0.0);
      Reason        : Diagnostics.Code := Diagnostics.Font_Unsupported;   --  without a program
      Ascent_Value  : Long_Float := 800.0;
      Descent_Value : Long_Float := -200.0;
      --  Text
      To_Unicode    : CMaps.CMap;
      Has_To_Unicode : Boolean := False;
      Collection    : CMaps.CMap;
      Has_Collection : Boolean := False;
      Ordering_Name : Ordering := No_Ordering;
      CJK_Substitute : Boolean := False;   --  a CID font drawn with the caller's CJK font (D31)
      Language_Use  : Language_Dependence := Independent;   --  what of the language chose it (D31)
      Vertical_Language : String (1 .. 4) := "dflt";   --  the substitute's OpenType language system
      Collection_Glyphs : Boolean := False;   --  Collection is loaded for glyphs only, not for text
      Inverse       : Integer_Vectors.Vector;   --  glyph to scalar; -1 none, -2 several
      Has_Inverse   : Boolean := False;
      --  Simple fonts
      Procedures    : Procedure_Table := [others => Objects.Null_Value];   --  Type3: by code
      Resources     : Objects.Object := Objects.Null_Value;                 --  Type3: /Resources
      Glyphs        : Glyph_Table := [others => 0];
      Mapped        : Flag_Table := [others => False];
      Widths        : Width_Table := [others => 0.0];
      Names         : Name_Text_Table;
      --  Composite fonts
      Encoding      : CMaps.CMap;
      CID_Keyed     : Boolean := False;   --  CFF: glyph through the charset
      Identity_GID  : Boolean := True;    --  CIDFontType2: CIDToGIDMap Identity
      CID_To_GID    : Natural_Vectors.Vector;
      Default_Width : Long_Float := 1000.0;
      W             : Width_Vectors.Vector;
      DW2_Vy        : Long_Float := 880.0;
      DW2_W1        : Long_Float := -1000.0;
      W2            : Vertical_Vectors.Vector;
   end record;

end Pdflib.Internal.Fonts;
