with Ada.Containers.Vectors;
with AUnit.Assertions;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Limits;
with Pdflib.Page_Copies;
with Pdflib.Page_Copies.Compactions;
with Pdflib.Page_Copies.Redactions;
with Pdflib.Pages;
with Pdflib.Rendering;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Copying_Repaired is

   use AUnit.Assertions;
   use type Byte;

   package Copies renames Pdflib.Page_Copies;
   package DL renames Pdflib.Display_Lists;
   package R renames Pdflib.Rendering;
   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte);

   Received : Byte_Vectors.Vector;
   LF : constant Character := ASCII.LF;

   procedure Collect (Data : Byte_Array) is
   begin
      for B of Data loop
         Received.Append (B);
      end loop;
   end Collect;

   function Taken return Byte_Array is ([for I in 1 .. Natural (Received.Length) => Received (I)]);

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D58 copies of repaired documents");
   end Name;

   --  An object whose stream declares Length bytes, whatever its data holds.
   function Stream_With (Number : Positive; Length, Data : String) return String is
     (Positive'Image (Number) & " 0 obj" & LF & "<< /Length " & Length & " >>" & LF & "stream" & LF & Data & LF
      & "endstream" & LF & "endobj" & LF);

   --  Two 100-point pages, red and blue, whose content streams declare wrong lengths, behind a startxref that
   --  points nowhere: opening rebuilds the cross-reference and finds where each stream really ends.
   function Damaged return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /MediaBox [0 0 100 100] >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /Contents 5 0 R >>");
      W.Object (4, "<< /Type /Page /Parent 2 0 R /Contents 6 0 R >>");
      W.Raw (Stream_With (5, "999", "1 0 0 rg 0 0 100 100 re f"));
      W.Raw (Stream_With (6, "3", "0 0 1 rg 0 0 100 100 re f"));
      W.Raw ("trailer" & LF & "<< /Size 7 /Root 1 0 R >>" & LF & "startxref" & LF & "0" & LF & "%%EOF" & LF);
      return W.Bytes;
   end Damaged;

   procedure Open_Repaired (Doc : in out Documents.Document; Data : Byte_Array) is
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
      Assert (Result = Success and then Doc.Was_Repaired, "the source opens repaired " & Result'Image);
   end Open_Repaired;

   --  The middle pixel of page Number of Doc.
   function Middle (Doc : Documents.Document; Number : Positive) return R.Pixel_Value is
      Page : DL.Display_List;
      Picture : R.Surface;
      Messages : Diagnostics.Diagnostic_List;
      Result : Status;
   begin
      DL.Build (Page, Doc, Number, Messages, Result);
      Assert (Result = Success, "page" & Number'Image & " builds " & Result'Image);
      R.Render (Page, 72.0, Picture, Messages, Result, (others => <>));
      Assert (Result = Success, "page" & Number'Image & " renders " & Result'Image);
      return R.Pixel (Picture, R.Width (Picture) / 2, R.Height (Picture) / 2);
   end Middle;

   --  The copy opens without repair, with Count pages.
   procedure Open_Strict (Doc : in out Documents.Document; Data : Byte_Array; Count : Positive; Label : String) is
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Repair => False);
      Assert (Result = Success and then not Doc.Was_Repaired, Label & ": opens without repair " & Result'Image);
      Assert (Pages.Count (Doc) = Count, Label & ":" & Pages.Count (Doc)'Image & " pages");
   end Open_Strict;

   function Red (P : R.Pixel_Value) return Boolean is (P.R > 200 and then P.G < 60 and then P.B < 60);
   function Blue (P : R.Pixel_Value) return Boolean is (P.R < 60 and then P.G < 60 and then P.B > 200);

   --  Pages 2 and 1 of the damaged document, in that order: the copy holds each stream's real data.
   procedure Test_Reordered (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc, Copy : Documents.Document;
      Chosen : Copies.Choice_Vectors.Vector;
      Result : Status;
   begin
      Open_Repaired (Doc, Damaged);
      Chosen.Append (Copies.Page_Choice'(Source => 1, Page => 2, others => <>));
      Chosen.Append (Copies.Page_Choice'(Source => 1, Page => 1, others => <>));
      Received.Clear;
      Copies.Write (Doc, Chosen, Collect'Access, Result);
      Assert (Result = Success, "a repaired document's pages are copied " & Result'Image);
      Open_Strict (Copy, Taken, 2, "reordered");
      Assert (Blue (Middle (Copy, 1)) and then Red (Middle (Copy, 2)), "the pages in their new order, drawn in full");
   end Test_Reordered;

   --  The catalog names a missing tree, so repair rebuilds the page list from the loose page, which inherits its
   --  MediaBox from a node the catalog never reaches: the copy's page keeps that size.
   procedure Test_Rebuilt_Tree (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      W : Writer.Writer;
      Doc, Copy : Documents.Document;
      Chosen : Copies.Choice_Vectors.Vector;
      Result : Status;
      Page : DL.Display_List;
      Picture : R.Surface;
      Messages : Diagnostics.Diagnostic_List;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 5 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 100] >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R >>");
      W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
      Open_Repaired (Doc, W.Bytes);
      Chosen.Append (Copies.Page_Choice'(Source => 1, Page => 1, others => <>));
      Received.Clear;
      Copies.Write (Doc, Chosen, Collect'Access, Result);
      Assert (Result = Success, "a rebuilt page tree is copied " & Result'Image);
      Open_Strict (Copy, Taken, 1, "rebuilt tree");
      DL.Build (Page, Copy, 1, Messages, Result);
      R.Render (Page, 72.0, Picture, Messages, Result, (others => <>));
      Assert (Result = Success and then R.Width (Picture) = 200 and then R.Height (Picture) = 100,
              "the page keeps its inherited size");
   end Test_Rebuilt_Tree;

   --  A redacted copy and a smaller copy of the damaged document open strictly: the redacted area is black, and
   --  the smaller copy's pages are as they were.
   procedure Test_Redacted_And_Smaller (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc, Redacted, Smaller : Documents.Document;
      Areas : Copies.Redactions.Area_Vectors.Vector;
      Removed : Copies.Redactions.Report;
      Done : Copies.Compactions.Report;
      Result : Status;
   begin
      Open_Repaired (Doc, Damaged);
      Areas.Append (Copies.Redactions.Area'(Page => 1, Box => Geometry.Rectangle'((40.0, 40.0), (60.0, 60.0))));
      Received.Clear;
      Copies.Redactions.Write (Doc, Areas, Collect'Access, Result, Removed);
      Assert (Result = Success, "a repaired document is redacted " & Result'Image);
      Open_Strict (Redacted, Taken, 2, "redacted");
      declare
         P : constant R.Pixel_Value := Middle (Redacted, 1);
      begin
         Assert (P.R < 40 and then P.G < 40 and then P.B < 40, "the area is painted black");
      end;
      Assert (Blue (Middle (Redacted, 2)), "the other page is kept");
      Received.Clear;
      Copies.Compactions.Write (Doc, (others => <>), Collect'Access, Result, Done);
      Assert (Result = Success, "a repaired document is made smaller " & Result'Image);
      Open_Strict (Smaller, Taken, 2, "smaller");
      Assert (Red (Middle (Smaller, 1)) and then Blue (Middle (Smaller, 2)), "the smaller copy's pages are unchanged");
   end Test_Redacted_And_Smaller;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Reordered'Access, "D58-01 a repaired document's pages are copied in a new order");
      Register_Routine (T, Test_Rebuilt_Tree'Access, "D58-02 a page from a rebuilt tree keeps its inherited size");
      Register_Routine (T, Test_Redacted_And_Smaller'Access,
                        "D58-03 redacted and smaller copies of a repaired document");
   end Register_Tests;

end Pdflib.Testing.Test_Copying_Repaired;
