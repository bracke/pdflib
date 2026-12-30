with AUnit.Test_Cases;

--  D60: new documents written from encrypted ones, and new documents protected with a password.
package Pdflib.Testing.Test_Protected_Copies is
   --  The D60 test case.
   type Test is new AUnit.Test_Cases.Test_Case with null record;

   --  The test case's name.
   --  @param T The test case.
   --  @return Its name.
   overriding function Name (T : Test) return AUnit.Message_String;

   --  Registers the D60 routines.
   --  @param T The test case.
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Protected_Copies;
