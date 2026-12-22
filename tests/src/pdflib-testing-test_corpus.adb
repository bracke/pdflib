with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with AUnit.Assertions;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Internal.Test_Support;
with Pdflib.Limits;
with Pdflib.Navigation;
with Pdflib.Pages;
with Pdflib.Rendering;
with Pdflib.Text;
with Pdflib.Testing.Corpus;

package body Pdflib.Testing.Test_Corpus is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   package Diag renames Pdflib.Diagnostics;
   package DL renames Pdflib.Display_Lists;
   package C renames Pdflib.Testing.Corpus;
   package Support renames Pdflib.Internal.Test_Support;
   package Name_Sets is new Ada.Containers.Indefinite_Ordered_Sets (String);

   Record_Variable : constant String := "PDFLIB_CORPUS_RECORD";

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P15 representative corpus");
   end Name;

   function Corpus_Dir return String is (Support.Fixture_Dir & "/corpus");

   function Font_Dir return String is
     (Ada.Directories.Full_Name (Support.Fixture_Dir & "/../../share/fonts/urw-base35"));

   procedure Open (Doc : in out Documents.Document; File : String) is
      Result : Status;
   begin
      Documents.Open_File (Doc, Corpus_Dir & "/" & File, Limits.Default_Profile, Result);
      Assert (Result = Success, File & ": open " & Result'Image);
      Documents.Set_Standard_Font_Directory (Doc, Font_Dir, Result);
      Assert (Result = Success, File & ": font directory " & Result'Image);
   end Open;

   --  The distinct warning and error identifiers, sorted, space separated.
   function Reasons (Messages : Diag.Diagnostic_List) return String is
      Set    : Name_Sets.Set;
      Result : Unbounded_String;
      use type Diag.Severity;
   begin
      for K in 1 .. Messages.Length loop
         if Messages.Element (K).Level >= Diag.Warning then
            Set.Include (Diag.Identifier (Messages.Element (K).Id));
         end if;
      end loop;
      for Item of Set loop
         Append (Result, (if Length (Result) > 0 then " " else "") & Item);
      end loop;
      return To_String (Result);
   end Reasons;

   --  The Best_Effort render at the baseline resolution, in gray.
   procedure Gray_Render (List : DL.Display_List; Gray : out Unbounded_String; Width, Height : out Natural) is
      Surface  : Rendering.Surface;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
      Options  : Rendering.Render_Options := Rendering.Default_Options;
   begin
      Options.Format := Rendering.RGB8;
      Rendering.Render (List, C.Baseline_DPI, Surface, Messages, Result, Options);
      Assert (Result in Success | Incomplete_Rendering, "render " & Result'Image);
      Width := Surface.Width;
      Height := Surface.Height;
      Gray := Null_Unbounded_String;
      for Y in 0 .. Height - 1 loop
         for X in 0 .. Width - 1 loop
            declare
               P : constant Rendering.Pixel_Value := Surface.Pixel (X, Y);
            begin
               Append (Gray, Character'Val ((299 * Natural (P.R) + 587 * Natural (P.G) + 114 * Natural (P.B) + 500)
                                            / 1000));
            end;
         end loop;
      end loop;
   end Gray_Render;

   --  Header length of a PGM produced by To_PGM, and its size.
   procedure Parse_PGM (Data : String; Width, Height, Offset : out Natural) is
      Fields : array (1 .. 3) of Natural := [others => 0];
      Field  : Natural := 0;
      K      : Positive := Data'First + 2;
   begin
      while Field < 3 loop
         while Data (K) in ' ' | ASCII.LF loop
            K := K + 1;
         end loop;
         Field := Field + 1;
         while Data (K) in '0' .. '9' loop
            Fields (Field) := Fields (Field) * 10 + Character'Pos (Data (K)) - Character'Pos ('0');
            K := K + 1;
         end loop;
      end loop;
      Width := Fields (1);
      Height := Fields (2);
      Offset := K + 1 - Data'First;
   end Parse_PGM;

   procedure Test_Pages (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Recording : constant Boolean := Ada.Environment_Variables.Value (Record_Variable, "") = "1";
      Recorded  : Natural := 0;
      Covered   : Name_Sets.Set;
   begin
      for Item of C.Outcomes loop
         declare
            File  : constant String := To_String (Item.Document);
            Label : constant String := File & " page" & Item.Page'Image;
            Stem  : constant String := File (File'First .. File'Last - 4);
            Base  : constant String := Corpus_Dir & "/baselines/" & Stem & "-" & Ada.Strings.Fixed.Trim
              (Item.Page'Image, Ada.Strings.Both) & ".pgm";
            Doc      : Documents.Document;
            Best     : DL.Display_List;
            Strict   : DL.Display_List;
            Messages : Diag.Diagnostic_List;
            Result   : Status;
         begin
            Covered.Include (Label);
            Open (Doc, File);
            DL.Build (Strict, Doc, Item.Page, Messages, Result, DL.Strict);
            Assert (Result = Item.Strict, Label & ": Strict " & Result'Image);
            DL.Build (Best, Doc, Item.Page, Messages, Result, DL.Best_Effort);
            Assert (Result = Item.Best, Label & ": Best_Effort " & Result'Image);
            Assert (Reasons (Messages) = To_String (Item.Reasons), Label & ": reasons """ & Reasons (Messages) & """");
            if Result in Success | Incomplete_Rendering then
               --  Text: the listed pieces in reading order.
               declare
                  Target : Text.Extracted_Text;
                  Lines  : constant String := To_String (Item.Lines);
                  From   : Positive := Lines'First;
                  At_Pos : Natural := 0;
               begin
                  Text.Extract (Best, Target, Messages, Result);
                  Assert (Result = Item.Text, Label & ": text " & Result'Image);
                  declare
                     Got : constant String := Text.UTF_8 (Target);
                  begin
                     for K in Lines'Range loop
                        if Lines (K) = '|' or else K = Lines'Last then
                           declare
                              Piece : constant String := Lines (From .. (if Lines (K) = '|' then K - 1 else K));
                              Found : constant Natural :=
                                Ada.Strings.Fixed.Index (Got (Natural'Max (Got'First, At_Pos) .. Got'Last), Piece);
                           begin
                              Assert (Found > 0, Label & ": text """ & Piece & """ after offset" & At_Pos'Image);
                              At_Pos := Found + Piece'Length;
                              From := K + 1;
                           end;
                        end if;
                     end loop;
                  end;
               end;
               --  Pixels against the frozen baseline.
               declare
                  Gray          : Unbounded_String;
                  Width, Height : Natural;
               begin
                  Gray_Render (Best, Gray, Width, Height);
                  if Recording then
                     Support.Write_File (Base, C.To_PGM (To_String (Gray), Width, Height));
                     Recorded := Recorded + 1;
                  else
                     Assert (Ada.Directories.Exists (Base), Label & ": baseline missing");
                     declare
                        Data : constant String := Support.To_String (Support.Read_File (Base));
                        BW, BH, Offset : Natural;
                        Total : Natural := 0;
                        Large : Natural := 0;
                        G     : constant String := To_String (Gray);
                     begin
                        Parse_PGM (Data, BW, BH, Offset);
                        Assert (BW = Width and then BH = Height, Label & ": size differs from the baseline");
                        for K in 0 .. Width * Height - 1 loop
                           declare
                              D : constant Natural := abs (Character'Pos (G (G'First + K))
                                                           - Character'Pos (Data (Data'First + Offset + K)));
                           begin
                              Total := Total + D;
                              if D > 32 then
                                 Large := Large + 1;
                              end if;
                           end;
                        end loop;
                        Assert (Float (Total) / Float (Width * Height) <= C.Mean_Tolerance
                                and then Float (Large) / Float (Width * Height) <= C.Pixel_Tolerance,
                                Label & ": differs from the baseline (mean"
                                & Float'Image (Float (Total) / Float (Width * Height)) & "," & Large'Image
                                & " pixels)");
                     end;
                  end if;
               end;
            end if;
         end;
      end loop;
      --  Every page of every corpus document has an outcome.
      declare
         use Ada.Directories;
         Search : Search_Type;
         Found  : Directory_Entry_Type;
      begin
         Start_Search (Search, Corpus_Dir, "*.pdf", [Ordinary_File => True, others => False]);
         while More_Entries (Search) loop
            Get_Next_Entry (Search, Found);
            declare
               Doc : Documents.Document;
            begin
               Open (Doc, Simple_Name (Found));
               for P in 1 .. Pages.Count (Doc) loop
                  Assert (Covered.Contains (Simple_Name (Found) & " page" & P'Image),
                          Simple_Name (Found) & " page" & P'Image & " has no reviewed outcome");
               end loop;
            end;
         end loop;
         End_Search (Search);
      end;
      Assert (not Recording, "PDFLIB_CORPUS_RECORD=1: recorded" & Recorded'Image & " baselines; review them, unset it");
   end Test_Pages;

   --  Navigation of the LuaLaTeX document: outline, internal and URI links.
   procedure Test_Navigation (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use type Navigation.Target_Kind;
      Doc      : Documents.Document;
      Outline  : Navigation.Outline_List;
      Links    : Navigation.Link_List;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
      Internal_Links, URI_Links : Natural := 0;
   begin
      Open (Doc, "technical-lualatex.pdf");
      Navigation.Get_Outline (Doc, Outline, Messages, Result);
      Assert (Result = Success and then Outline.Length = 3, "three outline items:" & Outline.Length'Image);
      Assert (Outline.Element (3).Target.Destination.Page = 2, "the third section is on page 2");
      Navigation.Get_Links (Doc, 1, Links, Messages, Result);
      Assert (Result = Success, "links " & Result'Image);
      for K in 1 .. Links.Length loop
         case Links.Element (K).Target.Kind is
            when Navigation.Internal_Destination =>
               Internal_Links := Internal_Links + 1;
               Assert (Links.Element (K).Target.Destination.Page in 1 .. 2, "a link to a page of the document");
            when Navigation.External_URI =>
               URI_Links := URI_Links + 1;
               Assert (To_String (Links.Element (K).Target.URI) = "https://example.org/bounded", "the URI, inert");
            when others =>
               null;
         end case;
      end loop;
      Assert (Internal_Links = 4 and then URI_Links = 1, "four internal links and one URI");
   end Test_Navigation;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Pages'Access,
                        "P15-04 corpus: every page's reviewed status, reasons, text and pixel baseline");
      Register_Routine (T, Test_Navigation'Access,
                        "P15-04 corpus: outline and links of the LuaLaTeX document");
   end Register_Tests;

end Pdflib.Testing.Test_Corpus;
