with AUnit.Test_Cases;

--  D40: digital signatures and document time stamps: integrity, formats,
--  time stamps, trust, offline revocation and changes after signing.
package Pdflib.Testing.Test_Signatures is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Signatures;
