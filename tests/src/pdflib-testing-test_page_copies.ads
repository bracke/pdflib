with AUnit.Test_Cases;

--  D47: new documents made of chosen pages of one or two documents.
package Pdflib.Testing.Test_Page_Copies is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Page_Copies;
