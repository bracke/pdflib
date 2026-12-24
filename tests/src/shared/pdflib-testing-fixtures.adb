with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Pdflib.Testing.Encryptor;
with Pdflib.Testing.Writer;
with Zlib;

package body Pdflib.Testing.Fixtures is

   use Pdflib.Testing.Writer;
   use Ada.Strings.Unbounded;
   use type Zlib.Status_Code;

   LF : constant Character := Character'Val (10);

   Catalog : aliased constant String := "<< /Type /Catalog /Pages 2 0 R >>";
   Pages   : aliased constant String := "<< /Type /Pages /Kids [] /Count 0 >>";
   Answer  : aliased constant String := "42";
   Text    : aliased constant String := "(member four)";

   --  The file name of each fixture.
   File_Names : constant array (Fixture_Id) of Unbounded_String :=
     [Minimal_Classic           => To_Unbounded_String ("minimal_classic.pdf"),
      Object_And_Xref_Streams   => To_Unbounded_String ("object_xref_streams.pdf"),
      Hybrid                    => To_Unbounded_String ("hybrid.pdf"),
      Incremental               => To_Unbounded_String ("incremental.pdf"),
      Linearized                => To_Unbounded_String ("linearized.pdf"),
      Damaged_Startxref_Garbage => To_Unbounded_String ("damaged_startxref_garbage.pdf"),
      Damaged_Startxref_Missing => To_Unbounded_String ("damaged_startxref_missing.pdf"),
      Damaged_Garbage_Tail      => To_Unbounded_String ("damaged_garbage_tail.pdf"),
      Damaged_No_Eof            => To_Unbounded_String ("damaged_no_eof.pdf"),
      Damaged_Offsets_Shifted   => To_Unbounded_String ("damaged_offsets_shifted.pdf"),
      Damaged_Xref_Corrupt      => To_Unbounded_String ("damaged_xref_corrupt.pdf"),
      Damaged_Junk_Relative     => To_Unbounded_String ("damaged_junk_relative.pdf"),
      Damaged_Junk_Absolute     => To_Unbounded_String ("damaged_junk_absolute.pdf"),
      Damaged_Truncated         => To_Unbounded_String ("damaged_truncated.pdf"),
      Damaged_Object_Stream     => To_Unbounded_String ("damaged_object_stream.pdf"),
      Damaged_Duplicate         => To_Unbounded_String ("damaged_duplicate.pdf"),
      Damaged_Length_Short      => To_Unbounded_String ("damaged_length_short.pdf"),
      Damaged_Length_Long       => To_Unbounded_String ("damaged_length_long.pdf"),
      Damaged_Pages_Missing     => To_Unbounded_String ("damaged_pages_missing.pdf"),
      Damaged_Broken_Node       => To_Unbounded_String ("damaged_broken_node.pdf"),
      Damaged_Flate_Content     => To_Unbounded_String ("damaged_flate_content.pdf"),
      Damaged_Flate_Image       => To_Unbounded_String ("damaged_flate_image.pdf"),
      Damaged_Encrypted         => To_Unbounded_String ("damaged_encrypted.pdf")];

   function File_Name (Id : Fixture_Id) return String is (To_String (File_Names (Id)));

   ---------------------------------------------------------------------------
   --  Damaged fixtures (SPECIFICATION D28)

   function Flate (Data : String) return String is
      Input  : Zlib.Byte_Array (0 .. Data'Length - 1);
      Status : Zlib.Status_Code;
   begin
      for K in Data'Range loop
         Input (K - Data'First) := Zlib.Byte (Character'Pos (Data (K)));
      end loop;
      declare
         Output : constant Zlib.Byte_Array := Zlib.Deflate_Fixed (Input, Status);
         Bytes  : String (1 .. Output'Length);
      begin
         if Status /= Zlib.Ok then
            raise Program_Error with "fixture deflate";
         end if;
         for K in Output'Range loop
            Bytes (K - Output'First + 1) := Character'Val (Natural (Output (K)));
         end loop;
         return Bytes;
      end;
   end Flate;

   --  The first half of Data's Flate encoding: a stream cut short.
   function Cut_Flate (Data : String) return String is
      Whole : constant String := Flate (Data);
   begin
      return Whole (Whole'First .. Whole'First + Whole'Length / 2 - 1);
   end Cut_Flate;

   function Image (Value : Natural) return String is (Img (Long_Long_Integer (Value)));

   function Page_One_Content return String is ("BT /F1 24 Tf 72 700 Td (Page one) Tj ET");

   function Page_Two_Content return String is
      Result : Unbounded_String := To_Unbounded_String ("BT /F1 24 Tf 72 700 Td (Page two) Tj ET" & LF);
   begin
      for N in 1 .. 60 loop
         Append (Result, "0 0 1 RG 72 " & Image (100 + 7 * N) & " m 540 " & Image (90 + 5 * N) & " l S" & LF);
      end loop;
      return To_String (Result);
   end Page_Two_Content;

   function Drawing return String is
      Result : Unbounded_String := To_Unbounded_String ("q" & LF);
   begin
      for N in 1 .. 60 loop
         Append (Result, Image (N mod 2) & " 0 " & Image ((N + 1) mod 2) & " rg " & Image (10 + 9 * N) & " "
                 & Image (20 + 11 * N) & " 30 5 re f" & LF);
      end loop;
      Append (Result, "Q" & LF);
      return To_String (Result);
   end Drawing;

   Font  : constant String := "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>";
   Page  : constant String := "<< /Type /Page /Parent 2 0 R /Resources << /Font << /F1 7 0 R >> >> /Contents ";
   Junk  : constant String :=
     "This file was mailed with a header in front of it." & LF & "Content-Type: application/pdf" & LF & LF;

   --  Catalog 1, pages 2, page 3 with content 4, font 7, page 5 with content 6
   --  (Flate when Compress_Two), in that order; no cross-reference section.
   procedure Two_Pages
     (W            : in out Writer.Writer;
      Catalog_Text : String := "<< /Type /Catalog /Pages 2 0 R >>";
      Pages_Text   : String := "<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 /MediaBox [0 0 612 792] >>";
      Page_Two     : String := Page & "6 0 R >>";
      Compress_Two : Boolean := False;
      Version      : String := "1.4") is
   begin
      W.Header (Version);
      W.Object (1, Catalog_Text);
      W.Object (2, Pages_Text);
      W.Object (3, Page & "4 0 R >>");
      W.Stream (4, "", Page_One_Content);
      W.Object (7, Font);
      W.Object (5, Page_Two);
      if Compress_Two then
         W.Stream (6, "/Filter /FlateDecode", Flate (Page_Two_Content));
      else
         W.Stream (6, "", Page_Two_Content);
      end if;
   end Two_Pages;

   Trailer_Two : constant String := "<< /Size 8 /Root 1 0 R >>";

   --  Members 1 to 5 of the object stream of Damaged_Object_Stream.
   Root_Text  : aliased constant String := "<< /Type /Catalog /Pages 2 0 R >>";
   Pages_Text : aliased constant String := "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /MediaBox [0 0 612 792] >>";
   Page_1     : aliased constant String :=
     "<< /Type /Page /Parent 2 0 R /Resources << /Font << /F1 5 0 R >> >> /Contents 6 0 R >>";
   Page_2     : aliased constant String :=
     "<< /Type /Page /Parent 2 0 R /Resources << /Font << /F1 5 0 R >> >> /Contents 7 0 R >>";
   Font_Text  : aliased constant String := Font;

   --  The fixtures that open without repair.
   function Build_Healthy (Id : Healthy) return String is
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
   end Build_Healthy;

   --  Fixtures Damaged_Startxref_Garbage .. Damaged_Truncated.
   subtype Damaged_Table_Id is Fixture_Id range Damaged_Startxref_Garbage .. Damaged_Truncated;

   --  The damaged fixtures whose table, trailer, header or end is broken.
   function Build_Damaged_Table (Id : Damaged_Table_Id) return String is
      W : Writer.Writer;
   begin
      case Id is
         when Damaged_Startxref_Garbage =>
            Two_Pages (W);
            W.Classic_Xref (Trailer_Two, With_Eof => False);
            W.Trailer_Tail (W.Offset_Of (4) + 30);
         when Damaged_Startxref_Missing =>
            Two_Pages (W);
            W.Classic_Xref (Trailer_Two, With_Eof => False);
            W.Raw ("%%EOF" & LF);
         when Damaged_Garbage_Tail =>
            Two_Pages (W);
            W.Classic_Xref (Trailer_Two);
            W.Raw ("garbage after the end of the file" & LF);
         when Damaged_No_Eof =>
            Two_Pages (W);
            W.Classic_Xref (Trailer_Two, With_Eof => False);
            W.Raw ("startxref" & LF & Image (W.Last_Xref) & LF);
         when Damaged_Offsets_Shifted =>
            Two_Pages (W);
            for N in 1 .. 7 loop
               W.Mark_Offset (N, W.Offset_Of (N) + 3);
            end loop;
            W.Classic_Xref (Trailer_Two);
         when Damaged_Xref_Corrupt =>
            Two_Pages (W);
            W.Classic_Xref (Trailer_Two);
            W.Patch (" n" & Character'Val (13), " x" & Character'Val (13));
         when Damaged_Junk_Relative =>
            Two_Pages (W);
            W.Classic_Xref (Trailer_Two);
            return Junk & W.Text;
         when Damaged_Junk_Absolute =>
            W.Raw (Junk);
            Two_Pages (W);
            W.Classic_Xref (Trailer_Two);
         when Damaged_Truncated =>
            Two_Pages (W, Compress_Two => True);
            W.Classic_Xref (Trailer_Two);
            declare
               Whole : constant String := W.Text;
               Data  : constant Positive :=
                 Ada.Strings.Fixed.Index (Whole, "stream" & LF, Whole'First + W.Offset_Of (6)) + 7;
               Size  : constant Natural := Flate (Page_Two_Content)'Length;
            begin
               return Whole (Whole'First .. Data + Size / 2 - 1);
            end;
      end case;
      return W.Text;
   end Build_Damaged_Table;

   --  Fixtures Damaged_Object_Stream .. Damaged_Encrypted.
   subtype Damaged_Object_Id is Fixture_Id range Damaged_Object_Stream .. Damaged_Encrypted;

   --  The damaged fixtures whose objects or streams are broken.
   function Build_Damaged_Objects (Id : Damaged_Object_Id) return String is
      W : Writer.Writer;
   begin
      case Id is
         when Damaged_Object_Stream =>
            begin
               W.Header ("1.5");
               W.Object_Stream (8, 1, [Root_Text'Access, Pages_Text'Access, Page_1'Access, Page_2'Access,
                                       Font_Text'Access]);
               W.Stream (6, "", Page_One_Content);
               W.Stream (7, "", Page_Two_Content);
               W.Stream_Xref (9, "/Root 1 0 R");
               W.Patch ("/W [1 4 2]", "/W [1 9 2]");
            end;
         when Damaged_Duplicate =>
            Two_Pages (W);
            W.Stream (4, "", "BT /F1 24 Tf 72 700 Td (Second wins) Tj ET");
            W.Classic_Xref (Trailer_Two, With_Eof => False);
            W.Trailer_Tail (W.Offset_Of (2) + 5);
         when Damaged_Length_Short | Damaged_Length_Long =>
            W.Header ("1.4");
            W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
            W.Object (2, "<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 /MediaBox [0 0 612 792] >>");
            W.Object (3, Page & "4 0 R >>");
            W.Object (4, "<< /Length "
                      & Image (if Id = Damaged_Length_Short then 10 else Page_One_Content'Length + 30)
                      & " >>" & LF & "stream" & LF & Page_One_Content & LF & "endstream");
            W.Object (7, Font);
            W.Object (5, Page & "6 0 R >>");
            W.Stream (6, "", Page_Two_Content);
            W.Classic_Xref (Trailer_Two);
         when Damaged_Pages_Missing =>
            Two_Pages (W, Catalog_Text => "<< /Type /Catalog >>",
                       Pages_Text => "<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 /MediaBox [0 0 500 800] >>",
                       Page_Two => "<< /Type /Page /Parent 99 0 R /Resources << /Font << /F1 7 0 R >> >>"
                                   & " /Contents 6 0 R >>");
            W.Classic_Xref (Trailer_Two);
         when Damaged_Broken_Node =>
            Two_Pages (W, Pages_Text => "<< /Type /Pages /Kids [3 0 R 8 0 R 5 0 R] /Count 3"
                                        & " /MediaBox [0 0 600 800] >>");
            W.Object (8, "(not a page tree node)");
            W.Classic_Xref ("<< /Size 9 /Root 1 0 R >>");
         when Damaged_Flate_Content =>
            W.Header ("1.4");
            W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
            W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
            W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R >>");
            W.Stream (4, "/Filter /FlateDecode", Cut_Flate (Drawing));
            W.Classic_Xref ("<< /Size 5 /Root 1 0 R >>");
         when Damaged_Flate_Image =>
            declare
               Samples : String (1 .. 16 * 16);
               Seed    : Long_Long_Integer := 1;
            begin
               --  Pseudo-random gray levels 64 .. 191 (never black), so the data hardly compresses.
               for K in Samples'Range loop
                  Seed := (Seed * 1_103_515_245 + 12_345) mod 2 ** 31;
                  Samples (K) := Character'Val (64 + Natural ((Seed / 65_536) mod 128));
               end loop;
               W.Header ("1.4");
               W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
               W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
               W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200]"
                         & " /Resources << /XObject << /Im1 5 0 R >> >> /Contents 4 0 R >>");
               W.Stream (4, "", "q 160 0 0 160 20 20 cm /Im1 Do Q");
               W.Stream (5, "/Type /XObject /Subtype /Image /Width 16 /Height 16 /ColorSpace /DeviceGray"
                         & " /BitsPerComponent 8 /Filter /FlateDecode", Cut_Flate (Samples));
               W.Classic_Xref ("<< /Size 6 /Root 1 0 R >>");
            end;
         when Damaged_Encrypted =>
            declare
               ID  : constant String := "0123456789abcdef";
               Key : constant Encryptor.Encryption := Encryptor.Make ((others => <>), "", "owner", ID);
            begin
               W.Header ("1.6");
               W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
               W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>");
               W.Object (3, Page & "4 0 R >>");
               W.Stream (4, "", Encryptor.Encrypt (Key, Encryptor.AESV2, 4, Page_One_Content));
               W.Object (7, Font);
               W.Object (8, Encryptor.Dictionary (Key));
               W.Classic_Xref ("<< /Size 9 /Root 1 0 R /Encrypt 8 0 R /ID [" & Encryptor.Hex (ID) & " "
                               & Encryptor.Hex (ID) & "] >>", With_Eof => False);
               W.Trailer_Tail (W.Offset_Of (3) + 9);
            end;
      end case;
      return W.Text;
   end Build_Damaged_Objects;

   function Build (Id : Fixture_Id) return String is
   begin
      case Id is
         when Healthy =>
            return Build_Healthy (Id);
         when Damaged_Table_Id =>
            return Build_Damaged_Table (Id);
         when Damaged_Object_Id =>
            return Build_Damaged_Objects (Id);
      end case;
   end Build;

end Pdflib.Testing.Fixtures;
