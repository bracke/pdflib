separate (Pdflib.Testing.Test_Navigation)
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

   --  Named destinations: legacy /Dests by name, then the name tree.
   procedure Named_Destinations is

      --  beta, zeta, bad, badmode and an absent name.
      procedure Other_Names is
      begin
         Nav.Find_Destination (Doc, Bytes ("beta"), Target, Messages, Result);
         Assert (Target.Valid and then Target.Page = 3 and then Target.Mode = Nav.Fit_H
                 and then Near (Target.Top.Value, 30.0), "dictionary value with /D");
         Nav.Find_Destination (Doc, Bytes ("zeta"), Target, Messages, Result);
         Assert (Target.Valid and then Target.Mode = Nav.Fit_BV and then not Target.Left.Present,
                 "a kid with wrong Limits is still searched; null operand");
         Nav.Find_Destination (Doc, Bytes ("bad"), Target, Messages, Result);
         Assert (Result = Success and then not Target.Valid
                 and then Messages.Contains (Diagnostics.Destination_Invalid),
                 "missing page");
         Nav.Find_Destination (Doc, Bytes ("badmode"), Target, Messages, Result);
         Assert (not Target.Valid, "unknown fit mode");
         Nav.Find_Destination (Doc, Bytes ("nothing"), Target, Messages, Result);
         Assert (Result = Success and then not Target.Valid, "absent name");
      end Other_Names;
   begin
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
      Other_Names;
   end Named_Destinations;

   --  Page labels from the number tree.
   procedure Page_Labels is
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
   end Page_Labels;

   --  The outline: titles, levels, targets, styles and reported defects.
   procedure Outline_Items is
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
   end Outline_Items;

   --  Links on the rotated page in canonical space.
   procedure Rotated_Links is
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
   end Rotated_Links;
begin
   Open (Data, Doc);
   Named_Destinations;
   --  Page labels from the number tree.
   Page_Labels;

   --  Outline.
   Outline_Items;

   --  Links on the rotated page.
   Rotated_Links;
end Navigation_Values;
