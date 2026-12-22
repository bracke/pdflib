with AUnit.Test_Cases;

--  P02: random-access sources, lexer, typed objects and parser.
package Pdflib.Testing.Test_Syntax is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Syntax;
