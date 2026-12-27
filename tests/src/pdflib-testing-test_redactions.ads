--  @summary
--  Tests of redacted copies (SPECIFICATION D55).
--
--  @description
--  Checks that what lies under the areas is removed from the copy, not only
--  covered, and that what lies beside them is kept in place.
with AUnit.Test_Cases;

package Pdflib.Testing.Test_Redactions is

   --  The redaction tests.
   type Test is new AUnit.Test_Cases.Test_Case with null record;

   --  The name of the tests.
   --  @param T The test case.
   --  @return The name.
   overriding function Name (T : Test) return AUnit.Message_String;

   --  Registers the tests.
   --  @param T The test case.
   overriding procedure Register_Tests (T : in out Test);

end Pdflib.Testing.Test_Redactions;
