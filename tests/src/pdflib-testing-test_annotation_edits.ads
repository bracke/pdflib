with AUnit.Test_Cases;

--  D45: copies of a document with annotations already in it removed or given new text.
package Pdflib.Testing.Test_Annotation_Edits is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Annotation_Edits;
