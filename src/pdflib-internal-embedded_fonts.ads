with Ada.Finalization;
with Pdflib.Internal.Object_Writer;
with Pdflib.Internal.Objects;

--  A TrueType font a caller names, embedded whole in a written PDF as a Type 0 font with Identity-H (SPECIFICATION
--  D64, D65): its glyphs are found through the font's cmap, the ones used are remembered, and the font's objects
--  give their widths and a ToUnicode map for them.
package Pdflib.Internal.Embedded_Fonts
  with SPARK_Mode => Off
is

   --  Text as it is to be shown, left to right: shaped and reordered by a caller that knows how.
   type Display_Function is access function (Text : Wide_Wide_String) return Wide_Wide_String;

   --  A font loaded from a file, with the glyphs used so far.
   type Face is new Ada.Finalization.Limited_Controlled with private;

   --  The objects of an embedded font.
   Object_Count : constant := 5;

   --  The numbers of a font's objects: the Type 0 font, its CIDFontType2 descendant, the descriptor, the font
   --  program and the ToUnicode map.
   type Numbers is array (1 .. Object_Count) of Objects.Object_Number;

   --  Loads a TrueType font file.
   --  @param Item The face; emptied first.
   --  @param Path The file.
   --  @param Limit The most bytes the file may have.
   --  @param Result Success, or Unsupported_Feature for a file that is missing, empty, larger than Limit, not a
   --  font or a font without TrueType outlines.
   procedure Load (Item : in out Face; Path : String; Limit : Positive; Result : out Status);

   --  Whether a font is loaded.
   --  @param Item The face.
   --  @return True after a successful Load.
   function Is_Loaded (Item : Face) return Boolean;

   --  The glyph for a character, remembered as used.
   --  @param Item A loaded face.
   --  @param C The character.
   --  @param Found False when the font has no glyph for C.
   procedure Take (Item : Face; C : Wide_Wide_Character; Found : out Boolean);

   --  The advance of text at size 1, its glyphs taken.
   --  @param Item A loaded face.
   --  @param Text The text; a character without a glyph counts as nothing.
   --  @return The width in text space units.
   function Width (Item : Face; Text : Wide_Wide_String) return Long_Float;

   --  Text as a hexadecimal string of glyph numbers for Tj, its glyphs taken; a character without a glyph is
   --  left out.
   --  @param Item A loaded face.
   --  @param Text The text, in the order it is drawn.
   --  @return The string, angle brackets included.
   function Shown (Item : Face; Text : Wide_Wide_String) return String;

   --  Whether every character of a text has a glyph.
   --  @param Item A loaded face.
   --  @param Text The text.
   --  @return True when the font draws all of it.
   function Draws (Item : Face; Text : Wide_Wide_String) return Boolean;

   --  Writes one of the font's objects, between the caller's "obj" and "endobj": the glyphs used so far are the
   --  ones described, so the font is written after the text that uses it.
   --  @param Item A loaded face.
   --  @param Output Where the object goes; its strings and streams are encrypted as Output's are.
   --  @param Number The numbers of all the font's objects.
   --  @param Part Which object: 1 the Type 0 font, 2 the descendant, 3 the descriptor, 4 the program, 5 the map.
   procedure Put_Object
     (Item : Face; Output : in out Object_Writer.Output; Number : Numbers; Part : Positive)
   with Pre => Part <= Object_Count;

private

   type State;
   type State_Access is access State;

   type Face is new Ada.Finalization.Limited_Controlled with record
      Data : State_Access;
   end record;

   overriding procedure Initialize (Item : in out Face);
   overriding procedure Finalize (Item : in out Face);

end Pdflib.Internal.Embedded_Fonts;
