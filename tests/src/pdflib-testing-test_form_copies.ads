with AUnit.Test_Cases;

--  D42: the widgets of a page, and copies with form fields filled in.
package Pdflib.Testing.Test_Form_Copies is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Form_Copies;
