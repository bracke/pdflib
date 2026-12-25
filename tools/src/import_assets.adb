with Ada.Command_Line;
with Generated_Units;

--  Generates pdflib's compiled data units from the pinned assets under
--  share/data (see share/ASSETS.md), deterministically:
--
--  * src/pdflib-internal-glyph_list_data.ads from the Adobe Glyph List;
--  * src/pdflib-internal-standard_font_data.ads from the 14 Adobe Core AFMs
--    (widths, font metrics, and the built-in encodings of the text fonts,
--    Symbol and ZapfDingbats);
--  * src/pdflib-internal-predefined_cmap_data.ads from the predefined CJK
--    CMaps (comment lines removed, deflated, Base64 text);
--  * src/pdflib-internal-unicode_data.ads from the Unicode Character
--    Database (case folding with the Turkic entries apart, canonical and
--    compatibility decomposition, canonical composition, combining classes,
--    word characters, White_Space).
--  * src/pdflib-internal-word_break_data.ads from the Unicode Character
--    Database (Word_Break, Extended_Pictographic, the Line_Break=SA
--    characters of Thai, Lao, Khmer and Myanmar) and
--    src/pdflib-internal-dictionary_data.ads from ICU's Thai, Lao, Khmer
--    and Burmese word lists (Word_Breaks).
--
--  Each data unit keeps the names its users refer to; its large constants
--  are assembled from pieces in the generated part packages
--  (src/pdflib-internal-*_parts*.ads), so that no generated file exceeds
--  Generated_Units.Max_File_Lines lines.
--
--  Run from the repository root: import_assets [--check]. With --check it
--  writes nothing and fails when a generated unit differs from what it
--  would generate, or a part file is left over (check_all's
--  deterministic-generator lane). In both modes every file under share/
--  must be listed in share/ASSETS.md with its SHA-256, and every listed
--  file must exist with that checksum.
procedure Import_Assets is

   --  Checks the checksum table of share/ASSETS.md against the files under share/.
   procedure Verify_Manifest is separate;

   --  Generates the glyph list data unit.
   procedure Glyph_List is separate;

   --  Generates the standard font data unit.
   procedure Standard_Fonts is separate;

   --  Generates the predefined CMap data unit.
   procedure Predefined_CMaps is separate;

   --  Generates the Unicode data unit.
   procedure Unicode_Tables is separate;

   --  Generates the word break and dictionary data units.
   procedure Word_Breaks is separate;

begin
   Verify_Manifest;
   Glyph_List;
   Standard_Fonts;
   Predefined_CMaps;
   Unicode_Tables;
   Word_Breaks;
   if Generated_Units.Failed then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Import_Assets;
