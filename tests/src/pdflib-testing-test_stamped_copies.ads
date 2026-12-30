with AUnit.Test_Cases;

--  D61: text stamped on every page of a new document: headers, footers, page and Bates numbers, watermarks.
package Pdflib.Testing.Test_Stamped_Copies is
   --  The D61 test case.
   type Test is new AUnit.Test_Cases.Test_Case with null record;

   --  The test case's name.
   --  @param T The test case.
   --  @return Its name.
   overriding function Name (T : Test) return AUnit.Message_String;

   --  Registers the D61 routines.
   --  @param T The test case.
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Stamped_Copies;
