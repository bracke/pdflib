with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with AUnit.Assertions;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Internal.Test_Support;
with Pdflib.Limits;
with Pdflib.Pages;
with Pdflib.Rendering;
with Pdflib.Security;
with Pdflib.Testing.Fixtures;
with Pdflib.Testing.Seeds;
with Pdflib.Testing.Writer;
with Pdflib.Text;

package body Pdflib.Testing.Test_Repair is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Pdflib.Testing.Fixtures;
   use type Pdflib.Diagnostics.Code;
   use type Pdflib.Diagnostics.Severity;
   use type Pdflib.Display_Commands.Command_Kind;

   package Diag renames Pdflib.Diagnostics;
   package DL renames Pdflib.Display_Lists;
   package Support renames Pdflib.Internal.Test_Support;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D28 repair of damaged files");
   end Name;

   function Path (Id : Fixture_Id) return String is (Support.Fixture_Dir & "/structure/" & File_Name (Id));

   Repair_Codes : constant array (Positive range <>) of Diag.Code :=
     [Diag.Xref_Reconstructed, Diag.Header_Offset_Applied, Diag.Stream_Length_Repaired, Diag.Page_Tree_Rebuilt,
      Diag.Stream_Truncated_Kept, Diag.Duplicate_Key_Repaired];

   function Any_Repair (List : Diag.Diagnostic_List) return Boolean is
     (for some C of Repair_Codes => List.Contains (C));

   --  The first diagnostic with Id; fails when there is none.
   function Find (List : Diag.Diagnostic_List; Id : Diag.Code) return Diag.Diagnostic is
   begin
      for K in 1 .. List.Length loop
         if List.Element (K).Id = Id then
            return List.Element (K);
         end if;
      end loop;
      Assert (False, "no " & Id'Image);
      return (others => <>);
   end Find;

   --  The codes and offsets of a list, for failure messages.
   function Summary (List : Diag.Diagnostic_List) return String is
      Result : Unbounded_String;
   begin
      for K in 1 .. List.Length loop
         Append (Result, " " & List.Element (K).Id'Image & "@" & List.Element (K).Offset'Image);
      end loop;
      return To_String (Result);
   end Summary;

   procedure Open
     (Doc : in out Documents.Document; Id : Fixture_Id; Result : out Status; Repair : Boolean := True;
      Profile : Limits.Limit_Profile := Limits.Default_Profile; Password : String := "") is
   begin
      Documents.Open_File (Doc, Path (Id), Profile, Result, Password => Password, Repair => Repair);
   end Open;

   --  Opens Id with repair and requires Success.
   procedure Open_Repaired (Doc : in out Documents.Document; Id : Fixture_Id) is
      R : Status;
   begin
      Open (Doc, Id, R);
      Assert (R = Success, File_Name (Id) & " open with repair: " & R'Image & Summary (Doc.Open_Diagnostics));
   end Open_Repaired;

   --  The text of one page, built Best_Effort, with leading and trailing blanks trimmed.
   function Page_Text (Doc : Documents.Document; Page : Positive; Messages : out Diag.Diagnostic_List)
                       return String is
      List    : DL.Display_List;
      Content : Pdflib.Text.Extracted_Text;
      Ignored : Diag.Diagnostic_List;
      Result  : Status;
   begin
      DL.Build (List, Doc, Page, Messages, Result, DL.Best_Effort);
      Assert (Result in Success | Incomplete_Rendering, "build page" & Page'Image & ": " & Result'Image);
      Pdflib.Text.Extract (List, Content, Ignored, Result);
      Assert (Result in Success | Incomplete_Text, "extract " & Result'Image);
      return Ada.Strings.Fixed.Trim
        (Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode (Pdflib.Text.Text (Content)), Ada.Strings.Both);
   end Page_Text;

   function Page_Text (Doc : Documents.Document; Page : Positive) return String is
      Messages : Diag.Diagnostic_List;
   begin
      return Page_Text (Doc, Page, Messages);
   end Page_Text;

   function Media_Width (Doc : Documents.Document; Page : Positive) return Long_Float is
      D : Pages.Page_Descriptor;
      R : Status;
   begin
      Pages.Get (Doc, Page, D, R);
      Assert (R = Success, "page" & Page'Image & ": " & R'Image);
      return D.Boxes (Pages.Media_Box).Upper_Right.X - D.Boxes (Pages.Media_Box).Lower_Left.X;
   end Media_Width;

   --  The two-page fixtures read as "Page one" and "Page two" (mutool and pdftotext agree, MANIFEST.md).
   procedure Expect_Two_Pages (Doc : Documents.Document; Id : Fixture_Id; First : String := "Page one") is
   begin
      Assert (Pages.Count (Doc) = 2, File_Name (Id) & ": pages" & Pages.Count (Doc)'Image);
      Assert (Page_Text (Doc, 1) = First, File_Name (Id) & ": page 1 text '" & Page_Text (Doc, 1) & "'");
      Assert (Page_Text (Doc, 2) = "Page two", File_Name (Id) & ": page 2 text '" & Page_Text (Doc, 2) & "'");
   end Expect_Two_Pages;

   --  Whether Doc's open warnings say the whole index was rebuilt by scanning.
   function Rebuilt_All (Doc : Documents.Document) return Boolean is
     (Doc.Open_Diagnostics.Contains (Diag.Xref_Reconstructed)
      and then Find (Doc.Open_Diagnostics, Diag.Xref_Reconstructed).Arguments (2) = 1);

   ---------------------------------------------------------------------------

   procedure Option_And_Query (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      --  What each damaged file gives without repair: the open status, and for
      --  files that open, the Strict build of page 1.
      Expected_Open : constant array (Damaged) of Status :=
        [Damaged_Length_Short | Damaged_Length_Long | Damaged_Flate_Content | Damaged_Flate_Image => Success,
         others => Invalid_Document];
   begin
      for Id in Healthy loop
         declare
            Doc : Documents.Document;
         begin
            Open_Repaired (Doc, Id);
            Assert (not Doc.Was_Repaired, File_Name (Id) & " reported repaired");
            Assert (not Any_Repair (Doc.Open_Diagnostics), File_Name (Id) & " has a repair diagnostic");
         end;
      end loop;
      for Id in Damaged loop
         declare
            Doc : Documents.Document;
            R   : Status;
         begin
            Open (Doc, Id, R, Repair => False);
            Assert (R = Expected_Open (Id), File_Name (Id) & " without repair: " & R'Image);
            if R = Success then
               Assert (not Doc.Was_Repaired and then not Any_Repair (Doc.Open_Diagnostics),
                       File_Name (Id) & " repaired without repair");
               declare
                  List     : DL.Display_List;
                  Messages : Diag.Diagnostic_List;
               begin
                  DL.Build (List, Doc, 1, Messages, R);
                  Assert (R = Invalid_Document, File_Name (Id) & " Strict build without repair: " & R'Image);
                  Assert (not Any_Repair (Messages), File_Name (Id) & " build repaired without repair");
               end;
            else
               Assert (Doc.Open_Diagnostics.Has_Error and then not Any_Repair (Doc.Open_Diagnostics),
                       File_Name (Id) & " failure without its error diagnostic");
            end if;
         end;
      end loop;
      --  With repair (the default) every damaged file opens; only repairs at open count for Was_Repaired.
      for Id in Damaged loop
         declare
            Doc : Documents.Document;
         begin
            Open_Repaired (Doc, Id);
            Assert (Doc.Was_Repaired = (Expected_Open (Id) /= Success), File_Name (Id) & " Was_Repaired");
            for K in 1 .. Doc.Open_Diagnostics.Length loop
               Assert (Doc.Open_Diagnostics.Element (K).Level /= Diag.Error, File_Name (Id) & " open error kept");
            end loop;
         end;
      end loop;
      --  Nothing to repair from: an empty and a garbage file still fail.
      declare
         Doc : Documents.Document;
         R   : Status;
      begin
         Documents.Open_Memory (Doc, Support.To_Bytes (""), Limits.Default_Profile, R);
         Assert (R = Invalid_Document, "empty file: " & R'Image);
         Documents.Open_Memory (Doc, Support.To_Bytes ("%PDF-1.4" & ASCII.LF & "no objects here" & ASCII.LF),
                                Limits.Default_Profile, R);
         Assert (R = Invalid_Document and then Doc.Open_Diagnostics.Has_Error, "garbage file: " & R'Image);
      end;
   end Option_And_Query;

   procedure Reconstruct_Index (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for Id in Fixture_Id range Damaged_Startxref_Garbage .. Damaged_Xref_Corrupt loop
         if Id /= Damaged_Offsets_Shifted then
            declare
               Doc : Documents.Document;
            begin
               Open_Repaired (Doc, Id);
               Assert (Rebuilt_All (Doc), File_Name (Id) & ": no full reconstruction");
               Assert (Find (Doc.Open_Diagnostics, Diag.Xref_Reconstructed).Level = Diag.Warning, "warning");
               Assert (Find (Doc.Open_Diagnostics, Diag.Xref_Reconstructed).Arguments (1) = 7,
                       File_Name (Id) & ": objects found");
               Expect_Two_Pages (Doc, Id);
            end;
         end if;
      end loop;
      --  Cut inside the Flate data of the last object: no table, no trailer, the catalog found by /Type.
      declare
         Doc      : Documents.Document;
         Messages : Diag.Diagnostic_List;
      begin
         Open_Repaired (Doc, Damaged_Truncated);
         Assert (Rebuilt_All (Doc) and then Pages.Count (Doc) = 2, "truncated: pages");
         Assert (Page_Text (Doc, 1) = "Page one", "truncated: page 1");
         Assert (Page_Text (Doc, 2, Messages) = "Page two", "truncated: page 2 text before the cut");
         Assert (Messages.Contains (Diag.Stream_Length_Repaired)
                 and then Find (Messages, Diag.Stream_Length_Repaired).Object_Number = 6, "truncated: length");
      end;
   end Reconstruct_Index;

   procedure Replace_Inconsistent (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc : Documents.Document;
   begin
      Open_Repaired (Doc, Damaged_Offsets_Shifted);
      Assert (Doc.Open_Diagnostics.Contains (Diag.Xref_Reconstructed), "no reconstruction");
      Assert (Find (Doc.Open_Diagnostics, Diag.Xref_Reconstructed).Arguments (2) = 0,
              "the table loaded: only its inconsistent entries are replaced");
      Assert (Doc.Revision_Count = 1, "the loaded revision is kept");
      Expect_Two_Pages (Doc, Damaged_Offsets_Shifted);
   end Replace_Inconsistent;

   procedure Last_Wins_And_Object_Streams (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      declare
         Doc : Documents.Document;
      begin
         Open_Repaired (Doc, Damaged_Duplicate);
         Assert (Rebuilt_All (Doc), "duplicate: reconstruction");
         Expect_Two_Pages (Doc, Damaged_Duplicate, First => "Second wins");
      end;
      declare
         Doc : Documents.Document;
      begin
         Open_Repaired (Doc, Damaged_Object_Stream);
         Assert (Rebuilt_All (Doc), "object stream: reconstruction");
         Assert (Doc.Indexed_Objects >= 7, "object stream members indexed:" & Doc.Indexed_Objects'Image);
         Expect_Two_Pages (Doc, Damaged_Object_Stream);
      end;
      --  The scan stays within Object_Count.
      declare
         Doc     : Documents.Document;
         R       : Status;
         Profile : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         Profile.Object_Count := 3;
         Open (Doc, Damaged_Startxref_Garbage, R, Profile => Profile);
         Assert (R = Resource_Limit_Exceeded, "Object_Count during the scan: " & R'Image);
         Assert (Doc.Open_Diagnostics.Contains (Diag.Limit_Exceeded), "limit diagnostic");
      end;
   end Last_Wins_And_Object_Streams;

   procedure Header_Offset (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Junk_Length : constant := 82;
   begin
      for Id in Fixture_Id range Damaged_Junk_Relative .. Damaged_Junk_Absolute loop
         declare
            Doc : Documents.Document;
            D   : Diag.Diagnostic;
         begin
            Open_Repaired (Doc, Id);
            D := Find (Doc.Open_Diagnostics, Diag.Header_Offset_Applied);
            Assert (D.Offset = Junk_Length, File_Name (Id) & ": header position" & D.Offset'Image);
            Assert (D.Arguments (1) = (if Id = Damaged_Junk_Relative then 1 else 0),
                    File_Name (Id) & ": relative offsets");
            Assert (not Doc.Open_Diagnostics.Contains (Diag.Xref_Reconstructed), File_Name (Id) & ": no scan");
            Assert (Doc.Major_Version = 1 and then Doc.Minor_Version = 4, File_Name (Id) & ": version");
            Expect_Two_Pages (Doc, Id);
         end;
      end loop;
   end Header_Offset;

   procedure Page_Tree (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      declare
         Doc : Documents.Document;
         D   : Diag.Diagnostic;
      begin
         Open_Repaired (Doc, Damaged_Pages_Missing);
         D := Find (Doc.Open_Diagnostics, Diag.Page_Tree_Rebuilt);
         Assert (D.Arguments (1) = 2 and then D.Arguments (2) = 1, "two pages, one given US Letter");
         Expect_Two_Pages (Doc, Damaged_Pages_Missing);
         Assert (Media_Width (Doc, 1) = 500.0, "page 1 inherits from its /Parent");
         Assert (Media_Width (Doc, 2) = 612.0, "page 2 (unresolvable /Parent) gets US Letter");
      end;
      declare
         Doc : Documents.Document;
      begin
         Open_Repaired (Doc, Damaged_Broken_Node);
         Assert (Doc.Open_Diagnostics.Contains (Diag.Page_Tree_Rebuilt), "broken node: rebuilt");
         Expect_Two_Pages (Doc, Damaged_Broken_Node);
         Assert (Media_Width (Doc, 2) = 600.0, "inherited MediaBox");
      end;
   end Page_Tree;

   procedure Stream_Lengths (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for Id in Fixture_Id range Damaged_Length_Short .. Damaged_Length_Long loop
         declare
            Doc      : Documents.Document;
            Messages : Diag.Diagnostic_List;
            D        : Diag.Diagnostic;
         begin
            Open_Repaired (Doc, Id);
            Assert (Page_Text (Doc, 1, Messages) = "Page one", File_Name (Id) & ": page 1");
            D := Find (Messages, Diag.Stream_Length_Repaired);
            Assert (D.Level = Diag.Warning and then D.Object_Number = 4, File_Name (Id) & ": object");
            Assert (D.Arguments (1) = Page_One_Content'Length,
                    File_Name (Id) & ": length used" & D.Arguments (1)'Image);
            Assert (D.Arguments (2) = (if Id = Damaged_Length_Short then 10 else Page_One_Content'Length + 30),
                    File_Name (Id) & ": declared length");
            Assert (Page_Text (Doc, 2) = "Page two", File_Name (Id) & ": page 2");
         end;
      end loop;
   end Stream_Lengths;

   procedure Truncated_Flate (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      --  Number of complete "re f" operations in the kept half of Drawing.
      function Fills (List : DL.Display_List) return Natural is
         Count : Natural := 0;
      begin
         for K in 1 .. List.Length loop
            if List.Element (K).Kind = Pdflib.Display_Commands.Fill_Path then
               Count := Count + 1;
            end if;
         end loop;
         return Count;
      end Fills;
   begin
      declare
         Doc      : Documents.Document;
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         R        : Status;
      begin
         Open_Repaired (Doc, Damaged_Flate_Content);
         DL.Build (List, Doc, 1, Messages, R);
         Assert (R = Invalid_Document and then not Messages.Contains (Diag.Stream_Truncated_Kept),
                 "Strict build of truncated content: " & R'Image);
         DL.Build (List, Doc, 1, Messages, R, DL.Best_Effort);
         Assert (R = Incomplete_Rendering, "Best_Effort build: " & R'Image);
         Assert (not List.Is_Complete, "page complete");
         Assert (Find (Messages, Diag.Stream_Truncated_Kept).Object_Number = 4, "object named");
         Assert (Find (Messages, Diag.Stream_Truncated_Kept).Level = Diag.Warning, "warning");
         --  mutool trace draws 29 fill_path elements from the same data.
         Assert (Fills (List) = 29, "fills kept:" & Fills (List)'Image);
      end;
      declare
         Doc      : Documents.Document;
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         R        : Status;
         Surface  : Rendering.Surface;
         Options  : Rendering.Render_Options := Rendering.Default_Options;
      begin
         Open_Repaired (Doc, Damaged_Flate_Image);
         DL.Build (List, Doc, 1, Messages, R);
         Assert (R = Invalid_Document and then not Messages.Contains (Diag.Stream_Truncated_Kept),
                 "Strict build of a truncated image: " & R'Image);
         Options.Format := Rendering.RGB8;
         DL.Build (List, Doc, 1, Messages, R, DL.Best_Effort);
         Assert (R = Incomplete_Rendering and then not List.Is_Complete, "Best_Effort build: " & R'Image);
         Assert (Find (Messages, Diag.Stream_Truncated_Kept).Object_Number = 5, "image named");
         Rendering.Render (List, 72.0, Surface, Messages, R, Options);
         Assert (R in Success | Incomplete_Rendering, "Best_Effort render: " & R'Image);
         --  The image covers 20 .. 180 in both axes, 10 pixels per sample row; rows 0 .. 7 were kept.
         --  mutool draws the same values (and black below, as here); pdftoppm draws white below.
         Assert (Natural (Surface.Pixel (25, 45).R) = 170, "kept row 2:" & Surface.Pixel (25, 45).R'Image);
         Assert (Natural (Surface.Pixel (25, 95).R) = 137, "kept row 7:" & Surface.Pixel (25, 95).R'Image);
         Assert (Natural (Surface.Pixel (25, 125).R) = 0, "zero row 10:" & Surface.Pixel (25, 125).R'Image);
         Assert (Natural (Surface.Pixel (5, 125).R) = 255, "page outside the image");
      end;
   end Truncated_Flate;

   procedure Encrypted (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc : Documents.Document;
   begin
      Open_Repaired (Doc, Damaged_Encrypted);
      Assert (Rebuilt_All (Doc), "reconstruction");
      Assert (Pdflib.Security.Info (Doc).Encrypted, "the scanned trailer's /Encrypt is used");
      Assert (Page_Text (Doc, 1) = "Page one", "decrypted text '" & Page_Text (Doc, 1) & "'");
   end Encrypted;

   procedure Catalog_Candidate (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      W   : Pdflib.Testing.Writer.Writer;
      Doc : Documents.Document;
      R   : Status;
   begin
      --  A consistent table whose /Root names no object: the catalog is found by its /Type.
      W.Header ("1.4");
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] >>");
      W.Classic_Xref ("<< /Size 4 /Root 9 0 R >>");
      Documents.Open_Memory (Doc, Support.To_Bytes (W.Text), Limits.Default_Profile, R, Repair => False);
      Assert (R = Invalid_Document, "without repair: " & R'Image);
      Documents.Open_Memory (Doc, Support.To_Bytes (W.Text), Limits.Default_Profile, R);
      Assert (R = Success, "with repair: " & R'Image & Summary (Doc.Open_Diagnostics));
      Assert (Doc.Was_Repaired and then Rebuilt_All (Doc), "reported");
      Assert (Pages.Count (Doc) = 1 and then Media_Width (Doc, 1) = 100.0, "the page of the scanned catalog");
   end Catalog_Candidate;


   --  A repeated key keeps its last value, in an object of the file, a member of an object stream and a
   --  trailer; without repair the document is refused.
   procedure Repeated_Keys (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      Plain_Catalog : constant String := "<< /Type /Catalog /Pages 2 0 R >>";
      Twice_Catalog : constant String :=
        "<< /Type /Catalog /PageMode /UseNone /Pages 9 0 R /PageMode /UseOC /Pages 2 0 R >>";
      Twice_Page    : constant String :=
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 50 50] /MediaBox [0 0 100 100] >>";
      Root          : constant String := "<< /Size 6 /Root 1 0 R >>";

      function File (Catalog, Page, Trailer : String) return String is
         W : Writer.Writer;
      begin
         W.Header;
         W.Object (1, Catalog);
         W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
         W.Object (3, Page);
         W.Classic_Xref (Trailer);
         return W.Text;
      end File;

      function In_Object_Stream return String is
         W    : Writer.Writer;
         Page : aliased constant String := Twice_Page;
      begin
         W.Header;
         W.Object (1, Plain_Catalog);
         W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
         W.Object_Stream (4, 3, [1 => Page'Unchecked_Access]);
         W.Stream_Xref (5, "/Root 1 0 R");
         return W.Text;
      end In_Object_Stream;

      --  Data is refused without repair and opens with it; its page is 100 points wide.
      procedure Check (Data, Name : String; Object : Long_Long_Integer; Repeats : Long_Long_Integer) is
         Doc : Documents.Document;
         R   : Status;
         D   : Diag.Diagnostic;
      begin
         Documents.Open_Memory (Doc, Support.To_Bytes (Data), Limits.Default_Profile, R, Repair => False);
         Assert (R = Invalid_Document and then Doc.Open_Diagnostics.Contains (Diag.Duplicate_Key),
                 Name & " without repair: " & R'Image);
         Documents.Open_Memory (Doc, Support.To_Bytes (Data), Limits.Default_Profile, R);
         Assert (R = Success, Name & ": " & R'Image & Summary (Doc.Open_Diagnostics));
         Assert (Doc.Was_Repaired, Name & ": reported");
         Assert (Pages.Count (Doc) = 1 and then Media_Width (Doc, 1) = 100.0, Name & ": the last value");
         if Object > 0 then
            D := Find (Doc.Open_Diagnostics, Diag.Duplicate_Key_Repaired);
            Assert (D.Level = Diag.Warning and then D.Object_Number = Object, Name & ": object");
            Assert (D.Arguments (1) = Repeats, Name & ": repeats" & D.Arguments (1)'Image);
            Assert (not Doc.Open_Diagnostics.Has_Error, Name & ": no error");
         end if;
      end Check;

      Page : constant String := "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] >>";
   begin
      Check (File (Twice_Catalog, Page, Root), "catalog", 1, 2);
      Check (File (Plain_Catalog, Twice_Page, Root), "page", 3, 1);
      Check (In_Object_Stream, "object stream", 3, 1);
      Check (File (Plain_Catalog, Page, "<< /Size 6 /Root 9 0 R /Root 1 0 R >>"), "trailer", 0, 0);
      Assert (Diag.Identifier (Diag.Duplicate_Key_Repaired) = "pdf.repair.duplicate_key_repaired", "identifier");
   end Repeated_Keys;

   --  Reconstruction scans past one read window, from a file without a header, and within Object_Count.
   procedure Scan_Bounds (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      LF : constant Character := Character'Val (10);

      --  Catalog, pages and an empty page; Padding bytes of comment before the page; a broken startxref.
      function Damaged (Padding : Natural; Header : Boolean := True; Extra : Natural := 0) return String is
         W : Writer.Writer;
      begin
         if Header then
            W.Header;
         end if;
         W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
         W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
         if Padding > 0 then
            W.Raw ("%" & [1 .. Padding => 'a'] & LF);
         end if;
         W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 10 10] >>");
         for K in 1 .. Extra loop
            W.Object (3 + K, "1");
         end loop;
         W.Drop_Pending;
         W.Trailer_Tail (5);
         return W.Text;
      end Damaged;

      function Opened (Data : String; Profile : Limits.Limit_Profile := Limits.Default_Profile) return Status is
         Doc : Documents.Document;
         R   : Status;
      begin
         Documents.Open_Memory (Doc, Support.To_Bytes (Data), Profile, R, Repair => True);
         if R = Success then
            Assert (Documents.Was_Repaired (Doc) and then Pages.Count (Doc) = 1, "one repaired page");
         end if;
         return R;
      end Opened;
   begin
      Assert (Opened (Damaged (0)) = Success, "small damaged file");
      Assert (Opened (Damaged (150_000)) = Success, "the page object lies beyond the first read window");
      Assert (Opened (Damaged (0, Header => False)) = Success, "a damaged file without a header, from offset 0");
      Assert (Opened (Damaged (0, Extra => 4), (Limits.Default_Profile with delta Object_Count => 4))
              = Resource_Limit_Exceeded, "more scanned objects than Object_Count");
   end Scan_Bounds;

   --  Truncated Flate content cut inside a text object, marked content and a
   --  saved state: Best_Effort closes what the kept part left open.
   procedure Truncated_Open_Content (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Text     : Unbounded_String := To_Unbounded_String ("q 1 0 0 rg 0 0 5 5 re f /T BMC /S BMC BT /F1 1 Tf ");
      W        : Writer.Writer;
      Doc      : Documents.Document;
      List     : DL.Display_List;
      Messages : Diag.Diagnostic_List;
      R        : Status;
   begin
      for K in 1 .. 400 loop
         Append (Text, "(abc) Tj ");
      end loop;
      Append (Text, "ET EMC EMC Q");
      declare
         Packed : constant String := Pdflib.Testing.Seeds.Flate (To_String (Text));
         Cut    : constant String := Packed (Packed'First .. Packed'First + Packed'Length / 2);
      begin
         W.Header;
         W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
         W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
         W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Resources << /Font << /F1"
                   & " << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> >> /Contents 4 0 R >>");
         W.Stream (4, "/Filter /FlateDecode", Cut);
         W.Classic_Xref ("<< /Size 5 /Root 1 0 R >>");
      end;
      Documents.Open_Memory (Doc, W.Bytes, Limits.Default_Profile, R);
      Assert (R = Success, "open: " & R'Image);
      DL.Build (List, Doc, 1, Messages, R);
      Assert (R = Invalid_Document, "Strict build of truncated content: " & R'Image);
      DL.Build (List, Doc, 1, Messages, R, DL.Best_Effort);
      Assert (R = Incomplete_Rendering and then Messages.Contains (Diag.Stream_Truncated_Kept),
              "Best_Effort build: " & R'Image & " " & Messages.Primary_Failure.Id'Image);
      Assert (List.Element (1).Kind = Pdflib.Display_Commands.Fill_Path
              and then List.Element (List.Length).Kind = Pdflib.Display_Commands.End_Marked_Content,
              "the fill kept, the marked content closed last");
   end Truncated_Open_Content;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Option_And_Query'Access,
                        "D28-01 Repair option and Was_Repaired: Repair => False keeps every old failure,"
                        & " undamaged files report no repair");
      Register_Routine (T, Reconstruct_Index'Access,
                        "D28-02 reconstructs files whose startxref points at garbage, is missing, has a garbage"
                        & " tail, no %%EOF, a corrupt table or no table at all");
      Register_Routine (T, Replace_Inconsistent'Access,
                        "D28-03 replaces table entries that do not point at their object");
      Register_Routine (T, Last_Wins_And_Object_Streams'Access,
                        "D28-04 last definition wins; object stream members; bounded by Object_Count");
      Register_Routine (T, Scan_Bounds'Access,
                        "D28-02 reconstruction across read windows, without a header, within Object_Count");
      Register_Routine (T, Header_Offset'Access, "D28-05 header after offset 0: relative and absolute offsets");
      Register_Routine (T, Page_Tree'Access, "D28-06 rebuilds the page list when /Pages is missing or broken");
      Register_Routine (T, Stream_Lengths'Access, "D28-07 repairs /Length shorter and longer than the data");
      Register_Routine (T, Truncated_Flate'Access,
                        "D28-08 truncated Flate content and image: kept in Best_Effort, failure in Strict");
      Register_Routine (T, Truncated_Open_Content'Access,
                        "D28-08 truncated content inside text, marked content and q: closed in Best_Effort");
      Register_Routine (T, Encrypted'Access, "D28-09 an encrypted file with a broken cross-reference table");
      Register_Routine (T, Catalog_Candidate'Access,
                        "D28-10 a consistent table whose /Root is unusable: the scanned catalog is used");
      Register_Routine (T, Repeated_Keys'Access, "D67-01 a repeated key keeps its last value, with a warning");
   end Register_Tests;

end Pdflib.Testing.Test_Repair;
