with AUnit.Test_Cases;

--  P04: cross references, object streams, resolver and document open.
package Pdflib.Testing.Test_Structure is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Structure;
