with AUnit.Test_Cases;

--  D43: listing a document's attached files and reading their bytes.
package Pdflib.Testing.Test_Attachments is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Attachments;
