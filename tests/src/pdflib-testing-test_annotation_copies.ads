with AUnit.Test_Cases;

--  D41: copies of a document with added highlight and note annotations.
package Pdflib.Testing.Test_Annotation_Copies is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Annotation_Copies;
