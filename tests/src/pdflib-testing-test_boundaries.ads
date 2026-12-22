with AUnit.Test_Cases;

--  P15-03: focused tests of guard and failure paths found uncovered by
--  line coverage (each asserts the exact outcome, not just execution).
package Pdflib.Testing.Test_Boundaries is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Boundaries;
