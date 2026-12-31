with Ada.Command_Line;
with Ada.Environment_Variables;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with GNAT.OS_Lib;
with Project_Tools.Alire_Manifests;
with Project_Tools.Files;
with Project_Tools.Lanes;
with Project_Tools.Processes;
with Platform_Lanes;

--  The pdflib gate (§17.3). Run from the repository root:
--
--     alr --chdir=tools exec -- ./bin/check_all [--release] [--fresh] [--only WORD ...]
--
--  --only runs just the lanes whose label contains one of the words, such as "P15-02" or "GNATprove". The
--  test, coverage, fuzz, proof and GNATdoc lanes are skipped while their inputs are those they last passed
--  with (obj/gate-stamps); --fresh and --release run them anyway. Independent lanes run side by side.
--
--  Every lane runs a direct command or an in-process Ada check. A lane that
--  belongs to a phase not yet implemented is reported PENDING; in --release
--  mode a pending lane is a failure, so a release pass is never printed while
--  a requirement is skipped. Exit status is nonzero when any lane fails.
procedure Check_All is
   use Ada.Strings.Unbounded;
   package Processes renames Project_Tools.Processes;
   use type Processes.Argument_Items;

   Release  : constant Boolean := Processes.Has_Argument ("--release");
   Failures : Natural := 0;
   Pending  : Natural := 0;
   Coverage_Passed : Boolean := False;
   Coverage_Unchanged : Boolean := False;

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
      if not Project_Tools.Lanes.Selected (Lane) then
         return;
      end if;
      Status := Processes.Run_Status (Lane, Dir, Alr, Processes.Arguments (Items), Quiet => True);
      Report (Lane, Status = 0);
   end Command;

   function A (Value : String) return Unbounded_String renames Processes.Argument;

   function Wanted (Lane : String) return Boolean renames Project_Tools.Lanes.Selected;

   --  Where a lane records the fingerprint of the inputs it last passed with.
   Stamps : constant String := Root & "/obj/gate-stamps/";

   function Print_Of (Items : Processes.Argument_Items) return String is
     (Project_Tools.Lanes.Fingerprint (Project_Tools.Files.Path_List (Items)));

   --  The library's own code and that of the crates it builds on.
   function Code_Inputs return Processes.Argument_Items is
     [A (Root & "/src"), A (Root & "/pdflib.gpr"), A (Root & "/alire.toml"), A (Root & "/share"),
      A (Root & "/../zlib/src"), A (Root & "/../jpeglib/src"), A (Root & "/../textrender/src"),
      A (Root & "/../imagelib/src"), A (Root & "/../cryptolib/src"), A (Root & "/../giflib/src")];

   --  The inputs of the test suite and of coverage: the code, the tests and their fixtures.
   function Test_Print return String is
     (Print_Of (Code_Inputs & [A (Root & "/tests/src"), A (Root & "/tests/fixtures"), A (Root & "/tests/alire.toml")]));

   --  The inputs of the fuzz lane: the code and the fuzzer.
   function Fuzz_Print return String is (Print_Of (Code_Inputs & [A (Root & "/tools/src")]));

   --  The inputs of the proof: pdflib's own sources and project.
   function Proof_Print return String is (Print_Of ([A (Root & "/src"), A (Root & "/pdflib.gpr")]));

   procedure Run_Lanes_In is new Project_Tools.Lanes.Run_Lanes (Report);

   --  Runs the wanted lanes of Items side by side in Dir and reports each; a release run never skips.
   procedure Run_Lanes (Items : Project_Tools.Lanes.Lane_Job_List; Print : String := ""; Dir : String := Root) is
   begin
      Run_Lanes_In (Items, Dir, Print, Always_Run => Release);
   end Run_Lanes;

   --  A lane for Run_Lanes; with a Stamp name it may be skipped while its inputs are unchanged.
   function Lane
     (Label, Program : String; Items : Processes.Argument_Items; Stamp : String := "")
      return Project_Tools.Lanes.Lane_Job is
     (Project_Tools.Lanes.Lane (Label, Program, Items, (if Stamp = "" then "" else Stamps & Stamp)));

   function Unchanged (Lane, Stamp, Print : String) return Boolean is
     (Project_Tools.Lanes.Unchanged (Lane, Stamps & Stamp, Print, Always_Run => Release));

   procedure Remember (Stamp, Print : String; Passed : Boolean) is
   begin
      Project_Tools.Lanes.Remember (Stamps & Stamp, Print, Passed, Always_Run => Release);
   end Remember;

   --  Units in SPARK_Mode whose run-time safety is proved (docs/SPARK.md).
   Spark_Units : constant array (Positive range <>) of Unbounded_String :=
     [A ("pdflib-internal-checked_arithmetic.adb")];

   --  Lane: the pinned toolchain is the one Alire runs.
   procedure Check_Toolchain is
      Status : aliased Integer := -1;
   begin
      if not Wanted ("P01-01 toolchain") then
         return;
      end if;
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

   --  Whether Name is a public specification: pdflib.ads or pdflib-*.ads outside Pdflib.Internal, the units
   --  whose GNATdoc pages are published.
   function Is_Public_Spec (Name : String) return Boolean is
     (Name = "pdflib.ads"
      or else (Name'Length > 11 and then Name (Name'First .. Name'First + 6) = "pdflib-"
               and then Name (Name'Last - 3 .. Name'Last) = ".ads"
               and then Ada.Strings.Fixed.Index (Name, "pdflib-internal") /= Name'First));

   --  Lane P16-01, second part: GNATdoc takes a package's description from one of several places, and a
   --  misplaced block is silently replaced by the first declaration's comment without any warning. So the
   --  first words of every public package's @summary line must appear in the generated HTML.
   procedure Check_Package_Summaries is
      Pages   : Unbounded_String;
      Missing : Natural := 0;
      Specs   : constant Project_Tools.Files.Path_List := Project_Tools.Files.List_Tree (Root & "/src", "pdflib*.ads");
   begin
      for Page of Project_Tools.Files.List_Tree (Root & "/obj/docs/html", "*.html") loop
         Append (Pages, Project_Tools.Files.Read_Raw_File (To_String (Page)));
      end loop;
      for Spec of Specs loop
         if Is_Public_Spec (Ada.Directories.Simple_Name (To_String (Spec))) then
            declare
               Text : constant String := Project_Tools.Files.Read_Raw_File (To_String (Spec));
               Tag  : constant Natural := Ada.Strings.Fixed.Index (Text, "--  @summary" & ASCII.LF);
               From : Natural;
               Stop : Natural;
            begin
               if Tag = 0 then
                  Missing := Missing + 1;
                  Ada.Text_IO.Put_Line ("  no @summary: " & To_String (Spec));
               else
                  --  The summary line: skip indentation and "--  ", then at most 40 characters up to the
                  --  first one that HTML escapes.
                  From := Ada.Strings.Fixed.Index (Text (Tag + 13 .. Text'Last), "--  ") + 4;
                  Stop := From;
                  while Stop <= Text'Last and then Stop - From < 40
                    and then Text (Stop) not in ASCII.LF | '&' | '<' | '>' | '"' | '''
                  loop
                     Stop := Stop + 1;
                  end loop;
                  if Stop - From < 8 or else Index (Pages, Text (From .. Stop - 1)) = 0 then
                     Missing := Missing + 1;
                     Ada.Text_IO.Put_Line ("  package description not published: " & To_String (Spec) & ": "
                                           & Text (From .. Stop - 1));
                  end if;
               end if;
            end;
         end if;
      end loop;
      Report ("P16-01 GNATdoc publishes every public package's own description" & Missing'Image & " missing",
              Missing = 0 and then Length (Pages) > 0);
   end Check_Package_Summaries;

   --  Lane P16-01: GNATdoc generates the public documentation (obj/docs/html) with no warning, error or
   --  unimplemented-construct report in a public specification. GNATdoc's leading style matches the
   --  sources (comments precede declarations). Units of the private Pdflib.Internal hierarchy are not
   --  published, so messages about them are not counted.
   --  GNATdoc reads only the sources, so its result does not depend on the platform. It runs on the Linux
   --  lane, which every release needs (as this host or as a passed CI job); the Windows and macOS lanes
   --  skip it, because GNATdoc and its libadalang closure do not build there from source.
   procedure Check_GNATdoc is
      use type Platform_Lanes.Host_Platform;
      Docs_Print : constant String := Print_Of ([A (Root & "/src"), A (Root & "/docs/public_docs.gpr")]);
      Before     : constant Natural := Failures;
      Status     : aliased Integer := -1;
      Bad        : Natural := 0;
   begin
      if Platform_Lanes.Host /= Platform_Lanes.Linux then
         Ada.Text_IO.Put_Line ("SKIP    P16-01 GNATdoc public documentation: runs on the Linux lane");
         return;
      elsif not Wanted ("P16-01 GNATdoc public documentation and every package's own description")
        or else Unchanged ("P16-01 GNATdoc public documentation and every package's own description", "gnatdoc",
                           Docs_Print)
      then
         return;
      end if;
      Project_Tools.Files.Delete_Tree (Root & "/obj/docs/html");
      Ada.Directories.Create_Path (Root & "/obj/docs");
      Ada.Directories.Set_Directory (Root);
      declare
         Output : constant String :=
           Processes.Command_Output
             (Alr, GNAT.OS_Lib.Argument_List'
                [new String'("-n"), new String'("exec"), new String'("--"), new String'("gnatdoc"),
                 new String'("-P"), new String'("docs/public_docs.gpr"), new String'("--style"),
                 new String'("leading"), new String'("--generate"), new String'("public"),
                 new String'("--backend"), new String'("html"), new String'("--warnings"),
                 new String'("-O"), new String'("obj/docs/html")],
              Status => Status'Access, Err_To_Out => True);
         First : Positive := Output'First;
      begin
         --  Warnings and errors name their file first ("file:line:col: ..."), so the first public-spec name
         --  in a line decides. Lines that start with "<" are gnatdoc's debug dumps of a construct (it prints
         --  one for every package renaming); they report nothing, and a real failure comes as its own
         --  "file:line:col: internal error" line.
         while First <= Output'Last loop
            declare
               Last : Natural := Ada.Strings.Fixed.Index (Output (First .. Output'Last), [ASCII.LF]);
            begin
               if Last = 0 then
                  Last := Output'Last + 1;
               end if;
               declare
                  Line  : constant String := Output (First .. Last - 1);
                  Start : constant Natural := Ada.Strings.Fixed.Index (Line, "pdflib");
                  Stop  : Natural;
               begin
                  if Start > 0 and then not (Line'Length > 0 and then Line (Line'First) = '<') then
                     Stop := Ada.Strings.Fixed.Index (Line (Start .. Line'Last), ":");
                     if Stop > Start and then Is_Public_Spec (Line (Start .. Stop - 1)) then
                        Bad := Bad + 1;
                        if Bad <= 20 then
                           Ada.Text_IO.Put_Line ("  gnatdoc: " & Line);
                        end if;
                     end if;
                  end if;
               end;
               First := Last + 1;
            end;
         end loop;
      end;
      Report ("P16-01 GNATdoc public documentation: no warning or error in a public specification" & Bad'Image
              & " found",
              Status = 0 and then Bad = 0 and then Ada.Directories.Exists (Root & "/obj/docs/html/index.html"));
      Check_Package_Summaries;
      Remember ("gnatdoc", Docs_Print, Failures = Before);
   end Check_GNATdoc;

   --  Lane P16-02: the release manifest is the root manifest without its local sibling pins. It is staged
   --  with the release sources in obj/release/pdflib, checked by project_tools, and each native dependency
   --  must then be a crate the configured Alire indexes provide. Checked read-only with alr show: nothing is
   --  resolved, fetched or installed. A name the indexes know only as an external (for zlib, the system C
   --  library, which §4 forbids) does not count.
   procedure Check_Release_Manifest is
      Stage    : constant String := Root & "/obj/release/pdflib";
      Crates   : constant array (Positive range <>) of Unbounded_String :=
        [A ("zlib"), A ("jpeglib"), A ("textrender"), A ("imagelib"), A ("giflib")];

      --  Copies the release sources into a fresh Stage.
      procedure Stage_Sources is
      begin
         Project_Tools.Files.Delete_Tree (Stage);
         Ada.Directories.Create_Path (Stage);
         Project_Tools.Files.Copy_Filtered_Tree (Root & "/src", Stage & "/src", [1 .. 0 => <>], [1 .. 0 => <>]);
         Project_Tools.Files.Copy_Filtered_Tree
           (Root & "/share", Stage & "/share", [1 .. 0 => <>], [1 .. 0 => <>]);
         for Name of Project_Tools.Files.Name_List'
           [A ("pdflib.gpr"), A ("LICENSE"), A ("NOTICE.md"), A ("README.md"), A ("CHANGELOG.md")]
         loop
            Project_Tools.Files.Copy_File (Root & "/" & To_String (Name), Stage & "/" & To_String (Name));
         end loop;
      end Stage_Sources;

      --  Manifest without each [[pins]] table (header to the next blank line) and the comment lines about
      --  the pins.
      function Without_Pins (Manifest : String) return String is
         Staged : Unbounded_String;
         First  : Positive := Manifest'First;
         In_Pin : Boolean := False;
      begin
         while First <= Manifest'Last loop
            declare
               Found : constant Natural := Ada.Strings.Fixed.Index (Manifest (First .. Manifest'Last), [ASCII.LF]);
               Last  : constant Positive := (if Found = 0 then Manifest'Last + 1 else Found);
               Line  : constant String := Manifest (First .. Last - 1);
            begin
               if Line = "[[pins]]" then
                  In_Pin := True;
               elsif In_Pin and then Line = "" then
                  In_Pin := False;
               elsif not In_Pin
                 and then not (Line'Length > 0 and then Line (Line'First) = '#'
                               and then Ada.Strings.Fixed.Index (Line, "pin") > 0)
               then
                  Append (Staged, Line & ASCII.LF);
               end if;
               First := Last + 1;
            end;
         end loop;
         return To_String (Staged);
      end Without_Pins;

      --  Writes Text to the file Path.
      procedure Write_File (Path, Text : String) is
         File : Ada.Text_IO.File_Type;
      begin
         Ada.Text_IO.Create (File, Ada.Text_IO.Out_File, Path);
         Ada.Text_IO.Put (File, Text);
         Ada.Text_IO.Close (File);
      end Write_File;

      --  True when project_tools accepts the staged crate and its release manifest.
      function Staged_Manifest_Valid return Boolean is
      begin
         Project_Tools.Alire_Manifests.Require_Staged_Crate_Source (Stage, "pdflib", "pdflib.gpr", Quiet => True);
         Project_Tools.Alire_Manifests.Require_Release_Dependencies
           (Stage & "/alire.toml", [A ("jpeglib"), A ("textrender"), A ("imagelib")], Quiet => True);
         --  The native zlib is constrained to 0.x: the community index's `zlib` is the system C library
         --  (1.3.x), which an unconstrained release build would resolve to (ROADMAP B7).
         Project_Tools.Files.Require_Contains
           (Stage & "/alire.toml", "zlib = ""^0.1.0""", "release manifest must constrain zlib to ^0.1.0",
            Quiet => True);
         return True;
      exception
         when Program_Error =>
            return False;
      end Staged_Manifest_Valid;

      --  The names (each after a space) of the crates that alr show does not find in the indexes.
      function Missing_Crates return String is
         Missing : Unbounded_String;
      begin
         for Name of Crates loop
            declare
               Status : aliased Integer := -1;
               Output : constant String :=
                 Processes.Command_Output
                   (Alr, GNAT.OS_Lib.Argument_List'[new String'("-n"), new String'("show"),
                                                    new String'(To_String (Name))],
                    Status => Status'Access, Err_To_Out => True);
            begin
               if Status /= 0 or else Ada.Strings.Fixed.Index (Output, "Not found") > 0 then
                  Append (Missing, " " & Name);
               end if;
            end;
         end loop;
         return To_String (Missing);
      end Missing_Crates;

      Manifest : constant String := Project_Tools.Files.Read_Raw_File (Root & "/alire.toml");
   begin
      if not Wanted ("P16-02 release manifest staged without local pins and its dependencies resolve") then
         return;
      end if;
      Stage_Sources;
      Write_File (Stage & "/alire.toml", Without_Pins (Manifest));
      Report ("P16-02 release manifest staged without local pins (obj/release/pdflib)", Staged_Manifest_Valid);
      declare
         Missing : constant String := Missing_Crates;
      begin
         if Missing'Length = 0 then
            Report ("P16-02 release dependencies resolve to native crates of the configured indexes", True);
         else
            Report_Pending ("P16-02 release dependencies resolve to native crates of the configured indexes;"
                            & " not in any index:" & Missing & " (release blocked, ROADMAP B7)",
                            "not published");
         end if;
      end;
   end Check_Release_Manifest;

   --  B8: ada_quality's TST-03 reads coverage/gcov-summary.txt, check_coverage's line counts bound to
   --  ada_quality's fingerprints of this tree. tools/evidence writes it; it is its own crate because it depends
   --  on ada_quality, which CI does not check out. It runs last, so the fingerprint sees the tree as the gate
   --  leaves it, and only on a local Linux run whose coverage lane passed: the file is committed from there.
   procedure Write_Coverage_Evidence is
      use type Platform_Lanes.Host_Platform;
      Lane : constant String := "B8 ada_quality coverage evidence, coverage/gcov-summary.txt (tools/evidence)";
   begin
      if not Wanted (Lane) then
         return;
      elsif Coverage_Unchanged then
         Ada.Text_IO.Put_Line ("SKIP    " & Lane & ": coverage is unchanged since it passed; the evidence stands");
         return;
      end if;
      if Platform_Lanes.Host /= Platform_Lanes.Linux or else Ada.Environment_Variables.Exists ("GITHUB_ACTIONS")
      then
         Ada.Text_IO.Put_Line ("SKIP    " & Lane & ": written by local Linux gate runs and committed");
      elsif not Ada.Directories.Exists (Root & "/../ada_quality/alire.toml") then
         --  A tree without the ada_quality checkout beside it, such as ada_quality's own staged copy that runs
         --  this gate for REL-01, cannot build the writer; it reads the committed evidence instead.
         Ada.Text_IO.Put_Line ("SKIP    " & Lane & ": no ada_quality checkout beside this tree");
      elsif not Coverage_Passed then
         Report (Lane & ": needs a passing coverage lane", False);
      else
         Report (Lane,
                 Processes.Run_Status ("evidence build", Root & "/tools/evidence", Alr,
                                       Processes.Arguments ([A ("-n"), A ("build")]), Quiet => True) = 0
                 and then Processes.Run_Status
                   ("write_coverage_evidence", Root, Alr,
                    Processes.Arguments ([A ("-n"), A ("--chdir=tools/evidence"), A ("exec"), A ("--"),
                                          A ("./bin/write_coverage_evidence"), A (Root)]), Quiet => True) = 0);
      end if;
   end Write_Coverage_Evidence;

   --  Lane: Ada-only sources (§1.1). No committed program or script in another language.
   procedure Check_Languages is
      Forbidden : constant array (Positive range <>) of Unbounded_String :=
        [A ("*.c"), A ("*.h"), A ("*.cc"), A ("*.cpp"), A ("*.hpp"), A ("*.rs"), A ("*.java"), A ("*.py"),
         A ("*.sh"), A ("*.bash"), A ("*.js"), A ("*.pl"), A ("*.rb"), A ("*.go"), A ("*.ps1"), A ("*.bat")];
      Skip : constant Project_Tools.Files.Name_List :=
        [A (".git"), A ("alire"), A ("obj"), A ("bin"), A ("lib"), A ("config")];
      Found : Natural := 0;
   begin
      if not Wanted ("P01-01 Ada-only source policy") then
         return;
      end if;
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
      if not Wanted ("P01-01 library forbidden-token policy") then
         return;
      end if;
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
      if not Wanted ("P01-04 public API smoke uses public packages only") then
         return;
      end if;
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
   --  allowlisted operating-system file primitives of Zlib.Native_Files and
   --  Zlib.Archive_Unix (POSIX *at calls, statx, extended attributes and
   --  owners; Win32 handle queries), the Linux CPU feature query getauxval
   --  of its XZ acceleration, the compiler intrinsics of its Zstandard codec (instructions the compiler
   --  emits: no library is linked for them) and the macOS clock it times a
   --  limit by (jpeglib, textrender, imagelib and giflib have none),
   --  which pdflib never calls (see docs/DEPENDENCIES.md).
   procedure Check_Link_Closure is
      Binder : constant String := Root & "/tests/obj/b__pdflib_tests.adb";
      Allowed_Prefixes : constant array (Positive range <>) of Unbounded_String :=
        [A ("Ada."), A ("System."), A ("Interfaces."), A ("GNAT."), A ("Pdflib"), A ("Zlib"), A ("Cryptolib"),
         A ("CryptoLib"), A ("Jpeglib"), A ("Textrender"), A ("Imagelib"), A ("Giflib"), A ("Aunit"), A ("AUnit"),
         A ("Pdflib_Tests")];
      Allowed_Externals : constant array (Positive range <>) of Unbounded_String :=
        [A ("rename"), A ("utimes"), A ("fdopen"), A ("_wfopen"), A ("_wopen"), A ("GetFileAttributesW"),
         A ("GetFileAttributesExW"),
         A ("SetFileAttributesW"), A ("CreateDirectoryW"), A ("RemoveDirectoryW"), A ("DeleteFileW"),
         A ("MoveFileExW"), A ("SetFileTime"), A ("CreateFileW"), A ("CloseHandle"), A ("FindFirstFileW"),
         A ("FindNextFileW"), A ("FindClose"), A ("GetFullPathNameW"), A ("_wrename"), A ("_wremove"),
         A ("__builtin_bswap64"), A ("__builtin_clz"), A ("__builtin_clzll"), A ("__builtin_ctzll"),
         A ("__builtin_prefetch"), A ("__builtin_ia32_pmovmskb128"),
         A ("clock_gettime_nsec_np"),
         A ("open"), A ("read"), A ("openat"), A ("mkdirat"), A ("unlinkat"), A ("renameat"), A ("linkat"),
         A ("symlinkat"), A ("readlink"), A ("statx"), A ("fchmod"), A ("lchown"), A ("utimensat"),
         A ("llistxattr"), A ("lgetxattr"), A ("lsetxattr"), A ("getauxval"),
         A ("_get_osfhandle"), A ("GetFileInformationByHandle"), A ("GetFileInformationByHandleEx"),
         A ("DeviceIoControl"), A ("CreateSymbolicLinkW")];
      Dependency_Sources : constant array (Positive range <>) of Unbounded_String :=
        [A (Root & "/../zlib/src"), A (Root & "/../cryptolib/src"), A (Root & "/../jpeglib/src"),
         A (Root & "/../textrender/src"), A (Root & "/../imagelib/src"), A (Root & "/../giflib/src")];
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

      --  Counts in Bad (and reports) each unit of the binder file Text outside the allowed hierarchies.
      procedure Check_Binder_Units (Text : String) is
         Pos : Natural := Text'First;
      begin
         --  Elaboration comments in the binder file read "   --  <Unit> (spec|body)".
         loop
            Pos := Ada.Strings.Fixed.Index (Text (Pos .. Text'Last), "--  ");
            exit when Pos = 0;
            declare
               Found    : constant Natural := Ada.Strings.Fixed.Index (Text (Pos .. Text'Last), [1 => ASCII.LF]);
               Line_End : constant Positive := (if Found = 0 then Text'Last + 1 else Found);
               Line     : constant String := Text (Pos + 4 .. Line_End - 1);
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
               Pos := Line_End;
               exit when Pos >= Text'Last;
            end;
         end loop;
      end Check_Binder_Units;

      --  True when Name is an allowlisted external.
      function Allowed_External (Name : String) return Boolean is
         Found : Boolean := False;
      begin
         for Ext of Allowed_Externals loop
            Found := Found or else To_String (Ext) = Name;
         end loop;
         return Found;
      end Allowed_External;

      --  Counts in Bad (and reports) each External_Name of the source file Source that is not allowlisted.
      procedure Check_Externals (Source : String) is
         Text : constant String := Project_Tools.Files.Read_Raw_File (Source);
         Pos  : Natural := Text'First;
      begin
         loop
            Pos := Ada.Strings.Fixed.Index (Text (Pos .. Text'Last), "External_Name => """);
            exit when Pos = 0;
            declare
               First : constant Positive := Pos + 18;
               Last  : constant Natural := Ada.Strings.Fixed.Index (Text (First .. Text'Last), """") - 1;
               Name  : constant String := Text (First .. Last);
            begin
               if not Allowed_External (Name) then
                  Ada.Text_IO.Put_Line ("  foreign entry point " & Name & " in " & Source);
                  Bad := Bad + 1;
               end if;
               Pos := Last + 1;
            end;
         end loop;
      end Check_Externals;
   begin
      if not Wanted ("P01-05 dependency link closure") then
         return;
      end if;
      if not Ada.Directories.Exists (Binder) then
         Report ("P01-05 dependency link closure (binder file missing; run after alr test)", False);
         return;
      end if;
      Check_Binder_Units (Project_Tools.Files.Read_Raw_File (Binder));
      for Dir of Dependency_Sources loop
         for Source of Project_Tools.Files.List_Tree (To_String (Dir), "*.adb") loop
            Check_Externals (To_String (Source));
         end loop;
      end loop;
      Report ("P01-05 dependency link closure is native Ada (OS file primitives allowlisted)", Bad = 0);
   end Check_Link_Closure;

begin
   if Root = "" or else Alr = "" then
      Ada.Text_IO.Put_Line ("check_all: run from the pdflib root or tools/, with alr on PATH");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return;
   elsif Release and then Project_Tools.Lanes.Filtered then
      Ada.Text_IO.Put_Line ("check_all: a release run checks every lane; leave out --only");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return;
   end if;

   Check_Toolchain;
   Check_Languages;
   Check_Library_Tokens;
   Check_Smoke_Boundary;
   Command ("P01-01 root build (validation)", Root, [A ("-n"), A ("build"), A ("--validation")]);
   Run_Lanes ([Lane ("alr test (AUnit suite)", Alr, [A ("-n"), A ("test")], Stamp => "tests")], Test_Print);
   --  P01-02: with the demonstration variable set the suite registers one
   --  failing test; alr test must then exit nonzero.
   declare
      Lane : constant String := "P01-02 a failing AUnit assertion makes alr test exit nonzero";
      Failed : Boolean;
   begin
      if Wanted (Lane) and then not Unchanged (Lane, "tests-failure", Test_Print) then
         Ada.Environment_Variables.Set ("PDFLIB_TESTS_DEMONSTRATE_FAILURE", "P01-02");
         Failed := Processes.Run_Status ("alr test (failure demonstration)", Root, Alr,
                                         Processes.Arguments ([A ("-n"), A ("test")]), Quiet => True) /= 0;
         Ada.Environment_Variables.Clear ("PDFLIB_TESTS_DEMONSTRATE_FAILURE");
         Report (Lane, Failed);
         Remember ("tests-failure", Test_Print, Failed);
      end if;
   end;
   Run_Lanes
     ([Lane ("structural fixtures match generate_fixtures (no drift)", Root & "/tools/bin/generate_fixtures",
             [A ("--check")]),
       Lane ("P01-05 share/ checksums match share/ASSETS.md; data units match import_assets (no drift)",
             Root & "/tools/bin/import_assets", [A ("--check")]),
       Lane ("P15-01 feature matrix and completed acceptance IDs map to tests (check_subset)",
             Root & "/tools/bin/check_subset", [1 .. 0 => <>]),
       Lane ("P15-02 deterministic fuzz, 10,000 inputs, fixed seed (fuzz_pdf)", Root & "/tools/bin/fuzz_pdf",
             [A ("--count"), A ("10000"), A ("--seed"), A ("1502")], Stamp => "fuzz")],
      Fuzz_Print);
   Check_Link_Closure;
   Command ("P01-04 public API smoke build", Root & "/public_api_smoke", [A ("-n"), A ("build")]);
   Command ("public API smoke run", Root & "/public_api_smoke",
            [A ("-n"), A ("exec"), A ("--"), A ("./bin/pdflib_public_api_smoke")]);
   Command ("examples build", Root & "/examples", [A ("-n"), A ("build")]);
   --  P16-03: the program docs/QUICKSTART.md quotes, as an external caller, renders and extracts an
   --  ordinary document (a corpus file whose every step succeeds; reviewed in tests/fixtures/MANIFEST.md).
   if Wanted ("P16-03 quickstart example renders and extracts a document through public packages only") then
   declare
      Status : aliased Integer := -1;
      Output : constant String :=
        Processes.Command_Output
          (Root & "/examples/bin/pdf_quickstart",
           GNAT.OS_Lib.Argument_List'[new String'(Root & "/tests/fixtures/corpus/office-writer.pdf"),
                                      new String'(Root & "/share/fonts/urw-base35")],
           Status => Status'Access, Err_To_Out => True);
   begin
      Report ("P16-03 quickstart example renders and extracts a document through public packages only",
              Status = 0 and then Ada.Strings.Fixed.Index (Output, "render: SUCCESS") > 0
              and then Ada.Strings.Fixed.Index (Output, "extract: SUCCESS") > 0);
   end;
   end if;
   --  pdflib's own units only: dependency crates are audited by their own
   --  projects (jpeglib has SPARK_Mode units outside the SPARK subset).
   Run_Lanes
     ([Lane ("GNATprove check mode", Alr,
             [A ("-n"), A ("exec"), A ("--"), A ("gnatprove"), A ("-P"), A ("pdflib.gpr"), A ("--mode=check"),
              A ("--level=0"), A ("-j4"), A ("--no-subprojects")], Stamp => "spark-check")],
      Proof_Print);

   --  Designated SPARK units (docs/SPARK.md). -j2: see AGENTS.md on memory.
   for Unit of Spark_Units loop
      Run_Lanes
        ([Lane ("GNATprove prove " & To_String (Unit), Alr,
                [A ("-n"), A ("exec"), A ("--"), A ("gnatprove"), A ("-P"), A ("pdflib.gpr"), A ("--mode=prove"),
                 A ("--level=2"), A ("-j2"), A ("--checks-as-errors=on"), A ("--warnings=error"),
                 A ("-u"), Unit], Stamp => "prove-" & To_String (Unit))],
         Proof_Print);
   end loop;
   --  Rebuilds the suite instrumented and then normally again; last, so the
   --  link-closure lane above reads the development binder file. Coverage measures one suite over one
   --  set of sources, and pdflib has no platform-specific code, so it runs on the Linux lane, which every
   --  release needs. The Windows and macOS lanes skip it: macOS's gcov attributes lines to the wrong
   --  file (a 57-line spec reported with 111,223 executable lines), and Windows' gcov names files with
   --  backslashes.
   declare
      use type Platform_Lanes.Host_Platform;
   begin
      if Platform_Lanes.Host = Platform_Lanes.Linux then
         declare
            Lane : constant String := "P15-03 90% line coverage of src/, no exclusions (check_coverage)";
         begin
            if not Wanted (Lane) then
               null;
            elsif Unchanged (Lane, "coverage", Test_Print) then
               Coverage_Passed := True;
               Coverage_Unchanged := True;
            else
               Coverage_Passed := Processes.Run_Status ("check_coverage", Root, Root & "/tools/bin/check_coverage",
                                                        Processes.No_Arguments, Quiet => True) = 0;
               Report (Lane, Coverage_Passed);
               Remember ("coverage", Test_Print, Coverage_Passed);
            end if;
         end;
      else
         Ada.Text_IO.Put_Line ("SKIP    P15-03 90% line coverage of src/: runs on the Linux lane");
      end if;
   end;
   Check_GNATdoc;
   --  P15-05: this gate is the lane of the platform it runs on; the other two count only when the CI
   --  workflow's job for that platform passed on this exact commit (Platform_Lanes). A lane without that
   --  record stays pending, so --release fails instead of inferring success.
   declare
      use type Platform_Lanes.Host_Platform;
      Here : constant Platform_Lanes.Host_Platform := Platform_Lanes.Host;
   begin
      if Here = Platform_Lanes.None then
         if Wanted ("P15-05 host lane: this host is not Linux, Windows or macOS") then
            Report ("P15-05 host lane: this host is not Linux, Windows or macOS", False);
         end if;
      end if;
      for Lane in Platform_Lanes.Platform loop
         if Platform_Lanes.Host_Platform'Val (Platform_Lanes.Platform'Pos (Lane) + 1) = Here then
            if Project_Tools.Lanes.Filtered then
               Ada.Text_IO.Put_Line ("SKIP    P15-05 " & Platform_Lanes.Name (Lane)
                                     & " lane: needs a run of every lane, without --only");
            else
               if Wanted ("P15-05 " & Platform_Lanes.Name (Lane) & " lane: every lane above passed on this host") then
                  Report ("P15-05 " & Platform_Lanes.Name (Lane) & " lane: every lane above passed on this host",
                          Failures = 0);
               end if;
            end if;
         else
            declare
               Found : constant Platform_Lanes.Evidence := Platform_Lanes.CI_Result (Root, Lane);
            begin
               if Found.Verified then
                  if Wanted ("P15-05 " & Platform_Lanes.Name (Lane) & " lane: " & Found.Detail) then
                     Report ("P15-05 " & Platform_Lanes.Name (Lane) & " lane: " & Found.Detail, True);
                  end if;
               else
                  Report_Pending ("P15-05 " & Platform_Lanes.Name (Lane) & " lane", Found.Detail);
               end if;
            end;
         end if;
      end loop;
   end;
   Check_Release_Manifest;
   Write_Coverage_Evidence;

   Ada.Text_IO.Put_Line
     ("check_all:" & Failures'Image & " failed," & Pending'Image & " pending"
      & (if Release then " (release mode: pending lanes fail)" else " (development mode)")
      & (if Project_Tools.Lanes.Filtered then ", only the lanes named by --only ran" else ""));
   if Failures > 0 or else (Release and then Pending > 0) then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Check_All;
