with Ada.Directories;
with Ada.Strings.Unbounded;
with AUnit.Assertions;
with Interfaces;
with Pdflib.Cancellation;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Internal.Cancellation_Hooks;
with Pdflib.Internal.File_Audit;
with Pdflib.Internal.Fonts;
with Pdflib.Internal.Test_Support;
with Pdflib.Limits;
with Pdflib.Testing.Directed;
with Pdflib.Testing.Harness;
with Pdflib.Testing.Seeds;

package body Pdflib.Testing.Test_Robustness is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Interfaces.Unsigned_64;

   package H renames Pdflib.Testing.Harness;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P15 robustness and quality gates");
   end Name;

   procedure Require (Label : String; Item : H.Outcome) is
   begin
      Assert (Item.Passed, Label & ": " & To_String (Item.Message));
   end Require;

   ---------------------------------------------------------------------------

   procedure Test_Seeds (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for K in 1 .. Seeds.Model_Count loop
         declare
            Item : constant H.Outcome := H.Exercise (H.To_Bytes (Seeds.Emit (Seeds.Seed (K))));
         begin
            Require ("seed" & K'Image, Item);
            Assert (Item.Pages > 0, "seed" & K'Image & " opens with pages");
         end;
      end loop;
      for K in 1 .. Seeds.Raw_Count loop
         Require ("raw seed" & K'Image, H.Exercise (H.To_Bytes (Seeds.Raw_Seed (K))));
      end loop;
   end Test_Seeds;

   --  A fixed-seed sample of the fuzz campaign; tools/bin/fuzz_pdf runs the
   --  10,000-input gate with the same generator and harness.
   procedure Test_Fuzz_Sample (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      G       : Seeds.Generator;
      Digests : array (1 .. 40) of Interfaces.Unsigned_64;
   begin
      Seeds.Reset (G, 15_02);
      for K in 1 .. 1_000 loop
         declare
            Item : constant H.Outcome := H.Exercise (H.To_Bytes (Seeds.Mutant (G)));
         begin
            Require ("mutant" & K'Image, Item);
            if K <= Digests'Last then
               Digests (K) := Item.Digest;
            end if;
         end;
      end loop;
      --  The same seed gives the same inputs and the same outcomes.
      Seeds.Reset (G, 15_02);
      for K in Digests'Range loop
         Assert (H.Exercise (H.To_Bytes (Seeds.Mutant (G))).Digest = Digests (K),
                 "deterministic outcome of mutant" & K'Image);
      end loop;
   end Test_Fuzz_Sample;

   --  Every input the fuzzer ever failed on, kept in tests/fixtures/fuzz.
   procedure Test_Regressions (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Ada.Directories;
      Dir    : constant String := Internal.Test_Support.Fixture_Dir & "/fuzz";
      Search : Search_Type;
      Found  : Directory_Entry_Type;
      Count  : Natural := 0;
   begin
      Start_Search (Search, Dir, "*.pdf", [Ordinary_File => True, others => False]);
      while More_Entries (Search) loop
         Get_Next_Entry (Search, Found);
         Require (Simple_Name (Found), H.Exercise (Internal.Test_Support.Read_File (Full_Name (Found))));
         Count := Count + 1;
      end loop;
      End_Search (Search);
      Assert (Count >= 1, "the regression store is read");
   end Test_Regressions;

   --  Directed cases: the exact status and diagnostic of each, and every
   --  robustness invariant.
   procedure Test_Directed (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use type Pdflib.Testing.Directed.Stage;
      use type Diagnostics.Code;
   begin
      for Item of Pdflib.Testing.Directed.Cases loop
         declare
            Name     : constant String := To_String (Item.Name);
            Data     : constant Byte_Array := H.To_Bytes (To_String (Item.Data));
            Doc      : Documents.Document;
            Result   : Status;
            Messages : Diagnostics.Diagnostic_List;
         begin
            Documents.Open_Memory (Doc, Data, H.Fuzz_Profile, Result);
            Messages := Doc.Open_Diagnostics;
            if Item.Where = Pdflib.Testing.Directed.At_Build then
               Assert (Result = Success, Name & ": opens (" & Result'Image & ")");
               declare
                  List : Display_Lists.Display_List;
               begin
                  Display_Lists.Build (List, Doc, 1, Messages, Result, Display_Lists.Strict);
                  Assert (List.Is_Built = (Result = Success), Name & ": a list only on success");
               end;
            end if;
            Assert (Result = Item.Expected, Name & ": " & Result'Image & ", expected " & Item.Expected'Image);
            Assert (Item.Id = Diagnostics.No_Code or else Messages.Contains (Item.Id),
                    Name & ": reports " & Diagnostics.Identifier (Item.Id));
            Assert (Result = Success or else Messages.Has_Error, Name & ": a failure carries its error");
            Require (Name, H.Exercise (Data));
         end;
      end loop;
   end Test_Directed;

   --  Cancellation is its own status, before and during work.
   procedure Test_Cancel (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data   : constant Byte_Array := H.To_Bytes (Seeds.Emit (Seeds.Seed (4)));
      Token  : aliased Cancellation.Token;
      Probe  : constant Cancellation.Token_Access := Token'Unchecked_Access;
      Doc    : Documents.Document;
      Result : Status;
   begin
      Cancellation.Request (Token);
      Documents.Open_Memory (Doc, Data, H.Fuzz_Profile, Result, Probe);
      Assert (Result = Cancelled and then not Doc.Is_Open, "open cancelled before work");
      Cancellation.Reset (Token);
      Documents.Open_Memory (Doc, Data, H.Fuzz_Profile, Result, Probe);
      Assert (Result = Success, "open after reset");
      Internal.Cancellation_Hooks.Arm (Probe, 3);
      declare
         List     : Display_Lists.Display_List;
         Messages : Diagnostics.Diagnostic_List;
      begin
         Display_Lists.Build (List, Doc, 1, Messages, Result, Display_Lists.Strict, Probe);
         Assert (Result = Cancelled and then not List.Is_Built
                 and then Messages.Contains (Diagnostics.Operation_Cancelled), "build cancelled mid-way");
      end;
      Internal.Cancellation_Hooks.Disarm (Probe);
   end Test_Cancel;

   --  The trusted font provider is the caller's standard-font directory. A
   --  canary directory holds the 14 substitutes and decoy files named after
   --  what hostile documents ask for; documents are opened from files. Every
   --  open the library tries is recorded: only the document itself and the
   --  fixed substitute names inside the directory may appear.
   procedure Test_File_Audit (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Ada.Directories;
      package Fonts renames Pdflib.Internal.Fonts;
      Work    : constant String := Internal.Test_Support.Artifact_Dir & "/file_audit";
      Canary  : constant String := Work & "/fonts";
      Share   : constant String := Full_Name (Internal.Test_Support.Fixture_Dir & "/../../share/fonts/urw-base35");
      Decoys  : constant array (1 .. 7) of Unbounded_String :=
        [To_Unbounded_String ("passwd"), To_Unbounded_String ("canary.pdf"), To_Unbounded_String ("evil.otf"),
         To_Unbounded_String ("Helvetica"), To_Unbounded_String ("Helvetica.otf"), To_Unbounded_String ("F1.otf"),
         To_Unbounded_String ("UniJIS-UCS2-H")];
      --  What hostile documents name: external streams (/F) for a font
      --  program, an image and a content stream, Launch, GoToR, URI and
      --  embedded-file targets, path-like font and CMap names.
      Target  : constant String := "(" & Canary & "/canary.pdf)";
      Hostile : Seeds.Model := Seeds.Page
        ("/Font << /F1 5 0 R /F2 6 0 R /F3 7 0 R /F4 8 0 R >> /XObject << /Im 9 0 R >>",
         "BT /F1 12 Tf 10 10 Td (Helvetica) Tj /F2 12 Tf (Up) Tj /F3 12 Tf (Embedded) Tj /F4 12 Tf <0041> Tj ET"
         & " q 10 0 0 10 50 50 cm /Im Do Q",
         Page_Extra => " /Annots [10 0 R 11 0 R 12 0 R] /AA << /O << /S /Launch /F " & Target & " >> >>",
         Catalog_Extra => " /OpenAction << /S /JavaScript /JS (app.launchURL\(1\)) >>"
           & " /Names << /EmbeddedFiles << /Names [(a) << /Type /Filespec /F " & Target
           & " /EF << /F 13 0 R >> >>] >> >>");
      Documents_To_Check : Natural := 0;
      Opened_Fonts       : Natural := 0;

      procedure Check_Paths (Document : String; Label : String) is
      begin
         Assert (not Internal.File_Audit.Overflowed, Label & ": audit overflow");
         Assert (Internal.File_Audit.Count >= 1 and then Internal.File_Audit.Path (1) = Document,
                 Label & ": the audit saw the document's own open");
         for K in 1 .. Internal.File_Audit.Count loop
            declare
               Path    : constant String := Internal.File_Audit.Path (K);
               Trusted : Boolean := Path = Document;
            begin
               for Index in 1 .. 14 loop
                  if Path = Canary & "/" & Fonts.Substitute_File (Index) then
                     Trusted := True;
                     Opened_Fonts := Opened_Fonts + 1;
                  end if;
               end loop;
               Assert (Trusted, Label & ": opened " & Path);
            end;
         end loop;
      end Check_Paths;

      procedure Audit (Data : String; Name : String) is
         Path : constant String := Work & "/" & Name;
      begin
         Internal.Test_Support.Write_File (Path, Data);
         Internal.File_Audit.Arm;
         Require (Name, H.Exercise_File (Path, Canary, Limits.Default_Profile));
         Internal.File_Audit.Disarm;
         Check_Paths (Path, Name);
         Documents_To_Check := Documents_To_Check + 1;
      end Audit;
   begin
      if not Exists (Canary) then
         Create_Path (Canary);
      end if;
      for Index in 1 .. 14 loop
         Copy_File (Share & "/" & Fonts.Substitute_File (Index), Canary & "/" & Fonts.Substitute_File (Index));
      end loop;
      for Name of Decoys loop
         Internal.Test_Support.Write_File (Canary & "/" & To_String (Name), "%PDF-1.7 decoy");
      end loop;
      Seeds.Add (Hostile, 5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>");
      Seeds.Add (Hostile, 6, "<< /Type /Font /Subtype /Type1 /BaseFont /..#2F..#2F..#2Fetc#2Fpasswd >>");
      Seeds.Add (Hostile, 7, "<< /Type /Font /Subtype /TrueType /BaseFont /evil /FirstChar 32 /LastChar 126"
                 & " /FontDescriptor << /Type /FontDescriptor /FontName /evil /Flags 32 /FontFile2 14 0 R >> >>");
      Seeds.Add (Hostile, 8, "<< /Type /Font /Subtype /Type0 /BaseFont /x /Encoding /..#2F" & "UniJIS-UCS2-H"
                 & " /DescendantFonts [<< /Type /Font /Subtype /CIDFontType2 /BaseFont /x /CIDSystemInfo"
                 & " << /Registry (Adobe) /Ordering (Japan1) /Supplement 6 >> >>] >>");
      Seeds.Add_Stream (Hostile, 9, "/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8"
                        & " /ColorSpace /DeviceGray /F " & Target, "");
      Seeds.Add (Hostile, 10, "<< /Type /Annot /Subtype /Link /Rect [0 0 50 50] /A << /S /GoToR /F " & Target
                 & " /D [0 /Fit] >> >>");
      Seeds.Add (Hostile, 11, "<< /Type /Annot /Subtype /Link /Rect [50 0 100 50] /A << /S /URI /URI (file://"
                 & Canary & "/passwd) >> >>");
      Seeds.Add (Hostile, 12, "<< /Type /Annot /Subtype /FileAttachment /Rect [100 0 120 20] /FS << /Type /Filespec"
                 & " /F " & Target & " >> >>");
      Seeds.Add_Stream (Hostile, 13, "/Type /EmbeddedFile", "inert");
      Seeds.Add_Stream (Hostile, 14, "/F " & Target & " /Length1 0", "");
      Audit (Seeds.Emit (Hostile), "hostile.pdf");
      --  Every seed and every stored regression, from files.
      for Index in 1 .. Seeds.Model_Count loop
         Audit (Seeds.Emit (Seeds.Seed (Index)), "seed" & Index'Image (2 .. Index'Image'Last) & ".pdf");
      end loop;
      declare
         Search : Search_Type;
         Found  : Directory_Entry_Type;
      begin
         Start_Search (Search, Internal.Test_Support.Fixture_Dir & "/fuzz", "*.pdf",
                       [Ordinary_File => True, others => False]);
         while More_Entries (Search) loop
            Get_Next_Entry (Search, Found);
            Audit (Internal.Test_Support.To_String (Internal.Test_Support.Read_File (Full_Name (Found))),
                   "regression-" & Simple_Name (Found));
         end loop;
         End_Search (Search);
      end;
      Assert (Documents_To_Check >= 1 + Seeds.Model_Count + 1, "documents audited");
      Assert (Opened_Fonts >= 1, "the trusted provider was used (standard-14 text drew a substitute)");
   end Test_File_Audit;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Seeds'Access, "P15-02 fuzz seeds pass every robustness invariant");
      Register_Routine (T, Test_Fuzz_Sample'Access,
                        "P15-02 deterministic fuzz sample (1,000 mutants, fixed seed), repeatable outcomes");
      Register_Routine (T, Test_Regressions'Access, "P15-02 stored fuzz regressions replay cleanly");
      Register_Routine (T, Test_Directed'Access,
                        "P15-02 directed cycles, bombs, overflow, invalid font and image: exact status and code");
      Register_Routine (T, Test_Cancel'Access, "P15-02 cancellation before and during work is Cancelled");
      Register_Routine (T, Test_File_Audit'Access,
                        "P15-02 file audit: hostile documents open only themselves and fixed substitute names");
   end Register_Tests;

end Pdflib.Testing.Test_Robustness;
