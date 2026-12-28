with AUnit.Test_Cases;

--  D58: page copies, redacted copies and smaller copies of repaired documents.
package Pdflib.Testing.Test_Copying_Repaired is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Copying_Repaired;
