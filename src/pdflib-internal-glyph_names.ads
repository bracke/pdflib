--  @summary
--  Glyph names to Unicode: the Adobe Glyph List and the uniXXXX / uXXXX
--  naming conventions.
--
--  @description
--  A name is first looked up in the Adobe Glyph List 2.0; otherwise
--  "uniXXXX" (one or more groups of four uppercase hex digits, each a BMP
--  scalar outside the surrogates) and "uXXXX" to "uXXXXXX" (one scalar) are
--  decoded; a suffix after the first period is ignored for lookup
--  ("a.sc" is "a"), and components separated by underscores map to the
--  concatenation of their mappings ("f_f_i" is f f i), as the AGL
--  specification describes. Nothing else maps.
package Pdflib.Internal.Glyph_Names is

   Max_Scalars : constant := 8;

   type Scalar_Array is array (1 .. Max_Scalars) of Natural;

   --  @param Name A glyph name.
   --  @param Values The Unicode scalars, Values (1 .. Count).
   --  @param Count How many (0 when Name does not map).
   procedure To_Unicode (Name : String; Values : out Scalar_Array; Count : out Natural);

   --  @param Name A glyph name.
   --  @return The single scalar Name maps to, or -1 (none, or several).
   function Single_Scalar (Name : String) return Integer;

end Pdflib.Internal.Glyph_Names;
