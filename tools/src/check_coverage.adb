with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Project_Tools.Gcov;
with Project_Tools.Processes;

--  Line coverage gate (P15-03): builds the AUnit suite with the library in
--  PDFLIB_BUILD_MODE=coverage (gcov instrumentation, -O0), runs it, runs
--  the toolchain's gcov over every library unit and reports, for the
--  production sources under src/ only (tests, tools and dependencies are
--  not counted), the total and the files with the most uncovered lines.
--  Fails below 90.00% or when fewer than 10,000 executable lines were
--  measured (evidence that the instrumented build really ran). Nothing is
--  excluded. Run from the repository root: tools/bin/check_coverage.
procedure Check_Coverage is
   use Ada.Strings.Unbounded;

   package Processes renames Project_Tools.Processes;
   package Gcov renames Project_Tools.Gcov;

   function A (Text : String) return Unbounded_String renames Processes.Argument;

   Root    : constant String := Ada.Directories.Current_Directory;
   Alr     : constant String := Processes.Locate_Command ("alr");
   Objects : constant String := Root & "/obj/pdflib-coverage";
   Counts  : constant String := Root & "/obj/coverage-lines.txt";
   Errors  : Natural := 0;
   Output  : Unbounded_String;

   procedure Fail (Text : String) is
   begin
      Ada.Text_IO.Put_Line ("check_coverage: " & Text);
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end Fail;

   --  Removes every .gcda (stale counters) under Objects.
   procedure Clear_Counters is
      use Ada.Directories;
      Search : Search_Type;
      Item   : Directory_Entry_Type;
   begin
      Start_Search (Search, Objects, "*.gcda", [Ordinary_File => True, others => False]);
      while More_Entries (Search) loop
         Get_Next_Entry (Search, Item);
         Delete_File (Full_Name (Item));
      end loop;
      End_Search (Search);
   end Clear_Counters;

   function Notes return Processes.Argument_Vectors.Vector is
      use Ada.Directories;
      Search : Search_Type;
      Item   : Directory_Entry_Type;
      Result : Processes.Argument_Vectors.Vector;
   begin
      Result.Append (A ("-n"));
      Result.Append (A ("exec"));
      Result.Append (A ("--"));
      Result.Append (A ("gcov"));
      Result.Append (A ("-n"));
      Result.Append (A ("-o"));
      Result.Append (A (Objects));
      Start_Search (Search, Objects, "*.gcno", [Ordinary_File => True, others => False]);
      while More_Entries (Search) loop
         Get_Next_Entry (Search, Item);
         Result.Append (A (Full_Name (Item)));
      end loop;
      End_Search (Search);
      return Result;
   end Notes;

   --  Only the "File '...'" line and the "Lines executed:" line that follows
   --  it, for the per-file report below. gcov ends with an overall "Lines
   --  executed:" line of its own, which follows no File line and must not be
   --  read as the last file's. (Project_Tools.Gcov handles this itself.)
   function Pairs (Text : String) return String is
      Result  : Unbounded_String;
      Pending : Unbounded_String;
      Start   : Positive := Text'First;
   begin
      for K in Text'Range loop
         if Text (K) = ASCII.LF or else K = Text'Last then
            declare
               Line : constant String := Text (Start .. (if Text (K) = ASCII.LF then K - 1 else K));
            begin
               if Line'Length > 6 and then Line (Line'First .. Line'First + 5) = "File '" then
                  Pending := To_Unbounded_String (Line);
               elsif Pending /= Null_Unbounded_String and then Line'Length > 15
                 and then Line (Line'First .. Line'First + 14) = "Lines executed:"
               then
                  Append (Result, Pending & ASCII.LF & Line & ASCII.LF);
                  Pending := Null_Unbounded_String;
               end if;
            end;
            Start := K + 1;
         end if;
      end loop;
      return To_String (Result);
   end Pairs;

   --  Per-file lines from gcov's "File '...'" / "Lines executed:P% of N".
   procedure Report_Files (Text : String) is
      type File_Line is record
         Name      : Unbounded_String;
         Uncovered : Natural;
         Total     : Natural;
      end record;
      Files   : array (1 .. 256) of File_Line;
      Count   : Natural := 0;
      Current : Unbounded_String;
      Start   : Positive := Text'First;
   begin
      for K in Text'Range loop
         if Text (K) = ASCII.LF or else K = Text'Last then
            declare
               Line : constant String := Text (Start .. (if Text (K) = ASCII.LF then K - 1 else K));
               Of_At : constant Natural := Ada.Strings.Fixed.Index (Line, "% of ");
            begin
               if Line'Length > 6 and then Line (Line'First .. Line'First + 5) = "File '" then
                  Current := To_Unbounded_String (Line (Line'First + 6 .. Line'Last - 1));
               elsif Of_At > 0 and then Ada.Strings.Fixed.Index (To_String (Current), Root & "/src/") = 1
                 and then Count < Files'Last
               then
                  declare
                     Colon   : constant Natural := Ada.Strings.Fixed.Index (Line, ":");
                     Percent : constant Float := Float'Value (Line (Colon + 1 .. Of_At - 1));
                     Total   : constant Natural := Natural'Value (Line (Of_At + 5 .. Line'Last));
                  begin
                     Count := Count + 1;
                     Files (Count) := (Name => To_Unbounded_String (Ada.Directories.Simple_Name (To_String (Current))),
                                       Uncovered => Total - Natural (Float (Total) * Percent / 100.0),
                                       Total => Total);
                     Current := Null_Unbounded_String;
                  end;
               end if;
            end;
            Start := K + 1;
         end if;
      end loop;
      --  The ten files with the most uncovered lines.
      for Rank in 1 .. Natural'Min (10, Count) loop
         declare
            Best : Positive := Rank;
         begin
            for J in Rank + 1 .. Count loop
               if Files (J).Uncovered > Files (Best).Uncovered then
                  Best := J;
               end if;
            end loop;
            declare
               Swap : constant File_Line := Files (Rank);
            begin
               Files (Rank) := Files (Best);
               Files (Best) := Swap;
            end;
            Ada.Text_IO.Put_Line ("  " & To_String (Files (Rank).Name) & ":" & Files (Rank).Uncovered'Image
                                  & " of" & Files (Rank).Total'Image & " lines uncovered");
         end;
      end loop;
      Ada.Text_IO.Put_Line ("  files measured:" & Count'Image);
   end Report_Files;

begin
   if not Ada.Directories.Exists (Root & "/pdflib.gpr") or else Alr = "" then
      Fail ("run from the pdflib root with alr on PATH");
      return;
   end if;
   if Processes.Run_Status
       ("coverage build", Root & "/tests", Alr,
        Processes.Arguments ([A ("-n"), A ("build"), A ("--"), A ("-XPDFLIB_BUILD_MODE=coverage"), A ("-largs"),
                              A ("--coverage")]), Quiet => True) /= 0
   then
      Fail ("instrumented build failed");
      return;
   end if;
   --  The line counts feed tools/evidence (ada_quality's TST-03 evidence); a failing run leaves none behind.
   if Ada.Directories.Exists (Counts) then
      Ada.Directories.Delete_File (Counts);
   end if;
   Clear_Counters;
   if Processes.Run_Status
       ("instrumented AUnit suite", Root & "/tests", Alr,
        Processes.Arguments ([A ("-n"), A ("exec"), A ("--"), A ("./bin/pdflib_tests")]), Quiet => True) /= 0
   then
      Fail ("the AUnit suite failed under instrumentation");
      return;
   end if;
   if Processes.Run_Status ("gcov", Root, Alr, Notes, Output, Quiet => True) /= 0 then
      Fail ("gcov failed");
      return;
   end if;
   declare
      Measured : constant String := Pairs (To_String (Output));
      Summary  : constant Gcov.Coverage_Summary :=
        Gcov.Parse_Lines_Executed_Output (To_String (Output), Root & "/src/");
   begin
      Ada.Text_IO.Put_Line ("check_coverage: src/" & Gcov.Covered_Lines (Summary)'Image & " of"
                            & Gcov.Total_Lines (Summary)'Image & " executable lines, " & Gcov.Percent_Image (Summary)
                            & " (no exclusions)");
      Report_Files (Measured);
      Gcov.Require_Minimum_Line_Coverage
        (Errors, Summary, Minimum_Basis_Points => 9_000, Minimum_Executable_Lines => 10_000);
      if Errors = 0 then
         declare
            File : Ada.Text_IO.File_Type;
         begin
            Ada.Text_IO.Create (File, Ada.Text_IO.Out_File, Counts);
            Ada.Text_IO.Put_Line (File, "covered=" & Ada.Strings.Fixed.Trim (Gcov.Covered_Lines (Summary)'Image,
                                                                         Ada.Strings.Both));
            Ada.Text_IO.Put_Line (File, "total=" & Ada.Strings.Fixed.Trim (Gcov.Total_Lines (Summary)'Image,
                                                                       Ada.Strings.Both));
            Ada.Text_IO.Close (File);
         end;
      end if;
   end;
   --  Restore the development build of the suite.
   if Processes.Run_Status ("development build", Root & "/tests", Alr, Processes.Arguments ([A ("-n"), A ("build")]),
                            Quiet => True) /= 0
   then
      Fail ("development rebuild failed");
      return;
   end if;
   if Errors > 0 then
      Fail ("below the 90% line coverage gate");
   end if;
end Check_Coverage;
