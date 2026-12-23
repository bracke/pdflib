with AUnit.Test_Cases;

--  P12 (SPECIFICATION D21): text, icon, stamp and form-field appearances drawn
--  from the entries of annotations without an appearance stream.
package Pdflib.Testing.Test_Annotation_Text is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Annotation_Text;
