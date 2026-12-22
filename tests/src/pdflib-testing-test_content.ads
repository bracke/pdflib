with AUnit.Test_Cases;

--  P06: content compiler and display lists.
package Pdflib.Testing.Test_Content is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Content;
