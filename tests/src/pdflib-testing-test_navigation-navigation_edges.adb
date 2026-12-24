separate (Pdflib.Testing.Test_Navigation)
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

   --  Fit modes and the operands they take; refused and unreadable destinations.
   procedure Fit_Modes is
   begin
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
   end Fit_Modes;

   --  Page labels: not a dictionary, past the label limit, an unknown style, a prefix only.
   procedure Bad_Labels is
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
   end Bad_Labels;

   --  Outline: an invalid title and a /Next that is not a reference.
   procedure Bad_Outline is
      Items : Nav.Outline_List;
   begin
      Nav.Get_Outline (Doc, Items, Messages, Result);
      Assert (Result = Success and then Items.Length = 1, "one item:" & Items.Length'Image);
      Assert (Messages.Contains (Diagnostics.Text_Invalid_Unicode)
              and then Messages.Contains (Diagnostics.Object_Malformed),
              "invalid title and Next reported");
   end Bad_Outline;

   --  Links: unusable rectangles and QuadPoints, dictionary destinations, malformed actions.
   procedure Bad_Links is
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
   end Bad_Links;

   --  Features: /OpenAction as a destination, /AF attachments.
   procedure Open_Action_And_Files is
      Features : Nav.Document_Features;
   begin
      Nav.Get_Features (Doc, Features, Messages, Result);
      Assert (Result = Success and then Features.Open_Action.Kind = Nav.Internal_Destination
              and then Features.Open_Action.Destination.Page = 1 and then Features.Embedded_Files,
              "OpenAction destination and AF");
   end Open_Action_And_Files;

   --  Every query cancelled before it starts.
   procedure Cancelled_Queries is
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
   end Cancelled_Queries;

   --  Values that cannot be read fail the query.
   procedure Unreadable_Values is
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
   end Unreadable_Values;
begin
   Open (Data, Doc);
   Fit_Modes;
   --  Page labels: not a dictionary, numbers past the label limit, an unknown style, a prefix only.
   Bad_Labels;

   --  Outline: an invalid title and a /Next that is not a reference.
   Bad_Outline;

   --  Links: unusable rectangles and QuadPoints, dictionary destinations and malformed actions.
   Bad_Links;

   --  Features: /OpenAction as a destination, /AF attachments.
   Open_Action_And_Files;

   --  Cancelled before the query.
   Cancelled_Queries;

   --  Values that cannot be read fail the query.
   Unreadable_Values;
end Navigation_Edges;
