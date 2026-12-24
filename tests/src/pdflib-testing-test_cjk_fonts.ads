with AUnit.Test_Cases;

--  D31: CID fonts without an embedded program drawn with the caller's CJK fonts.
package Pdflib.Testing.Test_CJK_Fonts is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_CJK_Fonts;
