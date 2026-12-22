with Ada.Command_Line;
with AUnit;
with AUnit.Reporter.Text;
with AUnit.Run;
with Pdflib.Testing.Suite;

--  AUnit's plain runner reports success however many assertions failed; the
--  outcome is carried in the exit status here so alr test fails with it.
procedure Pdflib_Tests is
   use type AUnit.Status;

   function Run is new AUnit.Run.Test_Runner_With_Status (Pdflib.Testing.Suite.All_Tests);
   Reporter : AUnit.Reporter.Text.Text_Reporter;
begin
   if Run (Reporter) /= AUnit.Success then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Pdflib_Tests;
