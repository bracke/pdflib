--  @summary
--  Tests of smaller copies (SPECIFICATION D56).
--
--  @description
--  Checks that a smaller copy takes less space, leaves out what nothing uses,
--  scales down only images drawn finer than needed and still looks the same.
with AUnit.Test_Cases;

package Pdflib.Testing.Test_Compactions is

   --  The smaller copy tests.
   type Test is new AUnit.Test_Cases.Test_Case with null record;

   --  The name of the tests.
   --  @param T The test case.
   --  @return The name.
   overriding function Name (T : Test) return AUnit.Message_String;

   --  Registers the tests.
   --  @param T The test case.
   overriding procedure Register_Tests (T : in out Test);

end Pdflib.Testing.Test_Compactions;
