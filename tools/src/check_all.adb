with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with GNAT.OS_Lib;
with Project_Tools.Files;
with Project_Tools.Processes;

--  The pdflib gate (§17.3). Run from the repository root:
--
--     alr --chdir tools exec -- ./bin/check_all [--release]
--
--  Every lane runs a direct command or an in-process Ada check. A lane that
--  belongs to a phase not yet implemented is reported PENDING; in --release
--  mode a pending lane is a failure, so a release pass is never printed while
--  a requirement is skipped. Exit status is nonzero when any lane fails.
procedure Check_All is
   use Ada.Strings.Unbounded;
   package Processes renames Project_Tools.Processes;

   Release  : constant Boolean := Processes.Has_Argument ("--release");
   Failures : Natural := 0;
   Pending  : Natural := 0;

   function Find_Root return String is
      Here : constant String := Ada.Directories.Current_Directory;
   begin
      if Ada.Directories.Exists (Here & "/pdflib.gpr") then
         return Here;
      elsif Ada.Directories.Exists (Here & "/../pdflib.gpr") then
         return Ada.Directories.Full_Name (Here & "/..");
      else
         return "";
      end if;
   end Find_Root;

   Root : constant String := Find_Root;
   Alr  : constant String := Processes.Locate_Command ("alr");

   procedure Report (Lane : String; Passed : Boolean) is
   begin
      Ada.Text_IO.Put_Line ((if Passed then "PASS    " else "FAIL    ") & Lane);
      if not Passed then
         Failures := Failures + 1;
      end if;
   end Report;

   procedure Report_Pending (Lane : String; Phase : String) is
   begin
      Ada.Text_IO.Put_Line ("PENDING " & Lane & " (" & Phase & ")");
      Pending := Pending + 1;
   end Report_Pending;

   procedure Command
     (Lane : String; Dir : String; Items : Processes.Argument_Items)
   is
      Status : Integer;
   begin
      Status := Processes.Run_Status (Lane, Dir, Alr, Processes.Arguments (Items), Quiet => True);
      Report (Lane, Status = 0);
   end Command;

   function A (Value : String) return Unbounded_String renames Processes.Argument;

   --  Units in SPARK_Mode whose run-time safety is proved (docs/SPARK.md).
   Spark_Units : constant array (Positive range <>) of Unbounded_String :=
     [A ("pdflib-internal-checked_arithmetic.adb")];

   --  Lane: the pinned toolchain is the one Alire runs.
   procedure Check_Toolchain is
      Status : aliased Integer := -1;
   begin
      Ada.Directories.Set_Directory (Root);
      declare
         Output : constant String :=
           Processes.Command_Output
             (Alr, GNAT.OS_Lib.Argument_List'[new String'("exec"), new String'("--"), new String'("gnatls"),
                     new String'("--version")],
              Status => Status'Access);
      begin
         Report ("toolchain gnat_native 15.2.1 (GNATLS 15.2)",
                 Status = 0 and then Ada.Strings.Fixed.Index (Output, "GNATLS 15.2.") > 0);
      end;
   end Check_Toolchain;

   --  Lane: Ada-only sources (§1.1). No committed program or script in another language.
   procedure Check_Languages is
      Forbidden : constant array (Positive range <>) of Unbounded_String :=
        [A ("*.c"), A ("*.h"), A ("*.cc"), A ("*.cpp"), A ("*.hpp"), A ("*.rs"), A ("*.java"), A ("*.py"),
         A ("*.sh"), A ("*.bash"), A ("*.js"), A ("*.pl"), A ("*.rb"), A ("*.go"), A ("*.ps1"), A ("*.bat")];
      Skip : constant Project_Tools.Files.Name_List :=
        [A (".git"), A ("alire"), A ("obj"), A ("bin"), A ("lib"), A ("config")];
      Found : Natural := 0;
   begin
      for Pattern of Forbidden loop
         declare
            Hits : constant Project_Tools.Files.Path_List :=
              Project_Tools.Files.List_Tree (Root, To_String (Pattern), Skip);
         begin
            for Hit of Hits loop
               Ada.Text_IO.Put_Line ("  non-Ada source: " & To_String (Hit));
            end loop;
            Found := Found + Hits'Length;
         end;
      end loop;
      Report ("Ada-only source policy", Found = 0);
   end Check_Languages;

   --  Lane: no foreign bindings, process launch or OS-specific calls in the library (§1.1, §5).
   procedure Check_Library_Tokens is
      Tokens : constant array (Positive range <>) of Unbounded_String :=
        [A ("pragma Import"), A ("Import =>"), A ("Interfaces.C"), A ("Convention => C"),
         A ("Linker_Options"), A ("GNAT.OS_Lib"), A ("GNAT.Expect"), A ("Spawn"), A ("System.OS_Interface"),
         A ("Ada.Directories.Delete"), A ("Create_Directory"), A ("Ada.Text_IO.Create"),
         A ("GNAT.Sockets"), A ("Ada.Environment_Variables")];
      Sources : constant Project_Tools.Files.Path_List :=
        Project_Tools.Files.List_Tree (Root & "/src", "*.ad?");
      Found : Natural := 0;
   begin
      for Source of Sources loop
         declare
            Text : constant String := Project_Tools.Files.Read_Raw_File (To_String (Source));
            Line_Start : Positive := Text'First;
         begin
            for I in Text'Range loop
               if Text (I) = ASCII.LF or else I = Text'Last then
                  declare
                     Line : constant String := Text (Line_Start .. I);
                     Comment : constant Natural := Ada.Strings.Fixed.Index (Line, "--");
                     Code : constant String :=
                       (if Comment = 0 then Line else Line (Line'First .. Comment - 1));
                  begin
                     for Token of Tokens loop
                        if Ada.Strings.Fixed.Index (Code, To_String (Token)) > 0 then
                           Ada.Text_IO.Put_Line ("  forbidden token " & To_String (Token) & " in "
                                                 & To_String (Source));
                           Found := Found + 1;
                        end if;
                     end loop;
                  end;
                  Line_Start := I + 1;
               end if;
            end loop;
         end;
      end loop;
      Report ("library forbidden-token policy", Found = 0);
   end Check_Library_Tokens;

   --  Lane: the public API smoke crate withs no internal package.
   procedure Check_Smoke_Boundary is
      Sources : constant Project_Tools.Files.Path_List :=
        Project_Tools.Files.List_Tree (Root & "/public_api_smoke/src", "*.ad?");
      Found : Natural := 0;
   begin
      for Source of Sources loop
         if Ada.Strings.Fixed.Index
              (Project_Tools.Files.Read_Raw_File (To_String (Source)), "with Pdflib.Internal") > 0
         then
            Found := Found + 1;
         end if;
      end loop;
      Report ("public API smoke uses public packages only", Found = 0 and then Sources'Length > 0);
   end Check_Smoke_Boundary;

begin
   if Root = "" or else Alr = "" then
      Ada.Text_IO.Put_Line ("check_all: run from the pdflib root or tools/, with alr on PATH");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return;
   end if;

   Check_Toolchain;
   Check_Languages;
   Check_Library_Tokens;
   Check_Smoke_Boundary;
   Command ("root build (validation)", Root, [A ("-n"), A ("build"), A ("--validation")]);
   Command ("alr test (AUnit suite, exit status propagated)", Root, [A ("-n"), A ("test")]);
   Command ("public API smoke build", Root & "/public_api_smoke", [A ("-n"), A ("build")]);
   Command ("public API smoke run", Root & "/public_api_smoke",
            [A ("-n"), A ("exec"), A ("--"), A ("./bin/pdflib_public_api_smoke")]);
   Command ("examples build", Root & "/examples", [A ("-n"), A ("build")]);
   Command ("GNATprove check mode", Root,
            [A ("-n"), A ("exec"), A ("--"), A ("gnatprove"), A ("-P"), A ("pdflib.gpr"), A ("--mode=check"),
             A ("--level=0"), A ("-j4")]);

   --  Designated SPARK units (docs/SPARK.md). -j2: see AGENTS.md on memory.
   for Unit of Spark_Units loop
      Command ("GNATprove prove " & To_String (Unit), Root,
               [A ("-n"), A ("exec"), A ("--"), A ("gnatprove"), A ("-P"), A ("pdflib.gpr"), A ("--mode=prove"),
                A ("--level=2"), A ("-j2"), A ("--checks-as-errors=on"), A ("--warnings=error"),
                A ("-u"), Unit]);
   end loop;
   Report_Pending ("90% line coverage", "phase 15");
   Report_Pending ("feature matrix to test mapping (check_subset)", "phase 15");
   Report_Pending ("deterministic fuzz, 10,000 inputs", "phase 15");
   Report_Pending ("GNATdoc public documentation", "phase 16");
   Report_Pending ("Windows and macOS lanes", "phase 15");
   Report_Pending ("release manifest staging without local pins", "phase 16");

   Ada.Text_IO.Put_Line
     ("check_all:" & Failures'Image & " failed," & Pending'Image & " pending"
      & (if Release then " (release mode: pending lanes fail)" else " (development mode)"));
   if Failures > 0 or else (Release and then Pending > 0) then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Check_All;
