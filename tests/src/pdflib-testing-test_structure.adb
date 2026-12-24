with Ada.Strings.Fixed;
with AUnit.Assertions;
with Pdflib.Contexts;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Internal.Cross_References;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;
with Pdflib.Internal.Test_Support;
with Pdflib.Limits;
with Pdflib.Testing.Fixtures;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Structure is
   use AUnit.Assertions;
   use Pdflib.Internal.Test_Support;
   use Pdflib.Testing.Writer;
   use type Pdflib.Internal.Objects.Object_Kind;
   use type Pdflib.Diagnostics.Code;

   package Obj renames Pdflib.Internal.Objects;
   package Diag renames Pdflib.Diagnostics;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P04 cross references and resolver");
   end Name;

   LF : constant Character := Character'Val (10);

   function Ada_Contains (Text, Pattern : String) return Boolean is (Ada.Strings.Fixed.Index (Text, Pattern) > 0);

   Catalog : constant String := "<< /Type /Catalog /Pages 2 0 R >>";
   Pages   : constant String := "<< /Type /Pages /Kids [] /Count 0 >>";

   --  Opens Data with a private default context, without repair unless asked
   --  (SPECIFICATION D28), so damaged files keep failing as P04 specifies.
   function Open_Status
     (Data : Byte_Array; Profile : Limits.Limit_Profile := Limits.Default_Profile; Repair : Boolean := False)
      return Status
   is
      Doc : Documents.Document;
      R   : Status;
   begin
      Documents.Open_Memory (Doc, Data, Profile, R, Repair => Repair);
      Assert (Documents.Is_Open (Doc) = (R = Success), "open state disagrees with status");
      return R;
   end Open_Status;

   --  Loads Data into a store and resolves Number (generation Gen).
   procedure Resolve
     (Data   : Byte_Array;
      Number : Positive;
      Item   : out Obj.Object;
      Result : out Status;
      Gen    : Natural := 0;
      Code   : out Diag.Code)
   is
      Env   : Environment;
      Store : aliased Internal.Resolver.Store;
      P     : constant Limits.Limit_Profile := Limits.Default_Profile;
   begin
      Item := Obj.Null_Value;
      Code := Diag.No_Code;
      Start (Env, P);
      Store.Initialize (Env.Context.Session, P.Document_Live_Bytes, P.Cache_Bytes);
      Store'Unchecked_Access.Source.Open_Memory (Data, Store'Unchecked_Access.Account.all, P.Memory_Source_Bytes,
                                                 Result);
      Assert (Result = Success, "memory source");
      Store'Unchecked_Access.Index.Load (Env.Op, Store'Unchecked_Access.Source.all, Result);
      if Result = Success then
         declare
            Walk : Internal.Resolver.Traversal (Store'Unchecked_Access, Env.Op'Unchecked_Access);
         begin
            Walk.Resolve ((Obj.Object_Number (Number), Obj.Generation_Number (Gen)), Item, Result);
         end;
      end if;
      --  The first error explains the failure; otherwise the last note.
      if Env.Op.Messages.Has_Error then
         Code := Env.Op.Messages.Primary_Failure.Id;
      elsif Env.Op.Messages.Length > 0 then
         Code := Env.Op.Messages.Element (Env.Op.Messages.Length).Id;
      end if;
   end Resolve;

   function Resolved_Integer (Data : Byte_Array; Number : Positive; Gen : Natural := 0) return Long_Long_Integer is
      Item : Obj.Object;
      R    : Status;
      Code : Diag.Code;
   begin
      Resolve (Data, Number, Item, R, Gen, Code);
      Assert (R = Success, "resolve failed: " & R'Image & " " & Code'Image);
      Assert (Obj.Kind (Item) = Obj.Integer_Object, "not an integer: " & Obj.Kind (Item)'Image);
      return Obj.Integer_Value (Item);
   end Resolved_Integer;

   function Resolve_Status (Data : Byte_Array; Number : Positive; Gen : Natural := 0) return Status is
      Item : Obj.Object;
      R    : Status;
      Code : Diag.Code;
   begin
      Resolve (Data, Number, Item, R, Gen, Code);
      return R;
   end Resolve_Status;

   function Resolves_Null (Data : Byte_Array; Number : Positive; Gen : Natural := 0) return Boolean is
      Item : Obj.Object;
      R    : Status;
      Code : Diag.Code;
   begin
      Resolve (Data, Number, Item, R, Gen, Code);
      return R = Success and then Obj.Is_Null (Item) and then Code = Diag.Object_Missing;
   end Resolves_Null;

   procedure Basic_File (W : in out Writer.Writer; Version : String := "1.7") is
   begin
      W.Header (Version);
      W.Object (1, Catalog);
      W.Object (2, Pages);
      W.Object (3, "42");
   end Basic_File;

   S1 : aliased constant String := Catalog;
   S2 : aliased constant String := Pages;
   S3 : aliased constant String := "42";
   S4 : aliased constant String := "(member four)";

   ------------------------------------------------------------------

   procedure Classic_And_Streams (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      --  Minimal classic file.
      declare
         W   : Writer.Writer;
         Doc : Documents.Document;
         R   : Status;
      begin
         Basic_File (W);
         W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
         Documents.Open_Memory (Doc, W.Bytes, Limits.Default_Profile, R);
         Assert (R = Success, "minimal classic open: " & R'Image);
         Assert (Documents.Major_Version (Doc) = 1 and then Documents.Minor_Version (Doc) = 7, "version");
         Assert (Documents.Revision_Count (Doc) = 1, "one revision");
         Assert (Documents.Indexed_Objects (Doc) = 3, "three indexed objects");
         Assert (Resolved_Integer (W.Bytes, 3) = 42, "classic object");
         Documents.Close (Doc);
         Assert (not Documents.Is_Open (Doc), "closed");
         Documents.Close (Doc);
      end;
      --  Compressed objects in an object stream with an xref stream.
      declare
         W : Writer.Writer;
      begin
         W.Header ("1.5");
         W.Object_Stream (5, 1, [S1'Access, S2'Access, S3'Access, S4'Access]);
         W.Stream_Xref (6, "/Root 1 0 R");
         Assert (Open_Status (W.Bytes) = Success, "xref stream open");
         Assert (Resolved_Integer (W.Bytes, 3) = 42, "compressed member");
         declare
            Item : Obj.Object;
            R    : Status;
            Code : Diag.Code;
         begin
            Resolve (W.Bytes, 4, Item, R, 0, Code);
            Assert (R = Success and then To_String (Obj.Bytes (Item)) = "member four", "last member");
         end;
         Assert (Resolves_Null (W.Bytes, 3, Gen => 1), "type 2 reference with nonzero generation");
      end;
      --  Width 0 for the type field: type 1 implied.
      declare
         W : Writer.Writer;
      begin
         Basic_File (W, "1.5");
         W.Stream_Xref (4, "/Root 1 0 R", Width_1 => 0, Include_Zero => False);
         Assert (Open_Status (W.Bytes) = Success, "W [0 4 2]");
         Assert (Resolved_Integer (W.Bytes, 3) = 42, "default type 1");
      end;
      --  Several /Index subsections and wide fields.
      declare
         W : Writer.Writer;
      begin
         Basic_File (W, "1.5");
         W.Object (10, "10");
         W.Object (11, "11");
         W.Stream_Xref (20, "/Root 1 0 R", Width_2 => 8, Width_3 => 1);
         Assert (Ada_Contains (W.Text, "/Index [0 4 10 2 20 1 ]"), "three subsections written");
         Assert (Resolved_Integer (W.Bytes, 11) = 11, "object in later subsection");
         Assert (Resolves_Null (W.Bytes, 7), "gap between subsections is missing");
      end;
      --  Hybrid file: the table hides object 3 as free, its XRefStm supplies it.
      declare
         W      : Writer.Writer;
         Stm_At : Natural;
      begin
         W.Header ("1.5");
         W.Object (1, Catalog);
         W.Object (2, Pages);
         W.Object_Stream (5, 3, [S3'Access]);
         W.Stream_Xref (6, "", With_Eof => False);
         Stm_At := W.Last_Xref;
         W.Mark_Free (0, 65_535);
         W.Mark_Offset (1, W.Offset_Of (1));
         W.Mark_Offset (2, W.Offset_Of (2));
         W.Mark_Free (3);
         W.Mark_Offset (5, W.Offset_Of (5));
         W.Classic_Xref ("<< /Size 7 /Root 1 0 R /XRefStm " & Img (Long_Long_Integer (Stm_At)) & " >>");
         Assert (Open_Status (W.Bytes) = Success, "hybrid open");
         Assert (Resolved_Integer (W.Bytes, 3) = 42, "hidden object supplied by XRefStm");
         declare
            Doc : Documents.Document;
            R   : Status;
         begin
            Documents.Open_Memory (Doc, W.Bytes, Limits.Default_Profile, R);
            Assert (Documents.Revision_Count (Doc) = 1, "hybrid stream is not a separate revision");
         end;
      end;
      --  Hybrid conflict: the table lists 3 in use, the stream says compressed.
      declare
         W      : Writer.Writer;
         Stm_At : Natural;
      begin
         W.Header ("1.5");
         W.Object (1, Catalog);
         W.Object (2, Pages);
         W.Object_Stream (5, 3, [S3'Access]);
         W.Stream_Xref (6, "", With_Eof => False);
         Stm_At := W.Last_Xref;
         W.Mark_Free (0, 65_535);
         W.Mark_Offset (1, W.Offset_Of (1));
         W.Mark_Offset (2, W.Offset_Of (2));
         W.Mark_Offset (3, W.Offset_Of (1));
         W.Mark_Offset (5, W.Offset_Of (5));
         W.Classic_Xref ("<< /Size 7 /Root 1 0 R /XRefStm " & Img (Long_Long_Integer (Stm_At)) & " >>");
         Assert (Open_Status (W.Bytes) = Invalid_Document, "hybrid conflict accepted");
      end;
   end Classic_And_Streams;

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


   --  Loads Data into a store under Profile and resolves Number, or (Members_Of /= 0) lists the members
   --  of that object stream; returns the load or resolve status.
   function Store_Status
     (Data : Byte_Array; Number : Natural; Profile : Limits.Limit_Profile := Limits.Default_Profile;
      Members_Of : Natural := 0) return Status
   is
      Env    : Environment;
      Store  : aliased Internal.Resolver.Store;
      Result : Status;
      Item   : Obj.Object;
   begin
      Start (Env, Profile);
      Store.Initialize (Env.Context.Session, Profile.Document_Live_Bytes, Profile.Cache_Bytes);
      Assert (not Store.Repair, "a store does not repair by default");
      Store'Unchecked_Access.Source.Open_Memory (Data, Store'Unchecked_Access.Account.all, Profile.Memory_Source_Bytes,
                                                 Result);
      Assert (Result = Success, "memory source");
      Store'Unchecked_Access.Index.Load (Env.Op, Store'Unchecked_Access.Source.all, Result);
      if Result /= Success then
         return Result;
      end if;
      declare
         Walk : Internal.Resolver.Traversal (Store'Unchecked_Access, Env.Op'Unchecked_Access);
      begin
         if Members_Of /= 0 then
            declare
               Members : Internal.Cross_References.Number_Vectors.Vector;
            begin
               Walk.Object_Stream_Members (Obj.Object_Number (Members_Of), Members, Result);
            end;
         else
            Walk.Resolve ((Obj.Object_Number (Number), 0), Item, Result);
         end if;
      end;
      return Result;
   end Store_Status;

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

   procedure Resolver_Edges (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      --  Object stream 5 (given verbatim) holding member 3; object 7 is malformed.
      function With_Stream (Dict : String; Data : String) return Byte_Array is
         W : Writer.Writer;
      begin
         W.Header ("1.5");
         W.Object (1, Catalog);
         W.Object (2, Pages);
         W.Stream (5, Dict, Data);
         W.Object (7, "<< /A");
         W.Mark_Compressed (3, 5, 0);
         W.Stream_Xref (6, "/Root 1 0 R");
         return W.Bytes;
      end With_Stream;

      Good : constant String := "3 0 42";
   begin
      Assert (Store_Status (With_Stream ("/Type /ObjStm /N 1 /First 4", Good), 3) = Success, "the reference file");
      Assert (Store_Status (With_Stream ("/Type /ObjStm /N 1 /First 4", Good), 0) = Invalid_Document,
              "object number 0");
      Assert (Store_Status (With_Stream ("/Type /ObjStm /N 0 /First 4", Good), 3) = Invalid_Document, "N 0");
      Assert (Store_Status (With_Stream ("/Type /ObjStm /N 1 /First 4 /Filter /FlateDecode", Good), 3)
              = Invalid_Document, "undecodable object stream");
      Assert (Store_Status (With_Stream ("/Type /ObjStm /N 2 /First 7", "3 <zz> 42"), 3) = Invalid_Document,
              "lexical error in the header");
      Assert (Store_Status (With_Stream ("/Type /ObjStm /N 1 /First 4", "3 0 <zz>"), 3) /= Success,
              "lexical error after the header");
      --  A broken container.
      declare
         W : Writer.Writer;
      begin
         W.Header ("1.5");
         W.Object (1, Catalog);
         W.Object (2, Pages);
         W.Object (5, "<< /A");
         W.Mark_Compressed (3, 5, 0);
         W.Stream_Xref (6, "/Root 1 0 R");
         Assert (Store_Status (W.Bytes, 3) = Invalid_Document, "a container that does not parse");
         Assert (Store_Status (W.Bytes, 0, Members_Of => 5) = Invalid_Document, "members of a broken container");
      end;
      --  Members of a stream that the cache cannot hold.
      Assert (Store_Status (With_Stream ("/Type /ObjStm /N 1 /First 4", Good), 0,
                            (Limits.Default_Profile with delta Cache_Bytes => 1), Members_Of => 5) = Success,
              "members without a cache");
      Assert (Store_Status (With_Stream ("/Type /ObjStm /N 1 /First 4", Good), 3,
                            (Limits.Default_Profile with delta Cache_Bytes => 1)) = Success,
              "a member without a cache");
      --  Indirect /Length: not an integer; a container whose length is its own member; the depth limit.
      declare
         W      : Writer.Writer;
         Offset : Natural;
      begin
         Basic_File (W);
         W.Object (4, "(x)");
         Offset := W.Position;
         W.Raw ("5 0 obj << /Length 4 0 R >> stream" & LF & "AB" & LF & "endstream" & LF & "endobj" & LF);
         W.Mark_Offset (5, Offset);
         W.Classic_Xref ("<< /Size 6 /Root 1 0 R >>");
         Assert (Store_Status (W.Bytes, 5) = Invalid_Document, "a string /Length");
      end;
      declare
         W      : Writer.Writer;
         Offset : Natural;
      begin
         W.Header ("1.5");
         W.Object (1, Catalog);
         W.Object (2, Pages);
         Offset := W.Position;
         W.Raw ("5 0 obj << /Type /ObjStm /N 1 /First 4 /Length 4 0 R >> stream" & LF & "4 0 5" & LF & "endstream"
                & LF & "endobj" & LF);
         W.Mark_Offset (5, Offset);
         W.Mark_Compressed (4, 5, 0);
         W.Stream_Xref (6, "/Root 1 0 R");
         Assert (Store_Status (W.Bytes, 5) = Invalid_Document, "a container whose /Length is its own member");
      end;
      declare
         W      : Writer.Writer;
         Offset : Natural;
      begin
         Basic_File (W);
         W.Object (4, "2");
         Offset := W.Position;
         W.Raw ("5 0 obj << /Length 4 0 R >> stream" & LF & "AB" & LF & "endstream" & LF & "endobj" & LF);
         W.Mark_Offset (5, Offset);
         W.Classic_Xref ("<< /Size 6 /Root 1 0 R >>");
         Assert (Store_Status (W.Bytes, 5) = Success, "an indirect /Length");
         Assert (Store_Status (W.Bytes, 5, (Limits.Default_Profile with delta Reference_Depth => 1))
                 = Resource_Limit_Exceeded, "an indirect /Length beyond Reference_Depth");
      end;
      --  The index and cache accessors.
      declare
         Env    : Environment;
         Store  : aliased Internal.Resolver.Store;
         P      : constant Limits.Limit_Profile := Limits.Default_Profile;
         Result : Status;
         Item   : Obj.Object;
      begin
         Start (Env, P);
         Store.Initialize (Env.Context.Session, P.Document_Live_Bytes, P.Cache_Bytes);
         Store'Unchecked_Access.Source.Open_Memory (With_Stream ("/Type /ObjStm /N 1 /First 4", Good),
                                                    Store'Unchecked_Access.Account.all, P.Memory_Source_Bytes, Result);
         Store'Unchecked_Access.Index.Load (Env.Op, Store'Unchecked_Access.Source.all, Result);
         Assert (Result = Success and then Store'Unchecked_Access.Index.Uses_Streams, "a cross-reference stream");
         Assert (Store.Cached_Objects = 0, "nothing cached before a resolve");
         declare
            Walk : Internal.Resolver.Traversal (Store'Unchecked_Access, Env.Op'Unchecked_Access);
         begin
            Walk.Resolve ((1, 0), Item, Result);
         end;
         Assert (Result = Success and then Store.Cached_Objects = 1, "the catalog is cached");
         Store.Set_Repair (True);
         Assert (Store.Repair, "Set_Repair");
      end;
   end Resolver_Edges;
   procedure Object_Stream_Errors (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      --  File with an object stream (number 5) whose data is given verbatim.
      function With_Stream (Dict : String; Data : String; Member : Positive := 3; Index : Natural := 0)
                            return Byte_Array
      is
         W : Writer.Writer;
      begin
         W.Header ("1.5");
         W.Object (1, Catalog);
         W.Object (2, Pages);
         W.Stream (5, Dict, Data);
         W.Mark_Compressed (Member, 5, Index);
         W.Stream_Xref (6, "/Root 1 0 R");
         return W.Bytes;
      end With_Stream;
   begin
      Assert (Resolved_Integer (With_Stream ("/Type /ObjStm /N 2 /First 8", "3 0 4 3 42 (x)"), 3) = 42,
              "reference object stream");
      Assert (Resolve_Status (With_Stream ("/Type /ObjStm /N 3 /First 8", "3 0 4 3 42 (x)"), 3) = Invalid_Document,
              "N larger than header accepted");
      Assert (Resolve_Status (With_Stream ("/Type /ObjStm /N 1 /First 8", "3 0 4 3 42 (x)"), 3) = Invalid_Document,
              "N smaller than header accepted");
      Assert (Resolve_Status (With_Stream ("/Type /ObjStm /N 2 /First 6", "3 0 4 3 42 (x)"), 3) = Invalid_Document,
              "First inside the header accepted");
      Assert (Resolve_Status (With_Stream ("/Type /ObjStm /N 2 /First 99", "3 0 4 3 42 (x)"), 3) = Invalid_Document,
              "First beyond the data accepted");
      Assert (Resolve_Status (With_Stream ("/Type /ObjStm /N 2 /First 8", "3 0 4 3 42 (x)", Index => 1), 3)
              = Invalid_Document, "index naming another object accepted");
      Assert (Resolve_Status (With_Stream ("/Type /ObjStm /N 2 /First 8", "3 0 4 3 42 (x)", Index => 5), 3)
              = Invalid_Document, "index beyond N accepted");
      Assert (Resolve_Status (With_Stream ("/Type /ObjStm /N 2 /First 8", "3 0 3 3 42 (x)"), 3) = Invalid_Document,
              "duplicate object numbers accepted");
      Assert (Resolve_Status (With_Stream ("/Type /ObjStm /N 2 /First 8", "3 0 4 9 42 (x)"), 3) = Invalid_Document,
              "out-of-bounds member offset accepted");
      Assert (Resolve_Status (With_Stream ("/Type /ObjStm /N 2 /First 8", "3 3 4 0 42 (x)"), 3) = Invalid_Document,
              "decreasing member offsets accepted");
      Assert (Resolve_Status (With_Stream ("/Type /ObjStm /N 1 /First 4", "3 0 42 43"), 3) = Invalid_Document,
              "two objects in one slice accepted");
      Assert (Resolve_Status (With_Stream ("/Type /ObjStm /N 1 /First 4",
                                           "3 0 << /Length 0 >> stream" & LF & LF & "endstream"), 3)
              = Invalid_Document, "nested stream accepted");
      Assert (Resolve_Status (With_Stream ("/Type /ObjStm /N 1 /First 4", "3 0 42 endobj"), 3) = Invalid_Document,
              "endobj in a slice accepted");
      Assert (Resolve_Status (With_Stream ("/Type /XRef /N 1 /First 4", "3 0 42"), 3) = Invalid_Document,
              "container of the wrong type accepted");
      Assert (Resolve_Status (With_Stream ("/Type /ObjStm /N 1 /First 4", "3 0 42", Member => 5), 5)
              = Invalid_Document, "object stream inside itself accepted");
      --  Container listed as compressed.
      declare
         W : Writer.Writer;
      begin
         W.Header ("1.5");
         W.Object (1, Catalog);
         W.Object (2, Pages);
         W.Mark_Compressed (3, 7, 0);
         W.Mark_Compressed (7, 8, 0);
         W.Stream (8, "/Type /ObjStm /N 1 /First 4", "7 0 42");
         W.Stream_Xref (9, "/Root 1 0 R");
         Assert (Resolve_Status (W.Bytes, 3) = Invalid_Document, "compressed container accepted");
      end;
      --  Indirect length cycles.
      declare
         W1, W2 : Writer.Writer;
      begin
         Basic_File (W1);
         W1.Object (7, "<< /Length 7 0 R >>" & LF & "stream" & LF & "abc" & LF & "endstream");
         W1.Classic_Xref ("<< /Size 8 /Root 1 0 R >>");
         Assert (Resolve_Status (W1.Bytes, 7) = Invalid_Document, "self-referencing Length accepted");
         Basic_File (W2);
         W2.Object (7, "<< /Length 8 0 R >>" & LF & "stream" & LF & "abc" & LF & "endstream");
         W2.Object (8, "<< /Length 7 0 R >>" & LF & "stream" & LF & "abc" & LF & "endstream");
         W2.Object (9, "<< /Length 10 0 R >>" & LF & "stream" & LF & "abc" & LF & "endstream");
         W2.Object (10, "3");
         W2.Classic_Xref ("<< /Size 11 /Root 1 0 R >>");
         Assert (Resolve_Status (W2.Bytes, 7) = Invalid_Document, "Length cycle accepted");
         declare
            Item : Obj.Object;
            R    : Status;
            Code : Diag.Code;
         begin
            Resolve (W2.Bytes, 7, Item, R, 0, Code);
            Assert (Code = Diag.Object_Cycle, "cycle not reported as Object_Cycle: " & Code'Image);
            Resolve (W2.Bytes, 9, Item, R, 0, Code);
            Assert (R = Success and then Obj.Kind (Item) = Obj.Stream_Object
                    and then Obj.Stream_Length (Item) = 3, "valid indirect Length");
         end;
      end;
   end Object_Stream_Errors;

   procedure Encryption_And_Statuses (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      declare
         W   : Writer.Writer;
         Doc : Documents.Document;
         R   : Status;
      begin
         W.Header;
         W.Object (1, "this is not ( a valid object");
         W.Object (2, Pages);
         W.Object (3, "<< /Filter /Standard /V 2 /R 3 >>");
         W.Classic_Xref ("<< /Size 4 /Root 1 0 R /Encrypt 3 0 R /ID [<00> <00>] >>");
         Documents.Open_Memory (Doc, W.Bytes, Limits.Default_Profile, R);
         --  The encryption dictionary is checked before object 1 is parsed: its
         --  malformation, not object 1's, is reported.
         Assert (R = Invalid_Document, "encryption not checked first: " & R'Image);
         Assert (Documents.Open_Diagnostics (Doc).Contains (Diag.Encryption_Malformed), "encryption diagnostic");
         Assert (not Documents.Open_Diagnostics (Doc).Contains (Diag.Object_Malformed), "object 1 parsed first");
         Assert (not Documents.Is_Open (Doc), "encrypted document left open");
      end;
      --  An xref stream with an unknown filter and a malformed table give
      --  distinct statuses.
      declare
         W1, W2 : Writer.Writer;
      begin
         Basic_File (W1, "1.5");
         W1.Stream_Xref (4, "/Root 1 0 R /Filter /NoSuchDecode");
         Assert (Open_Status (W1.Bytes) = Unsupported_Feature, "unknown filter status");
         Basic_File (W2);
         W2.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
         W2.Patch (" n" & Character'Val (13), " x" & Character'Val (13));
         Assert (Open_Status (W2.Bytes) = Invalid_Document, "malformed xref status");
      end;
      --  Malformed tables.
      declare
         W : Writer.Writer;
      begin
         Basic_File (W);
         W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
         W.Patch (" 00000 n", " 0000a n");
         Assert (Open_Status (W.Bytes) = Invalid_Document, "non-digit generation accepted");
      end;
      declare
         W : Writer.Writer;
      begin
         Basic_File (W);
         W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
         W.Patch ("0 4" & LF, "0 5" & LF);
         Assert (Open_Status (W.Bytes) = Invalid_Document, "subsection count beyond entries accepted");
      end;
      declare
         W : Writer.Writer;
      begin
         Basic_File (W, "1.5");
         W.Stream_Xref (4, "/Root 1 0 R");
         W.Patch ("/W [1 4 2]", "/W [1 9 2]");
         Assert (Open_Status (W.Bytes) = Invalid_Document, "field width 9 accepted");
      end;
      declare
         W : Writer.Writer;
      begin
         Basic_File (W, "1.5");
         W.Stream_Xref (4, "/Root 1 0 R");
         W.Patch ("/Type /XRef", "/Type /XRaf");
         Assert (Open_Status (W.Bytes) = Invalid_Document, "xref stream of the wrong type accepted");
      end;
      declare
         W : Writer.Writer;
      begin
         Basic_File (W, "1.5");
         W.Stream_Xref (4, "/Root 1 0 R");
         W.Patch ("/W [1 4 2]", "/W [1 4 1]");
         Assert (Open_Status (W.Bytes) = Invalid_Document, "row size mismatch accepted");
      end;
      declare
         W : Writer.Writer;
      begin
         Basic_File (W, "1.5");
         W.Stream_Xref (4, "/Root 1 0 R");
         W.Patch ("/Length", "/Lenxth");
         Assert (Open_Status (W.Bytes) /= Success, "xref stream without Length accepted");
      end;
   end Encryption_And_Statuses;

   procedure Linearized_Tail_And_Lifecycle (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      --  Linearized layout: first-page section first (newest), main section last.
      declare
         W          : Writer.Writer;
         First_Page : Natural;
         Doc        : Documents.Document;
         R          : Status;
      begin
         W.Header;
         W.Object (10, "<< /Linearized 1 /L 0 /O 1 /E 0 /N 1 /T 0 /H [0 0] >>");
         W.Object (1, Catalog);
         W.Classic_Xref ("<< /Size 11 /Root 1 0 R /Prev 0000000000 >>", With_Eof => False);
         First_Page := W.Last_Xref;
         W.Raw ("startxref" & LF & "0" & LF & "%%EOF" & LF);
         W.Object (2, Pages);
         W.Object (3, "42");
         W.Classic_Xref ("<< /Size 11 >>", With_Eof => False);
         W.Patch ("/Prev 0000000000", "/Prev " & Pad (W.Last_Xref));
         W.Trailer_Tail (First_Page);
         Documents.Open_Memory (Doc, W.Bytes, Limits.Default_Profile, R);
         Assert (R = Success, "linearized open: " & R'Image);
         Assert (Documents.Revision_Count (Doc) = 2, "linearized sections");
         Assert (Resolved_Integer (W.Bytes, 3) = 42, "object from main section");
      end;
      --  Tail tolerance.
      declare
         W : Writer.Writer;
      begin
         Basic_File (W);
         W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
         W.Raw ("  " & LF & Character'Val (0) & Character'Val (12) & Character'Val (9));
         Assert (Open_Status (W.Bytes) = Success, "whitespace after %%EOF rejected");
         W.Raw ("x");
         Assert (Open_Status (W.Bytes) = Invalid_Document, "garbage after %%EOF accepted");
         Assert (Open_Status (W.Bytes, Repair => True) = Success, "D28: garbage after %%EOF not repaired");
      end;
      declare
         W : Writer.Writer;
      begin
         Basic_File (W);
         W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
         W.Raw ([1 .. 1_100 => ' ']);
         Assert (Open_Status (W.Bytes) = Invalid_Document, "%%EOF outside the 1 KiB tail accepted");
      end;
      declare
         W : Writer.Writer;
      begin
         Basic_File (W);
         W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>", With_Eof => False);
         W.Raw ("%%EOF" & LF);
         Assert (Open_Status (W.Bytes) = Invalid_Document, "missing startxref accepted");
      end;
      declare
         W : Writer.Writer;
      begin
         Basic_File (W);
         W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>", With_Eof => False);
         W.Trailer_Tail (W.Last_Xref + 1);
         Assert (Open_Status (W.Bytes) = Invalid_Document, "startxref not at a section accepted");
      end;
      declare
         W : Writer.Writer;
      begin
         Basic_File (W);
         W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>", With_Eof => False);
         W.Trailer_Tail (999_999);
         Assert (Open_Status (W.Bytes) = Invalid_Document, "startxref beyond file accepted");
      end;
      --  Open failure leaves the document closed; reopen rules.
      declare
         Good, Bad : Writer.Writer;
         Doc       : Documents.Document;
         R         : Status;
      begin
         Basic_File (Good);
         Good.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
         Basic_File (Bad);
         Bad.Classic_Xref ("<< /Size 4 >>");
         Documents.Open_Memory (Doc, Bad.Bytes, Limits.Default_Profile, R, Repair => False);
         Assert (R = Invalid_Document and then not Documents.Is_Open (Doc), "failed open left open");
         Assert (Documents.Open_Diagnostics (Doc).Has_Error, "failed open has error diagnostics");
         Documents.Open_Memory (Doc, Good.Bytes, Limits.Default_Profile, R);
         Assert (R = Success and then Documents.Is_Open (Doc), "open after failed open");
         Documents.Open_Memory (Doc, Bad.Bytes, Limits.Default_Profile, R);
         Assert (R = Invalid_State and then Documents.Is_Open (Doc), "reopen of an open document");
         Assert (Resolved_Integer (Good.Bytes, 3) = 42, "document unchanged");
      end;
      --  Shared context: file input is read in chunks, not loaded whole.
      declare
         W    : Writer.Writer;
         Ctx  : Contexts.Context;
         Doc  : Documents.Document;
         R    : Status;
         Path : constant String := Artifact_Dir & "/p04_large.pdf";
         Big  : constant Natural := 3 * 1_048_576;
      begin
         Basic_File (W);
         W.Stream (4, "", [1 .. Big => 'x']);
         W.Classic_Xref ("<< /Size 5 /Root 1 0 R >>");
         Write_File (Path, W.Text);
         Contexts.Create (Ctx, Limits.Default_Profile, R);
         Documents.Open_File (Doc, Path, Ctx, R);
         Assert (R = Success, "file open: " & R'Image);
         Assert (Documents.Live_Bytes (Doc) < 65_536, "document holds" & Documents.Live_Bytes (Doc)'Image);
         Assert (Contexts.Peak_Bytes (Ctx) < 1_048_576, "peak" & Contexts.Peak_Bytes (Ctx)'Image);
         Documents.Close (Doc);
         Assert (Contexts.Live_Bytes (Ctx) = 0, "close released all bytes");
         Documents.Open_File (Doc, Path & ".missing", Ctx, R);
         Assert (R = IO_Error and then not Documents.Is_Open (Doc), "missing file");
         Contexts.Destroy (Ctx);
         Documents.Open_File (Doc, Path, Ctx, R);
         Assert (R = Invalid_Argument, "destroyed context accepted");
      end;
      --  Memory input is budgeted before the copy.
      declare
         W : Writer.Writer;
         P : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         Basic_File (W);
         W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
         P.Memory_Source_Bytes := 64;
         Assert (Open_Status (W.Bytes, P) = Resource_Limit_Exceeded, "memory source limit");
         P := Limits.Default_Profile;
         P.Object_Count := 2;
         Assert (Open_Status (W.Bytes, P) = Resource_Limit_Exceeded, "object count limit");
      end;
   end Linearized_Tail_And_Lifecycle;

   --  Reopening through a context, profiles that do not validate, the document's live-byte budget while it opens,
   --  and the standard font directory's checks.
   procedure Open_Edges (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      W   : Writer.Writer;
      Ctx : Contexts.Context;
      Doc : Documents.Document;
      R   : Status;
      P   : Limits.Limit_Profile := Limits.Default_Profile;
   begin
      Basic_File (W);
      W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
      --  The standard font directory needs an open document and an existing directory.
      Documents.Set_Standard_Font_Directory (Doc, Artifact_Dir, R);
      Assert (R = Invalid_State, "a font directory for a closed document");
      Contexts.Create (Ctx, Limits.Default_Profile, R);
      Documents.Open_Memory (Doc, W.Bytes, Ctx, R);
      Assert (R = Success, "open in a context: " & R'Image);
      Documents.Open_Memory (Doc, W.Bytes, Ctx, R);
      Assert (R = Invalid_State and then Documents.Is_Open (Doc), "reopen through a context");
      Documents.Set_Standard_Font_Directory (Doc, Artifact_Dir & "/no such directory", R);
      Assert (R = Invalid_Argument, "a missing font directory");
      Documents.Set_Standard_Font_Directory (Doc, Fixture_Dir & "/MANIFEST.md", R);
      Assert (R = Invalid_Argument, "a font directory that is a file");
      Documents.Set_Standard_Font_Directory (Doc, Artifact_Dir, R);
      Assert (R = Success, "an existing directory");
      Documents.Close (Doc);
      Contexts.Destroy (Ctx);
      --  A private profile that does not validate.
      P.Memory_Source_Bytes := P.Document_Live_Bytes + 1;
      Assert (Open_Status (W.Bytes, P) = Invalid_Argument, "an inconsistent profile");
      --  The document budget holds the source, then the index entries and the page list: too little fails the
      --  open with Limit_Exceeded, enough opens it.
      declare
         Paged   : Writer.Writer;
         Failed  : Natural := 0;
         Opened  : Natural := 0;
      begin
         Paged.Header;
         Paged.Object (1, Catalog);
         Paged.Object (2, "<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 /MediaBox [0 0 10 10] >>");
         for N in 3 .. 5 loop
            Paged.Object (N, "<< /Type /Page /Parent 2 0 R >>");
         end loop;
         Paged.Classic_Xref ("<< /Size 6 /Root 1 0 R >>");
         for Extra in 0 .. 2_000 loop
            P := Limits.Default_Profile;
            P.Document_Live_Bytes := Byte_Count (Paged.Bytes'Length) + Byte_Count (4 * Extra);
            P.Memory_Source_Bytes := Byte_Count (Paged.Bytes'Length);
            P.Cache_Bytes := Byte_Count (Paged.Bytes'Length);
            Documents.Open_Memory (Doc, Paged.Bytes, P, R, Repair => False);
            if R = Success then
               Opened := Opened + 1;
               Documents.Close (Doc);
            else
               Assert (R = Resource_Limit_Exceeded and then Opened = 0
                       and then Documents.Open_Diagnostics (Doc).Contains (Diag.Limit_Exceeded),
                       "budget" & Extra'Image & ": " & R'Image);
               Failed := Failed + 1;
            end if;
         end loop;
         Assert (Failed > 0 and then Opened > 0, "failed" & Failed'Image & ", opened" & Opened'Image);
      end;
      --  A catalog /Names that cannot be read fails the open.
      declare
         Broken : Writer.Writer;
      begin
         Broken.Header;
         Broken.Object (1, "<< /Type /Catalog /Pages 2 0 R /Names 3 0 R >>");
         Broken.Object (2, Pages);
         Broken.Object (3, "[1 0");
         Broken.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
         Assert (Open_Status (Broken.Bytes) = Invalid_Document, "unreadable /Names");
      end;
   end Open_Edges;

   procedure Frozen_Fixtures (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Pdflib.Testing.Fixtures;
   begin
      for Id in Healthy loop
         declare
            Path : constant String := Fixture_Dir & "/structure/" & File_Name (Id);
            Doc  : Documents.Document;
            R    : Status;
         begin
            Assert (To_String (Read_File (Path)) = Build (Id), "fixture drift: " & File_Name (Id));
            Documents.Open_File (Doc, Path, Limits.Default_Profile, R);
            Assert (R = Success, "frozen fixture " & File_Name (Id) & ": " & R'Image);
            Assert (Resolved_Integer (Read_File (Path), 3) = (if Id = Incremental then 43 else 42),
                    "object 3 of " & File_Name (Id));
         end;
      end loop;
   end Frozen_Fixtures;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Classic_And_Streams'Access,
                        "P04-01 classic, object and xref streams, W default type, Index, hybrid");
      Register_Routine (T, Revisions_And_Rejections'Access,
                        "P04-02 revisions, free shadowing, generation, offset, header, key and cycle errors");
      Register_Routine (T, Table_And_Stream_Errors'Access,
                        "P04-02 table and stream entries beyond limits, duplicates, XRefStm, Prev, patched streams");
      Register_Routine (T, Resolver_Edges'Access,
                        "P04-03 object 0, broken containers, uncached members, indirect Length type, cycle, depth");
      Register_Routine (T, Object_Stream_Errors'Access, "P04-03 object stream and indirect Length failures");
      Register_Routine (T, Encryption_And_Statuses'Access, "P04-04 encryption first, distinct statuses");
      Register_Routine (T, Linearized_Tail_And_Lifecycle'Access,
                        "P04-05 linearized, bounded tail and header, open lifecycle, chunked file");
      Register_Routine (T, Open_Edges'Access,
                        "P04-05 reopen in a context, invalid profile, live-byte budget while opening, font directory");
      Register_Routine (T, Frozen_Fixtures'Access, "P04-01 P04-05 frozen generated fixtures open from files");
   end Register_Tests;

end Pdflib.Testing.Test_Structure;
