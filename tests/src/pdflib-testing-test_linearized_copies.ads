--  @summary
--  Tests of linearized copies (SPECIFICATION D74).
--
--  @description
--  Checks that a linearized copy reads as the source does and is laid out as ISO 32000-2 Annex F says: the
--  linearization dictionary first with its values right, the first page and what it uses before /E, every
--  cross-reference entry at its object, and hint tables that give the first page's and the shared objects.
with AUnit.Test_Cases;

package Pdflib.Testing.Test_Linearized_Copies is

   --  The linearized copy tests.
   type Test is new AUnit.Test_Cases.Test_Case with null record;

   --  The name of the tests.
   --  @param T The test case.
   --  @return The name.
   overriding function Name (T : Test) return AUnit.Message_String;

   --  Registers the tests.
   --  @param T The test case.
   overriding procedure Register_Tests (T : in out Test);

end Pdflib.Testing.Test_Linearized_Copies;
