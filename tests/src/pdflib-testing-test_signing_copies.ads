--  @summary
--  Tests of signed copies (SPECIFICATION D57).
--
--  @description
--  Signs copies with keys of every kind from PKCS#12 bundles made here, and
--  checks through Pdflib.Signatures that each signature covers the whole copy
--  and is intact, that a later signature leaves an earlier one intact, that a
--  change to a signed byte is seen, and that what cannot be signed is refused.
with AUnit.Test_Cases;

package Pdflib.Testing.Test_Signing_Copies is

   --  The signed copy tests.
   type Test is new AUnit.Test_Cases.Test_Case with null record;

   --  The name of the tests.
   --  @param T The test case.
   --  @return The name.
   overriding function Name (T : Test) return AUnit.Message_String;

   --  Registers the tests.
   --  @param T The test case.
   overriding procedure Register_Tests (T : in out Test);

end Pdflib.Testing.Test_Signing_Copies;
