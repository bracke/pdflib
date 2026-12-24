separate (Pdflib.Testing.Test_Structure)
procedure Table_And_Stream_Errors (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);

   function Stream_File return Writer.Writer is
   begin
      return W : Writer.Writer do
         Basic_File (W, "1.5");
         W.Stream_Xref (4, "/Root 1 0 R");
      end return;
   end Stream_File;

   --  The stream-xref file with From replaced by To.
   function Patched (From, To : String) return Byte_Array is
      W : Writer.Writer := Stream_File;
   begin
      W.Patch (From, To);
      return W.Bytes;
   end Patched;

   --  Objects 1, 2, 10 and 11: the table has subsections 0 3 and 10 2.
   function Gapped (Stream : Boolean) return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header ("1.5");
      W.Object (1, Catalog);
      W.Object (2, Pages);
      W.Object (10, "1");
      if Stream then
         W.Stream_Xref (11, "/Root 1 0 R");
         W.Patch ("/Size 12", "/Size 11");
      else
         W.Object (11, "2");
         W.Classic_Xref ("<< /Size 12 /Root 1 0 R >>");
      end if;
      return W.Bytes;
   end Gapped;

   Max_10 : constant Limits.Limit_Profile :=
     (Limits.Default_Profile with delta Max_Object_Number => 10, Object_Count => 10);
begin
   --  Classic tables.
   declare
      W : Writer.Writer;
   begin
      Basic_File (W);
      W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>", With_Eof => False);
      W.Raw ("startxrefs" & LF & Img (Long_Long_Integer (W.Last_Xref)) & LF & "%%EOF" & LF);
      Assert (Open_Status (W.Bytes) = Invalid_Document, "startxrefs is not startxref");
   end;
   Assert (Open_Status (Gapped (False), Max_10) = Invalid_Document, "entry beyond Max_Object_Number");
   Assert (Open_Status (Gapped (False),
                        (Limits.Default_Profile with delta Max_Object_Number => 1, Object_Count => 1))
           = Invalid_Document, "subsection beyond Max_Object_Number");
   declare
      W     : Writer.Writer;
      Table : Natural;
   begin
      Basic_File (W);
      W.Drop_Pending;
      Table := W.Position;
      W.Raw ("xref" & LF & "0 3" & LF & "0000000000 65535 f " & LF & Pad (W.Offset_Of (1)) & " 00000 n " & LF
             & Pad (W.Offset_Of (2)) & " 00000 n " & LF & "1 1" & LF & Pad (W.Offset_Of (1)) & " 00000 n " & LF
             & "trailer" & LF & "<< /Size 3 /Root 1 0 R >>" & LF);
      W.Trailer_Tail (Table);
      Assert (Open_Status (W.Bytes) = Invalid_Document, "an object twice in one section");
   end;
   declare
      W     : Writer.Writer;
      Table : Natural;
   begin
      Basic_File (W);
      W.Drop_Pending;
      Table := W.Position;
      W.Raw ("xref" & LF & "0 1" & LF & "0000000000 65535 f " & LF & "<zz>" & LF);
      W.Trailer_Tail (Table);
      Assert (Open_Status (W.Bytes) = Invalid_Document, "a lexical error after the entries");
   end;
   declare
      W : Writer.Writer;
   begin
      Basic_File (W);
      W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>", With_Eof => False);
      W.Trailer_Tail (99_999);
      Assert (Open_Status (To_Bytes ("garbage" & LF) & W.Bytes, Repair => False) = Invalid_Document,
              "startxref beyond the file after a header offset");
   end;
   declare
      W : Writer.Writer;
   begin
      Basic_File (W);
      W.Object (4, "4");
      W.Classic_Xref ("<< /Size 5 /Root 1 0 R >>");
      Assert (Open_Status (W.Bytes, (Limits.Default_Profile with delta Object_Count => 3))
              = Resource_Limit_Exceeded, "more entries than Object_Count");
   end;
   for Choice in 1 .. 2 loop
      declare
         W   : Writer.Writer;
         Bad : constant Natural := (if Choice = 1 then 0 else 99_999);
      begin
         Basic_File (W);
         W.Classic_Xref ("<< /Size 4 /Root 1 0 R /XRefStm " & Img (Long_Long_Integer (Bad)) & " >>");
         Assert (Open_Status (W.Bytes) = Invalid_Document, "XRefStm offset" & Bad'Image);
      end;
   end loop;
   declare
      W : Writer.Writer;
   begin
      Basic_File (W);
      W.Classic_Xref ("<< /Size 4 /Root 1 0 R /XRefStm " & Img (Long_Long_Integer (W.Offset_Of (1))) & " >>");
      Assert (Open_Status (W.Bytes) = Invalid_Document, "XRefStm at an object that is no stream");
   end;
   declare
      W : Writer.Writer;
   begin
      Basic_File (W);
      W.Classic_Xref ("<< /Size 4 /Root 1 0 R /Prev -5 >>");
      Assert (Open_Status (W.Bytes) = Invalid_Document, "negative Prev");
   end;
   --  Cross-reference streams.
   Assert (Open_Status (Stream_File.Bytes) = Success, "the unpatched stream file");
   Assert (Open_Status (Patched ("/Index [0 5 ]", "/Index [ 5  ]")) = Invalid_Document, "odd Index");
   Assert (Open_Status (Patched ("/Index [0 5 ]", "/Index [-1 5]")) = Invalid_Document, "negative Index");
   Assert (Open_Status (Patched ("/Size 5 ", "/Size x ")) = Invalid_Document, "Size not an integer");
   Assert (Open_Status (Patched ("/W [1 4 2]", "/W [0 0 0]")) = Invalid_Document, "zero row width");
   Assert (Open_Status (Gapped (True), Max_10) = Invalid_Document, "stream entry beyond Max_Object_Number");
   declare
      W : Writer.Writer;
   begin
      Basic_File (W, "1.5");
      W.Mark_Offset (3, 99_999);
      W.Stream_Xref (4, "/Root 1 0 R");
      Assert (Open_Status (W.Bytes) = Invalid_Document, "type 1 offset beyond the file");
   end;
   declare
      W : Writer.Writer;
   begin
      Basic_File (W, "1.5");
      W.Mark_Compressed (3, 9_000_000, 0);
      W.Stream_Xref (4, "/Root 1 0 R");
      Assert (Open_Status (W.Bytes) = Invalid_Document, "type 2 container beyond Max_Object_Number");
   end;
end Table_And_Stream_Errors;
