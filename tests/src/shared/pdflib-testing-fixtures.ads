--  @summary
--  Deterministic structural fixtures shared by the test suite and the
--  tools/generate_fixtures program.
--
--  @description
--  Each function returns the complete bytes of one original fixture built
--  with Pdflib.Testing.Writer. The committed copies under
--  tests/fixtures/structure/ must equal these bytes exactly; check_all runs
--  generate_fixtures --check to detect drift.
package Pdflib.Testing.Fixtures is

   type Fixture_Id is (Minimal_Classic, Object_And_Xref_Streams, Hybrid, Incremental, Linearized);

   --  File name under tests/fixtures/structure/.
   function File_Name (Id : Fixture_Id) return String;

   --  The fixture bytes as a String of octets.
   function Build (Id : Fixture_Id) return String;

end Pdflib.Testing.Fixtures;
