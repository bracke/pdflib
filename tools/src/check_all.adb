with Ada.Command_Line;
with Ada.Environment_Variables;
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
         Report ("P01-01 toolchain gnat_native 15.2.1 (GNATLS 15.2)",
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
      Report ("P01-01 Ada-only source policy", Found = 0);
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
      Report ("P01-01 library forbidden-token policy", Found = 0);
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
      Report ("P01-04 public API smoke uses public packages only", Found = 0 and then Sources'Length > 0);
   end Check_Smoke_Boundary;

   --  Lane (P03-05, §4): the linked dependency closure is native Ada. Every
   --  unit named in the test binder file comes from an allowed hierarchy, and
   --  the only foreign entry points in the sibling dependencies are the
   --  allowlisted operating-system file primitives of Zlib.Native_Files
   --  (jpeglib and textrender have none),
   --  which pdflib never calls (see docs/DEPENDENCIES.md).
   procedure Check_Link_Closure is
      Binder : constant String := Root & "/tests/obj/b__pdflib_tests.adb";
      Allowed_Prefixes : constant array (Positive range <>) of Unbounded_String :=
        [A ("Ada."), A ("System."), A ("Interfaces."), A ("GNAT."), A ("Pdflib"), A ("Zlib"), A ("Cryptolib"),
         A ("CryptoLib"), A ("Jpeglib"), A ("Textrender"), A ("Aunit"), A ("AUnit"), A ("Pdflib_Tests")];
      Allowed_Externals : constant array (Positive range <>) of Unbounded_String :=
        [A ("rename"), A ("utimes"), A ("fdopen"), A ("_wfopen"), A ("_wopen"), A ("GetFileAttributesW"),
         A ("GetFileAttributesExW"),
         A ("SetFileAttributesW"), A ("CreateDirectoryW"), A ("RemoveDirectoryW"), A ("DeleteFileW"),
         A ("MoveFileExW"), A ("SetFileTime"), A ("CreateFileW"), A ("CloseHandle"), A ("FindFirstFileW"),
         A ("FindNextFileW"), A ("FindClose"), A ("GetFullPathNameW"), A ("_wrename"), A ("_wremove")];
      Dependency_Sources : constant array (Positive range <>) of Unbounded_String :=
        [A (Root & "/../zlib/src"), A (Root & "/../cryptolib/src"), A (Root & "/../jpeglib/src"),
         A (Root & "/../textrender/src")];
      Bad : Natural := 0;

      function Allowed_Unit (Name : String) return Boolean is
      begin
         for Prefix of Allowed_Prefixes loop
            declare
               P : constant String := To_String (Prefix);
            begin
               if Name'Length >= P'Length and then Name (Name'First .. Name'First + P'Length - 1) = P then
                  return True;
               end if;
            end;
         end loop;
         return False;
      end Allowed_Unit;
   begin
      if not Ada.Directories.Exists (Binder) then
         Report ("P01-05 dependency link closure (binder file missing; run after alr test)", False);
         return;
      end if;
      declare
         Text : constant String := Project_Tools.Files.Read_Raw_File (Binder);
         Pos  : Natural := Text'First;
      begin
         --  Elaboration comments in the binder file read "   --  <Unit> (spec|body)".
         loop
            Pos := Ada.Strings.Fixed.Index (Text (Pos .. Text'Last), "--  ");
            exit when Pos = 0;
            declare
               Line_End : Natural := Ada.Strings.Fixed.Index (Text (Pos .. Text'Last), [1 => ASCII.LF]);
            begin
               if Line_End = 0 then
                  Line_End := Text'Last + 1;
               end if;
               declare
                  Line : constant String := Text (Pos + 4 .. Line_End - 1);
               begin
                  if Ada.Strings.Fixed.Index (Line, " (spec)") > 0 or else Ada.Strings.Fixed.Index (Line, " (body)") > 0
                  then
                     declare
                        Name : constant String := Line (Line'First .. Ada.Strings.Fixed.Index (Line, " (") - 1);
                     begin
                        if not Allowed_Unit (Name) then
                           Ada.Text_IO.Put_Line ("  unexpected linked unit: " & Name);
                           Bad := Bad + 1;
                        end if;
                     end;
                  end if;
               end;
               Pos := Line_End;
               exit when Pos >= Text'Last;
            end;
         end loop;
      end;
      for Dir of Dependency_Sources loop
         for Source of Project_Tools.Files.List_Tree (To_String (Dir), "*.adb") loop
            declare
               Text : constant String := Project_Tools.Files.Read_Raw_File (To_String (Source));
               Pos  : Natural := Text'First;
            begin
               loop
                  Pos := Ada.Strings.Fixed.Index (Text (Pos .. Text'Last), "External_Name => """);
                  exit when Pos = 0;
                  declare
                     First : constant Positive := Pos + 18;
                     Last  : constant Natural := Ada.Strings.Fixed.Index (Text (First .. Text'Last), """") - 1;
                     Name  : constant String := Text (First .. Last);
                     Found : Boolean := False;
                  begin
                     for Ext of Allowed_Externals loop
                        Found := Found or else To_String (Ext) = Name;
                     end loop;
                     if not Found then
                        Ada.Text_IO.Put_Line ("  foreign entry point " & Name & " in " & To_String (Source));
                        Bad := Bad + 1;
                     end if;
                     Pos := Last + 1;
                  end;
               end loop;
            end;
         end loop;
      end loop;
      Report ("P01-05 dependency link closure is native Ada (OS file primitives allowlisted)", Bad = 0);
   end Check_Link_Closure;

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
   Command ("P01-01 root build (validation)", Root, [A ("-n"), A ("build"), A ("--validation")]);
   Command ("alr test (AUnit suite)", Root, [A ("-n"), A ("test")]);
   --  P01-02: with the demonstration variable set the suite registers one
   --  failing test; alr test must then exit nonzero.
   Ada.Environment_Variables.Set ("PDFLIB_TESTS_DEMONSTRATE_FAILURE", "P01-02");
   Report ("P01-02 a failing AUnit assertion makes alr test exit nonzero",
           Processes.Run_Status ("alr test (failure demonstration)", Root, Alr,
                                 Processes.Arguments ([A ("-n"), A ("test")]), Quiet => True) /= 0);
   Ada.Environment_Variables.Clear ("PDFLIB_TESTS_DEMONSTRATE_FAILURE");
   Report ("structural fixtures match generate_fixtures (no drift)",
           Processes.Run_Status ("generate_fixtures --check", Root, Root & "/tools/bin/generate_fixtures",
                                 Processes.Arguments ([A ("--check")]), Quiet => True) = 0);
   Report ("P01-05 share/ checksums match share/ASSETS.md; data units match import_assets (no drift)",
           Processes.Run_Status ("import_assets --check", Root, Root & "/tools/bin/import_assets",
                                 Processes.Arguments ([A ("--check")]), Quiet => True) = 0);
   Check_Link_Closure;
   Command ("P01-04 public API smoke build", Root & "/public_api_smoke", [A ("-n"), A ("build")]);
   Command ("public API smoke run", Root & "/public_api_smoke",
            [A ("-n"), A ("exec"), A ("--"), A ("./bin/pdflib_public_api_smoke")]);
   Command ("examples build", Root & "/examples", [A ("-n"), A ("build")]);
   --  pdflib's own units only: dependency crates are audited by their own
   --  projects (jpeglib has SPARK_Mode units outside the SPARK subset).
   Command ("GNATprove check mode", Root,
            [A ("-n"), A ("exec"), A ("--"), A ("gnatprove"), A ("-P"), A ("pdflib.gpr"), A ("--mode=check"),
             A ("--level=0"), A ("-j4"), A ("--no-subprojects")]);

   --  Designated SPARK units (docs/SPARK.md). -j2: see AGENTS.md on memory.
   for Unit of Spark_Units loop
      Command ("GNATprove prove " & To_String (Unit), Root,
               [A ("-n"), A ("exec"), A ("--"), A ("gnatprove"), A ("-P"), A ("pdflib.gpr"), A ("--mode=prove"),
                A ("--level=2"), A ("-j2"), A ("--checks-as-errors=on"), A ("--warnings=error"),
                A ("-u"), Unit]);
   end loop;
   Report ("P15-01 feature matrix and completed acceptance IDs map to tests (check_subset)",
           Processes.Run_Status ("check_subset", Root, Root & "/tools/bin/check_subset", Processes.No_Arguments,
                                 Quiet => True) = 0);
   Report ("P15-02 deterministic fuzz, 10,000 inputs, fixed seed (fuzz_pdf)",
           Processes.Run_Status ("fuzz_pdf", Root, Root & "/tools/bin/fuzz_pdf",
                                 Processes.Arguments ([A ("--count"), A ("10000"), A ("--seed"), A ("1502")]),
                                 Quiet => True) = 0);
   --  Rebuilds the suite instrumented and then normally again; last, so the
   --  link-closure lane above reads the development binder file.
   Report ("P15-03 90% line coverage of src/, no exclusions (check_coverage)",
           Processes.Run_Status ("check_coverage", Root, Root & "/tools/bin/check_coverage", Processes.No_Arguments,
                                 Quiet => True) = 0);
   Report_Pending ("GNATdoc public documentation", "phase 16");
   Report ("P15-05 Linux lane: every lane above passed on this POSIX host",
           Failures = 0 and then GNAT.OS_Lib.Directory_Separator = '/');
   --  P15-05: this gate is the Linux lane. No Windows or macOS host is available (ROADMAP B5): the
   --  release stays blocked, so --release fails here instead of inferring success.
   Report_Pending ("P15-05 Windows and macOS lanes (release blocked, ROADMAP B5)", "no host");
   Report_Pending ("release manifest staging without local pins", "phase 16");

   Ada.Text_IO.Put_Line
     ("check_all:" & Failures'Image & " failed," & Pending'Image & " pending"
      & (if Release then " (release mode: pending lanes fail)" else " (development mode)"));
   if Failures > 0 or else (Release and then Pending > 0) then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Check_All;
