with AUnit.Test_Cases;

--  P05: catalog, page tree, page geometry and metadata.
package Pdflib.Testing.Test_Pages is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Pages;
