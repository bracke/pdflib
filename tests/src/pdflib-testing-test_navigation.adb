with Ada.Strings.Unbounded;
with Ada.Strings.Wide_Wide_Unbounded;
with AUnit.Assertions;
with Interfaces;
with Pdflib.Cancellation;
with Pdflib.Geometry;
with Pdflib.Annotations;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Forms;
with Pdflib.Limits;
with Pdflib.Navigation;
with Pdflib.Rendering;
with Pdflib.Testing.Font_Files;
with Pdflib.Testing.Writer;
with Pdflib.Text;

package body Pdflib.Testing.Test_Navigation is
   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Ada.Strings.Wide_Wide_Unbounded;
   use type Interfaces.Unsigned_8;
   use type Pdflib.Navigation.Target_Kind;
   use type Pdflib.Navigation.Fit_Mode;
   use type Pdflib.Annotations.Annotation_Kind;
   use type Pdflib.Forms.Field_Kind;
   use type Pdflib.Forms.Value_Kind;

   package DL renames Pdflib.Display_Lists;
   package R renames Pdflib.Rendering;
   package Nav renames Pdflib.Navigation;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P12 navigation, annotations, forms and optional content");
   end Name;

   ------------------------------------------------------------------
   --  Helpers

   --  Object N of a document (numbered from 1); an empty Dict is not written.
   type Item is record
      Dict   : Unbounded_String;
      Data   : Unbounded_String;
      Stream : Boolean := False;
   end record;

   type Item_List is array (Positive range <>) of Item;

   function O (Dict : String) return Item is ((To_Unbounded_String (Dict), Null_Unbounded_String, False));

   function S (Dict, Data : String) return Item is ((To_Unbounded_String (Dict), To_Unbounded_String (Data), True));

   Missing : constant Item := (Null_Unbounded_String, Null_Unbounded_String, False);

   function File (Objects : Item_List) return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      for K in Objects'Range loop
         if Objects (K).Stream then
            W.Stream (K, To_String (Objects (K).Dict), To_String (Objects (K).Data));
         elsif Length (Objects (K).Dict) > 0 then
            W.Object (K, To_String (Objects (K).Dict));
         end if;
      end loop;
      W.Classic_Xref ("<< /Size" & Natural'Image (Objects'Length + 1) & " /Root 1 0 R >>");
      return W.Bytes;
   end File;

   procedure Open (Data : Byte_Array; Doc : in out Documents.Document) is
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
      Assert (Result = Success, "open: " & Result'Image & " "
              & Documents.Open_Diagnostics (Doc).Primary_Failure.Id'Image);
   end Open;

   function Text (Value : Unbounded_Wide_Wide_String) return Wide_Wide_String renames To_Wide_Wide_String;

   function Near (A, B : Long_Float) return Boolean is (abs (A - B) < 1.0E-9);

   procedure Build
     (Data     : Byte_Array;
      List     : in out DL.Display_List;
      Messages : in out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Page     : Positive := 1;
      Mode     : DL.Build_Mode := DL.Strict;
      Intent   : DL.Render_Intent := DL.View)
   is
      Doc : Documents.Document;
   begin
      Open (Data, Doc);
      DL.Build (List, Doc, Page, Messages, Result, Mode, Intent => Intent);
   end Build;

   procedure Draw
     (Data   : Byte_Array;
      Target : in out R.Surface;
      Label  : String;
      Page   : Positive := 1;
      Intent : DL.Render_Intent := DL.View)
   is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Data, List, Messages, Result, Page, Intent => Intent);
      Assert (Result = Success, Label & " build: " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
      R.Render (List, 72.0, Target, Messages, Result);
      Assert (Result = Success, Label & " render: " & Result'Image);
   end Draw;

   procedure Expect_Build
     (Data     : Byte_Array;
      Expected : Status;
      Id       : Diagnostics.Code;
      Label    : String;
      Mode     : DL.Build_Mode := DL.Strict;
      Page     : Positive := 1)
   is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Data, List, Messages, Result, Page, Mode);
      Assert (Result = Expected, Label & ": " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
      Assert (Messages.Contains (Id), Label & ": diagnostic " & Id'Image);
   end Expect_Build;

   --  Colour of a pixel as "rgb" letters: w white, r red, g green, b blue, k black.
   function Colour_At (Target : R.Surface; X, Y : Natural) return Character is
      P : constant R.Pixel_Value := R.Pixel (Target, X, Y);
   begin
      if P.R = 255 and then P.G = 255 and then P.B = 255 then
         return 'w';
      elsif P.R = 255 and then P.G = 0 and then P.B = 0 then
         return 'r';
      elsif P.R = 0 and then P.G = 255 and then P.B = 0 then
         return 'g';
      elsif P.R = 0 and then P.G = 0 and then P.B = 255 then
         return 'b';
      elsif P.R = 0 and then P.G = 0 and then P.B = 0 then
         return 'k';
      end if;
      return '?';
   end Colour_At;

   --  Pixel at canonical point (X, Y) of a page of height H at 72 dpi.
   function At_Point (Target : R.Surface; X, Y : Natural; H : Positive := 100) return Character is
     (Colour_At (Target, X, H - 1 - Y));

   ------------------------------------------------------------------
   --  P12-01 destinations, labels, outlines, links

   procedure Navigation_Values (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data : constant Byte_Array := File
        ([1 => O ("<< /Type /Catalog /Pages 2 0 R /Outlines 6 0 R /Dests << /Chap1 [3 0 R /XYZ 10 20 2] >>"
                  & " /Names << /Dests 13 0 R >> /PageLabels << /Nums [0 << /S /r >> 1 << /S /D /P (A-) /St 5 >>"
                  & " 2 << /S /A /St 28 >>] >> >>"),
          2 => O ("<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 /MediaBox [0 0 200 100] >>"),
          3 => O ("<< /Type /Page /Parent 2 0 R >>"),
          4 => O ("<< /Type /Page /Parent 2 0 R /Rotate 90 /Annots [16 0 R 17 0 R 18 0 R] >>"),
          5 => O ("<< /Type /Page /Parent 2 0 R >>"),
          --  Outline: A (Fit, page 1) > [A1 (GoTo alpha), A2 (Next loops to A1)], B (URI), missing 99.
          6 => O ("<< /Type /Outlines /First 7 0 R /Last 8 0 R /Count 3 >>"),
          7 => O ("<< /Title (A) /Parent 6 0 R /Next 8 0 R /First 9 0 R /Last 10 0 R /Count 2 /Dest [3 0 R /Fit] >>"),
          8 => O ("<< /Title <FEFF00420021> /Parent 6 0 R /Prev 7 0 R /Next 11 0 R /F 3 /Count -1"
                  & " /A << /S /URI /URI (https://example.invalid/x) >> >>"),
          9 => O ("<< /Title (A1) /Parent 7 0 R /Next 10 0 R /A << /S /GoTo /D (alpha) >> >>"),
          10 => O ("<< /Title (A2) /Parent 7 0 R /Prev 9 0 R /Next 9 0 R /A << /S /JavaScript /JS (x) >> >>"),
          11 => O ("<< /Title (C) /Parent 6 0 R /Prev 8 0 R /Next 12 0 R /Dest /Chap1 >>"),
          12 => Missing,
          --  Name tree: a root with two kids; the second has wrong Limits.
          13 => O ("<< /Kids [14 0 R 15 0 R] >>"),
          14 => O ("<< /Limits [(alpha) (beta)] /Names [(alpha) [4 0 R /FitR 10 10 50 40]"
                   & " (beta) << /D [5 0 R /FitH 30] >>] >>"),
          15 => O ("<< /Limits [(a) (b)] /Names [(zeta) [3 0 R /FitBV null] (bad) [99 0 R /Fit]"
                   & " (badmode) [3 0 R /Zoom]] >>"),
          --  Links on the rotated page.
          16 => O ("<< /Type /Annot /Subtype /Link /Rect [10 10 50 30] /QuadPoints [10 10 50 10 50 30 10 30]"
                   & " /Dest [5 0 R /XYZ null 80 0] >>"),
          17 => O ("<< /Type /Annot /Subtype /Link /Rect [60 10 90 30] /QuadPoints [1 2 3]"
                   & " /A << /S /URI /URI <68747470733A2F2F01> >> >>"),
          18 => O ("<< /Type /Annot /Subtype /Square /Rect [0 0 1 1] >>")]);
      Doc      : Documents.Document;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      Target   : Nav.Destination;

      function Bytes (Text : String) return Byte_Array is
        ([for C of Text => Byte (Character'Pos (C))]);
   begin
      Open (Data, Doc);
      --  Named destinations: legacy /Dests by name, then the name tree.
      Nav.Find_Destination (Doc, Bytes ("Chap1"), Target, Messages, Result);
      Assert (Result = Success and then Target.Valid and then Target.Page = 1 and then Target.Mode = Nav.XYZ,
              "Chap1 via /Dests");
      Assert (Target.Left.Present and then Near (Target.Left.Value, 10.0) and then Near (Target.Zoom.Value, 2.0)
              and then Target.Has_Point and then Near (Target.Point.Y, 20.0), "XYZ values");
      Nav.Find_Destination (Doc, Bytes ("alpha"), Target, Messages, Result);
      Assert (Target.Valid and then Target.Page = 2 and then Target.Mode = Nav.Fit_R and then Target.Has_Box,
              "alpha FitR on page 2");
      --  Page 2 is rotated 90: (x, y) -> (y, 200 - x).
      Assert (Near (Target.Box.Lower_Left.X, 10.0) and then Near (Target.Box.Lower_Left.Y, 150.0)
              and then Near (Target.Box.Upper_Right.X, 40.0) and then Near (Target.Box.Upper_Right.Y, 190.0),
              "FitR in canonical space of a rotated page");
      Nav.Find_Destination (Doc, Bytes ("beta"), Target, Messages, Result);
      Assert (Target.Valid and then Target.Page = 3 and then Target.Mode = Nav.Fit_H
              and then Near (Target.Top.Value, 30.0), "dictionary value with /D");
      Nav.Find_Destination (Doc, Bytes ("zeta"), Target, Messages, Result);
      Assert (Target.Valid and then Target.Mode = Nav.Fit_BV and then not Target.Left.Present,
              "a kid with wrong Limits is still searched; null operand");
      Nav.Find_Destination (Doc, Bytes ("bad"), Target, Messages, Result);
      Assert (Result = Success and then not Target.Valid and then Messages.Contains (Diagnostics.Destination_Invalid),
              "missing page");
      Nav.Find_Destination (Doc, Bytes ("badmode"), Target, Messages, Result);
      Assert (not Target.Valid, "unknown fit mode");
      Nav.Find_Destination (Doc, Bytes ("nothing"), Target, Messages, Result);
      Assert (Result = Success and then not Target.Valid, "absent name");

      --  Page labels from the number tree.
      declare
         Label     : Unbounded_Wide_Wide_String;
         Has_Label : Boolean;
      begin
         Nav.Get_Page_Label (Doc, 1, Label, Has_Label, Messages, Result);
         Assert (Has_Label and then Text (Label) = "i", "lower roman");
         Nav.Get_Page_Label (Doc, 2, Label, Has_Label, Messages, Result);
         Assert (Text (Label) = "A-5", "prefix and start");
         Nav.Get_Page_Label (Doc, 3, Label, Has_Label, Messages, Result);
         Assert (Text (Label) = "BB", "letters past Z repeat the letter");
         Nav.Get_Page_Label (Doc, 4, Label, Has_Label, Messages, Result);
         Assert (Result = Invalid_Argument, "page out of range");
      end;

      --  Outline.
      declare
         Items : Nav.Outline_List;
      begin
         Nav.Get_Outline (Doc, Items, Messages, Result);
         Assert (Result = Success and then Items.Length = 5, "outline items:" & Items.Length'Image);
         Assert (Text (Items.Element (1).Title.Text) = "A" and then Items.Element (1).Level = 1
                 and then Items.Element (1).Children = 2 and then Items.Element (1).Open, "A");
         Assert (Items.Element (1).Target.Destination.Page = 1
                 and then Items.Element (1).Target.Destination.Mode = Nav.Fit, "A target");
         Assert (Text (Items.Element (2).Title.Text) = "A1" and then Items.Element (2).Level = 2
                 and then Items.Element (2).Target.Destination.Page = 2, "A1 named GoTo");
         Assert (Items.Element (3).Target.Kind = Nav.Ignored_Action
                 and then To_String (Items.Element (3).Target.Action) = "JavaScript", "A2 JavaScript ignored");
         Assert (Text (Items.Element (4).Title.Text) = "B!" and then not Items.Element (4).Open
                 and then Items.Element (4).Bold and then Items.Element (4).Italic, "B (UTF-16, closed, style)");
         Assert (Items.Element (4).Target.Kind = Nav.External_URI
                 and then To_String (Items.Element (4).Target.URI) = "https://example.invalid/x", "inert URI");
         Assert (Items.Element (5).Target.Destination.Page = 1 and then Items.Element (5).Target.Destination.Named,
                 "C by name");
         Assert (Messages.Contains (Diagnostics.Object_Cycle), "Next cycle reported");
         Assert (Messages.Contains (Diagnostics.Object_Missing), "missing item reported");
         Assert (Messages.Flags (Diagnostics.Active_Content_Ignored), "JavaScript flagged");
      end;

      --  Links on the rotated page.
      declare
         Links : Nav.Link_List;
      begin
         Nav.Get_Links (Doc, 2, Links, Messages, Result);
         Assert (Result = Success and then Links.Length = 2, "two links");
         declare
            L : constant Nav.Link := Links.Element (1);
            Q : constant Nav.Quad := Links.Element_Quad (1, 1);
         begin
            Assert (L.Annotation = 1 and then Near (L.Rect.Lower_Left.X, 10.0)
                    and then Near (L.Rect.Lower_Left.Y, 150.0) and then Near (L.Rect.Upper_Right.X, 30.0)
                    and then Near (L.Rect.Upper_Right.Y, 190.0), "rect in canonical space");
            Assert (L.Quad_Count = 1 and then Near (Q (1).X, 10.0) and then Near (Q (1).Y, 190.0)
                    and then Near (Q (3).X, 30.0) and then Near (Q (3).Y, 150.0), "quad in canonical space");
            Assert (L.Target.Destination.Page = 3 and then not L.Target.Destination.Left.Present
                    and then not L.Target.Destination.Has_Point, "XYZ with null left");
         end;
         Assert (Links.Element (2).Quad_Count = 0 and then Messages.Contains (Diagnostics.Object_Malformed),
                 "malformed QuadPoints ignored");
         Assert (Links.Element (2).Target.Kind = Nav.External_URI and then not Links.Element (2).Target.URI_Is_ASCII,
                 "non-ASCII URI bytes kept inert and flagged");
      end;
   end Navigation_Values;

   --  Unusual and malformed destinations, labels, outlines and links (object 12 cannot be parsed).
   procedure Navigation_Edges (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      type Name_List is array (Positive range <>) of Unbounded_String;
      Broken : constant Item := O ("[1 0");
      Page   : constant String := "<< /Type /Page /Parent 2 0 R >>";
      Data   : constant Byte_Array := File
        ([1 => O ("<< /Type /Catalog /Pages 2 0 R /Outlines 9 0 R /Dests 5 0 R /OpenAction [3 0 R /Fit] /AF [10 0 R]"
                  & " /PageLabels << /Nums [0 6 0 R 1 << /S /R /St 2147483647 >> 2 << /S /A /St 2147483647 >>"
                  & " 3 << /S /X /P 5 /St (x) >> 4 << /P (pre) >>] >> >>"),
          2 => O ("<< /Type /Pages /Kids [3 0 R 4 0 R 7 0 R 8 0 R 11 0 R] /Count 5 /MediaBox [0 0 200 100] >>"),
          3 => O ("<< /Type /Page /Parent 2 0 R /Annots [13 0 R 14 0 R 15 0 R 16 0 R 17 0 R 18 0 R 19 0 R 20 0 R"
                  & " 21 0 R] >>"),
          4 => O ("<< /Type /Page /Parent 2 0 R /Annots 5 >>"),
          5 => O ("<< /FV [3 0 R /FitV 10] /FB [3 0 R /FitB] /FBH [3 0 R /FitBH 20] /Short [3 0 R] /Num [0 /Fit]"
                  & " /Extra [3 0 R /Fit 1] /Huge [3 0 R /FitH 1000000000000] /Str [3 0 R /FitH (x)]"
                  & " /NegZoom [3 0 R /XYZ 0 0 -1] /PartR [3 0 R /FitR 1 2 3] /NA 5 /DB << /D 12 0 R >> /B 12 0 R"
                  & " /BadMode [3 0 R 12 0 R] /BadArg [3 0 R /XYZ 12 0 R] >>"),
          6 => O ("5"),
          7 => O (Page),
          8 => O (Page),
          9 => O ("<< /First 22 0 R >>"),
          10 => O ("<< /Type /Filespec /F (a.txt) >>"),
          11 => O (Page),
          12 => Broken,
          13 => O ("<< /Subtype /Link /Rect [0 0 (x) 1] >>"),
          14 => O ("<< /Subtype /Link /Rect [0 0 1] >>"),
          15 => O ("<< /Subtype /Link /Rect [0 0 10 10] /QuadPoints [0 0 1 0 1 1 0 (x)] >>"),
          16 => O ("<< /Subtype /Link /Rect [0 0 10 10] /Dest << /D [3 0 R /Fit] >> >>"),
          17 => O ("<< /Subtype /Link /Rect [0 0 10 10] /Dest 5 >>"),
          18 => O ("<< /Subtype /Link /Rect [0 0 10 10] /A 5 >>"),
          19 => O ("<< /Subtype /Link /Rect [0 0 10 10] /A << /S (GoTo) >> >>"),
          20 => O ("<< /Subtype /Link /Rect [0 0 10 10] /A << /S /URI /URI 5 >> >>"),
          21 => O ("<< /Subtype /Link /Rect [0 0 10 10] /A << /S /GoTo /D << /D [7 0 R /Fit] >> >> >>"),
          22 => O ("<< /Title <FEFFD800> /Next 5 >>")]);
      Doc      : Documents.Document;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      Target   : Nav.Destination;

      function Bytes (Text : String) return Byte_Array is ([for C of Text => Byte (Character'Pos (C))]);

      procedure Find (Name : String) is
      begin
         Nav.Find_Destination (Doc, Bytes (Name), Target, Messages, Result);
      end Find;

      procedure Refused (Name : String) is
      begin
         Find (Name);
         Assert (Result = Success and then not Target.Valid
                 and then Messages.Contains (Diagnostics.Destination_Invalid),
                 Name & " is refused with a warning");
      end Refused;

      procedure Unreadable (Name : String) is
      begin
         Find (Name);
         Assert (Result = Invalid_Document and then not Target.Valid, Name & " cannot be read: " & Result'Image);
      end Unreadable;

      --  A one-page document with Catalog_Extra in the catalog, Page_Extra in the page and object 12 broken.
      function Small (Catalog_Extra : String; Page_Extra : String := "") return Byte_Array is
        (File ([1 => O ("<< /Type /Catalog /Pages 2 0 R " & Catalog_Extra & " >>"),
                2 => O ("<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 100] >>"),
                3 => O ("<< /Type /Page /Parent 2 0 R " & Page_Extra & " >>"),
                4 .. 11 => Missing,
                12 => Broken]));
   begin
      Open (Data, Doc);
      --  Fit modes and the operands they take.
      Find ("FV");
      Assert (Target.Valid and then Target.Mode = Nav.Fit_V and then Near (Target.Left.Value, 10.0), "FitV");
      Find ("FB");
      Assert (Target.Valid and then Target.Mode = Nav.Fit_B, "FitB");
      Find ("FBH");
      Assert (Target.Valid and then Target.Mode = Nav.Fit_BH and then Near (Target.Top.Value, 20.0), "FitBH");
      Find ("Num");
      Assert (Result = Success and then Target.Valid and then Target.Page = 1
              and then Messages.Contains (Diagnostics.Destination_Invalid), "a page number: index 0, warned");
      for Name of Name_List'[To_Unbounded_String ("Short"), To_Unbounded_String ("Extra"), To_Unbounded_String ("Huge"),
                   To_Unbounded_String ("Str"), To_Unbounded_String ("NegZoom"), To_Unbounded_String ("PartR"),
                   To_Unbounded_String ("NA")]
      loop
         Refused (To_String (Name));
      end loop;
      for Name of Name_List'[To_Unbounded_String ("DB"), To_Unbounded_String ("B"), To_Unbounded_String ("BadMode"),
                   To_Unbounded_String ("BadArg")]
      loop
         Unreadable (To_String (Name));
      end loop;

      --  Page labels: not a dictionary, numbers past the label limit, an unknown style, a prefix only.
      declare
         Label     : Unbounded_Wide_Wide_String;
         Has_Label : Boolean;
      begin
         Nav.Get_Page_Label (Doc, 1, Label, Has_Label, Messages, Result);
         Assert (Result = Success and then Messages.Contains (Diagnostics.Object_Malformed),
                 "a label that is a number");
         Nav.Get_Page_Label (Doc, 2, Label, Has_Label, Messages, Result);
         Assert (Result = Resource_Limit_Exceeded and then Length (Label) = 0, "a roman numeral past the limit");
         Nav.Get_Page_Label (Doc, 3, Label, Has_Label, Messages, Result);
         Assert (Result = Resource_Limit_Exceeded and then Length (Label) = 0, "a letter label past the limit");
         Nav.Get_Page_Label (Doc, 4, Label, Has_Label, Messages, Result);
         Assert (Result = Success and then Has_Label and then Length (Label) = 0
                 and then Messages.Contains (Diagnostics.Object_Malformed), "unknown style, bad prefix and start");
         Nav.Get_Page_Label (Doc, 5, Label, Has_Label, Messages, Result);
         Assert (Result = Success and then Has_Label and then Text (Label) = "pre", "a prefix without a style");
      end;

      --  Outline: an invalid title and a /Next that is not a reference.
      declare
         Items : Nav.Outline_List;
      begin
         Nav.Get_Outline (Doc, Items, Messages, Result);
         Assert (Result = Success and then Items.Length = 1, "one item:" & Items.Length'Image);
         Assert (Messages.Contains (Diagnostics.Text_Invalid_Unicode)
                 and then Messages.Contains (Diagnostics.Object_Malformed),
                 "invalid title and Next reported");
      end;

      --  Links: unusable rectangles and QuadPoints, dictionary destinations and malformed actions.
      declare
         Links : Nav.Link_List;
      begin
         Nav.Get_Links (Doc, 1, Links, Messages, Result);
         Assert (Result = Success and then Links.Length = 7, "links with a usable rectangle:" & Links.Length'Image);
         Assert (Links.Element (1).Quad_Count = 0 and then Messages.Contains (Diagnostics.Object_Malformed),
                 "QuadPoints with a string ignored");
         Assert (Links.Element (2).Target.Destination.Valid and then Links.Element (2).Target.Destination.Page = 1,
                 "a /Dest dictionary");
         Assert (not Links.Element (3).Target.Destination.Valid, "a /Dest number");
         Assert (Messages.Contains (Diagnostics.Destination_Invalid), "malformed actions reported");
         Assert (Links.Element (7).Target.Destination.Valid and then Links.Element (7).Target.Destination.Page = 3,
                 "a GoTo with a dictionary /D");
         Nav.Get_Links (Doc, 2, Links, Messages, Result);
         Assert (Result = Success and then Links.Length = 0 and then Messages.Contains (Diagnostics.Object_Malformed),
                 "/Annots that is not an array");
         Nav.Get_Links (Doc, 6, Links, Messages, Result);
         Assert (Result = Invalid_Argument, "a page past the end");
      end;

      --  Features: /OpenAction as a destination, /AF attachments.
      declare
         Features : Nav.Document_Features;
      begin
         Nav.Get_Features (Doc, Features, Messages, Result);
         Assert (Result = Success and then Features.Open_Action.Kind = Nav.Internal_Destination
                 and then Features.Open_Action.Destination.Page = 1 and then Features.Embedded_Files,
                 "OpenAction destination and AF");
      end;

      --  Cancelled before the query.
      declare
         Token : aliased Pdflib.Cancellation.Token;
         Probe : constant Pdflib.Cancellation.Token_Access := Token'Unchecked_Access;
         Label     : Unbounded_Wide_Wide_String;
         Has_Label : Boolean;
         Links     : Nav.Link_List;
         Features  : Nav.Document_Features;
      begin
         Pdflib.Cancellation.Request (Token);
         Nav.Find_Destination (Doc, Bytes ("FV"), Target, Messages, Result, Probe);
         Assert (Result = Cancelled, "Find_Destination cancelled");
         Nav.Get_Page_Label (Doc, 1, Label, Has_Label, Messages, Result, Probe);
         Assert (Result = Cancelled, "Get_Page_Label cancelled");
         Nav.Get_Links (Doc, 1, Links, Messages, Result, Probe);
         Assert (Result = Cancelled, "Get_Links cancelled");
         Nav.Get_Features (Doc, Features, Messages, Result, Probe);
         Assert (Result = Cancelled, "Get_Features cancelled");
      end;

      --  Values that cannot be read fail the query.
      declare
         Items    : Nav.Outline_List;
         Links    : Nav.Link_List;
         Features : Nav.Document_Features;
         Label     : Unbounded_Wide_Wide_String;
         Has_Label : Boolean;
         Other    : Documents.Document;
         Profile  : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         Open (Small ("/Outlines 5"), Other);
         Nav.Get_Outline (Other, Items, Messages, Result);
         Assert (Result = Success and then Items.Length = 0 and then Messages.Contains (Diagnostics.Object_Malformed),
                 "/Outlines that is not a dictionary");
         for Case_Text of Name_List'[To_Unbounded_String ("/Dest 12 0 R"), To_Unbounded_String ("/A << /S 12 0 R >>"),
                           To_Unbounded_String ("/Dest << /D 12 0 R >>"),
                           To_Unbounded_String ("/A << /S /URI /URI 12 0 R >>")]
         loop
            Documents.Close (Other);
            Open (File ([1 => O ("<< /Type /Catalog /Pages 2 0 R >>"),
                         2 => O ("<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 100] >>"),
                         3 => O ("<< /Type /Page /Parent 2 0 R /Annots [4 0 R] >>"),
                         4 => O ("<< /Subtype /Link /Rect [0 0 10 10] " & To_String (Case_Text) & " >>"),
                         5 .. 11 => Missing,
                         12 => Broken]), Other);
            Nav.Get_Links (Other, 1, Links, Messages, Result);
            Assert (Result = Invalid_Document, To_String (Case_Text) & ": " & Result'Image);
         end loop;
         Documents.Close (Other);
         Open (File
                 ([1 => O ("<< /Type /Catalog /Pages 2 0 R /Outlines << /First 4 0 R >> >>"),
                   2 => O ("<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 100] >>"),
                   3 => O ("<< /Type /Page /Parent 2 0 R >>"),
                   4 => O ("<< /Title 12 0 R >>"),
                   5 .. 11 => Missing,
                   12 => Broken]), Other);
         Nav.Get_Outline (Other, Items, Messages, Result);
         Assert (Result = Invalid_Document and then Items.Length = 0, "an unreadable title");
         Documents.Close (Other);
         Open (Small ("/PageLabels << /Nums [0 << /S /D /St 12 0 R >>] >>"), Other);
         Nav.Get_Page_Label (Other, 1, Label, Has_Label, Messages, Result);
         Assert (Result = Invalid_Document, "an unreadable start");
         Documents.Close (Other);
         Open (Small ("/PageLabels << /Nums [0 12 0 R] >>"), Other);
         Nav.Get_Page_Label (Other, 1, Label, Has_Label, Messages, Result);
         Assert (Result = Invalid_Document and then not Has_Label, "an unreadable label dictionary");
         Documents.Close (Other);
         Open (Small ("/PageLabels << /Nums [1 << /S /D >>] >>"), Other);
         Nav.Get_Page_Label (Other, 1, Label, Has_Label, Messages, Result);
         Assert (Result = Success and then not Has_Label, "no range starts at or before the page");
         Documents.Close (Other);
         Open (Small ("/Dests 12 0 R"), Other);
         Nav.Find_Destination (Other, Bytes ("x"), Target, Messages, Result);
         Assert (Result = Invalid_Document, "an unreadable /Dests");
         Documents.Close (Other);
         Open (Small ("/AF 12 0 R"), Other);
         Nav.Get_Features (Other, Features, Messages, Result);
         Assert (Result = Invalid_Document, "unreadable /AF");
         Documents.Close (Other);
         Open (Small ("/AcroForm << /SigFlags 12 0 R >>"), Other);
         Nav.Get_Features (Other, Features, Messages, Result);
         Assert (Result = Invalid_Document, "unreadable /SigFlags");
         Documents.Close (Other);
         --  Outline nesting past Outline_Depth.
         Profile.Outline_Depth := 1;
         Documents.Open_Memory (Other, File ([1 => O ("<< /Type /Catalog /Pages 2 0 R /Outlines << /First 4 0 R >> >>"),
                                              2 => O ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
                                              3 => O ("<< /Type /Page /Parent 2 0 R >>"),
                                              4 => O ("<< /Title (a) /First 5 0 R >>"),
                                              5 => O ("<< /Title (b) >>")]), Profile, Result);
         Assert (Result = Success, "open with a small Outline_Depth");
         Nav.Get_Outline (Other, Items, Messages, Result);
         Assert (Result = Resource_Limit_Exceeded and then Items.Length = 0
                 and then Messages.Contains (Diagnostics.Limit_Exceeded), "an outline deeper than Outline_Depth");
      end;
   end Navigation_Edges;

   ------------------------------------------------------------------
   --  P12-02 annotation appearances

   function Annotated_Page (Annots : String; Objects : Item_List; Extra_Catalog : String := "") return Byte_Array is
     (File (Item_List'[1 => O ("<< /Type /Catalog /Pages 2 0 R " & Extra_Catalog & " >>"),
             2 => O ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
             3 => O ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Annots [" & Annots & "] >>")]
            & Objects));

   Red_Square : constant String := "/Type /XObject /Subtype /Form /BBox [0 0 10 10]";

   procedure Appearances (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data : constant Byte_Array := Annotated_Page
        ("4 0 R 5 0 R 6 0 R 7 0 R 8 0 R",
         [4 => O ("<< /Type /Annot /Subtype /Square /Rect [10 10 30 30] /F 4 /AP << /N 9 0 R >> /Contents (Box)"
                  & " /NM (n1) /M (D:20240102) >>"),
          5 => O ("<< /Type /Annot /Subtype /Widget /Rect [40 10 60 30] /F 4 /AS /On"
                  & " /AP << /N << /On 10 0 R /Off 11 0 R >> >> >>"),
          6 => O ("<< /Type /Annot /Subtype /Square /Rect [70 10 90 30] /F 6 /AP << /N 12 0 R >> >>"),
          7 => O ("<< /Type /Annot /Subtype /Square /Rect [10 50 30 70] /F 36 /AP << /N 9 0 R >> >>"),
          8 => O ("<< /Type /Annot /Subtype /Stamp /Rect [40 50 60 70] /F 4 /AP << /N 13 0 R >> >>"),
          9 => S (Red_Square, "1 0 0 rg 0 0 10 10 re f"),
          10 => S (Red_Square, "0 1 0 rg 0 0 10 10 re f"),
          11 => S (Red_Square, "0 0 1 rg 0 0 10 10 re f"),
          12 => S (Red_Square, "0 0 1 rg 0 0 10 10 re f"),
          13 => S ("/Type /XObject /Subtype /Form /BBox [0 0 20 10] /Matrix [0 1 -1 0 0 0]",
                   "0 g 0 0 10 10 re f")]);
      Surface : R.Surface;
   begin
      Draw (Data, Surface, "view");
      Assert (At_Point (Surface, 20, 20) = 'r', "appearance mapped onto Rect");
      Assert (At_Point (Surface, 9, 20) = 'w' and then At_Point (Surface, 31, 20) = 'w', "only inside Rect");
      Assert (At_Point (Surface, 50, 20) = 'g', "state /On selected by /AS");
      Assert (At_Point (Surface, 80, 20) = 'w', "Hidden flag");
      Assert (At_Point (Surface, 20, 60) = 'w', "NoView in view intent");
      Assert (At_Point (Surface, 50, 55) = 'k' and then At_Point (Surface, 50, 65) = 'w',
              "Matrix-transformed BBox mapped onto Rect");
      Draw (Data, Surface, "print", Intent => DL.Print);
      Assert (At_Point (Surface, 20, 60) = 'r', "NoView annotation printed");
      --  Without the Print flag nothing is printed.
      Draw (Annotated_Page ("4 0 R", [4 => O ("<< /Type /Annot /Subtype /Square /Rect [10 10 30 30]"
                                              & " /AP << /N 5 0 R >> >>"),
                                      5 => S (Red_Square, "1 0 0 rg 0 0 10 10 re f")]),
            Surface, "noprint", Intent => DL.Print);
      Assert (At_Point (Surface, 20, 20) = 'w', "not printed without the Print flag");
      --  Annotations can be left out.
      declare
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
         Doc      : Documents.Document;
      begin
         Open (Data, Doc);
         DL.Build (List, Doc, 1, Messages, Result, Annotations => False);
         R.Render (List, 72.0, Surface, Messages, Result);
         Assert (At_Point (Surface, 20, 20) = 'w', "annotations omitted on request");
      end;
      --  Rotated page: the appearance rotates with the page.
      Draw (File ([1 => O ("<< /Type /Catalog /Pages 2 0 R >>"),
                   2 => O ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
                   3 => O ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Rotate 90 /Annots [4 0 R] >>"),
                   4 => O ("<< /Type /Annot /Subtype /Square /Rect [10 10 30 20] /F 4 /AP << /N 5 0 R >> >>"),
                   5 => S (Red_Square, "1 0 0 rg 0 0 10 10 re f")]), Surface, "rotated");
      Assert (At_Point (Surface, 15, 80) = 'r' and then At_Point (Surface, 25, 80) = 'w', "rotated with the page");
      --  Description of the annotations.
      declare
         Doc      : Documents.Document;
         Items    : Pdflib.Annotations.Annotation_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Open (Data, Doc);
         Pdflib.Annotations.Get_Annotations (Doc, 1, Items, Messages, Result);
         Assert (Result = Success and then Items.Length = 5, "five annotations");
         Assert (Items.Element (1).Kind = Pdflib.Annotations.Square
                 and then Text (Items.Element (1).Contents.Text) = "Box"
                 and then Text (Items.Element (1).Name.Text) = "n1" and then Items.Element (1).Modified.Valid
                 and then Items.Element (1).Has_Appearance and then Items.Element (1).Flags.Print,
                 "square described");
         Assert (Items.Element (2).Kind = Pdflib.Annotations.Widget
                 and then To_String (Items.Element (2).Appearance_State) = "On"
                 and then Items.Element (2).Has_Appearance,
                 "widget state");
         Assert (Items.Element (3).Flags.Hidden and then Items.Element (4).Flags.No_View, "flags");
      end;
      --  A visible annotation without appearance: explicit.
      declare
         Missing_AP : constant Byte_Array :=
           Annotated_Page ("4 0 R 5 0 R", [4 => O ("<< /Type /Annot /Subtype /Redact /Rect [10 10 30 30] /F 4 >>"),
                                           5 => O ("<< /Type /Annot /Subtype /Link /Rect [40 10 60 30] >>")]);
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Expect_Build (Missing_AP, Unsupported_Feature, Diagnostics.Annotation_Appearance_Missing, "strict missing AP");
         Build (Missing_AP, List, Messages, Result, Mode => DL.Best_Effort);
         Assert (Result = Incomplete_Rendering and then Messages.Flags (Diagnostics.Unavailable_Static_Appearance),
                 "best effort: incomplete with flag");
      end;
      --  A broken appearance affects only its annotation (Best_Effort).
      declare
         Broken : constant Byte_Array :=
           Annotated_Page ("4 0 R 5 0 R", [4 => O ("<< /Type /Annot /Subtype /Square /Rect [10 10 30 30] /F 4"
                                                   & " /AP << /N 6 0 R >> >>"),
                                           5 => O ("<< /Type /Annot /Subtype /Square /Rect [40 10 60 30] /F 4"
                                                   & " /AP << /N 7 0 R >> >>"),
                                           6 => S (Red_Square, "1 0 0 rg 0 0 10 10 re f /Unknown_Op_X"),
                                           7 => S (Red_Square, "0 1 0 rg 0 0 10 10 re f")]);
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build (Broken, List, Messages, Result, Mode => DL.Best_Effort);
         Assert (Result = Incomplete_Rendering, "broken appearance: " & Result'Image);
         R.Render (List, 72.0, Surface, Messages, Result);
         Assert (At_Point (Surface, 20, 20) = 'w' and then At_Point (Surface, 50, 20) = 'g',
                 "only the broken annotation is dropped");
      end;
   end Appearances;

   --  NoZoom and NoRotate (ISO 32000-2 12.5.3): the appearance keeps its size
   --  at every magnification and its orientation on a rotated page, about the
   --  upper-left corner of its /Rect.
   procedure Fixed_Appearances (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      --  A 100 x 100 page with one annotation of flags F and Rect, whose
      --  appearance is a red 10 x 10 square mapped onto Rect.
      function Page (F : String; Rect : String; Rotate : String := "") return Byte_Array is
        (File ([1 => O ("<< /Type /Catalog /Pages 2 0 R >>"),
                2 => O ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
                3 => O ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100]" & Rotate & " /Annots [4 0 R] >>"),
                4 => O ("<< /Type /Annot /Subtype /Square /Rect [" & Rect & "] /F " & F & " /AP << /N 5 0 R >> >>"),
                5 => S (Red_Square, "1 0 0 rg 0 0 10 10 re f")]));

      procedure Render_At (Data : Byte_Array; DPI : Long_Float; Target : in out R.Surface; Label : String) is
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build (Data, List, Messages, Result);
         Assert (Result = Success, Label & " build: " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
         R.Render (List, DPI, Target, Messages, Result);
         Assert (Result = Success, Label & " render: " & Result'Image);
      end Render_At;

      --  Red pixels of a surface inside the pixel box [X0, X1) x [Y0, Y1), and outside it.
      procedure Expect_Red_Box (Target : R.Surface; X0, Y0, X1, Y1 : Natural; Label : String) is
         Inside, Outside : Natural := 0;
      begin
         for Y in 0 .. R.Height (Target) - 1 loop
            for X in 0 .. R.Width (Target) - 1 loop
               if Colour_At (Target, X, Y) = 'r' then
                  if X in X0 .. X1 - 1 and then Y in Y0 .. Y1 - 1 then
                     Inside := Inside + 1;
                  else
                     Outside := Outside + 1;
                  end if;
               end if;
            end loop;
         end loop;
         Assert (Inside = (X1 - X0) * (Y1 - Y0) and then Outside = 0,
                 Label & ": red inside" & Inside'Image & " of" & Natural'Image ((X1 - X0) * (Y1 - Y0))
                 & ", outside" & Outside'Image);
      end Expect_Red_Box;

      Surface   : R.Surface;
      No_Zoom   : constant Byte_Array := Page ("12", "10 60 30 80");
      Zoomed    : constant Byte_Array := Page ("4", "10 60 30 80");
   begin
      --  At 72 dpi (magnification 1) NoZoom changes nothing: Rect is 20 x 20 px with its corner at (10, 20).
      Render_At (No_Zoom, 72.0, Surface, "NoZoom 72 dpi");
      Expect_Red_Box (Surface, 10, 20, 30, 40, "NoZoom at 72 dpi");
      --  At 144 dpi the ordinary appearance doubles; NoZoom keeps 20 x 20 px about the corner (20, 40).
      Render_At (Zoomed, 144.0, Surface, "zoomed 144 dpi");
      Expect_Red_Box (Surface, 20, 40, 60, 80, "ordinary at 144 dpi");
      Render_At (No_Zoom, 144.0, Surface, "NoZoom 144 dpi");
      Expect_Red_Box (Surface, 20, 40, 40, 60, "NoZoom at 144 dpi");
      --  At 36 dpi it stays 20 x 20 px too, growing from the corner (5, 10).
      Render_At (No_Zoom, 36.0, Surface, "NoZoom 36 dpi");
      Expect_Red_Box (Surface, 5, 10, 25, 30, "NoZoom at 36 dpi");
      --  Tiles equal the whole page with a NoZoom appearance across tile edges.
      declare
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
         Whole    : R.Surface;
         Device   : Geometry.Matrix;
      begin
         Build (No_Zoom, List, Messages, Result);
         R.Render (List, 144.0, Whole, Messages, Result);
         Device := R.Page_Transform (List, 144.0);
         for TY in 0 .. 3 loop
            for TX in 0 .. 3 loop
               declare
                  Tile : R.Surface;
               begin
                  R.Render_Tile (List, Device, (X => 50 * TX + 7 * (TX mod 2), Y => 50 * TY, Width => 50,
                                                Height => 50), Tile, Messages, Result);
                  Assert (Result = Success, "tile render " & Result'Image);
                  for Y in 0 .. 49 loop
                     for X in 0 .. 49 loop
                        declare
                           GX : constant Natural := 50 * TX + 7 * (TX mod 2) + X;
                           GY : constant Natural := 50 * TY + Y;
                        begin
                           if GX < R.Width (Whole) and then GY < R.Height (Whole) then
                              Assert (R."=" (R.Pixel (Tile, X, Y), R.Pixel (Whole, GX, GY)), "NoZoom tile differs at"
                                      & GX'Image & GY'Image);
                           end if;
                        end;
                     end loop;
                  end loop;
               end;
            end loop;
         end loop;
      end;
      --  NoRotate on a page rotated 90 degrees: user Rect [10 10 30 20] has its corner (10, 20) at canonical
      --  (20, 90); the appearance stays 20 wide and 10 high, hanging from there (pixels x 20 .. 40, y 10 .. 20).
      Render_At (Page ("4", "10 10 30 20", " /Rotate 90"), 72.0, Surface, "rotated");
      Expect_Red_Box (Surface, 10, 10, 20, 30, "rotated with the page");
      Render_At (Page ("20", "10 10 30 20", " /Rotate 90"), 72.0, Surface, "NoRotate");
      Expect_Red_Box (Surface, 20, 10, 40, 20, "NoRotate on a rotated page");
      --  NoRotate without a rotation changes nothing.
      Render_At (Page ("20", "10 60 30 80"), 72.0, Surface, "NoRotate unrotated");
      Expect_Red_Box (Surface, 10, 20, 30, 40, "NoRotate on an unrotated page");
      --  Both, at 144 dpi: upright and 20 x 10 px from the corner's pixel (40, 20).
      Render_At (Page ("28", "10 10 30 20", " /Rotate 90"), 144.0, Surface, "NoZoom NoRotate");
      Expect_Red_Box (Surface, 40, 20, 60, 30, "NoZoom and NoRotate at 144 dpi");
      --  Rotate 180: the corner (10, 20) is at canonical (90, 80); upright, the appearance runs off the page's
      --  right edge, so pixels x 90 .. 100, y 20 .. 30 remain.
      Render_At (Page ("20", "10 10 30 20", " /Rotate 180"), 72.0, Surface, "NoRotate 180");
      Expect_Red_Box (Surface, 90, 20, 100, 30, "NoRotate at 180");
      --  Rotate 270: canonical (100 - y, x), so the corner is at (80, 10); pixels x 80 .. 100, y 90 .. 100.
      Render_At (Page ("20", "10 10 30 20", " /Rotate 270"), 72.0, Surface, "NoRotate 270");
      Expect_Red_Box (Surface, 80, 90, 100, 100, "NoRotate at 270");
      --  A note without an appearance stream, as Acrobat writes them (NoZoom and NoRotate): its drawn icon
      --  stays inside the 20 x 20 px box at the corner at 144 dpi.
      declare
         Note : constant Byte_Array :=
           File ([1 => O ("<< /Type /Catalog /Pages 2 0 R >>"),
                  2 => O ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
                  3 => O ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Annots [4 0 R] >>"),
                  4 => O ("<< /Type /Annot /Subtype /Text /Rect [10 60 30 80] /F 28 /C [1 1 0] /Contents (n) >>")]);
         Inside, Outside : Natural := 0;
      begin
         Render_At (Note, 144.0, Surface, "note");
         for Y in 0 .. R.Height (Surface) - 1 loop
            for X in 0 .. R.Width (Surface) - 1 loop
               if Colour_At (Surface, X, Y) /= 'w' then
                  if X in 20 .. 39 and then Y in 40 .. 59 then
                     Inside := Inside + 1;
                  else
                     Outside := Outside + 1;
                  end if;
               end if;
            end loop;
         end loop;
         Assert (Inside > 100 and then Outside = 0,
                 "note icon at 144 dpi: inside" & Inside'Image & ", outside" & Outside'Image);
      end;
   end Fixed_Appearances;

   --  Appearances drawn from the annotations' own entries (SPECIFICATION D18).
   procedure Synthesized_Appearances (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Surface : R.Surface;

      --  A 100 x 100 page with the annotation Dict (object 4).
      function One (Dict : String; Rotate : String := "") return Byte_Array is
        (File (Item_List'[1 => O ("<< /Type /Catalog /Pages 2 0 R >>"),
                2 => O ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
                3 => O ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] " & Rotate & " /Annots [4 0 R] >>"),
                4 => O ("<< /Type /Annot /F 4 " & Dict & " >>")]));

      procedure Show (Dict : String; Label : String; Rotate : String := "") is
      begin
         Draw (One (Dict, Rotate), Surface, Label);
      end Show;

      procedure Check (X, Y : Natural; Expected : Character; Label : String) is
         Got : constant Character := At_Point (Surface, X, Y);
      begin
         Assert (Got = Expected, Label & " at" & X'Image & Y'Image & ": " & Got & ", expected " & Expected);
      end Check;

      --  Pixels of exactly black in the canonical rows Low .. High.
      function Black_Between (Low, High : Natural) return Natural is
         Count : Natural := 0;
      begin
         for Y in Low .. High loop
            for X in 0 .. 99 loop
               if At_Point (Surface, X, Y) = 'k' then
                  Count := Count + 1;
               end if;
            end loop;
         end loop;
         return Count;
      end Black_Between;

      procedure Nothing_Drawn (Dict : String; Label : String) is
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build (One (Dict), List, Messages, Result);
         Assert (Result = Success, Label & ": " & Result'Image);
         Show (Dict, Label);
         for Y in 0 .. 99 loop
            for X in 0 .. 99 loop
               Assert (At_Point (Surface, X, Y) = 'w', Label & ": nothing is drawn");
            end loop;
         end loop;
      end Nothing_Drawn;
   begin
      --  Square and Circle: IC fills, C strokes inside the rectangle, RD shrinks it.
      Show ("/Subtype /Square /Rect [10 10 40 40] /C [1 0 0] /IC [0 0 1] /BS << /W 4 >>", "square");
      Check (25, 25, 'b', "square interior");
      Check (11, 25, 'r', "square border inside Rect");
      Check (5, 25, 'w', "square outside");
      Show ("/Subtype /Square /Rect [10 10 90 90] /IC [0 0 1] /C [] /RD [20 20 20 20]", "square RD");
      Check (50, 50, 'b', "RD interior");
      Check (20, 50, 'w', "RD removes the margin");
      Show ("/Subtype /Circle /Rect [10 10 90 90] /IC [0 1 0] /C []", "circle");
      Check (50, 50, 'g', "circle centre");
      Check (12, 12, 'w', "circle leaves the corner");
      Check (11, 50, 'g', "circle reaches the side");
      --  Line, with a closed arrow filled by IC, and leader lines.
      Show ("/Subtype /Line /Rect [0 0 100 100] /L [10 50 90 50] /BS << /W 4 >> /C [0 0 0]"
            & " /LE [/None /ClosedArrow] /IC [1 0 0]", "line");
      Check (40, 50, 'k', "line");
      Check (70, 56, 'r', "arrow filled with IC");
      Check (95, 50, 'w', "nothing beyond the tip");
      Show ("/Subtype /Line /Rect [0 0 100 100] /L [10 20 90 20] /LL 40 /LLE 10 /BS << /W 4 >>", "leader");
      Check (50, 60, 'k', "a positive LL moves a rightward line up");
      Check (50, 20, 'w', "the original position is empty");
      Check (10, 66, 'k', "the leader line reaches LL + LLE");
      Assert (Black_Between (0, 15) = 0 and then Black_Between (73, 99) = 0, "leader lines span 20 to 70");
      Show ("/Subtype /Line /Rect [0 0 100 100] /L [10 80 90 80] /LL -40 /LLE 10 /BS << /W 4 >>", "leader down");
      Check (50, 40, 'k', "a negative LL moves it down");
      Check (50, 80, 'w', "the original position is empty");
      Check (10, 34, 'k', "the leader line reaches LL - LLE");
      --  Polygon fills, PolyLine only strokes.
      Show ("/Subtype /Polygon /Rect [0 0 100 100] /Vertices [10 10 90 10 50 90] /IC [0 1 0] /C []", "polygon");
      Check (50, 40, 'g', "polygon interior");
      Check (12, 80, 'w', "polygon outside");
      Show ("/Subtype /PolyLine /Rect [0 0 100 100] /Vertices [10 10 90 10 50 90] /IC [0 1 0]"
            & " /BS << /W 4 >>", "polyline");
      Check (50, 40, 'w', "a polyline is not filled");
      Check (50, 10, 'k', "polyline stroke, black by default");
      --  Ink.
      Show ("/Subtype /Ink /Rect [0 0 100 100] /InkList [[10 50 90 50] [50 50]] /C [0 0 1] /BS << /W 6 >>",
            "ink");
      Check (30, 50, 'b', "ink path");
      Check (30, 60, 'w', "ink width");
      --  Text markup over QuadPoints (upper left, upper right, lower left, lower right).
      Show ("/Subtype /Highlight /Rect [0 0 100 100] /QuadPoints [10 80 90 80 10 10 90 10] /C [0 0 1]",
            "highlight");
      Check (50, 50, 'b', "highlight fills the quad");
      Check (50, 90, 'w', "highlight stays in the quad");
      declare
         Overlap : constant Byte_Array :=
           Annotated_Page ("4 0 R 5 0 R",
                           [4 => O ("<< /Type /Annot /F 4 /Subtype /Highlight /Rect [0 0 100 100]"
                                    & " /QuadPoints [10 80 90 80 10 10 90 10] /C [1 1 0] >>"),
                            5 => O ("<< /Type /Annot /F 4 /Subtype /Highlight /Rect [0 0 100 100]"
                                    & " /QuadPoints [10 80 90 80 10 10 90 10] /C [0 1 1] >>")]);
      begin
         Draw (Overlap, Surface, "overlapping highlights");
         Check (50, 50, 'g', "highlights multiply (yellow over cyan is green)");
      end;
      Show ("/Subtype /Underline /Rect [0 0 100 100] /QuadPoints [10 80 90 80 10 10 90 10]", "underline");
      Check (50, 15, 'k', "underline near the bottom edge");
      Check (50, 45, 'w', "underline only");
      Show ("/Subtype /StrikeOut /Rect [0 0 100 100] /QuadPoints [10 80 90 80 10 10 90 10]", "strikeout");
      Check (50, 45, 'k', "strike-out through the middle");
      Check (50, 15, 'w', "strike-out only");
      Show ("/Subtype /Squiggly /Rect [0 0 100 100] /QuadPoints [10 80 90 80 10 10 90 10]", "squiggly");
      Assert (Black_Between (10, 30) > 0 and then Black_Between (35, 99) = 0, "squiggly along the bottom");
      --  Link borders: /Border or /BS with a non-empty /C; dashes; the underline style.
      Show ("/Subtype /Link /Rect [10 10 90 90] /Border [0 0 4] /C [1 0 0]", "link");
      Check (11, 50, 'r', "link border");
      Check (50, 50, 'w', "link interior");
      Show ("/Subtype /Link /Rect [10 10 90 90] /BS << /W 4 /S /U >> /C [0 0 1]", "link underline");
      Check (50, 11, 'b', "underline style: the bottom edge");
      Check (11, 50, 'w', "underline style: no sides");
      Show ("/Subtype /Link /Rect [10 10 90 90] /BS << /W 4 /S /D /D [10 10] >> /C [1 0 0]", "link dashed");
      Check (17, 12, 'r', "first dash");
      Check (27, 12, 'w', "first gap");
      Nothing_Drawn ("/Subtype /Link /Rect [10 10 90 90] /Border [0 0 4]", "link without /C");
      Nothing_Drawn ("/Subtype /Link /Rect [10 10 90 90] /Border [0 0 0] /C [1 0 0]", "link of width 0");
      --  Opacity.
      Show ("/Subtype /Square /Rect [10 10 90 90] /IC [0 0 0] /C [] /CA 0.5", "opacity");
      declare
         P : constant R.Pixel_Value := R.Pixel (Surface, 50, 50);
      begin
         Assert (Natural (P.R) in 127 .. 128 and then P.G = P.R and then P.B = P.R, "half-opaque black:" & P.R'Image);
      end;
      --  The page's rotation applies: the left strip becomes the top strip.
      Show ("/Subtype /Square /Rect [0 0 20 100] /IC [0 0 1] /C []", "rotated", Rotate => "/Rotate 90");
      Check (50, 95, 'b', "rotated with the page");
      Check (5, 50, 'w', "rotated: the left strip is empty");
      --  Widgets: background and border when the field shows nothing else.
      Show ("/Subtype /Widget /FT /Tx /T (a) /Rect [10 10 90 90] /MK << /BG [0 1 0] /BC [0 0 1] >>"
            & " /BS << /W 4 >>", "widget");
      Check (50, 50, 'g', "widget background");
      Check (11, 50, 'b', "widget border");
      Show ("/Subtype /Widget /FT /Btn /T (c) /AS /Off /Rect [10 10 90 90] /MK << /BG [0 1 0] >>", "check box off");
      Check (50, 50, 'g', "an unchecked box shows its background");
      Nothing_Drawn ("/Subtype /Widget /FT /Btn /Ff 65537 /T (pbs) /Rect [1 1 4 4]", "ocgx2's empty push button");
      --  Widgets that show a value and text annotations are drawn with fonts (SPECIFICATION D21): without a
      --  standard font directory Strict mode reports the font (Test_Annotation_Text draws them).
      Expect_Build (One ("/Subtype /Widget /FT /Tx /T (a) /V (Ann) /Rect [10 10 90 90]"), Unsupported_Feature,
                    Diagnostics.Font_Unsupported, "a text value needs a font");
      Expect_Build (One ("/Subtype /Widget /FT /Btn /T (c) /AS /Yes /Rect [10 10 90 90]"), Unsupported_Feature,
                    Diagnostics.Font_Unsupported, "a checked box needs ZapfDingbats");
      Expect_Build (One ("/Subtype /Widget /FT /Btn /Ff 65536 /T (b) /MK << /CA (OK) >> /Rect [10 10 90 90]"),
                    Unsupported_Feature, Diagnostics.Font_Unsupported, "a caption needs a font");
      Expect_Build (Annotated_Page ("4 0 R", [4 => O ("<< /Type /Annot /F 4 /Subtype /Widget /Parent 5 0 R"
                                                      & " /Rect [10 10 90 90] >>"),
                                              5 => O ("<< /FT /Tx /T (name) /V (Ann) /Kids [4 0 R] >>")]),
                    Unsupported_Feature, Diagnostics.Font_Unsupported, "an inherited text value");
      Expect_Build (One ("/Subtype /FreeText /Rect [10 10 90 90] /DA (/Helv 12 Tf) /Contents (x)"), Unsupported_Feature,
                    Diagnostics.Font_Unsupported, "FreeText needs a font");
      Expect_Build (One ("/Subtype /Widget /FT /Btn /Ff 65536 /T (b) /MK << /I << /Subtype /Form >> >>"
                         & " /Rect [10 10 90 90]"),
                    Unsupported_Feature, Diagnostics.Annotation_Appearance_Missing, "push-button icons are not drawn");
      --  Malformed entries draw nothing, with a warning; coordinates past the page magnitude are a limit.
      declare
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build (One ("/Subtype /Line /Rect [0 0 100 100] /L [10 50 90]"), List, Messages, Result);
         Assert (Result = Success and then Messages.Contains (Diagnostics.Object_Malformed),
                 "a malformed /L: nothing drawn, warned");
         Build (One ("/Subtype /Highlight /Rect [0 0 100 100] /QuadPoints [1 2 3 4 5 6 7]"), List, Messages, Result);
         Assert (Result = Success and then Messages.Contains (Diagnostics.Object_Malformed),
                 "QuadPoints not in eights: nothing drawn, warned");
      end;
      Expect_Build (One ("/Subtype /Line /Rect [0 0 100 100] /L [10 50 1000000000000 50]"), Resource_Limit_Exceeded,
                    Diagnostics.Limit_Exceeded, "a coordinate beyond Page_Coordinate_Magnitude");
   end Synthesized_Appearances;

   ------------------------------------------------------------------
   --  P12-03 forms

   procedure Form_Fields (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data : constant Byte_Array := File
        ([1 => O ("<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R 9 0 R 10 0 R 13 0 R]"
                  & " /NeedAppearances true /SigFlags 3 /XFA 14 0 R >> >>"),
          2 => O ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
          3 => O ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Annots [11 0 R 12 0 R] >>"),
          4 => O ("<< /T (person) /Kids [5 0 R 6 0 R 4 0 R] >>"),
          5 => O ("<< /T (name) /Parent 4 0 R /FT /Tx /V (Ann) /DV (none) /Ff 2 >>"),
          6 => O ("<< /T (pin) /Parent 4 0 R /FT /Tx /Ff 8192 /V (1234) >>"),
          7 => Missing,
          8 => Missing,
          9 => O ("<< /T (agree) /FT /Btn /V /Yes /Kids [11 0 R 12 0 R] /AA << /K << /S /JavaScript /JS (x) >> >> >>"),
          10 => O ("<< /T (colours) /FT /Ch /Ff 2097152 /V [(red) (blue)] /Subtype /Widget /Rect [0 0 1 1] >>"),
          11 => O ("<< /Type /Annot /Subtype /Widget /Parent 9 0 R /Rect [10 10 20 20] /F 4 /AS /Yes"
                   & " /AP << /N << /Yes 15 0 R >> >> >>"),
          12 => O ("<< /Type /Annot /Subtype /Widget /Parent 9 0 R /Rect [30 10 40 20] /F 4 >>"),
          13 => O ("<< /T (sig) /FT /Sig /V << /Type /Sig /Contents <00> >> >>"),
          14 => S ("", "<xdp/>"),
          15 => S (Red_Square, "1 0 0 rg 0 0 10 10 re f")]);
      Doc      : Documents.Document;
      Form     : Pdflib.Forms.Form_Info;
      Fields   : Pdflib.Forms.Field_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Open (Data, Doc);
      Pdflib.Forms.Get_Fields (Doc, Form, Fields, Messages, Result);
      Assert (Result = Success, "fields: " & Result'Image);
      Assert (Form.Present and then Form.Need_Appearances and then Form.XFA and then Form.Signature_Flags = 3,
              "form information");
      Assert (Messages.Flags (Diagnostics.Active_Content_Ignored), "XFA and field actions flagged, never run");
      Assert (Fields.Length = 6, "field count:" & Fields.Length'Image);
      Assert (Text (Fields.Element (1).Full_Name) = "person" and then Fields.Element (1).Kind = Pdflib.Forms.No_Type,
              "container");
      Assert (Text (Fields.Element (2).Full_Name) = "person.name" and then Fields.Element (2).Parent = 1
              and then Fields.Element (2).Level = 2 and then Fields.Element (2).Required
              and then Fields.Element (2).Value.Kind = Pdflib.Forms.Text_Value
              and then Text (Fields.Element (2).Value.Text) = "Ann"
              and then Text (Fields.Element (2).Default_Value.Text) = "none", "text field value");
      Assert (Fields.Element (3).Password and then Fields.Element (3).Value.Kind = Pdflib.Forms.Withheld
              and then Length (Fields.Element (3).Value.Text) = 0, "password withheld");
      Assert (Messages.Contains (Diagnostics.Object_Cycle), "kid cycle reported");
      Assert (Fields.Element (4).Kind = Pdflib.Forms.Button and then Fields.Element (4).Widgets = 2
              and then Fields.Element (4).Value.Kind = Pdflib.Forms.Name_Value
              and then Text (Fields.Element (4).Value.Text) = "Yes", "button with two widgets");
      Assert (Fields.Element (5).Value.Kind = Pdflib.Forms.List_Value and then Fields.Element (5).Value.Items = 2
              and then Text (Fields.Value_Item (5, 2)) = "blue" and then Fields.Element (5).Widgets = 1,
              "multi-select choice merged with its widget");
      Assert (Fields.Element (6).Kind = Pdflib.Forms.Signature and then Fields.Element (6).Signed
              and then Fields.Element (6).Value.Kind = Pdflib.Forms.Other_Value, "signature present, not verified");
      --  The checked widget without appearance is drawn from its field (SPECIFICATION D21): its mark needs
      --  ZapfDingbats, which this build has no directory for.
      Expect_Build (Data, Unsupported_Feature, Diagnostics.Font_Unsupported, "missing widget appearance");
      declare
         List    : DL.Display_List;
         Surface : R.Surface;
      begin
         Build (Data, List, Messages, Result, Mode => DL.Best_Effort);
         Assert (Result = Incomplete_Rendering, "best effort widget");
         R.Render (List, 72.0, Surface, Messages, Result);
         Assert (At_Point (Surface, 15, 15) = 'r' and then At_Point (Surface, 35, 15) = 'w',
                 "stored appearance painted, missing one not synthesized");
      end;
   end Form_Fields;

   ------------------------------------------------------------------
   --  P12-04 optional content

   function OC_Page
     (Content    : String;
      Default    : String := "/BaseState /ON /OFF [6 0 R]";
      Usage      : String := "/AS [<< /Event /Print /Category [/Print] /OCGs [7 0 R] >>]";
      Extra_Res  : String := "";
      More       : Item_List := [1 .. 0 => Missing]) return Byte_Array
   is (File (Item_List'[1 => O ("<< /Type /Catalog /Pages 2 0 R /OCProperties << /OCGs [5 0 R 6 0 R 7 0 R]"
                                & " /D << " & Default & " " & Usage & " >> >> >>"),
              2 => O ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
              3 => O ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Resources << /Properties << /On 5 0 R"
                      & " /Off 6 0 R /Pr 7 0 R /AnyOn 8 0 R /AllOn 9 0 R /AnyOff 10 0 R /AllOff 11 0 R /VE 12 0 R"
                      & " /Zoom 13 0 R >> " & Extra_Res & " >> /Contents 4 0 R >>"),
              4 => S ("", Content),
              5 => O ("<< /Type /OCG /Name (on) >>"),
              6 => O ("<< /Type /OCG /Name (off) >>"),
              7 => O ("<< /Type /OCG /Name (screen only) /Usage << /Print << /PrintState /OFF >> >> >>"),
              8 => O ("<< /Type /OCMD /OCGs [5 0 R 6 0 R] >>"),
              9 => O ("<< /Type /OCMD /OCGs [5 0 R 6 0 R] /P /AllOn >>"),
              10 => O ("<< /Type /OCMD /OCGs [5 0 R 6 0 R] /P /AnyOff >>"),
              11 => O ("<< /Type /OCMD /OCGs [5 0 R 6 0 R] /P /AllOff >>"),
              12 => O ("<< /Type /OCMD /VE [/And 5 0 R 6 0 R] >>"),
              13 => O ("<< /Type /OCG /Name (zoom) /Usage << /Zoom << /min 2 >> >> >>")]
             & More));

   function Square (Tag : String; X : Natural) return String is
     ("/OC /" & Tag & " BDC 1 0 0 rg" & X'Image & " 10 10 10 re f EMC ");

   procedure Optional_Content (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Surface : R.Surface;
      Content : constant String :=
        Square ("On", 0) & Square ("Off", 10) & Square ("Pr", 20) & Square ("AnyOn", 30) & Square ("AllOn", 40)
        & Square ("AnyOff", 50) & Square ("AllOff", 60);
   begin
      Draw (OC_Page (Content), Surface, "view");
      Assert (At_Point (Surface, 5, 15) = 'r', "ON group shown");
      Assert (At_Point (Surface, 15, 15) = 'w', "OFF group hidden");
      Assert (At_Point (Surface, 25, 15) = 'r', "print-only state does not apply to viewing");
      Assert (At_Point (Surface, 35, 15) = 'r', "AnyOn");
      Assert (At_Point (Surface, 45, 15) = 'w', "AllOn");
      Assert (At_Point (Surface, 55, 15) = 'r', "AnyOff");
      Assert (At_Point (Surface, 65, 15) = 'w', "AllOff");
      Draw (OC_Page (Content), Surface, "print", Intent => DL.Print);
      Assert (At_Point (Surface, 25, 15) = 'w', "Print usage application");
      Draw (OC_Page (Content, "/BaseState /OFF /ON [6 0 R]"), Surface, "base off");
      Assert (At_Point (Surface, 5, 15) = 'w' and then At_Point (Surface, 15, 15) = 'r', "BaseState OFF and ON");
      Draw (OC_Page (Content, "/BaseState /ON /ON [6 0 R] /OFF [6 0 R]"), Surface, "both");
      Assert (At_Point (Surface, 15, 15) = 'w', "OFF wins over ON");
      --  Hidden content still changes the graphics state: its clip applies.
      Draw (OC_Page ("/OC /Off BDC 0 0 50 100 re W n 0 0 1 rg 0 0 100 100 re f EMC 1 0 0 rg 0 0 100 100 re f"),
            Surface, "hidden clip");
      Assert (At_Point (Surface, 25, 50) = 'r' and then At_Point (Surface, 75, 50) = 'w',
              "clip set in hidden content applies afterwards");
      --  Nested: hidden outer hides visible inner.
      Draw (OC_Page ("/OC /Off BDC /OC /On BDC 1 0 0 rg 0 0 10 10 re f EMC EMC"), Surface, "nested");
      Assert (At_Point (Surface, 5, 5) = 'w', "nested visible content inside hidden content");
      --  Forms, images and annotations with /OC.
      Draw (OC_Page ("/Fm Do /Im Do", Extra_Res => "/XObject << /Fm 14 0 R /Im 15 0 R >>",
                     More => [14 => S ("/Type /XObject /Subtype /Form /BBox [0 0 100 100] /OC 6 0 R",
                                       "1 0 0 rg 0 0 100 100 re f"),
                              15 => S ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8"
                                       & " /ColorSpace /DeviceGray /OC 6 0 R", [1 => Character'Val (0)])]),
            Surface, "xobjects");
      Assert (At_Point (Surface, 50, 50) = 'w' and then At_Point (Surface, 0, 0) = 'w', "hidden form and image");
      --  Extraction follows visibility: hidden text is not extracted, and the
      --  print usage hides text for printing.
      declare
         Text_Content : constant String :=
           "/OC /On BDC BT 3 Tr /F1 10 Tf 10 50 Td (A) Tj ET EMC /OC /Off BDC BT 3 Tr /F1 10 Tf 30 50 Td (B) Tj ET"
           & " EMC /OC /Pr BDC BT 3 Tr /F1 10 Tf 20 50 Td (C) Tj ET EMC";
         Data : constant Byte_Array :=
           OC_Page (Text_Content, Extra_Res => "/Font << /F1 14 0 R >>",
                    More => [14 => O ("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica"
                                      & " /Encoding /WinAnsiEncoding >>")]);
         List      : DL.Display_List;
         Messages  : Diagnostics.Diagnostic_List;
         Result    : Status;
         Extracted : Pdflib.Text.Extracted_Text;
      begin
         Build (Data, List, Messages, Result);
         Assert (Result = Success, "text page: " & Result'Image);
         Pdflib.Text.Extract (List, Extracted, Messages, Result);
         Assert (Result = Success and then Pdflib.Text.Text (Extracted) = "A C", "hidden text is not extracted");
         Build (Data, List, Messages, Result, Intent => DL.Print);
         Pdflib.Text.Extract (List, Extracted, Messages, Result);
         Assert (Result = Success and then Pdflib.Text.Text (Extracted) = "A", "print usage hides text");
      end;
      --  Undecidable visibility is explicit and never shown by default.
      Expect_Build (OC_Page (Square ("VE", 0)), Unsupported_Feature, Diagnostics.Optional_Content_Unsupported, "VE");
      Expect_Build (OC_Page (Square ("Zoom", 0), "/BaseState /ON", "/AS [<< /Event /View /Category [/Zoom]"
                             & " /OCGs [13 0 R] >>]"),
                    Unsupported_Feature, Diagnostics.Optional_Content_Unsupported, "zoom usage");
      declare
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build (OC_Page (Square ("VE", 0) & "0 0 1 rg 50 50 10 10 re f"), List, Messages, Result,
                Mode => DL.Best_Effort);
         Assert (Result = Incomplete_Rendering, "VE best effort");
         R.Render (List, 72.0, Surface, Messages, Result);
         Assert (At_Point (Surface, 5, 15) = 'w' and then At_Point (Surface, 55, 55) = 'b',
                 "undecidable content omitted, the rest drawn");
      end;
      Expect_Build (OC_Page ("/OC /Nope BDC EMC"), Invalid_Document, Diagnostics.Resource_Missing, "unknown name");
   end Optional_Content;

   --  Optional content whose configuration or membership dictionaries cannot be read or are malformed.
   procedure Optional_Content_Edges (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Surface : R.Surface;

      --  /OCProperties Properties; content "/OC /X BDC <red square> EMC" with /X the page's property X; object 5
      --  an OCG; object 12 cannot be parsed.
      function Doc (Properties : String; X : String := "5 0 R") return Byte_Array is
        (File ([1 => O ("<< /Type /Catalog /Pages 2 0 R /OCProperties " & Properties & " >>"),
                2 => O ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
                3 => O ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Resources << /Properties << /X " & X
                        & " >> >> /Contents 4 0 R >>"),
                4 => S ("", "/OC /X BDC 1 0 0 rg 0 0 50 50 re f EMC"),
                5 => O ("<< /Type /OCG /Name (g) >>"),
                6 => O ("<< /Type /OCG /Name (u) /Usage << /Print 12 0 R >> >>"),
                7 => O ("<< /Type /OCG /Name (v) /Usage << /Print << /PrintState 12 0 R >> >> >>"),
                8 => O ("<< /Type /OCG /Name (w) /Usage 12 0 R >>"),
                9 .. 11 => Missing,
                12 => O ("[1 0")]));

      Plain : constant String := "<< /OCGs [5 0 R] /D << >> >>";

      procedure Unreadable (Data : Byte_Array; Label : String; Expected : Status := Invalid_Document) is
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         Build (Data, List, Messages, Result);
         Assert (Result = Expected, Label & ": " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
      end Unreadable;
   begin
      --  Unreadable parts of the configuration.
      Unreadable (Doc ("<< /OCGs 12 0 R /D << >> >>"), "OCGs");
      Unreadable (Doc ("<< /OCGs [5 0 R] /D 12 0 R >>"), "D");
      Unreadable (Doc ("<< /OCGs [5 0 R] /D << /BaseState 12 0 R >> >>"), "BaseState");
      Unreadable (Doc ("<< /OCGs [5 0 R] /D << /AS [12 0 R] >> >>"), "a usage application");
      Unreadable (Doc ("<< /OCGs [5 0 R] /D << /AS [<< /Event /View /Category 12 0 R /OCGs [5 0 R] >>] >> >>"),
                  "a usage category");
      for N in 6 .. 8 loop
         Unreadable (Doc ("<< /OCGs [5 0 R 6 0 R 7 0 R 8 0 R] /D << /AS [<< /Event /View /Category [/Print] /OCGs ["
                          & N'Image & " 0 R] >>] >> >>"), "usage of group" & N'Image);
      end loop;
      Expect_Build (Doc ("<< /OCGs [5 0 R] /D << /AS [<< /Event /View /Category [5] /OCGs [5 0 R] >>] >> >>"),
                    Invalid_Document, Diagnostics.Optional_Content_Unsupported, "a category that is not a name");
      --  Unreadable or malformed membership dictionaries.
      Unreadable (Doc (Plain, "12 0 R"), "the /OC dictionary");
      Unreadable (Doc (Plain, "<< /Type /OCMD /OCGs [5 0 R] /P 12 0 R >>"), "the OCMD policy");
      Unreadable (Doc (Plain, "<< /Type /OCMD /OCGs 12 0 R >>"), "the OCMD groups");
      Expect_Build (Doc (Plain, "<< /Type /OCMD /OCGs [5] >>"), Invalid_Document,
                    Diagnostics.Optional_Content_Unsupported, "a member that is not a dictionary");
      Expect_Build (Doc (Plain, "<< /Type /OCMD /OCGs 5 >>"), Invalid_Document,
                    Diagnostics.Optional_Content_Unsupported, "OCGs that is a number");
      --  A group given directly in the OCMD follows the base state.
      Draw (Doc ("<< /OCGs [5 0 R] /D << /BaseState /OFF >> >>", "<< /Type /OCMD /OCGs << /Type /OCG /Name (d) >> >>"),
            Surface, "a direct group, base OFF");
      Assert (At_Point (Surface, 25, 25) = 'w', "hidden with the base state");
      Draw (Doc (Plain, "<< /Type /OCMD /OCGs << /Type /OCG /Name (d) >> >>"), Surface, "a direct group, base ON");
      Assert (At_Point (Surface, 25, 25) = 'r', "shown with the base state");
   end Optional_Content_Edges;

   --  A visible image XObject with /OC is decoded and drawn like any other (formerly Unsupported_Feature).
   procedure Visible_Image_OC (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Surface : R.Surface;
   begin
      Draw (OC_Page ("q 100 0 0 100 0 0 cm /Im Do Q", Extra_Res => "/XObject << /Im 14 0 R >>",
                     More => [14 => S ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8"
                                       & " /ColorSpace /DeviceGray /OC 5 0 R", [1 => Character'Val (0)])]),
            Surface, "visible image");
      Assert (At_Point (Surface, 50, 50) = 'k', "an image whose optional content is ON is drawn");
      Draw (OC_Page ("q 100 0 0 100 0 0 cm /Im Do Q", Extra_Res => "/XObject << /Im 14 0 R >>",
                     More => [14 => S ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8"
                                       & " /ColorSpace /DeviceGray /OC 8 0 R", [1 => Character'Val (0)])]),
            Surface, "visible image, OCMD");
      Assert (At_Point (Surface, 50, 50) = 'k', "an image whose membership dictionary is visible is drawn");
   end Visible_Image_OC;

   ------------------------------------------------------------------
   --  P12-05 active content stays inert

   procedure Active_Content (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data : constant Byte_Array := File
        ([1 => O ("<< /Type /Catalog /Pages 2 0 R /OpenAction << /S /JavaScript /JS (app.launchURL('x')) >>"
                  & " /AA << /WC << /S /JavaScript /JS (x) >> >> /Names << /JavaScript << /Names [(a) 6 0 R] >>"
                  & " /EmbeddedFiles << /Names [(f.exe) 7 0 R] >> >> /AcroForm << /Fields [] /XFA (x) >> >>"),
          2 => O ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
          3 => O ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Contents 4 0 R /Annots [8 0 R 9 0 R 10 0 R"
                  & " 11 0 R] /AA << /O << /S /Launch /F (calc.exe) >> >> >>"),
          4 => S ("", "1 0 0 rg 10 10 20 20 re f"),
          5 => Missing,
          6 => O ("<< /S /JavaScript /JS (app.alert(1)) >>"),
          7 => O ("<< /Type /Filespec /F (f.exe) /EF << /F 12 0 R >> >>"),
          8 => O ("<< /Type /Annot /Subtype /Link /Rect [0 0 10 10] /A << /S /Launch /F (calc.exe) >> >>"),
          9 => O ("<< /Type /Annot /Subtype /Link /Rect [10 0 20 10] /A << /S /GoToR /F (other.pdf) /D [0 /Fit] >> >>"),
          10 => O ("<< /Type /Annot /Subtype /Link /Rect [20 0 30 10] /A << /S /URI /URI (file:///etc/passwd) >> >>"),
          11 => O ("<< /Type /Annot /Subtype /FileAttachment /Rect [30 0 40 10] /FS 7 0 R >>"),
          12 => S ("/Type /EmbeddedFile", "MZ")]);
      Doc      : Documents.Document;
      Features : Nav.Document_Features;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      Links    : Nav.Link_List;
   begin
      Open (Data, Doc);
      Nav.Get_Features (Doc, Features, Messages, Result);
      Assert (Result = Success, "features");
      Assert (Features.Open_Action.Kind = Nav.Ignored_Action
              and then To_String (Features.Open_Action.Action) = "JavaScript"
              and then Features.Document_Actions and then Features.JavaScript and then Features.Embedded_Files
              and then Features.XFA, "features recognized");
      Assert (Messages.Contains (Diagnostics.Active_Content_Present)
              and then Messages.Contains (Diagnostics.Attachment_Present)
              and then Messages.Flags (Diagnostics.Active_Content_Ignored), "inert diagnostics");
      Nav.Get_Links (Doc, 1, Links, Messages, Result);
      Assert (Links.Length = 3 and then Links.Element (1).Target.Kind = Nav.Ignored_Action
              and then To_String (Links.Element (1).Target.Action) = "Launch"
              and then To_String (Links.Element (2).Target.Action) = "GoToR"
              and then Links.Element (3).Target.Kind = Nav.External_URI
              and then To_String (Links.Element (3).Target.URI) = "file:///etc/passwd", "link actions inert");
      --  The static content renders completely; attachments and actions are not touched.
      declare
         List    : DL.Display_List;
         Surface : R.Surface;
      begin
         Build (Data, List, Messages, Result, Mode => DL.Best_Effort);
         Assert (Messages.Flags (Diagnostics.Active_Content_Ignored), "page actions flagged");
         Assert (Result = Success, "the attachment icon is drawn (SPECIFICATION D21): " & Result'Image);
         R.Render (List, 72.0, Surface, Messages, Result);
         Assert (At_Point (Surface, 20, 20) = 'r', "static content correct");
      end;
      --  Without the attachment annotation the page is complete in Strict mode.
      declare
         List : DL.Display_List;
      begin
         Build (File ([1 => O ("<< /Type /Catalog /Pages 2 0 R /OpenAction << /S /Launch /F (x) >> >>"),
                       2 => O ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
                       3 => O ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Contents 4 0 R /Annots [5 0 R]"
                               & " >>"),
                       4 => S ("", "1 0 0 rg 10 10 20 20 re f"),
                       5 => O ("<< /Type /Annot /Subtype /Link /Rect [0 0 10 10] /A << /S /JavaScript /JS (x) >> >>")]),
                List, Messages, Result);
         Assert (Result = Success and then DL.Is_Complete (List), "strict render with inert actions");
         Assert (Messages.Flags (Diagnostics.Active_Content_Ignored), "link JavaScript flagged");
      end;
   end Active_Content;

   --  Malformed annotation entries: exact status and code; what is not drawn.
   procedure Malformed_Annotations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      use type Diagnostics.Code;
      pragma Unreferenced (T);
      package FF renames Pdflib.Testing.Font_Files;
      Form : constant String := "/Type /XObject /Subtype /Form";
      Tiny : constant String := "0.000000000000000000000001";
      Objects : constant FF.Extra_List :=
        [FF.Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"),
         FF.Obj (7, "<< /Type /OCG /Name (g) >>"),
         FF.Obj (8, "<< /Type /OCMD /OCGs [7 0 R] /VE [/Not 7 0 R] >>"),
         FF.Str (9, Form & " /BBox [0 0 10 10]", "1 0 0 rg 0 0 10 10 re f"),
         FF.Str (10, Form & " /BBox [0 0 10 10] /Resources << /Font << /F1 5 0 R >> >>",
                 "BT /F1 5 Tf (a) Tj ET q"),
         FF.Str (11, Form & " /BBox [0 0 " & Tiny & " " & Tiny & "]", "0 0 1 1 re f"),
         FF.Str (12, Form & " /BBox [0 0 0 10]", "0 0 1 1 re f"),
         FF.Obj (99, "<< /Broken")];
      Catalog : constant String := "/OCProperties << /OCGs [7 0 R] /D << >> >>";

      type Text_Access is access constant String;
      type Case_Row is record
         Annotation : Text_Access;
         Mode       : DL.Build_Mode;
         Expected   : Status;
         Id         : Diagnostics.Code;
         Drawn      : Boolean;   --  the annotation's commands are in the list
      end record;

      function A (Text : String) return Text_Access is (new String'(Text));

      St  : constant DL.Build_Mode := DL.Strict;
      BE  : constant DL.Build_Mode := DL.Best_Effort;
      Mal : constant Diagnostics.Code := Diagnostics.Object_Malformed;
      None : constant Diagnostics.Code := Diagnostics.No_Code;
      Rows : constant array (Positive range <>) of Case_Row :=
        [(A ("/Subtype 99 0 R /Rect [0 0 10 10] /AP << /N 9 0 R >>"), St, Invalid_Document, Mal, False),
         (A ("/Subtype /Square /Rect [0 0 10 10] /F (x) /AP << /N 9 0 R >>"), St, Success, Mal, True),
         (A ("/Subtype /Link /Rect [0 0 10 10] /A 99 0 R /AP << /N 9 0 R >>"), St, Invalid_Document, Mal, False),
         (A ("/Subtype /Square /Rect [0 0 10 10] /F 99 0 R /AP << /N 9 0 R >>"), St, Invalid_Document, Mal, False),
         --  Invisible hides only nonstandard annotation types.
         (A ("/Subtype /Foo /Rect [0 0 10 10] /F 1 /AP << /N 9 0 R >>"), St, Success, None, False),
         (A ("/Subtype /Square /Rect [0 0 10 10] /F 1 /AP << /N 9 0 R >>"), St, Success, None, True),
         (A ("/Subtype /Square /Rect [0 0 10 10] /OC 8 0 R /AP << /N 9 0 R >>"), St, Unsupported_Feature,
          Diagnostics.Optional_Content_Unsupported, False),
         (A ("/Subtype /Square /Rect [0 0 10 10] /OC 8 0 R /AP << /N 9 0 R >>"), BE, Incomplete_Rendering,
          Diagnostics.Optional_Content_Unsupported, False),
         (A ("/Subtype /Square /Rect [0 0 10 10] /AP 99 0 R"), St, Invalid_Document, Mal, False),
         (A ("/Subtype /Widget /Rect [0 0 10 10] /AS 99 0 R /AP << /N << /On 9 0 R >> >>"), St, Invalid_Document,
          Mal, False),
         (A ("/Subtype /Widget /Rect [0 0 10 10] /AS /Off /AP << /N << /On 9 0 R >> >>"), St, Success, None, False),
         (A ("/Subtype /Widget /Rect [0 0 10 10] /AS /On /AP << /N << /On 99 0 R >> >>"), St, Invalid_Document,
          Mal, False),
         --  Rectangles and boxes the appearance cannot be mapped onto.
         (A ("/Subtype /Square /Rect [0 0 1] /AP << /N 9 0 R >>"), St, Invalid_Document,
          Diagnostics.Resource_Invalid, False),
         (A ("/Subtype /Square /Rect [0 0 1] /AP << /N 9 0 R >>"), BE, Incomplete_Rendering,
          Diagnostics.Resource_Invalid, False),
         (A ("/Subtype /Square /Rect [0 0 0 10] /AP << /N 9 0 R >>"), St, Success, None, False),
         (A ("/Subtype /Square /Rect [0 0 10 10] /AP << /N 12 0 R >>"), St, Success, None, False),
         (A ("/Subtype /Square /Rect [0 0 10000000 10000000] /AP << /N 11 0 R >>"), St, Resource_Limit_Exceeded,
          Diagnostics.Limit_Exceeded, False),
         --  A failing appearance that showed text: dropped with its text in Best_Effort.
         (A ("/Subtype /Square /Rect [0 0 10 10] /AP << /N 10 0 R >>"), St, Invalid_Document,
          Diagnostics.Graphics_State_Unbalanced, False),
         (A ("/Subtype /Square /Rect [0 0 10 10] /AP << /N 10 0 R >>"), BE, Incomplete_Rendering,
          Diagnostics.Graphics_State_Unbalanced, False)];

      procedure Run (Page_Extra : String; Mode : DL.Build_Mode; Expected : Status; Id : Diagnostics.Code;
                     Drawn : Boolean; Label : String)
      is
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         FF.Build (FF.File ("", "/F1 5 0 R", Objects, Page_Extra => Page_Extra, Catalog_Extra => Catalog),
                   List, Messages, Result, Mode, Font_Dir => FF.Fonts_Dir);
         Assert (Result = Expected, Label & ": " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
         Assert (Id = Diagnostics.No_Code or else Messages.Contains (Id), Label & ": no " & Id'Image);
         if Result in Success | Incomplete_Rendering then
            Assert ((DL.Length (List) > 0) = Drawn, Label & ": drawn" & DL.Length (List)'Image);
         end if;
      end Run;
   begin
      for Row of Rows loop
         Run ("/Annots [<< " & Row.Annotation.all & " >>]", Row.Mode, Row.Expected, Row.Id, Row.Drawn,
              Row.Annotation.all & " " & Row.Mode'Image);
      end loop;
      Run ("/Annots 5", DL.Strict, Success, Mal, False, "Annots not an array");
   end Malformed_Annotations;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Navigation_Values'Access,
                        "P12-01 named/explicit destinations, rotated link quads, page labels, outline cycles");
      Register_Routine (T, Navigation_Edges'Access,
                        "P12-01 fit modes, refused and unreadable destinations, label limits, link and outline errors");
      Register_Routine (T, Fixed_Appearances'Access,
                        "P12-02 NoZoom keeps its size at every resolution, NoRotate its orientation; tiles agree");
      Register_Routine (T, Appearances'Access,
                        "P12-02 normal appearances, AS, Matrix/BBox to Rect, Hidden/NoView/Print, missing AP");
      Register_Routine (T, Malformed_Annotations'Access,
                        "P12-02 malformed annotation entries, states, rectangles and failing appearances");
      Register_Routine (T, Synthesized_Appearances'Access,
                        "P12-02 appearances drawn from Link, shape, line, Ink, markup and Widget entries");
      Register_Routine (T, Form_Fields'Access,
                        "P12-03 field hierarchy and values, password withheld, signatures unverified, nothing filled");
      Register_Routine (T, Optional_Content'Access,
                        "P12-04 BaseState/ON/OFF, usage, four OCMD policies, hidden state, VE/zoom explicit");
      Register_Routine (T, Optional_Content_Edges'Access,
                        "P12-04 unreadable configurations and memberships, OCMD member forms, a direct group");
      Register_Routine (T, Visible_Image_OC'Access, "P12-04 a visible image XObject with /OC is drawn");
      Register_Routine (T, Active_Content'Access,
                        "P12-05 JavaScript/OpenAction/Launch/URI/GoToR/XFA/attachments inert, static content correct");
   end Register_Tests;

end Pdflib.Testing.Test_Navigation;
