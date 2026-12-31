with Ada.Containers.Vectors;
with Ada.Characters.Conversions;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Strings.Wide_Wide_Fixed;
with Ada.Strings.Wide_Wide_Unbounded;
with AUnit.Assertions;
with Pdflib.Annotations;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Layers;
with Pdflib.Limits;
with Pdflib.Navigation;
with Pdflib.Page_Copies;
with Pdflib.Pages;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Page_Copies is

   use AUnit.Assertions;
   use Ada.Strings.Wide_Wide_Unbounded;
   use type Byte;

   package Copies renames Pdflib.Page_Copies;
   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte);

   Received : Byte_Vectors.Vector;

   procedure Collect (Data : Byte_Array) is
   begin
      for B of Data loop
         Received.Append (B);
      end loop;
   end Collect;

   function Bytes_Of (V : Byte_Vectors.Vector) return Byte_Array is ([for I in 1 .. Natural (V.Length) => V (I)]);

   function Has (Part : String) return Boolean is
     (Ada.Strings.Fixed.Index ([for B of Bytes_Of (Received) => Character'Val (B)], Part) > 0);

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D47 page copies");
   end Name;

   Third_Note : aliased constant String := "<< /Type /Annot /Subtype /Text /Rect [5 5 25 25] /Contents (Third) >>";

   --  Three pages of widths 100 (inherited with the font resources), 200 and 300. Page 1 links to page 2,
   --  page 2 holds a text field, and page 3's note sits in an object stream behind a cross-reference stream.
   function Three return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R /AcroForm 20 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 /MediaBox [0 0 100 50]"
                & " /Resources << /Font << /F1 10 0 R >> >> >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /Contents 6 0 R /Annots [9 0 R] >>");
      W.Object (4, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 50] /Contents 7 0 R /Annots [21 0 R] >>");
      W.Object (5, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 50] /Contents 8 0 R /Annots [11 0 R] >>");
      W.Stream (6, "", "0 0 10 10 re f % one");
      W.Stream (7, "", "% two");
      W.Stream (8, "", "% three");
      W.Object (9, "<< /Type /Annot /Subtype /Link /Rect [0 0 10 10] /Dest [4 0 R /Fit] >>");
      W.Object (10, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>");
      W.Object_Stream (12, 11, [Third_Note'Access]);
      W.Object (20, "<< /Fields [21 0 R] /DA (/Helv 0 Tf 0 g) >>");
      W.Object (21, "<< /FT /Tx /T (Name) /Type /Annot /Subtype /Widget /Rect [10 10 90 30] /P 4 0 R /V (Ada) >>");
      W.Stream_Xref (22, " /Root 1 0 R");
      return W.Bytes;
   end Three;

   --  One page, 400 wide, with a note.
   function One return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 60] /Annots [4 0 R] >>");
      W.Object (4, "<< /Type /Annot /Subtype /Text /Rect [1 1 21 21] /Contents (Bee) >>");
      W.Classic_Xref ("<< /Size 5 /Root 1 0 R >>");
      return W.Bytes;
   end One;

   function Choice (Page : Positive; Source : Copies.Source_Number := 1; Turn : Copies.Quarter_Turns := 0)
                    return Copies.Page_Choice is
     ((Source => Source, Page => Page, Turn => Turn, others => <>));


   procedure Open (Doc : in out Documents.Document; Data : Byte_Array) is
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Repair => False);
      Assert (Result = Success and then not Doc.Was_Repaired, "the document opens strictly " & Result'Image);
   end Open;

   --  Three pages labelled i, ii and A-5, page 2 turned 90 degrees, an outline "Part" holding "One" (a /Dest),
   --  "Two" (a GoTo action) and "Three", and the named destination "third".
   function Labelled return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R /PageLabels << /Nums [0 << /S /r >> 2 << /S /D /P (A-) /St 5 >>]"
                & " >> /Outlines 10 0 R /Names << /Dests 20 0 R >> >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 /MediaBox [0 0 100 100] >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R >>");
      W.Object (4, "<< /Type /Page /Parent 2 0 R /Rotate 90 >>");
      W.Object (5, "<< /Type /Page /Parent 2 0 R >>");
      W.Object (10, "<< /Type /Outlines /First 11 0 R /Last 11 0 R /Count 4 >>");
      W.Object (11, "<< /Title (Part) /Parent 10 0 R /First 12 0 R /Last 14 0 R /Count 3 >>");
      W.Object (12, "<< /Title (One) /Parent 11 0 R /Next 13 0 R /Dest [3 0 R /Fit] >>");
      W.Object (13, "<< /Title (Two) /Parent 11 0 R /Prev 12 0 R /Next 14 0 R /A << /S /GoTo /D [4 0 R /Fit] >> >>");
      W.Object (14, "<< /Title (Three) /Parent 11 0 R /Prev 13 0 R /Dest [5 0 R /Fit] >>");
      W.Object (20, "<< /Names [(third) [5 0 R /Fit]] >>");
      W.Classic_Xref ("<< /Size 21 /Root 1 0 R >>");
      return W.Bytes;
   end Labelled;

   --  The copy's page rotations, labels, and outline titles with their pages, as text.
   function Navigation_Of return Wide_Wide_String is
      Doc : Documents.Document;
      Page : Pages.Page_Descriptor;
      Result : Status;
      Seen : Unbounded_Wide_Wide_String;
      Label : Unbounded_Wide_Wide_String;
      Has : Boolean;
      Messages : Diagnostics.Diagnostic_List;
      Items : Navigation.Outline_List;
      function Image (N : Integer) return Wide_Wide_String is
        (Ada.Strings.Wide_Wide_Fixed.Trim (N'Wide_Wide_Image, Ada.Strings.Left));
   begin
      Open (Doc, Bytes_Of (Received));
      for I in 1 .. Pages.Count (Doc) loop
         Pages.Get (Doc, I, Page, Result);
         Navigation.Get_Page_Label (Doc, I, Label, Has, Messages, Result);
         Append (Seen, Image (Page.Rotation) & ":" & (if Has then To_Wide_Wide_String (Label) else "-") & " ");
      end loop;
      Navigation.Get_Outline (Doc, Items, Messages, Result);
      Assert (Result = Success, "outline " & Result'Image);
      Append (Seen, "|");
      for I in 1 .. Items.Length loop
         Append (Seen, " " & Image (Items.Element (I).Level) & To_Wide_Wide_String (Items.Element (I).Title.Text)
                 & Image (Items.Element (I).Target.Destination.Page));
      end loop;
      return To_Wide_Wide_String (Seen);
   end Navigation_Of;

   procedure Expect (Expected : Wide_Wide_String) is
      Got : constant Wide_Wide_String := Navigation_Of;
   begin
      Assert (Got = Expected, "navigation " & Ada.Characters.Conversions.To_String (Got));
   end Expect;

   --  Pages turned by quarter turns keep their labels; the outline keeps the entries of kept pages.
   procedure Test_Navigation (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc, Again, Other : Documents.Document;
      Result : Status;
      Target : Navigation.Destination;
      Messages : Diagnostics.Diagnostic_List;
   begin
      Open (Doc, Labelled);
      Received.Clear;
      Copies.Write (Doc, [Choice (3), Choice (2, Turn => 2), Choice (1, Turn => 1)], Collect'Access, Result);
      Assert (Result = Success, "turned " & Result'Image);
      Expect ("0:A-5 270:ii 90:i | 1Part0 2One3 2Two2 2Three1");
      Received.Clear;
      Copies.Write (Doc, [Choice (3), Choice (1)], Collect'Access, Result);
      Assert (Result = Success, "reordered " & Result'Image);
      Expect ("0:A-5 0:i | 1Part0 2One2 2Three1");
      declare
         Copy : Documents.Document;
      begin
         Open (Copy, Bytes_Of (Received));
         Navigation.Find_Destination (Copy, [for C of String'("third") => Byte (Character'Pos (C))], Target,
                                      Messages, Result);
         Assert (Result = Success and then Target.Valid and then Target.Page = 1, "the named destination");
      end;
      Received.Clear;
      Copies.Write (Doc, [Choice (2)], Collect'Access, Result);
      Assert (Result = Success, "one page " & Result'Image);
      Expect ("90:ii | 1Part0 2Two1");
      Open (Other, One);
      Received.Clear;
      Copies.Write (Doc, Other, [Choice (1), Choice (1, 2), Choice (2)], Collect'Access, Result);
      Assert (Result = Success, "merged " & Result'Image);
      Expect ("0:i 0:1 90:ii | 1Part0 2One1 2Two3");
      Open (Again, Labelled);
      Received.Clear;
      Copies.Write (Doc, Again, [Choice (3), Choice (1, 2)], Collect'Access, Result);
      Assert (Result = Success, "two outlines " & Result'Image);
      Expect ("0:A-5 0:i | 1Part0 2Three1 1Part0 2One2");
   end Test_Navigation;

   --  Cropped pages keep the new box, turned or not; a given outline replaces the document's.
   procedure Test_Crop_And_Outline (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use type Pdflib.Geometry.Rectangle;
      Doc, Copy : Documents.Document;
      Result : Status;
      Page : Pages.Page_Descriptor;
      Box : constant Pdflib.Geometry.Rectangle := ((10.0, 20.0), (60.0, 90.0));
      Given : Copies.Outline_Vectors.Vector;
      Bad_Box : Copies.Choice_Vectors.Vector;
      function Cropped (Page : Positive; Turn : Copies.Quarter_Turns := 0) return Copies.Page_Choice is
        ((Source => 1, Page => Page, Turn => Turn, Cropped => True, Crop => Box, others => <>));
   begin
      Open (Doc, Labelled);
      Given.Append (Copies.Outline_Entry'(To_Unbounded_Wide_Wide_String ("Intro"), 1, 1, True));
      Given.Append (Copies.Outline_Entry'(To_Unbounded_Wide_Wide_String ("Del " & Wide_Wide_Character'Val (16#394#)),
                                          1, 0, True));
      Given.Append (Copies.Outline_Entry'(To_Unbounded_Wide_Wide_String ("Sub"), 2, 2, True));
      Received.Clear;
      Copies.Write (Doc, [Cropped (1), Cropped (2, Turn => 1), Choice (3)], Collect'Access, Result,
                    Outline => Given, Replace_Outline => True);
      Assert (Result = Success, "cropped " & Result'Image);
      Expect ("0:i 180:ii 0:A-5 | 1Intro1 1Del " & Wide_Wide_Character'Val (16#394#) & "0 2Sub2");
      Open (Copy, Bytes_Of (Received));
      Pages.Get (Copy, 1, Page, Result);
      Assert (Page.Boxes (Pages.Crop_Box) = Box and then Page.Width = 50.0 and then Page.Height = 70.0,
              "the crop box");
      Pages.Get (Copy, 2, Page, Result);
      --  Page 2 was turned 90 degrees and is turned 90 more: upside down, 50 by 70.
      Assert (Page.Boxes (Pages.Crop_Box) = Box and then Page.Rotation = 180 and then Page.Width = 50.0
              and then Page.Height = 70.0, "a turned crop box");
      Pages.Get (Copy, 3, Page, Result);
      Assert (Page.Width = 100.0, "an uncropped page");
      Received.Clear;
      Copies.Write (Doc, [Choice (1), Choice (2)], Collect'Access, Result, Replace_Outline => True);
      Assert (Result = Success, "no outline " & Result'Image);
      Expect ("0:i 90:ii |");
      Bad_Box.Append (Copies.Page_Choice'(Source => 1, Page => 1, Turn => 0, Cropped => True,
                                          Crop => ((10.0, 20.0), (10.0, 90.0)), others => <>));
      Given.Append (Copies.Outline_Entry'(To_Unbounded_Wide_Wide_String ("Deep"), 4, 1, True));
      Received.Clear;
      Copies.Write (Doc, Bad_Box, Collect'Access, Result);
      Assert (Result = Invalid_Argument and then Received.Is_Empty, "an empty crop box " & Result'Image);
      Received.Clear;
      Copies.Write (Doc, [Choice (1)], Collect'Access, Result, Outline => Given, Replace_Outline => True);
      Assert (Result = Invalid_Argument and then Received.Is_Empty, "a level skipped " & Result'Image);
      Given.Delete_Last;
      Given.Append (Copies.Outline_Entry'(To_Unbounded_Wide_Wide_String ("Far"), 1, 2, True));
      Received.Clear;
      Copies.Write (Doc, [Choice (1)], Collect'Access, Result, Outline => Given, Replace_Outline => True);
      Assert (Result = Invalid_Argument and then Received.Is_Empty, "an entry beyond the pages " & Result'Image);
   end Test_Crop_And_Outline;

   --  The widths of the copy's pages, and its annotations' text page by page.
   procedure Check_Copy (Widths : Copies.Choice_Vectors.Vector; Expected : Wide_Wide_String) is
      Doc : Documents.Document;
      Page : Pages.Page_Descriptor;
      Result : Status;
   begin
      Open (Doc, Bytes_Of (Received));
      Assert (Pages.Count (Doc) = Natural (Widths.Length), "the copy has" & Pages.Count (Doc)'Image & " pages");
      for I in 1 .. Natural (Widths.Length) loop
         Pages.Get (Doc, I, Page, Result);
         Assert (Result = Success and then abs (Page.Width - Long_Float (Widths (I).Page)) < 0.01,
                 "page" & I'Image & " is" & Page.Width'Image & " wide, expected" & Widths (I).Page'Image);
      end loop;
      declare
         Seen : Unbounded_Wide_Wide_String;
         List : Annotations.Annotation_List;
         Messages : Diagnostics.Diagnostic_List;
      begin
         for I in 1 .. Natural (Widths.Length) loop
            Annotations.Get_Annotations (Doc, I, List, Messages, Result);
            Assert (Result = Success, "annotations of page" & I'Image & " " & Result'Image);
            Append (Seen, "|");
            for J in 1 .. List.Length loop
               Append (Seen, List.Element (J).Contents.Text);
               Append (Seen, ";");
            end loop;
         end loop;
         Assert (To_Wide_Wide_String (Seen) = Expected, "annotations " & Natural'Image (Length (Seen)));
      end;
   end Check_Copy;

   --  Pages 3 and 1 of three: the inherited box and font come along, page 2's content does not, and the
   --  link to page 2 goes nowhere.
   procedure Test_Reorder (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc : Documents.Document;
      Result : Status;
   begin
      Open (Doc, Three);
      Received.Clear;
      Copies.Write (Doc, [Choice (3), Choice (1)], Collect'Access, Result);
      Assert (Result = Success, "write " & Result'Image);
      Assert (Has ("% three") and then Has ("% one") and then not Has ("% two"), "only the chosen contents");
      Assert (Has ("/F1 ") and then Has ("/Dest [null /Fit]"), "the inherited font, and the link to page 2");
      Assert (Has ("/Fields[ "), "the form is kept");
      Check_Copy ([Choice (300), Choice (100)], "|Third;|;");
   end Test_Reorder;

   --  Page 2 of three, page 1 of another and page 1 of the first again.
   procedure Test_Merge (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc, Other : Documents.Document;
      Result : Status;
   begin
      Open (Doc, Three);
      Open (Other, One);
      Received.Clear;
      Copies.Write (Doc, Other, [Choice (2), Choice (1, 2), Choice (1)], Collect'Access, Result);
      Assert (Result = Success, "merge " & Result'Image);
      Check_Copy ([Choice (200), Choice (400), Choice (100)], "|;|Bee;|;");
      Received.Clear;
      Copies.Write (Doc, Doc, [Choice (1), Choice (2, 2)], Collect'Access, Result);
      Assert (Result = Success, "the same document twice " & Result'Image);
      Check_Copy ([Choice (100), Choice (200)], "|;|;");
   end Test_Merge;

   procedure Refuse (Expect : Status; Pages : Copies.Choice_Vectors.Vector; Second_Open : Boolean := True) is
      Doc, Other : Documents.Document;
      Result : Status;
   begin
      Open (Doc, Three);
      if Second_Open then
         Open (Other, One);
      end if;
      Received.Clear;
      Copies.Write (Doc, Other, Pages, Collect'Access, Result);
      Assert (Result = Expect, "refusal " & Result'Image & ", expected " & Expect'Image);
      Assert (Received.Is_Empty, "a refusal emits nothing");
   end Refuse;

   procedure Test_Refusals (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc : Documents.Document;
      Result : Status;
   begin
      Refuse (Invalid_Argument, Copies.Choice_Vectors.Empty_Vector);
      Refuse (Invalid_Argument, [Choice (4)]);
      Refuse (Invalid_Argument, [Choice (2, 2)]);
      Refuse (Invalid_Argument, [Choice (1), Choice (1)]);
      Refuse (Invalid_State, [Choice (1, 2)], Second_Open => False);
      Open (Doc, Three);
      Copies.Write (Doc, [Choice (1, 2)], Collect'Access, Result);
      Assert (Result = Invalid_Argument, "one document has no second source " & Result'Image);
      Copies.Write (Doc, Doc, [Choice (1), Choice (1, 2)], Collect'Access, Result);
      Assert (Result = Invalid_Argument, "the same page of one document twice " & Result'Image);
   end Test_Refusals;

   --  Blank pages between and after copied ones: their sizes, an empty page that draws nothing, the labels of
   --  their places, and the outline still pointing at the copied pages (D59).
   --  A page drawing one rectangle in each of two layers named First and Second, which /D sets as Settings says.
   function Layered (First, Second, Settings : String) return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R /OCProperties << /OCGs [5 0 R 6 0 R] /D << " & Settings
                & " >> >> >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Contents 4 0 R"
                & " /Resources << /Properties << /A 5 0 R /B 6 0 R >> >> >>");
      W.Stream (4, "", "/OC /A BDC 0 0 10 10 re f EMC /OC /B BDC 20 0 10 10 re f EMC");
      W.Object (5, "<< /Type /OCG /Name (" & First & ") >>");
      W.Object (6, "<< /Type /OCG /Name (" & Second & ") >>");
      W.Classic_Xref ("<< /Size 7 /Root 1 0 R >>");
      return W.Bytes;
   end Layered;

   --  The layers of Doc as "name:on" or "name:off", in order.
   function Layer_States (Doc : Documents.Document) return String is
      List : Pdflib.Layers.Layer_List;
      Messages : Diagnostics.Diagnostic_List;
      Result : Status;
      Text : Ada.Strings.Unbounded.Unbounded_String;
   begin
      Pdflib.Layers.Get_Layers (Doc, List, Messages, Result);
      Assert (Result = Success, "layers " & Result'Image);
      for I in 1 .. List.Length loop
         Ada.Strings.Unbounded.Append
           (Text, Ada.Characters.Conversions.To_String (To_Wide_Wide_String (List.Element (I).Name))
            & (if List.Element (I).Initially_On then ":on " else ":off "));
      end loop;
      return Ada.Strings.Unbounded.To_String (Text);
   end Layer_States;

   procedure Test_Layers (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      One, Two, Copy : Documents.Document;
      Result : Status;
   begin
      Open (One, Layered ("X", "Y", "/OFF [5 0 R]"));
      Open (Two, Layered ("P", "Q", "/BaseState /OFF /ON [5 0 R]"));
      Received.Clear;
      Copies.Write (One, [Choice (1)], Collect'Access, Result);
      Assert (Result = Success, "a copy " & Result'Image);
      Open (Copy, Bytes_Of (Received));
      Assert (Layer_States (Copy) = "X:off Y:on ", "the copy keeps the layers: " & Layer_States (Copy));
      Received.Clear;
      Copies.Write (One, Two, [Choice (1), (Source => 2, Page => 1, others => <>)], Collect'Access, Result);
      Assert (Result = Success, "a merged copy " & Result'Image);
      Documents.Close (Copy);
      Open (Copy, Bytes_Of (Received));
      Assert (Layer_States (Copy) = "X:off Y:on P:on Q:off ",
              "each document's layers start as they did: " & Layer_States (Copy));
   end Test_Layers;

   procedure Test_Blank (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc, Copy : Documents.Document;
      Result : Status;
      Page : Pages.Page_Descriptor;
      Wide : constant Copies.Page_Choice := (Blank => True, Size => (200.0, 100.0), others => <>);
      Letter : constant Copies.Page_Choice := (Blank => True, others => <>);
      Tiny : constant Copies.Page_Choice := (Blank => True, Size => (2.0, 100.0), others => <>);
   begin
      Open (Doc, Labelled);
      Received.Clear;
      Copies.Write (Doc, [Choice (1), Wide, Choice (3), Letter, Letter], Collect'Access, Result);
      Assert (Result = Success, "blank pages " & Result'Image);
      Expect ("0:i 0:2 0:A-5 0:4 0:5 | 1Part0 2One1 2Three3");
      Open (Copy, Bytes_Of (Received));
      Pages.Get (Copy, 2, Page, Result);
      Assert (Result = Success and then Page.Width = 200.0 and then Page.Height = 100.0, "the wide blank's size");
      Pages.Get (Copy, 5, Page, Result);
      Assert (Result = Success and then Page.Width = 612.0 and then Page.Height = 792.0, "a letter-sized blank");
      declare
         List : Display_Lists.Display_List;
         Messages : Diagnostics.Diagnostic_List;
      begin
         Display_Lists.Build (List, Copy, 2, Messages, Result);
         Assert (Result = Success and then Display_Lists.Length (List) = 0, "a blank page draws nothing");
      end;
      Received.Clear;
      Copies.Write (Doc, [Choice (1), Tiny], Collect'Access, Result);
      Assert (Result = Invalid_Argument and then Received.Is_Empty, "a blank page too small " & Result'Image);
   end Test_Blank;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Reorder'Access, "D47-01 chosen pages in a new order");
      Register_Routine (T, Test_Merge'Access, "D47-02 pages of two documents merged");
      Register_Routine (T, Test_Refusals'Access, "D47-03 refusals emit nothing");
      Register_Routine (T, Test_Navigation'Access, "D48-01 turned pages, labels, outlines and named destinations");
      Register_Routine (T, Test_Crop_And_Outline'Access, "D49-01 crop boxes and a given outline");
      Register_Routine (T, Test_Blank'Access, "D59-01 blank pages");
      Register_Routine (T, Test_Layers'Access, "D71-01 copies keep each document's layers and their settings");
   end Register_Tests;

end Pdflib.Testing.Test_Page_Copies;
