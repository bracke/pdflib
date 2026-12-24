--  Writes coverage/gcov-summary.txt, the evidence ada_quality's TST-03 reads: check_coverage's line counts of
--  src/, bound to ada_quality's source and toolchain fingerprints of the tree. ada_quality accepts the file
--  only while both fingerprints still match, so it is written as the last step of a passing gate run and
--  committed with the sources it measured. Usage: write_coverage_evidence ROOT
with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Text_IO;
with Ada_Quality.Checks;
with Project_Tools.Files;

procedure Write_Coverage_Evidence is
   LF : constant Character := ASCII.LF;

   procedure Fail (Text : String) is
   begin
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "write_coverage_evidence: " & Text);
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end Fail;

   function Trim (Value : Natural) return String is
     (Ada.Strings.Fixed.Trim (Value'Image, Ada.Strings.Both));
begin
   if Ada.Command_Line.Argument_Count /= 1 then
      Fail ("usage: write_coverage_evidence ROOT");
      return;
   end if;
   declare
      Root    : constant String := Ada.Directories.Full_Name (Ada.Command_Line.Argument (1));
      Lines   : constant String := Root & "/obj/coverage-lines.txt";
      Output  : constant String := Root & "/coverage";
      Summary : constant String := Output & "/gcov-summary.txt";
   begin
      --  Evidence from an earlier run must not survive a failing one.
      if Ada.Directories.Exists (Summary) then
         Ada.Directories.Delete_File (Summary);
      end if;
      if not Ada.Directories.Exists (Lines) then
         Fail ("no line counts from check_coverage at " & Lines);
         return;
      end if;
      declare
         Covered   : constant Natural := Natural'Value (Project_Tools.Files.Value_Of (Lines, "covered"));
         Total     : constant Natural := Natural'Value (Project_Tools.Files.Value_Of (Lines, "total"));
         Toolchain : constant String := Ada_Quality.Checks.Current_Toolchain_Fingerprint (Root);
         Source    : constant String := Ada_Quality.Checks.Source_Fingerprint (Root);
      begin
         if Total = 0 or else Covered > Total then
            Fail ("implausible line counts:" & Covered'Image & " of" & Total'Image);
            return;
         elsif Toolchain'Length = 0 then
            Fail ("toolchain fingerprint query failed");
            return;
         end if;
         Ada.Directories.Create_Path (Output);
         Project_Tools.Files.Write_Text_File
           (Summary,
            "covered=" & Trim (Covered) & LF & "total=" & Trim (Total) & LF & "complete=true" & LF &
            "inventory=gcov-production-lines-v3" & LF & "source_fingerprint=" & Source & LF &
            "toolchain_fingerprint=" & Toolchain & LF);
         Ada.Text_IO.Put_Line
           ("write_coverage_evidence: " & Summary & ":" & Covered'Image & " of" & Total'Image & " lines");
      end;
   exception
      when Constraint_Error =>
         Fail ("malformed line counts in " & Lines);
   end;
end Write_Coverage_Evidence;
