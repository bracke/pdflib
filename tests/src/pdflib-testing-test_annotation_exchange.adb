with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with AUnit.Assertions;
with Pdflib.Annotation_Copies;
with Pdflib.Annotation_Exchange;
with Pdflib.Annotations;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Limits;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Annotation_Exchange is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Pdflib.Annotation_Copies.Markup_Kind;
   use type Byte;

   package AC renames Pdflib.Annotation_Copies;
   package Exchange renames Pdflib.Annotation_Exchange;
   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte);

   Received : Byte_Vectors.Vector;

   procedure Collect (Data : Byte_Array) is
   begin
      for B of Data loop
         Received.Append (B);
      end loop;
   end Collect;

   function Bytes_Of (Text : String) return Byte_Array is ([for C of Text => Character'Pos (C)]);

   function Received_Bytes return Byte_Array is ([for I in 1 .. Natural (Received.Length) => Received (I)]);

   function Received_Text return String is ([for B of Received_Bytes => Character'Val (B)]);

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D62 annotation exchange");
   end Name;

   --  Two pages 200 by 100; the second is turned a quarter, so it shows 100 wide and 200 tall.
   function Source return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /MediaBox [0 0 200 100] >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /Contents 5 0 R >>");
      W.Object (4, "<< /Type /Page /Parent 2 0 R /Rotate 90 /Contents 5 0 R >>");
      W.Stream (5, "", "0 0 10 10 re f");
      W.Classic_Xref ("<< /Size 6 /Root 1 0 R >>");
      return W.Bytes;
   end Source;

   procedure Open (Doc : in out Documents.Document) is
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Source, Limits.Default_Profile, Result, Repair => False);
      Assert (Result = Success, "opening gave " & Result'Image);
   end Open;

   function "+" (Text : String) return Unbounded_String renames To_Unbounded_String;

   function Stroke (Points : AC.Point_Vectors.Vector) return AC.Stroke_Vectors.Vector is
     (AC.Stroke_Vectors.To_Vector (Points, 1));

   Cafe : constant String := "Caf" & Character'Val (16#C3#) & Character'Val (16#A9#);

   --  One annotation of every kind, on both pages, in canonical page space.
   function Every_Kind return AC.Markup_Vectors.Vector is
   begin
      return
        [(Kind => AC.Highlight, Page => 1, Quads => [[(10.0, 10.0), (60.0, 10.0), (60.0, 20.0), (10.0, 20.0)]],
          Colour => (1.0, 1.0, 0.0), Contents => +"Mark & <it>", Name => +"h1", Modified => "20261230120000",
          others => <>),
         (Kind => AC.Note, Page => 2, Anchor => (30.0, 150.0), Colour => (1.0, 0.8, 0.0), Contents => +Cafe,
          others => <>),
         (Kind => AC.Ink, Page => 2, Strokes => Stroke ([(10.0, 10.0), (20.0, 30.0), (40.0, 35.0)]),
          Line_Width => 3.0, Marker => True, Colour => (0.0, 0.0, 1.0), others => <>),
         (Kind => AC.Square, Page => 1, Box => ((100.0, 20.0), (150.0, 60.0)), Line_Width => 2.0, others => <>),
         (Kind => AC.Circle, Page => 1, Box => ((20.0, 40.0), (60.0, 80.0)), Colour => (1.0, 0.0, 0.0),
          others => <>),
         (Kind => AC.Free_Text, Page => 1, Box => ((70.0, 60.0), (190.0, 90.0)), Contents => +"Free text",
          Font_Size => 14.0, Colour => (0.0, 0.5, 0.0), others => <>),
         (Kind => AC.Line, Page => 2, Anchor => (10.0, 10.0), Line_End => (80.0, 150.0), Arrow => True,
          Line_Width => 1.5, others => <>),
         (Kind => AC.Polygon, Page => 1, Strokes => Stroke ([(150.0, 10.0), (190.0, 10.0), (170.0, 40.0)]),
          others => <>),
         (Kind => AC.Stamp, Page => 2, Box => ((10.0, 160.0), (90.0, 190.0)), Contents => +"Approved",
          Stamp_Name => +"Approved", others => <>)];
   end Every_Kind;

   function Near (A, B : Long_Float) return Boolean is (abs (A - B) < 0.01);
   function Near (A, B : Geometry.Point) return Boolean is (Near (A.X, B.X) and then Near (A.Y, B.Y));
   function Near (A, B : Geometry.Rectangle) return Boolean is
     (Near (A.Lower_Left, B.Lower_Left) and then Near (A.Upper_Right, B.Upper_Right));

   --  Whether B is A read back: everything its kind uses, colours to a 255th.
   function Same (A, B : AC.Markup) return Boolean is
      function Close (X, Y : Long_Float) return Boolean is (abs (X - Y) <= 0.5 / 255.0);
      Common : constant Boolean :=
        A.Kind = B.Kind and then A.Page = B.Page and then A.Contents = B.Contents and then A.Name = B.Name
        and then A.Modified = B.Modified and then Close (A.Colour.Red, B.Colour.Red)
        and then Close (A.Colour.Green, B.Colour.Green) and then Close (A.Colour.Blue, B.Colour.Blue);
      function Same_Strokes return Boolean is
        (Natural (A.Strokes.Length) = Natural (B.Strokes.Length)
         and then (for all S in A.Strokes.First_Index .. A.Strokes.Last_Index =>
                     Natural (A.Strokes (S).Length) = Natural (B.Strokes (S).Length)
                     and then (for all P in A.Strokes (S).First_Index .. A.Strokes (S).Last_Index =>
                                 Near (A.Strokes (S) (P), B.Strokes (S) (P)))));
   begin
      if not Common then
         return False;
      end if;
      case A.Kind is
         when AC.Highlight =>
            return Natural (A.Quads.Length) = Natural (B.Quads.Length)
              and then (for all Q in A.Quads.First_Index .. A.Quads.Last_Index =>
                          (for all K in 1 .. 4 => Near (A.Quads (Q) (K), B.Quads (Q) (K))));
         when AC.Note => return Near (A.Anchor, B.Anchor);
         when AC.Ink => return Same_Strokes and then Near (A.Line_Width, B.Line_Width) and then A.Marker = B.Marker;
         when AC.Square | AC.Circle => return Near (A.Box, B.Box) and then Near (A.Line_Width, B.Line_Width);
         when AC.Free_Text => return Near (A.Box, B.Box) and then Near (A.Font_Size, B.Font_Size);
         when AC.Line =>
            return Near (A.Anchor, B.Anchor) and then Near (A.Line_End, B.Line_End) and then A.Arrow = B.Arrow
              and then Near (A.Line_Width, B.Line_Width);
         when AC.Polygon => return Same_Strokes and then Near (A.Line_Width, B.Line_Width);
         when AC.Stamp => return Near (A.Box, B.Box) and then A.Stamp_Name = B.Stamp_Name;
      end case;
   end Same;

   procedure Round_Trip (Kind : Exchange.Format) is
      Doc : Documents.Document;
      Given : constant AC.Markup_Vectors.Vector := Every_Kind;
      Back : AC.Markup_Vectors.Vector;
      Skipped : Natural;
      Result : Status;
   begin
      Open (Doc);
      Received.Clear;
      Exchange.Write (Doc, Given, Kind, "report " & Cafe & ".pdf", Collect'Access, Result);
      Assert (Result = Success, Kind'Image & " written: " & Result'Image);
      Exchange.Read (Doc, Received_Bytes, Back, Skipped, Result);
      Assert (Result = Success, Kind'Image & " read: " & Result'Image);
      Assert (Skipped = 0 and then Natural (Back.Length) = Natural (Given.Length),
              Kind'Image & " gave back" & Back.Length'Image & ", skipping" & Skipped'Image);
      for K in Given.First_Index .. Given.Last_Index loop
         Assert (Same (Given (K), Back (K)), Kind'Image & " " & Given (K).Kind'Image & " read back as written");
      end loop;
   end Round_Trip;

   --  Every kind is written to XFDF and read back as it was, on a turned page too.
   procedure Test_XFDF (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      function Has (Part : String) return Boolean is (Ada.Strings.Fixed.Index (Received_Text, Part) > 0);
   begin
      Round_Trip (Exchange.XFDF);
      Assert (Has ("<xfdf xmlns=""http://ns.adobe.com/xfdf/""") and then Has ("<f href=""report " & Cafe & ".pdf""/>"),
              "an XFDF root naming the document");
      Assert (Has ("<contents>Mark &amp; &lt;it&gt;</contents>"), "contents escaped");
      Assert (Has ("<highlight page=""0"" rect=""10,10,60,20"" color=""#FFFF00"" name=""h1"""
                   & " date=""D:20261230120000Z"" coords=""10,20,60,20,10,10,60,10"">"),
              "a highlight in default user space, its points from the upper left");
      --  Page 2 turned a quarter clockwise: the shown point (10, 10) is (190, 10) in default user space.
      Assert (Has ("start=""190,10"""), "a turned page's points in default user space");
   end Test_XFDF;

   --  Every kind is written to FDF and read back as it was.
   procedure Test_FDF (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      function Has (Part : String) return Boolean is (Ada.Strings.Fixed.Index (Received_Text, Part) > 0);
   begin
      Round_Trip (Exchange.FDF);
      Assert (Received_Text (1 .. 8) = "%FDF-1.2", "an FDF header");
      Assert (Has ("/Subtype/Highlight/Page 0/Rect[10 10 60 20]") and then Has ("/QuadPoints[10 20 60 20 10 10 60 10]"),
              "a highlight in default user space");
      Assert (Has ("/Contents<FEFF00430061006600E9>"), "text outside ASCII in UTF-16BE");
   end Test_FDF;

   --  An XFDF file as other readers write one: annotations of kinds pdflib does not write and those on pages
   --  the document lacks are skipped, pop-ups and rich text ignored, references decoded and arrows at the start
   --  turned to the end.
   procedure Test_Foreign_XFDF (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc : Documents.Document;
      Back : AC.Markup_Vectors.Vector;
      Skipped : Natural;
      Result : Status;
      LF : constant Character := ASCII.LF;
      File : constant String :=
        Character'Val (16#EF#) & Character'Val (16#BB#) & Character'Val (16#BF#)
        & "<?xml version=""1.0"" encoding=""UTF-8"" ?>" & LF & "<!-- exported -->" & LF
        & "<xfdf xmlns=""http://ns.adobe.com/xfdf/"" xml:space=""preserve""><annots>" & LF
        & "<text color=""#FFFF00"" creationdate=""D:20250101"" flags=""print"" date=""D:20250102030405+01'00'"""
        & " name=""n1"" icon=""Comment"" page=""0"" rect=""40,40,60,60"" subject=""Note"" title=""someone"">"
        & "<contents-richtext><body><p>rich</p></body></contents-richtext>"
        & "<contents>a &amp; b &#233; &#x263A;</contents><popup page=""0"" rect=""1,1,2,2""/></text>" & LF
        & "<caret page=""0"" rect=""1,1,5,5""/>" & LF
        & "<square page=""7"" rect=""1,1,50,50""/>" & LF
        & "<line page=""0"" rect=""0,0,100,100"" start=""10,10"" end=""90,50"" head=""OpenArrow"" tail=""None""/>"
        & LF & "<stamp page=""1"" rect=""10,10,80,40"" icon=""NotApproved""/>" & LF
        & "</annots></xfdf>";
   begin
      Open (Doc);
      Exchange.Read (Doc, Bytes_Of (File), Back, Skipped, Result);
      Assert (Result = Success, "read: " & Result'Image);
      Assert (Skipped = 2 and then Natural (Back.Length) = 3, "three taken, two skipped:" & Back.Length'Image
              & Skipped'Image);
      Assert (Back (1).Kind = AC.Note and then To_String (Back (1).Contents) = "a & b " & Character'Val (16#C3#)
              & Character'Val (16#A9#) & " " & Character'Val (16#E2#) & Character'Val (16#98#) & Character'Val (16#BA#),
              "the note's contents decoded");
      Assert (Back (1).Modified = "20250102030405" and then To_String (Back (1).Name) = "n1"
              and then Near (Back (1).Anchor, (50.0, 50.0)), "the note's time, name and place");
      Assert (Back (2).Kind = AC.Line and then Back (2).Arrow and then Near (Back (2).Anchor, (90.0, 50.0))
              and then Near (Back (2).Line_End, (10.0, 10.0)), "an arrow at the start turned to the end");
      Assert (Back (3).Kind = AC.Stamp and then To_String (Back (3).Stamp_Name) = "NotApproved"
              and then To_String (Back (3).Contents) = "Not Approved", "a stamp's text from its name");
   end Test_Foreign_XFDF;

   --  An FDF file as other readers write one: objects in any order, annotations given by reference, an
   --  appearance stream, colours in grey and CMYK.
   procedure Test_Foreign_FDF (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc : Documents.Document;
      Back : AC.Markup_Vectors.Vector;
      Skipped : Natural;
      Result : Status;
      LF : constant Character := ASCII.LF;
      File : constant String :=
        "%FDF-1.2" & LF & "%" & Character'Val (16#E2#) & Character'Val (16#E3#) & LF
        & "3 0 obj" & LF & "<</Type/Annot/Subtype/Square/Page 0/Rect[20 20 80 60]/C[0.5]/BS<</W 4>>"
        & "/AP<</N 5 0 R>>/Contents(Box \(one\))>>" & LF & "endobj" & LF
        & "5 0 obj" & LF & "<</Type/XObject/Subtype/Form/BBox[0 0 60 40]/Length 25>>" & LF & "stream" & LF
        & "0 0 60 40 re S endstream!" & LF & "endstream" & LF & "endobj" & LF
        & "1 0 obj" & LF & "<</FDF<</F(other.pdf)/Annots[3 0 R 4 0 R 6 0 R]>>>>" & LF & "endobj" & LF
        & "4 0 obj" & LF & "<</Type/Annot/Subtype/Ink/Page 1/Rect[0 0 50 50]/C[0 0 0 1]"
        & "/InkList[[5 5 10 10 20 5]]/BS<</W 40>>/CA 0.4>>" & LF & "endobj" & LF
        & "6 0 obj" & LF & "<</Type/Annot/Subtype/Widget/Page 0/Rect[0 0 5 5]>>" & LF & "endobj" & LF
        & "trailer" & LF & "<</Root 1 0 R>>" & LF & "%%EOF" & LF;
   begin
      Open (Doc);
      Exchange.Read (Doc, Bytes_Of (File), Back, Skipped, Result);
      Assert (Result = Success, "read: " & Result'Image);
      Assert (Skipped = 1 and then Natural (Back.Length) = 2, "two taken, one skipped:" & Back.Length'Image
              & Skipped'Image);
      Assert (Back (1).Kind = AC.Square and then Near (Back (1).Box, ((20.0, 20.0), (80.0, 60.0)))
              and then Near (Back (1).Line_Width, 4.0) and then Near (Back (1).Colour.Red, 0.5)
              and then To_String (Back (1).Contents) = "Box (one)", "the square, grey");
      Assert (Back (2).Kind = AC.Ink and then Back (2).Page = 2 and then Back (2).Marker
              and then Near (Back (2).Line_Width, 12.0) and then Near (Back (2).Colour.Red, 0.0)
              and then Natural (Back (2).Strokes (1).Length) = 3, "the ink, black from CMYK, its width brought in");
   end Test_Foreign_FDF;

   --  What cannot be read is refused, and what cannot be written too.
   procedure Test_Refusals (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc, Closed : Documents.Document;
      Back : AC.Markup_Vectors.Vector;
      Skipped : Natural;
      Result : Status;
      procedure Expect (File : String; Wanted : Status; What : String) is
      begin
         Exchange.Read (Doc, Bytes_Of (File), Back, Skipped, Result);
         Assert (Result = Wanted and then Back.Is_Empty, What & " gave " & Result'Image);
      end Expect;
   begin
      Open (Doc);
      Expect ("%PDF-1.7", Invalid_Document, "a PDF");
      Expect ("<xfdf><annots>", Invalid_Document, "unclosed XML");
      Expect ("<other/>", Invalid_Document, "another root");
      Expect ("<xfdf><annots><text page=""0"" rect=""0,0,1,1""><contents>&nbsp;</contents></text></annots></xfdf>",
              Invalid_Document, "an entity XML does not define");
      Expect ("<!DOCTYPE xfdf [<!ENTITY x ""y"">]><xfdf/>", Invalid_Document, "a document type with entities");
      Expect ("<?xml version=""1.0"" encoding=""ISO-8859-1""?><xfdf/>", Unsupported_Feature, "Latin-1 XML");
      Expect (Character'Val (16#FF#) & Character'Val (16#FE#) & "<", Unsupported_Feature, "UTF-16 XML");
      Expect ("<xfdf>" & Character'Val (16#C3#) & "</xfdf>", Invalid_Document, "broken UTF-8");
      Expect ("%FDF-1.2" & ASCII.LF & "trailer <</Root 1 0 R>>", Invalid_Document, "an FDF without its dictionary");
      Expect ("<xfdf xmlns=""http://ns.adobe.com/xfdf/""/>", Success, "an empty XFDF");
      Exchange.Read (Closed, Bytes_Of ("<xfdf/>"), Back, Skipped, Result);
      Assert (Result = Invalid_State, "a closed document");
      Received.Clear;
      Exchange.Write (Doc, [(Kind => AC.Note, Page => 3, others => <>)], Exchange.XFDF, "", Collect'Access, Result);
      Assert (Result = Invalid_Argument and then Received.Is_Empty, "a page the document lacks");
      Exchange.Write (Doc, [(Kind => AC.Note, Page => 1, others => <>)], Exchange.FDF,
                      [1 => Character'Val (16#FF#)], Collect'Access, Result);
      Assert (Result = Invalid_Argument, "a file name that is not UTF-8");
   end Test_Refusals;

   --  Comments read from a file are written into a copy of the document like any others.
   procedure Test_Into_Copy (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc, Copy : Documents.Document;
      Back : AC.Markup_Vectors.Vector;
      Skipped : Natural;
      Result : Status;
      Copied : Byte_Vectors.Vector;
      List : Annotations.Annotation_List;
      Messages : Diagnostics.Diagnostic_List;
   begin
      Open (Doc);
      Received.Clear;
      Exchange.Write (Doc, Every_Kind, Exchange.XFDF, "", Collect'Access, Result);
      Exchange.Read (Doc, Received_Bytes, Back, Skipped, Result);
      Assert (Result = Success, "read: " & Result'Image);
      Received.Clear;
      AC.Write (Doc, Back, Collect'Access, Result);
      Assert (Result = Success, "written into a copy: " & Result'Image);
      Copied := Received;
      Documents.Open_Memory (Copy, [for I in 1 .. Natural (Copied.Length) => Copied (I)], Limits.Default_Profile,
                             Result, Repair => False);
      Assert (Result = Success, "the copy opens: " & Result'Image);
      Annotations.Get_Annotations (Copy, 1, List, Messages, Result);
      Assert (Result = Success and then List.Length = 5, "page 1's five annotations:" & List.Length'Image);
      Annotations.Get_Annotations (Copy, 2, List, Messages, Result);
      Assert (Result = Success and then List.Length = 4, "page 2's four annotations:" & List.Length'Image);
   end Test_Into_Copy;

   --  Whether B is A as a copy's annotation reads back: what Same compares, less name and time.
   function Alike (A, B : AC.Markup) return Boolean is
      C : AC.Markup := B;
   begin
      C.Name := A.Name;
      C.Modified := A.Modified;
      return Same (A, C);
   end Alike;

   --  A document's own annotations read as markups, as Write writes them, with a tab's edits applied.
   procedure Test_Own (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use type AC.Colour;
      use type AC.Markup_Vectors.Vector;
      Doc, Copy, Closed : Documents.Document;
      Given : constant AC.Markup_Vectors.Vector := Every_Kind;
      Own : AC.Markup_Vectors.Vector;
      Edits : AC.Edit_Vectors.Vector;
      Skipped : Natural;
      Result : Status;
      --  Given's annotations on Page, in order.
      function On (Page : Positive) return AC.Markup_Vectors.Vector is
        ([for M of Given when M.Page = Page => M]);
   begin
      Open (Doc);
      Received.Clear;
      AC.Write (Doc, Given, Collect'Access, Result);
      Assert (Result = Success, "the copy written: " & Result'Image);
      Documents.Open_Memory (Copy, Received_Bytes, Limits.Default_Profile, Result, Repair => False);
      Assert (Result = Success, "the copy opens: " & Result'Image);
      Exchange.Document_Markups (Copy, Edits, Own, Skipped, Result);
      Assert (Result = Success and then Skipped = 0 and then Natural (Own.Length) = Natural (Given.Length),
              "every annotation read:" & Own.Length'Image & Skipped'Image & " " & Result'Image);
      declare
         Wanted : constant AC.Markup_Vectors.Vector := On (1) & On (2);
      begin
         for K in Wanted.First_Index .. Wanted.Last_Index loop
            Assert (Alike (Wanted (K), Own (K)), Wanted (K).Kind'Image & " read back as written");
         end loop;
      end;
      --  On page 1: the highlight, the square, the circle, the free text and the polygon.
      Edits.Append (AC.Annotation_Edit'(Page => 1, Position => 1, Action => AC.Remove, others => <>));
      Edits.Append (AC.Annotation_Edit'(Page => 1, Position => 2, Action => AC.Keep_Contents, Recolour => True,
                     Colour => (0.0, 0.0, 1.0), others => <>));
      Edits.Append (AC.Annotation_Edit'(Page => 1, Position => 3, Action => AC.Keep_Contents, Reframe => True,
                     Frame => ((0.0, 0.0), (10.0, 20.0)), others => <>));
      Edits.Append (AC.Annotation_Edit'(Page => 1, Position => 4, Action => AC.Replace_Contents,
                     Contents => To_Unbounded_String ("changed"), others => <>));
      Exchange.Document_Markups (Copy, Edits, Own, Skipped, Result);
      Assert (Result = Success and then Natural (Own.Length) = Natural (Given.Length) - 1, "the highlight removed");
      Assert (Own (1).Kind = AC.Square and then Own (1).Colour = (0.0, 0.0, 1.0), "the square recoloured");
      Assert (Own (2).Kind = AC.Circle and then Near (Own (2).Box, ((0.0, 0.0), (10.0, 20.0))), "the circle moved");
      Assert (Own (3).Kind = AC.Free_Text and then To_String (Own (3).Contents) = "changed", "the text replaced");
      Edits.Append (AC.Annotation_Edit'(Page => 3, Position => 1, others => <>));
      Exchange.Document_Markups (Copy, Edits, Own, Skipped, Result);
      Assert (Result = Invalid_Argument and then Own.Is_Empty, "an edit past the pages");
      Exchange.Document_Markups (Closed, AC.Edit_Vectors.Empty_Vector, Own, Skipped, Result);
      Assert (Result = Invalid_State, "a closed document");
      Exchange.Document_Markups (Doc, AC.Edit_Vectors.Empty_Vector, Own, Skipped, Result);
      Assert (Result = Success and then Own.Is_Empty and then Skipped = 0, "a document without annotations");
   end Test_Own;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_XFDF'Access, "D62-01 every kind to XFDF and back");
      Register_Routine (T, Test_FDF'Access, "D62-02 every kind to FDF and back");
      Register_Routine (T, Test_Foreign_XFDF'Access, "D62-03 an XFDF file other readers write");
      Register_Routine (T, Test_Foreign_FDF'Access, "D62-04 an FDF file other readers write");
      Register_Routine (T, Test_Refusals'Access, "D62-05 what cannot be read or written is refused");
      Register_Routine (T, Test_Into_Copy'Access, "D62-06 comments read are written into a copy");
      Register_Routine (T, Test_Own'Access, "D63-01 a document's own annotations as markups");
   end Register_Tests;

end Pdflib.Testing.Test_Annotation_Exchange;
