with Ada.Containers.Vectors;
with Ada.Strings.Wide_Wide_Unbounded;
with AUnit.Assertions;
with Pdflib.Attachments;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Limits;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Attachments is

   use AUnit.Assertions;
   use Ada.Strings.Wide_Wide_Unbounded;
   use type Pdflib.Attachments.Attachment_Source;
   use type Byte;

   package Files renames Pdflib.Attachments;
   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte);

   Received : Byte_Vectors.Vector;

   procedure Collect (Data : Byte_Array) is
   begin
      for B of Data loop
         Received.Append (B);
      end loop;
   end Collect;

   function Text_Of (V : Byte_Vectors.Vector) return String is
     ([for I in 1 .. Natural (V.Length) => Character'Val (V (I))]);

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D43 attachments");
   end Name;

   --  A name tree with an embedded hex-encoded text file and an external reference, an /AF array
   --  with a CSV file and the text file again, and a FileAttachment annotation. Tree replaces the
   --  name tree's leaf.
   function Source (Tree : String := "<< /Names [(b-key) 5 0 R (a-key) 11 0 R] >>") return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R /Names << /EmbeddedFiles 7 0 R >> /AF [8 0 R 5 0 R] >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Annots [4 0 R] >>");
      W.Object (4, "<< /Type /Annot /Subtype /FileAttachment /Rect [10 10 30 30] /Contents (Pinned file)"
                & " /FS 9 0 R >>");
      W.Object (5, "<< /Type /Filespec /F (notes.txt) /Desc (Meeting notes) /EF << /F 6 0 R >> >>");
      W.Stream (6, "/Type /EmbeddedFile /Subtype /text#2Fplain /Params << /Size 5 /ModDate (D:20261224103000Z) >>"
                & " /Filter /ASCIIHexDecode", "48656C6C6F>");
      W.Object (7, "<< /Kids [10 0 R] >>");
      W.Object (8, "<< /Type /Filespec /UF (data.csv) /EF << /F 13 0 R >> >>");
      W.Object (9, "<< /Type /Filespec /F (pin.bin) /EF << /F 14 0 R >> >>");
      W.Object (10, Tree);
      W.Object (11, "<< /Type /Filespec /F (external.pdf) >>");
      W.Stream (13, "/Type /EmbeddedFile", "a,b" & ASCII.LF);
      W.Stream (14, "/Type /EmbeddedFile", "PIN");
      W.Object (12, "null");
      W.Classic_Xref ("<< /Size 15 /Root 1 0 R >>");
      return W.Bytes;
   end Source;

   procedure Open (Doc : in out Documents.Document; Data : Byte_Array) is
      Result : Status;
   begin
      Doc.Open_Memory (Data, Limits.Default_Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
   end Open;

   --  The annotation's file has a page and a canonical place; the others none.
   procedure Check_Pin (List : Files.Attachment_List) is
   begin
   Assert (To_Wide_Wide_String (List.Element (4).Name) = "pin.bin" and then List.Element (4).Page = 1
           and then List.Element (4).Source = Files.Page_Annotation
           and then To_Wide_Wide_String (List.Element (4).Description) = "Pinned file", "annotation file");
   Assert (List.Element (4).Placed and then abs (List.Element (4).Rect.Lower_Left.X - 10.0) < 1.0E-9
           and then abs (List.Element (4).Rect.Upper_Right.Y - 30.0) < 1.0E-9, "annotation place, canonical");
   Assert (not List.Element (1).Placed and then not List.Element (3).Placed, "no place outside annotations");
   end Check_Pin;

   --  A file in the tree that an annotation on a turned page also shows gets that page and place.
   procedure Shared_Place is
      Doc : Documents.Document;
      List : Files.Attachment_List;
      Log : Diagnostics.Diagnostic_List;
      Result : Status;
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R /Names << /EmbeddedFiles << /Names [(k) 5 0 R] >> >> >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] /Rotate 90 /Annots [4 0 R] >>");
      W.Object (4, "<< /Type /Annot /Subtype /FileAttachment /Rect [10 20 30 40] /FS 5 0 R >>");
      W.Object (5, "<< /Type /Filespec /F (shared.txt) /EF << /F 6 0 R >> >>");
      W.Stream (6, "/Type /EmbeddedFile", "S");
      W.Classic_Xref ("<< /Size 7 /Root 1 0 R >>");
      Open (Doc, W.Bytes);
      Files.Get_Attachments (Doc, List, Log, Result);
      Assert (Result = Success and then List.Length = 1 and then List.Element (1).Source = Files.Document_Files
              and then List.Element (1).Page = 1 and then List.Element (1).Placed, "shared file placed once");
      --  Turned a quarter: default x 10 .. 30, y 20 .. 40 shows at x 20 .. 40, y 170 .. 190.
      Assert (abs (List.Element (1).Rect.Lower_Left.X - 20.0) < 1.0E-9
              and then abs (List.Element (1).Rect.Upper_Right.X - 40.0) < 1.0E-9
              and then abs (List.Element (1).Rect.Lower_Left.Y - 170.0) < 1.0E-9
              and then abs (List.Element (1).Rect.Upper_Right.Y - 190.0) < 1.0E-9,
              "turned page place");
      Doc.Close;
   end Shared_Place;

   procedure Listing (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc : Documents.Document;
      List : Files.Attachment_List;
      Log : Diagnostics.Diagnostic_List;
      Result : Status;
   begin
      Open (Doc, Source);
      Files.Get_Attachments (Doc, List, Log, Result);
      Assert (Result = Success and then List.Length = 4, "four attachments, the shared one once:" & List.Length'Image);
      declare
         Notes : constant Files.Attachment_Info := List.Element (1);
      begin
         Assert (To_Wide_Wide_String (Notes.Name) = "notes.txt" and then Notes.Source = Files.Document_Files
                 and then To_Wide_Wide_String (Notes.Description) = "Meeting notes", "tree entry");
         Assert (Notes.Embedded and then Notes.Size_Known and then Notes.Size = 5
                 and then To_Wide_Wide_String (Notes.Media_Type) = "text/plain"
                 and then Notes.Modified.Valid and then Notes.Modified.Year = 2026, "stream parameters");
      end;
      Assert (To_Wide_Wide_String (List.Element (2).Name) = "external.pdf" and then not List.Element (2).Embedded,
              "external file listed, not readable");
      Assert (To_Wide_Wide_String (List.Element (3).Name) = "data.csv"
              and then List.Element (3).Source = Files.Associated_File, "associated file");
      Check_Pin (List);
      Doc.Close;
      Shared_Place;
   end Listing;

   procedure Reading (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc : Documents.Document;
      Log : Diagnostics.Diagnostic_List;
      Result : Status;
      function Read (Index : Positive) return String is
      begin
         Received.Clear;
         Files.Read_Attachment (Doc, Index, Collect'Access, Log, Result);
         return Text_Of (Received);
      end Read;
   begin
      Open (Doc, Source);
      Assert (Read (1) = "Hello" and then Result = Success, "decoded through its filter");
      Assert (Read (3) = "a,b" & ASCII.LF and then Read (4) = "PIN" and then Result = Success, "raw bytes");
      Assert (Read (2) = "" and then Result = Invalid_Argument, "not embedded");
      Assert (Read (5) = "" and then Result = Invalid_Argument, "no such attachment");
      Doc.Close;
   end Reading;

   procedure Malformed (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc : Documents.Document;
      List : Files.Attachment_List;
      Log : Diagnostics.Diagnostic_List;
      Result : Status;
   begin
      Open (Doc, Source ("<< /Names [7 5 0 R] >>"));
      Files.Get_Attachments (Doc, List, Log, Result);
      Assert (Result = Invalid_Document and then List.Length = 0, "a key that is not a string");
      Doc.Close;
      Open (Doc, Source ("<< /Kids [7 0 R] >>"));
      Files.Get_Attachments (Doc, List, Log, Result);
      Assert (Result = Invalid_Document, "a cycle in the tree: " & Result'Image);
      Doc.Close;
      Open (Doc, Source ("<< /Names [(odd) 5 0 R (one)] >>"));
      Files.Get_Attachments (Doc, List, Log, Result);
      Assert (Result = Invalid_Document, "an odd names array");
      Doc.Close;
   end Malformed;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Listing'Access, "D43-01 listing");
      Register_Routine (T, Reading'Access, "D43-02 reading");
      Register_Routine (T, Malformed'Access, "D43-03 malformed trees");
   end Register_Tests;

end Pdflib.Testing.Test_Attachments;
