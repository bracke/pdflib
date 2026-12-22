with AUnit.Test_Cases;

--  P01: status, limits, diagnostics, checked arithmetic, accounting,
--  contexts and cancellation.
package Pdflib.Testing.Test_Foundation is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);

   --  P01-02: a test that always fails. The suite registers it only when
   --  the environment variable PDFLIB_TESTS_DEMONSTRATE_FAILURE is "P01-02";
   --  check_all then requires alr test to exit nonzero.
   type Failure_Demonstration is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Failure_Demonstration) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Failure_Demonstration);

   --  The variable's name and the value that enables the demonstration.
   Demonstration_Variable : constant String := "PDFLIB_TESTS_DEMONSTRATE_FAILURE";
   Demonstration_Value    : constant String := "P01-02";
end Pdflib.Testing.Test_Foundation;
