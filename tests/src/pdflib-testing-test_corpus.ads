with AUnit.Test_Cases;

--  P15-04: reviewed per-page outcomes, text and pixel baselines of the
--  representative corpus (Pdflib.Testing.Corpus).
package Pdflib.Testing.Test_Corpus is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Corpus;
