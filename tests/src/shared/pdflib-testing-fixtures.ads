--  @summary
--  Deterministic structural fixtures shared by the test suite and the
--  tools/generate_fixtures program.
--
--  @description
--  Each function returns the complete bytes of one original fixture built
--  with Pdflib.Testing.Writer. The committed copies under
--  tests/fixtures/structure/ must equal these bytes exactly; check_all runs
--  generate_fixtures --check to detect drift. The Damaged fixtures are
--  broken on purpose, one defect each, for repair (SPECIFICATION D28); they
--  are also byte-level fuzz seeds.
package Pdflib.Testing.Fixtures is

   type Fixture_Id is
     (Minimal_Classic, Object_And_Xref_Streams, Hybrid, Incremental, Linearized,
      Damaged_Startxref_Garbage,   --  startxref points into object data
      Damaged_Startxref_Missing,   --  no startxref before %%EOF
      Damaged_Garbage_Tail,        --  text after %%EOF
      Damaged_No_Eof,              --  no %%EOF
      Damaged_Offsets_Shifted,     --  every table offset 3 bytes too far
      Damaged_Xref_Corrupt,        --  a table entry neither n nor f
      Damaged_Junk_Relative,       --  junk before %PDF, offsets relative to the header
      Damaged_Junk_Absolute,       --  junk before %PDF, offsets from the file start
      Damaged_Truncated,           --  cut inside the last object's Flate data: no table or trailer
      Damaged_Object_Stream,       --  objects in an object stream, xref stream with /W [1 9 2]
      Damaged_Duplicate,           --  content object 4 written twice, startxref broken
      Damaged_Length_Short,        --  content /Length 10 for 39 bytes
      Damaged_Length_Long,         --  content /Length 30 bytes beyond its data
      Damaged_Pages_Missing,       --  catalog without /Pages; page 5 has an unresolvable /Parent
      Damaged_Broken_Node,         --  /Kids names a string object between the two pages
      Damaged_Flate_Content,       --  page content Flate data cut in half (/Length matches)
      Damaged_Flate_Image,         --  image XObject Flate data cut in half (/Length matches)
      Damaged_Encrypted);          --  AESV2 (empty user password), startxref broken

   --  The fixtures of phase 4, which open without repair.
   subtype Healthy is Fixture_Id range Minimal_Classic .. Linearized;

   --  The fixtures that need repair (SPECIFICATION D28).
   subtype Damaged is Fixture_Id range Damaged_Startxref_Garbage .. Damaged_Encrypted;

   --  File name under tests/fixtures/structure/.
   function File_Name (Id : Fixture_Id) return String;

   --  The fixture bytes as a String of octets.
   function Build (Id : Fixture_Id) return String;

   --  Decoded content of the page content streams of the damaged fixtures.
   function Page_One_Content return String;
   function Page_Two_Content return String;

   --  The path drawing of Damaged_Flate_Content before it was compressed and cut.
   function Drawing return String;

end Pdflib.Testing.Fixtures;
