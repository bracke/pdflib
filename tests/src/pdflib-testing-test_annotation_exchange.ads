with AUnit.Test_Cases;

--  D62: comments exchanged with other PDF readers as XFDF and FDF files.
package Pdflib.Testing.Test_Annotation_Exchange is
   --  The D62 test case.
   type Test is new AUnit.Test_Cases.Test_Case with null record;

   --  The test case's name.
   --  @param T The test case.
   --  @return Its name.
   overriding function Name (T : Test) return AUnit.Message_String;

   --  Registers the D62 routines.
   --  @param T The test case.
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Annotation_Exchange;
