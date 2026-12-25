with AUnit.Test_Cases;

--  D35: compatibility normalization (NFKC) and Turkic case folding in search.
package Pdflib.Testing.Test_Search_Compat is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Search_Compat;
