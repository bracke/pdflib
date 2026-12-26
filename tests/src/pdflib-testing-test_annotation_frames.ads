with AUnit.Test_Cases;

--  D46: copies of a document with annotations already in it moved, resized or recoloured.
package Pdflib.Testing.Test_Annotation_Frames is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Annotation_Frames;
