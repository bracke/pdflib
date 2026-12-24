with AUnit.Test_Cases;

--  SPECIFICATION D33: overprint simulation on CMYK and spot ink plates.
package Pdflib.Testing.Test_Overprint is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Overprint;
