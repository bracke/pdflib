separate (Pdflib.Testing.Test_Structure)
procedure Revisions_And_Rejections (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
begin
   --  Incremental update overrides object 3 and frees object 4.
   declare
      W     : Writer.Writer;
      First : Natural;
      Doc   : Documents.Document;
      R     : Status;
   begin
      Basic_File (W);
      W.Object (4, "7");
      W.Classic_Xref ("<< /Size 5 /Root 1 0 R >>");
      First := W.Last_Xref;
      W.Object (3, "43");
      W.Mark_Free (4, 1);
      W.Classic_Xref ("<< /Size 5 /Root 1 0 R /Prev " & Img (Long_Long_Integer (First)) & " >>");
      Documents.Open_Memory (Doc, W.Bytes, Limits.Default_Profile, R);
      Assert (R = Success and then Documents.Revision_Count (Doc) = 2, "two revisions");
      Assert (Resolved_Integer (W.Bytes, 3) = 43, "newer revision wins");
      Assert (Resolves_Null (W.Bytes, 4), "newer free entry shadows old object");
      Assert (Resolves_Null (W.Bytes, 4, Gen => 1), "free entry is not an object at its next generation");
   end;
   --  Generation in the object header differs from the index.
   declare
      W : Writer.Writer;
   begin
      Basic_File (W);
      W.Object (4, "7", Generation => 1);
      W.Mark_Offset (4, W.Offset_Of (4), 0);
      W.Classic_Xref ("<< /Size 5 /Root 1 0 R >>");
      Assert (Resolve_Status (W.Bytes, 4) = Invalid_Document, "header generation mismatch accepted");
      Assert (Resolves_Null (W.Bytes, 3, Gen => 2), "reference generation mismatch is null");
   end;
   --  Wrong offset.
   declare
      W : Writer.Writer;
   begin
      Basic_File (W);
      W.Mark_Offset (3, W.Offset_Of (3) + 2);
      W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
      Assert (Resolve_Status (W.Bytes, 3) = Invalid_Document, "wrong offset accepted");
   end;
   --  Offset beyond the file in the table.
   declare
      W : Writer.Writer;
   begin
      Basic_File (W);
      W.Mark_Offset (3, 99_999);
      W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
      Assert (Open_Status (W.Bytes) = Invalid_Document, "offset beyond file accepted");
      Assert (Open_Status (W.Bytes, Repair => True) = Success, "D28: offset beyond file not repaired");
   end;
   --  Headers.
   declare
      W1, W2, W3 : Writer.Writer;
   begin
      Basic_File (W1, "1.x");
      W1.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
      Assert (Open_Status (W1.Bytes) = Invalid_Document, "malformed header accepted");
      Basic_File (W2, "3.0");
      W2.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
      Assert (Open_Status (W2.Bytes) = Unsupported_Version, "PDF 3.0 accepted");
      W3.Raw (" ");
      Basic_File (W3);
      W3.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
      Assert (Open_Status (W3.Bytes) = Invalid_Document, "header not at offset 0 accepted");
      Assert (Open_Status (W3.Bytes, Repair => True) = Success, "D28: header after offset 0 not repaired");
      Assert (Open_Status (W2.Bytes, Repair => True) = Unsupported_Version, "D28: repair hid the version");
   end;
   --  Missing /Root.
   declare
      W : Writer.Writer;
   begin
      Basic_File (W);
      W.Classic_Xref ("<< /Size 4 >>");
      Assert (Open_Status (W.Bytes) = Invalid_Document, "missing Root accepted");
   end;
   --  Catalog that is not a dictionary.
   declare
      W : Writer.Writer;
   begin
      Basic_File (W);
      W.Classic_Xref ("<< /Size 4 /Root 3 0 R >>");
      Assert (Open_Status (W.Bytes) = Invalid_Document, "non-dictionary catalog accepted");
   end;
   --  Cyclic /Prev.
   declare
      W     : Writer.Writer;
      First : Natural;
   begin
      Basic_File (W);
      W.Classic_Xref ("<< /Size 4 /Root 1 0 R /Prev 0000000000 >>");
      First := W.Last_Xref;
      W.Patch ("/Prev 0000000000", "/Prev " & Pad (First));
      Assert (Open_Status (W.Bytes) = Invalid_Document, "self-referencing Prev accepted");
      Assert (Open_Status (W.Bytes, Repair => True) = Success, "D28: self-referencing Prev not repaired");
   end;
   --  Two-revision Prev cycle.
   declare
      W      : Writer.Writer;
      First  : Natural;
   begin
      Basic_File (W);
      W.Classic_Xref ("<< /Size 4 /Root 1 0 R /Prev 0000000000 >>");
      First := W.Last_Xref;
      W.Object (3, "43");
      W.Classic_Xref ("<< /Size 4 /Root 1 0 R /Prev " & Img (Long_Long_Integer (First)) & " >>");
      W.Patch ("/Prev 0000000000", "/Prev " & Pad (W.Last_Xref));
      Assert (Open_Status (W.Bytes) = Invalid_Document, "Prev cycle accepted");
      Assert (Open_Status (W.Bytes, Repair => True) = Success, "D28: Prev cycle not repaired");
   end;
   --  /XRefStm pointing at its own table.
   declare
      W : Writer.Writer;
   begin
      Basic_File (W);
      W.Classic_Xref ("<< /Size 4 /Root 1 0 R /XRefStm 0000000000 >>");
      W.Patch ("/XRefStm 0000000000", "/XRefStm " & Pad (W.Last_Xref));
      Assert (Open_Status (W.Bytes) = Invalid_Document, "cyclic XRefStm accepted");
   end;
   --  Revision limit.
   declare
      W     : Writer.Writer;
      Prev  : Natural;
      P     : Limits.Limit_Profile := Limits.Default_Profile;
   begin
      Basic_File (W);
      W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
      for K in 1 .. 4 loop
         Prev := W.Last_Xref;
         W.Object (3, Img (Long_Long_Integer (K)));
         W.Classic_Xref ("<< /Size 4 /Root 1 0 R /Prev " & Img (Long_Long_Integer (Prev)) & " >>");
      end loop;
      Assert (Open_Status (W.Bytes) = Success, "five revisions");
      P.Revision_Count := 4;
      Assert (Open_Status (W.Bytes, P) = Resource_Limit_Exceeded, "revision limit not enforced");
   end;
end Revisions_And_Rejections;
