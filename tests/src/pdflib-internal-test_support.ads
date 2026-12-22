with Pdflib.Contexts;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Lexer;
with Pdflib.Internal.Sources;
with Pdflib.Limits;

--  Shared helpers for internal tests: an accounting environment with an
--  operation, a memory or file source and a lexer over it.
package Pdflib.Internal.Test_Support is

   function To_Bytes (Text : String) return Byte_Array;

   function To_String (Data : Byte_Array) return String;

   type Environment is limited record
      Context : Contexts.Context;
      Op      : aliased Budgets.Operation;
      Pool    : Budgets.Pool;
      Source  : aliased Sources.Source;
      Lex     : Lexer.Lexer;
   end record;

   --  Creates the context and starts the operation.
   procedure Start (Env : in out Environment; Profile : Limits.Limit_Profile := Limits.Default_Profile);

   --  Start, then a memory source holding Text and a lexer over all of it.
   procedure Setup (Env : in out Environment; Text : String;
                    Profile : Limits.Limit_Profile := Limits.Default_Profile);

   --  Writes Data to Path (test artifacts only; the library never writes).
   procedure Write_File (Path : String; Data : String);

   --  Directory for test artifacts, created on demand.
   function Artifact_Dir return String;

   --  The tests/fixtures directory.
   function Fixture_Dir return String;

   --  Whole content of a file as bytes.
   function Read_File (Path : String) return Byte_Array;

end Pdflib.Internal.Test_Support;
