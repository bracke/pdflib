with AUnit.Test_Cases;

--  D44: ink, rectangle, ellipse and free text annotations in copies.
package Pdflib.Testing.Test_Drawings is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Drawings;
