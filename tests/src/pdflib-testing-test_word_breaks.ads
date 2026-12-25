with AUnit.Test_Cases;

--  D36: word boundaries (UAX #29 and ICU's dictionaries) and whole-word search.
package Pdflib.Testing.Test_Word_Breaks is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Word_Breaks;
