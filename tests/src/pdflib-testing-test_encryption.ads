with AUnit.Test_Cases;

--  P04-04: encrypted documents. MuPDF-encrypted fixtures (RC4-40,
--  RC4-128, AES-128, AES-256), documents encrypted by the test encryptor
--  for every supported revision and crypt filter arrangement, passwords,
--  permissions, and the refusals of unsupported or malformed encryption.
package Pdflib.Testing.Test_Encryption is
   type Test is new AUnit.Test_Cases.Test_Case with null record;
   overriding function Name (T : Test) return AUnit.Message_String;
   overriding procedure Register_Tests (T : in out Test);
end Pdflib.Testing.Test_Encryption;
