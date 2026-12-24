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
with Pdflib.Testing.Writer;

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
            --  Without repair (SPECIFICATION D28): the classification of damaged files is the subject.
            Documents.Open_Memory (Doc, Data, H.Fuzz_Profile, Result, Repair => False);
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

   --  Diagnostics name where they happened: the page, the indirect object
   --  (a content stream, form, page tree node or missing reference), the
   --  content operator, the offset inside that object's data, and per-code
   --  arguments.
   procedure Test_Locations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use type Diagnostics.Code;
      type String_List is array (Positive range <>) of Unbounded_String;
      function "+" (Text : String) return Unbounded_String renames To_Unbounded_String;

      --  Catalog 1, page tree 2 (Count declared as Count), page 3 with Contents and
      --  Resources, then the given extra objects from 4 on.
      function File (Count : Positive; Page_Extra : String; Extra : String_List) return Byte_Array is
         W : Writer.Writer;
      begin
         W.Header;
         W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
         W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count" & Count'Image & " >>");
         W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] " & Page_Extra & " >>");
         for K in Extra'Range loop
            declare
               Item : constant String := To_String (Extra (K));
               Cut  : Natural := 0;
            begin
               for P in Item'First .. Item'Last - 1 loop
                  if Item (P .. P + 1) = "|" & "|" then
                     Cut := P;
                     exit;
                  end if;
               end loop;
               if Cut = 0 then
                  W.Object (4 + K - Extra'First, Item);
               else
                  W.Stream (4 + K - Extra'First, Item (Item'First .. Cut - 1), Item (Cut + 2 .. Item'Last));
               end if;
            end;
         end loop;
         W.Classic_Xref ("<< /Size" & Natural'Image (4 + Extra'Length) & " /Root 1 0 R >>");
         return W.Bytes;
      end File;

      --  The first diagnostic with Id in List; fails the test when there is none.
      function Find (List : Diagnostics.Diagnostic_List; Id : Diagnostics.Code; Label : String)
        return Diagnostics.Diagnostic is
      begin
         for K in 1 .. List.Length loop
            if List.Element (K).Id = Id then
               return List.Element (K);
            end if;
         end loop;
         Assert (False, Label & ": reports " & Diagnostics.Identifier (Id));
         return List.Element (1);
      end Find;

      procedure Build
        (Data     : Byte_Array;
         Mode     : Display_Lists.Build_Mode;
         Messages : out Diagnostics.Diagnostic_List;
         Result   : out Status)
      is
         Doc  : Documents.Document;
         List : Display_Lists.Display_List;
      begin
         Documents.Open_Memory (Doc, Data, H.Fuzz_Profile, Result);
         Assert (Result = Success, "opens (" & Result'Image & ")");
         Display_Lists.Build (List, Doc, 1, Messages, Result, Mode);
      end Build;

      procedure Check
        (Label : String; Item : Diagnostics.Diagnostic; Page, Object, Offset : Long_Long_Integer;
         Operator : Diagnostics.Operator_Name := Diagnostics.No_Operator)
      is
      begin
         Assert (Item.Page = Page, Label & ": page" & Item.Page'Image);
         Assert (Item.Object_Number = Object, Label & ": object" & Item.Object_Number'Image);
         Assert (Item.Generation = (if Object = Diagnostics.No_Value then Diagnostics.No_Value else 0),
                 Label & ": generation" & Item.Generation'Image);
         Assert (Item.Offset = Offset, Label & ": offset" & Item.Offset'Image);
         Assert (Item.Operator = Operator, Label & ": operator '" & Item.Operator & "'");
      end Check;

      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      No       : constant Long_Long_Integer := Diagnostics.No_Value;
   begin
      --  An unknown operator in the second of two content streams: that stream, the offset in it.
      Build (File (1, "/Contents [4 0 R 5 0 R]", [+"||q Q", +"||q Q zz"]),
             Display_Lists.Strict, Messages, Result);
      Assert (Result = Unsupported_Feature, "unknown operator: " & Result'Image);
      Check ("unknown operator", Messages.Primary_Failure, 1, 5, 4, "zz ");

      --  The same inside a form XObject: the form is the object.
      Build (File (1, "/Contents 4 0 R /Resources << /XObject << /F1 5 0 R >> >>",
                   [+"||q /F1 Do Q",
                    +"/Type /XObject /Subtype /Form /BBox [0 0 10 10]||1 0 0 rg zz"]),
             Display_Lists.Strict, Messages, Result);
      Assert (Result = Unsupported_Feature, "form operator: " & Result'Image);
      Check ("form operator", Messages.Primary_Failure, 1, 5, 9, "zz ");

      --  A known operator with bad operands names its spelling.
      Build (File (1, "/Contents 4 0 R", [+"||q /X 1 w Q"]), Display_Lists.Strict, Messages, Result);
      Assert (Result = Invalid_Document, "bad operands: " & Result'Image);
      Check ("bad operands", Messages.Primary_Failure, 1, 4, 7, "w  ");

      --  A corrupt filter names the stream it decodes; the offset is not a source position.
      Build (File (1, "/Contents 4 0 R", [+"/Filter /FlateDecode||not deflate data"]),
             Display_Lists.Strict, Messages, Result);
      Assert (Result = Invalid_Document, "corrupt stream: " & Result'Image);
      Assert (Messages.Primary_Failure.Page = 1, "corrupt stream: page");
      Assert (Messages.Primary_Failure.Object_Number = 4, "corrupt stream: object");
      Assert (Messages.Primary_Failure.Operator = Diagnostics.No_Operator, "corrupt stream: no operator");

      --  A missing referenced object names the reference, with the page and the operator that followed it.
      Build (File (1, "/Contents 4 0 R /Resources << /XObject << /F1 9 0 R >> >>", [+"||q /F1 Do Q"]),
             Display_Lists.Best_Effort, Messages, Result);
      Check ("missing object", Find (Messages, Diagnostics.Object_Missing, "missing object"), 1, 9, No, "Do ");

      --  A page count mismatch names the node and carries found and declared counts.
      declare
         Doc  : Documents.Document;
         Item : Diagnostics.Diagnostic;
      begin
         Documents.Open_Memory (Doc, File (5, "/Contents 4 0 R", [+"||q Q"]), H.Fuzz_Profile, Result);
         Assert (Result = Success, "count mismatch opens");
         Item := Find (Doc.Open_Diagnostics, Diagnostics.Page_Count_Mismatch, "count mismatch");
         Check ("count mismatch", Item, No, 2, No);
         Assert (Item.Argument_Count = 2 and then Item.Arguments (1) = 1 and then Item.Arguments (2) = 5,
                 "count mismatch: found 1, declared 5");
      end;

      --  A clean run leaves no operator behind in later diagnostics.
      Build (File (1, "/Contents 4 0 R", [+"||q Q"]), Display_Lists.Strict, Messages, Result);
      Assert (Result = Success, "clean page builds");
      for K in 1 .. Messages.Length loop
         Assert (Messages.Element (K).Operator = Diagnostics.No_Operator, "no operator left set after a run");
      end loop;
   end Test_Locations;


   --  Work_Units exhausted anywhere in opening a document and building its first page: the only new
   --  outcome is Resource_Limit_Exceeded with its Limit_Exceeded error, and no list is left built.
   procedure Test_Work_Exhaustion (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use type Diagnostics.Code;

      --  Opens Data and builds page 1 (Strict) under Units; the first failure, else Success.
      function Attempt (Data : Byte_Array; Units : Byte_Count; Label : String) return Status is
         Doc      : Documents.Document;
         Result   : Status;
         Messages : Diagnostics.Diagnostic_List;
         List     : Display_Lists.Display_List;
      begin
         Documents.Open_Memory (Doc, Data, (H.Fuzz_Profile with delta Work_Units => Units), Result);
         Messages := Doc.Open_Diagnostics;
         if Result = Success then
            Display_Lists.Build (List, Doc, 1, Messages, Result, Display_Lists.Strict);
            Assert (List.Is_Built = (Result = Success), Label & ": a list only on success");
         end if;
         if Result = Resource_Limit_Exceeded then
            Assert (Messages.Contains (Diagnostics.Limit_Exceeded), Label & ": the limit is reported");
         end if;
         Assert (Result in Success | Invalid_Argument or else Messages.Has_Error,
                 Label & ": a failure carries its error: " & Result'Image);
         return Result;
      end Attempt;

      procedure Sweep (Data : Byte_Array; Label : String) is
         Unlimited : constant Status := Attempt (Data, H.Fuzz_Profile.Work_Units, Label);
         Enough    : Byte_Count := 1;
      begin
         --  The smallest power of two that reproduces the unlimited outcome.
         while Attempt (Data, Enough, Label) /= Unlimited loop
            Enough := Enough * 2;
         end loop;
         declare
            Step  : constant Byte_Count := Byte_Count'Max (1, Enough / 1_000);
            Units : Byte_Count := 1;
         begin
            while Units <= Enough loop
               declare
                  Got : constant Status := Attempt (Data, Units, Label & Units'Image);
               begin
                  Assert (Got = Unlimited or else Got = Resource_Limit_Exceeded,
                          Label & Units'Image & ": " & Got'Image & ", unlimited " & Unlimited'Image);
               end;
               Units := Units + Step;
            end loop;
         end;
      end Sweep;
   begin
      for K in 1 .. Pdflib.Testing.Seeds.Model_Count loop
         Sweep (H.To_Bytes (Pdflib.Testing.Seeds.Emit (Pdflib.Testing.Seeds.Seed (K))), "seed" & K'Image);
      end loop;
      for K in 1 .. Pdflib.Testing.Seeds.Raw_Count loop
         Sweep (H.To_Bytes (Pdflib.Testing.Seeds.Raw_Seed (K)), "raw seed" & K'Image);
      end loop;
   end Test_Work_Exhaustion;
   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Seeds'Access, "P15-02 fuzz seeds pass every robustness invariant");
      Register_Routine (T, Test_Fuzz_Sample'Access,
                        "P15-02 deterministic fuzz sample (1,000 mutants, fixed seed), repeatable outcomes");
      Register_Routine (T, Test_Regressions'Access, "P15-02 stored fuzz regressions replay cleanly");
      Register_Routine (T, Test_Directed'Access,
                        "P15-02 directed cycles, bombs, overflow, invalid font and image: exact status and code");
      Register_Routine (T, Test_Work_Exhaustion'Access,
                        "P15-02 Work_Units exhausted at every point of open and build: a clean limit failure");
      Register_Routine (T, Test_Cancel'Access, "P15-02 cancellation before and during work is Cancelled");
      Register_Routine (T, Test_File_Audit'Access,
                        "P15-02 file audit: hostile documents open only themselves and fixed substitute names");
      Register_Routine (T, Test_Locations'Access,
                        "P15-02 diagnostics name page, object, generation, operator, local offset and arguments");
   end Register_Tests;

end Pdflib.Testing.Test_Robustness;
