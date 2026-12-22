with Ada.Strings.Wide_Wide_Unbounded;

--  @summary
--  PDF text strings and dates (ISO 32000-1 §7.9.2, §7.9.4; ISO 32000-2
--  §7.9.2.2 UTF-8).
--
--  @description
--  Decode turns the raw bytes of a text string into Unicode scalars:
--  FE FF starts UTF-16BE, EF BB BF starts UTF-8 (PDF 2.0), anything else is
--  PDFDocEncoding (Annex D). UTF-16 language escapes (U+001B ... U+001B) are
--  removed. Undefined PDFDocEncoding codes, unpaired surrogates, malformed
--  UTF-8 and a trailing odd byte become U+FFFD and clear Valid.
package Pdflib.Internal.Text_Strings is

   --  @value PDF_Doc PDFDocEncoding.
   --  @value UTF_16BE UTF-16 big-endian with byte-order mark.
   --  @value UTF_8 UTF-8 with byte-order mark.
   type Text_Encoding is (PDF_Doc, UTF_16BE, UTF_8);

   --  The Unicode replacement character.
   Replacement : constant Wide_Wide_Character := Wide_Wide_Character'Val (16#FFFD#);

   --  Decodes a text string.
   --  @param Bytes Raw string bytes.
   --  @param Text Decoded scalars.
   --  @param Encoding The encoding detected.
   --  @param Valid False when any replacement was made.
   procedure Decode
     (Bytes    : Byte_Array;
      Text     : out Ada.Strings.Wide_Wide_Unbounded.Unbounded_Wide_Wide_String;
      Encoding : out Text_Encoding;
      Valid    : out Boolean);

   --  The Unicode scalar for one PDFDocEncoding code, or Replacement when
   --  the code is undefined.
   --  @param Code A byte.
   --  @return Its scalar.
   function PDF_Doc_Scalar (Code : Byte) return Wide_Wide_Character;

end Pdflib.Internal.Text_Strings;
