with Pdflib.Testing.Writer;

package body Pdflib.Testing.Fixtures is

   use Pdflib.Testing.Writer;

   LF : constant Character := Character'Val (10);

   Catalog : aliased constant String := "<< /Type /Catalog /Pages 2 0 R >>";
   Pages   : aliased constant String := "<< /Type /Pages /Kids [] /Count 0 >>";
   Answer  : aliased constant String := "42";
   Text    : aliased constant String := "(member four)";

   function File_Name (Id : Fixture_Id) return String is
     (case Id is
         when Minimal_Classic         => "minimal_classic.pdf",
         when Object_And_Xref_Streams => "object_xref_streams.pdf",
         when Hybrid                  => "hybrid.pdf",
         when Incremental             => "incremental.pdf",
         when Linearized              => "linearized.pdf");

   function Build (Id : Fixture_Id) return String is
      W : Writer.Writer;
   begin
      case Id is
         when Minimal_Classic =>
            W.Header;
            W.Object (1, Catalog);
            W.Object (2, Pages);
            W.Object (3, Answer);
            W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
         when Object_And_Xref_Streams =>
            W.Header ("1.5");
            W.Object_Stream (5, 1, [Catalog'Access, Pages'Access, Answer'Access, Text'Access]);
            W.Stream_Xref (6, "/Root 1 0 R");
         when Hybrid =>
            declare
               Stm_At : Natural;
            begin
               W.Header ("1.5");
               W.Object (1, Catalog);
               W.Object (2, Pages);
               W.Object_Stream (5, 3, [Answer'Access]);
               W.Stream_Xref (6, "", With_Eof => False);
               Stm_At := W.Last_Xref;
               W.Mark_Free (0, 65_535);
               W.Mark_Offset (1, W.Offset_Of (1));
               W.Mark_Offset (2, W.Offset_Of (2));
               W.Mark_Free (3);
               W.Mark_Offset (5, W.Offset_Of (5));
               W.Classic_Xref ("<< /Size 7 /Root 1 0 R /XRefStm " & Img (Long_Long_Integer (Stm_At)) & " >>");
            end;
         when Incremental =>
            declare
               First : Natural;
            begin
               W.Header;
               W.Object (1, Catalog);
               W.Object (2, Pages);
               W.Object (3, Answer);
               W.Object (4, "7");
               W.Classic_Xref ("<< /Size 5 /Root 1 0 R >>");
               First := W.Last_Xref;
               W.Object (3, "43");
               W.Mark_Free (4, 1);
               W.Classic_Xref ("<< /Size 5 /Root 1 0 R /Prev " & Img (Long_Long_Integer (First)) & " >>");
            end;
         when Linearized =>
            declare
               First_Page : Natural;
            begin
               W.Header;
               W.Object (10, "<< /Linearized 1 /L 0 /O 1 /E 0 /N 1 /T 0 /H [0 0] >>");
               W.Object (1, Catalog);
               W.Classic_Xref ("<< /Size 11 /Root 1 0 R /Prev 0000000000 >>", With_Eof => False);
               First_Page := W.Last_Xref;
               W.Raw ("startxref" & LF & "0" & LF & "%%EOF" & LF);
               W.Object (2, Pages);
               W.Object (3, Answer);
               W.Classic_Xref ("<< /Size 11 >>", With_Eof => False);
               W.Patch ("/Prev 0000000000", "/Prev " & Pad (W.Last_Xref));
               W.Trailer_Tail (First_Page);
            end;
      end case;
      return W.Text;
   end Build;

end Pdflib.Testing.Fixtures;
