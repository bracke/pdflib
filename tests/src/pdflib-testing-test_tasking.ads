with AUnit.Test_Cases;

--  P14: concurrency, cache lifecycle, cancellation, tiles and aggregate limits.
package Pdflib.Testing.Test_Tasking is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Tasking;
