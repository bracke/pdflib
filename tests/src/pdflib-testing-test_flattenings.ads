--  @summary
--  Tests of flattened copies (SPECIFICATION D70).
--
--  @description
--  Checks that a flattened copy draws its annotations and form fields into
--  its pages, takes them off, keeps links and leaves out the form.
with AUnit.Test_Cases;

package Pdflib.Testing.Test_Flattenings is

   --  The flattened copy tests.
   type Test is new AUnit.Test_Cases.Test_Case with null record;

   --  The name of the tests.
   --  @param T The test case.
   --  @return The name.
   overriding function Name (T : Test) return AUnit.Message_String;

   --  Registers the tests.
   --  @param T The test case.
   overriding procedure Register_Tests (T : in out Test);

end Pdflib.Testing.Test_Flattenings;
