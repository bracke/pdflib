with Pdflib.Internal.Embedded_Fonts;

--  Appearance streams for filled text and choice fields (SPECIFICATION D42):
--  the value set in Helvetica with WinAnsiEncoding, or in a font the caller
--  embeds (D65), sized and coloured by the field's default appearance string.
package Pdflib.Internal.Field_Text is

   --  Size and colour read from a /DA string.
   --  @field Size Font size; 0.0 asks for a size that fits.
   --  @field Red Red fill component.
   --  @field Green Green fill component.
   --  @field Blue Blue fill component.
   type Style is record
      Size  : Long_Float := 0.0;
      Red   : Long_Float := 0.0;
      Green : Long_Float := 0.0;
      Blue  : Long_Float := 0.0;
   end record;

   --  The size before the last Tf and the last g, rg or k colour of a /DA string.
   --  @param DA The default appearance string's bytes.
   --  @return The style; black at size 0 when nothing is given.
   function Style_Of (DA : String) return Style;

   --  Text in WinAnsiEncoding; a character it cannot hold becomes '?'.
   --  @param Text The text.
   --  @param Lossy Set when a character was replaced.
   --  @return One byte per character.
   function Win_Ansi (Text : Wide_Wide_String; Lossy : out Boolean) return String;

   --  Advance width of WinAnsi bytes in Helvetica.
   --  @param Text WinAnsi bytes.
   --  @param Size Font size.
   --  @return The width.
   function Width (Text : String; Size : Long_Float) return Long_Float;

   --  A number for a content stream, with at most two decimals.
   --  @param Value The number, at most 10**15 in magnitude.
   --  @return Its text.
   function Real (Value : Long_Float) return String;

   --  A PDF literal string, parentheses included.
   --  @param Text Bytes.
   --  @return The literal.
   function Literal (Text : String) return String;

   --  The content stream of a widget appearance /BBox [0 0 Width Height].
   --  @param Text The value.
   --  @param DA The default appearance string.
   --  @param Width Box width, positive.
   --  @param Height Box height, positive.
   --  @param Quadding 0 left, 1 centred, 2 right.
   --  @param Multiline Break into lines at line feeds and to fit the width.
   --  @param Lossy Set when a character could not be shown.
   --  @param Font A loaded face to draw in instead of Helvetica, still named /Helv in the stream; null for
   --  Helvetica.
   --  @param Display With Font: puts each line in the order it is shown; null to show lines as they are.
   --  @return The content.
   function Content
     (Text : Wide_Wide_String; DA : String; Width, Height : Long_Float; Quadding : Natural; Multiline : Boolean;
      Lossy : out Boolean; Font : access constant Embedded_Fonts.Face := null;
      Display : Embedded_Fonts.Display_Function := null) return String
   with Pre => Width > 0.0 and then Height > 0.0, SPARK_Mode => Off;

end Pdflib.Internal.Field_Text;
