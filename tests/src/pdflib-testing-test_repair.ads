with AUnit.Test_Cases;

--  D28: repair of damaged files at open, stream lengths and truncated Flate data.
package Pdflib.Testing.Test_Repair is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Repair;
