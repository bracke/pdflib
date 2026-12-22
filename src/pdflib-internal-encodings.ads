--  @summary
--  The simple-font character encodings of ISO 32000-2 Annex D.
--
--  @description
--  StandardEncoding, the built-in encodings of Symbol and ZapfDingbats come
--  from Adobe's core-font AFM files (Pdflib.Internal.Standard_Font_Data);
--  WinAnsiEncoding, MacRomanEncoding and MacExpertEncoding are the tables
--  of Annex D (see the body). A code with no glyph name gives "". In
--  WinAnsiEncoding the unused codes above 32 (127, 129, 141, 143, 144, 157)
--  show the bullet, as Annex D's note specifies.
package Pdflib.Internal.Encodings is

   --  @value Standard StandardEncoding (Adobe standard Latin).
   --  @value Win_Ansi WinAnsiEncoding.
   --  @value Mac_Roman MacRomanEncoding (PDF's subset of Mac OS Roman).
   --  @value Mac_Expert MacExpertEncoding.
   --  @value Symbol_Builtin The Symbol font's built-in encoding.
   --  @value Zapf_Dingbats_Builtin The ZapfDingbats font's built-in encoding.
   type Base_Encoding is (Standard, Win_Ansi, Mac_Roman, Mac_Expert, Symbol_Builtin, Zapf_Dingbats_Builtin);

   --  @param Encoding A base encoding.
   --  @param Code A one-byte code.
   --  @return The glyph name the encoding gives Code, or "".
   function Glyph_Name (Encoding : Base_Encoding; Code : Byte) return String;

   --  The code a glyph name has in the Mac OS Roman character set (the
   --  set of TrueType (1,0) cmaps, which also has the 15 symbols that
   --  MacRomanEncoding leaves out, such as notequal and pi).
   --  @param Name A glyph name.
   --  @param Code The code when found.
   --  @return Whether Mac OS Roman has Name.
   function Mac_OS_Roman_Code (Name : String; Code : out Byte) return Boolean;

   --  The base encoding a PDF /Encoding name stands for.
   --  @param Name The name, such as "WinAnsiEncoding".
   --  @param Encoding The encoding when recognised.
   --  @return Whether Name is StandardEncoding, WinAnsiEncoding, MacRomanEncoding or MacExpertEncoding.
   function From_Name (Name : String; Encoding : out Base_Encoding) return Boolean;

end Pdflib.Internal.Encodings;
