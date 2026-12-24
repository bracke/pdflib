with Ada.Strings.Wide_Wide_Unbounded;
with AUnit.Assertions;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Test_Support;
with Pdflib.Limits;
with Pdflib.Metadata;
with Pdflib.Pages;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Pages is
   use AUnit.Assertions;
   use Pdflib.Internal.Test_Support;
   use Pdflib.Testing.Writer;
   use Ada.Strings.Wide_Wide_Unbounded;
   use type Pdflib.Metadata.Date_Precision;
   use type Pdflib.Metadata.Zone_Kind;
   use type Pdflib.Metadata.Text_Encoding;
   use type Pdflib.Metadata.Trapped_Value;
   use type Pdflib.Internal.Objects.Reference;
   use type Pdflib.Internal.Objects.Object_Number;
   use type Pdflib.Geometry.Point;
   use type Pdflib.Geometry.Rectangle;
   use type Pdflib.Metadata.Pdf_Version;

   package Obj renames Pdflib.Internal.Objects;
   package Diag renames Pdflib.Diagnostics;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P05 catalog, pages and metadata");
   end Name;

   LF : constant Character := Character'Val (10);

   function Near (A, B : Long_Float) return Boolean is (abs (A - B) <= 1.0E-9 * Long_Float'Max (1.0, abs B));

   function Near (A, B : Geometry.Point) return Boolean is (Near (A.X, B.X) and then Near (A.Y, B.Y));

   --  A file whose objects are given as (number, body) and whose catalog is 1.
   type String_Access is access constant String;
   type Body_List is array (Positive range <>) of String_Access;

   function File (Numbers : Body_List; Bodies : Body_List; Trailer_Extra : String := "") return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      for K in Numbers'Range loop
         W.Object (Positive'Value (Numbers (K).all), Bodies (K).all);
      end loop;
      W.Classic_Xref ("<< /Size 100 /Root 1 0 R " & Trailer_Extra & " >>");
      return W.Bytes;
   end File;

   function S (Text : String) return String_Access is (new String'(Text));

   Catalog : constant String := "<< /Type /Catalog /Pages 2 0 R >>";

   --  A one-page document whose page dictionary entries are Page_Extra.
   function One_Page (Page_Extra : String; Root_Extra : String := "/MediaBox [0 0 612 792]") return Byte_Array is
     (File ([S ("1"), S ("2"), S ("3")],
            [S (Catalog), S ("<< /Type /Pages /Kids [3 0 R] /Count 1 " & Root_Extra & " >>"),
             S ("<< /Type /Page /Parent 2 0 R " & Page_Extra & " >>")]));

   --  Opens Data without repair (SPECIFICATION D28), so structure errors stay failures.
   function Open_Status (Data : Byte_Array; Profile : Limits.Limit_Profile := Limits.Default_Profile) return Status
   is
      Doc : Documents.Document;
      R   : Status;
   begin
      Documents.Open_Memory (Doc, Data, Profile, R, Repair => False);
      return R;
   end Open_Status;

   function Page_Status (Data : Byte_Array; Index : Positive := 1;
                         Profile : Limits.Limit_Profile := Limits.Default_Profile) return Status is
      Doc  : Documents.Document;
      Page : Pages.Page_Descriptor;
      R    : Status;
   begin
      Documents.Open_Memory (Doc, Data, Profile, R);
      Assert (R = Success, "open for page query: " & R'Image);
      Pages.Get (Doc, Index, Page, R);
      return R;
   end Page_Status;

   procedure Get_Page (Data : Byte_Array; Page : out Pages.Page_Descriptor; Index : Positive := 1) is
      Doc : Documents.Document;
      R   : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, R);
      Assert (R = Success, "open: " & R'Image);
      Pages.Get (Doc, Index, Page, R);
      Assert (R = Success, "page: " & R'Image);
   end Get_Page;

   ------------------------------------------------------------------

   procedure Order_And_Inheritance (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data : constant Byte_Array :=
        File ([S ("1"), S ("2"), S ("5"), S ("7"), S ("4"), S ("3"), S ("10")],
              [S (Catalog),
               S ("<< /Type /Pages /Kids [5 0 R 3 0 R] /Count 3 /MediaBox [0 0 612 792] >>"),
               S ("<< /Type /Pages /Parent 2 0 R /Kids [7 0 R 4 0 R] /Count 2 /Rotate 90 /Resources 10 0 R"
                  & " /MediaBox [0 0 200 100] >>"),
               S ("<< /Type /Page /Parent 5 0 R >>"),
               S ("<< /Type /Page /Parent 5 0 R /MediaBox [0 0 50 60] /Rotate 0 >>"),
               S ("<< /Type /Page /Parent 2 0 R /Resources 10 0 R /CropBox [10 10 100 100] >>"),
               S ("<< /Font << >> >>")]);
      Doc  : Documents.Document;
      Page : Pages.Page_Descriptor;
      R    : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, R);
      Assert (R = Success, "open: " & R'Image);
      Assert (Pages.Count (Doc) = 3, "three pages");
      declare
         State : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
         P1    : constant Internal.Page_Tree.Page_Entry := Internal.Page_Tree.Element (State.Pages, 1);
         P2    : constant Internal.Page_Tree.Page_Entry := Internal.Page_Tree.Element (State.Pages, 2);
         P3    : constant Internal.Page_Tree.Page_Entry := Internal.Page_Tree.Element (State.Pages, 3);
      begin
         Assert (P1.Ref.Number = 7 and then P2.Ref.Number = 4 and then P3.Ref.Number = 3,
                 "tree order, not object-number order");
         Assert (Obj.Reference_Value (P1.Resources) = (10, 0) and then Obj.Reference_Value (P3.Resources) = (10, 0),
                 "shared resources node inherited and referenced");
         Assert (Obj.Is_Null (P2.Crop_Box), "no CropBox on page 2");
      end;
      Pages.Get (Doc, 1, Page, R);
      Assert (R = Success and then Page.Rotation = 90, "rotation inherited");
      Assert (Geometry.Width (Page.Boxes (Pages.Media_Box)) = 200.0, "MediaBox from nearest ancestor");
      Assert (Page.Width = 100.0 and then Page.Height = 200.0, "rotated canonical size");
      Pages.Get (Doc, 2, Page, R);
      Assert (R = Success and then Page.Rotation = 0, "own Rotate overrides inherited");
      Assert (Geometry.Width (Page.Boxes (Pages.Media_Box)) = 50.0, "own MediaBox");
      Pages.Get (Doc, 3, Page, R);
      Assert (R = Success and then Geometry.Width (Page.Boxes (Pages.Media_Box)) = 612.0, "root MediaBox");
      Assert (Geometry.Width (Page.Boxes (Pages.Crop_Box)) = 90.0, "own CropBox");
      Assert (Page.Boxes (Pages.Trim_Box) = Page.Boxes (Pages.Crop_Box), "TrimBox defaults to CropBox");
      Pages.Get (Doc, 4, Page, R);
      Assert (R = Invalid_Argument, "page beyond count");
   end Order_And_Inheritance;

   procedure Structural_Errors (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Box : constant String := "/MediaBox [0 0 612 792]";
   begin
      --  Cycle: a node lists its ancestor.
      Assert (Open_Status (File ([S ("1"), S ("2"), S ("3")],
                                 [S (Catalog), S ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
                                  S ("<< /Type /Pages /Parent 2 0 R /Kids [2 0 R] /Count 1 >>")]))
              = Invalid_Document, "page-tree cycle accepted");
      --  Repair (SPECIFICATION D28) finds no page object in it: the failure stands.
      declare
         Doc : Documents.Document;
         R   : Status;
      begin
         Documents.Open_Memory
           (Doc, File ([S ("1"), S ("2"), S ("3")],
                       [S (Catalog), S ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
                        S ("<< /Type /Pages /Parent 2 0 R /Kids [2 0 R] /Count 1 >>")]), Limits.Default_Profile, R);
         Assert (R = Invalid_Document and then Documents.Open_Diagnostics (Doc).Contains (Diag.Page_Tree_Invalid),
                 "D28: page-tree cycle without page objects: " & R'Image);
      end;
      --  Same page twice.
      Assert (Open_Status (File ([S ("1"), S ("2"), S ("3")],
                                 [S (Catalog), S ("<< /Type /Pages /Kids [3 0 R 3 0 R] /Count 2 >>"),
                                  S ("<< /Type /Page /Parent 2 0 R " & Box & " >>")]))
              = Invalid_Document, "shared page node accepted");
      --  Count mismatch is a warning; the index holds the pages found.
      declare
         Doc : Documents.Document;
         R   : Status;
      begin
         Documents.Open_Memory
           (Doc, File ([S ("1"), S ("2"), S ("3")],
                       [S (Catalog), S ("<< /Type /Pages /Kids [3 0 R] /Count 2147483647 >>"),
                        S ("<< /Type /Page /Parent 2 0 R " & Box & " >>")]), Limits.Default_Profile, R);
         Assert (R = Success and then Pages.Count (Doc) = 1, "pages found, not Count");
         Assert (Documents.Open_Diagnostics (Doc).Contains (Diag.Page_Count_Mismatch), "Count mismatch reported");
         Assert (Documents.Live_Bytes (Doc) < 65_536, "no allocation by Count");
      end;
      --  Wrong /Parent, direct kid, non-array Kids, bad node types, invalid root.
      Assert (Open_Status (File ([S ("1"), S ("2"), S ("3")],
                                 [S (Catalog), S ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
                                  S ("<< /Type /Page /Parent 1 0 R " & Box & " >>")]))
              = Invalid_Document, "wrong Parent accepted");
      Assert (Open_Status (File ([S ("1"), S ("2")],
                                 [S (Catalog), S ("<< /Type /Pages /Kids [<< /Type /Page >>] /Count 1 >>")]))
              = Invalid_Document, "direct kid accepted");
      Assert (Open_Status (File ([S ("1"), S ("2")], [S (Catalog), S ("<< /Type /Pages /Kids 5 /Count 1 >>")]))
              = Invalid_Document, "non-array Kids accepted");
      Assert (Open_Status (File ([S ("1"), S ("2"), S ("3")],
                                 [S (Catalog), S ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
                                  S ("<< /Type /Font /Parent 2 0 R >>")]))
              = Invalid_Document, "kid of the wrong type accepted");
      Assert (Open_Status (File ([S ("1"), S ("2")],
                                 [S ("<< /Type /Catalog /Pages << /Type /Pages /Kids [] >> >>"), S ("1")]))
              = Invalid_Document, "direct Pages root accepted");
      Assert (Open_Status (File ([S ("1"), S ("2")],
                                 [S (Catalog), S ("<< /Type /Page " & Box & " >>")]))
              = Invalid_Document, "Page as root accepted");
      Assert (Open_Status (File ([S ("1"), S ("2")],
                                 [S ("<< /Type /Outlines /Pages 2 0 R >>"), S ("<< /Type /Pages /Kids [] >>")]))
              = Invalid_Document, "catalog of the wrong type accepted");
      --  Depth and page-count limits.
      declare
         P    : Limits.Limit_Profile := Limits.Default_Profile;
         Data : constant Byte_Array :=
           File ([S ("1"), S ("2"), S ("3"), S ("4"), S ("5")],
                 [S (Catalog), S ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
                  S ("<< /Type /Pages /Parent 2 0 R /Kids [4 0 R] /Count 1 >>"),
                  S ("<< /Type /Pages /Parent 3 0 R /Kids [5 0 R] /Count 1 >>"),
                  S ("<< /Type /Page /Parent 4 0 R " & Box & " >>")]);
      begin
         Assert (Open_Status (Data) = Success, "nested tree");
         P.Page_Tree_Depth := 2;
         Assert (Open_Status (Data, P) = Resource_Limit_Exceeded, "depth limit");
         P := Limits.Default_Profile;
         P.Page_Count := 1;
         Assert (Open_Status (One_Page (Box), P) = Success, "page count within limit");
         Assert (Open_Status (File ([S ("1"), S ("2"), S ("3"), S ("4")],
                                    [S (Catalog), S ("<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>"),
                                     S ("<< /Type /Page /Parent 2 0 R >>"), S ("<< /Type /Page /Parent 2 0 R >>")]),
                              P) = Resource_Limit_Exceeded, "page count limit");
      end;
      --  Geometry errors are reported when the page is requested.
      Assert (Page_Status (One_Page ("", "")) = Invalid_Document, "missing MediaBox accepted");
      Assert (Page_Status (One_Page ("/MediaBox [0 0 612]")) = Invalid_Document, "3-element MediaBox accepted");
      Assert (Page_Status (One_Page ("/MediaBox [0 0 0 792]")) = Invalid_Document, "zero-width MediaBox accepted");
      Assert (Page_Status (One_Page ("/MediaBox [0 0 /A 792]")) = Invalid_Document, "non-number box accepted");
      --  A finite coordinate beyond Page_Coordinate_Magnitude is a limit
      --  (the caller may raise it), not a malformed box.
      Assert (Page_Status (One_Page ("/MediaBox [0 0 1000000000 792]")) = Resource_Limit_Exceeded,
              "oversized coordinate accepted");
      Assert (Page_Status (One_Page ("/MediaBox [0 0 1000000000 792]"),
                           Profile => (Limits.Default_Profile with delta Page_Coordinate_Magnitude => 1_000_000_000))
              = Success, "the same page within a raised limit");
      Assert (Page_Status (One_Page ("/MediaBox [0 0 5000000 792] /UserUnit 10")) = Resource_Limit_Exceeded,
              "a scaled page beyond the limit");
      Assert (Page_Status (One_Page ("/CropBox [700 800 900 900]")) = Invalid_Document,
              "CropBox outside MediaBox accepted");
      Assert (Page_Status (One_Page ("/Rotate 45")) = Invalid_Document, "Rotate 45 accepted");
      Assert (Page_Status (One_Page ("/Rotate 90.0")) = Invalid_Document, "real Rotate accepted");
      Assert (Page_Status (One_Page ("/UserUnit 0")) = Invalid_Document, "UserUnit 0 accepted");
      Assert (Page_Status (One_Page ("/UserUnit -1")) = Invalid_Document, "negative UserUnit accepted");
      Assert (Page_Status (One_Page ("/UserUnit 100000")) = Invalid_Document, "huge UserUnit accepted");
      Assert (Page_Status (One_Page ("/UserUnit (2)")) = Invalid_Document, "string UserUnit accepted");
      declare
         Page : Pages.Page_Descriptor;
      begin
         Get_Page (One_Page ("/Rotate -90"), Page);
         Assert (Page.Rotation = 270, "Rotate -90 normalizes to 270");
         Get_Page (One_Page ("/Rotate 450"), Page);
         Assert (Page.Rotation = 90, "Rotate 450 normalizes to 90");
         Get_Page (One_Page ("/MediaBox [612 792 0 0]"), Page);
         Assert (Page.Boxes (Pages.Media_Box).Lower_Left = (0.0, 0.0), "reversed corners normalized");
         Get_Page (One_Page ("/TrimBox [1 2]"), Page);
         Assert (Page.Boxes (Pages.Trim_Box) = Page.Boxes (Pages.Crop_Box), "invalid TrimBox falls back");
      end;
   end Structural_Errors;

   procedure Rotations_And_Coordinates (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      --  MediaBox with a nonzero origin; CropBox [20 30 220 130]: 200 x 100.
      Boxes : constant String := "/MediaBox [10 20 400 500] /CropBox [20 30 220 130]";

      type Corner_Set is array (1 .. 4) of Geometry.Point;
      --  Crop corners: lower-left, lower-right, upper-right, upper-left.
      Corners : constant Corner_Set := [(20.0, 30.0), (220.0, 30.0), (220.0, 130.0), (20.0, 130.0)];
      Page    : Pages.Page_Descriptor;
   begin
      for Turn in 0 .. 3 loop
         declare
            Degrees  : constant Natural := Turn * 90;
            Expected : constant Corner_Set :=
              (case Turn is
                  when 0 => [(0.0, 0.0), (200.0, 0.0), (200.0, 100.0), (0.0, 100.0)],
                  --  90 clockwise: lower-left goes to the top-left of a 100 x 200 page.
                  when 1 => [(0.0, 200.0), (0.0, 0.0), (100.0, 0.0), (100.0, 200.0)],
                  when 2 => [(200.0, 100.0), (0.0, 100.0), (0.0, 0.0), (200.0, 0.0)],
                  when others => [(100.0, 0.0), (100.0, 200.0), (0.0, 200.0), (0.0, 0.0)]);
         begin
            Get_Page (One_Page (Boxes & " /Rotate" & Degrees'Image), Page);
            Assert (Page.Rotation = Degrees, "rotation" & Degrees'Image);
            Assert ((if Turn mod 2 = 0 then Page.Width = 200.0 and then Page.Height = 100.0
                     else Page.Width = 100.0 and then Page.Height = 200.0), "size at" & Degrees'Image);
            for K in Corners'Range loop
               Assert (Near (Geometry.Apply (Page.To_Canonical, Corners (K)), Expected (K)),
                       "corner" & K'Image & " at" & Degrees'Image);
               Assert (Near (Geometry.Apply (Page.From_Canonical, Expected (K)), Corners (K)),
                       "roundtrip corner" & K'Image & " at" & Degrees'Image);
            end loop;
            declare
               Device : constant Geometry.Matrix := Pages.Device_Transform (Page, 144.0);
            begin
               Assert (Near (Geometry.Apply (Device, (0.0, Page.Height)), (0.0, 0.0)), "canonical top-left is origin");
               Assert (Near (Geometry.Apply (Device, (Page.Width, 0.0)), (Page.Width * 2.0, Page.Height * 2.0)),
                       "device scale and y flip");
            end;
         end;
      end loop;
      --  UserUnit scales canonical space.
      Get_Page (One_Page (Boxes & " /UserUnit 2.5"), Page);
      Assert (Page.Width = 500.0 and then Page.Height = 250.0, "UserUnit scaling");
      Assert (Near (Geometry.Apply (Page.To_Canonical, (220.0, 130.0)), (500.0, 250.0)), "UserUnit corner");
      --  Pixel dimensions round outward, exact values stay exact.
      declare
         W, H : Natural;
         R    : Status;
      begin
         Get_Page (One_Page (""), Page);
         Pages.Pixel_Size (Page, 150.0, W, H, R);
         Assert (R = Success and then W = 1_275 and then H = 1_650, "Letter at 150 dpi");
         Get_Page (One_Page ("/MediaBox [0 0 100.5 50.25]"), Page);
         Pages.Pixel_Size (Page, 72.0, W, H, R);
         Assert (W = 101 and then H = 51, "outward rounding");
         Pages.Pixel_Size (Page, 0.0, W, H, R);
         Assert (R = Invalid_Argument, "zero DPI");
         Pages.Pixel_Size (Page, Long_Float'Last, W, H, R);
         Assert (R = Invalid_Argument, "overflowing dimensions");
      end;
      --  Matrix composition order: First, then Second.
      declare
         Scale     : constant Geometry.Matrix := (2.0, 0.0, 0.0, 3.0, 0.0, 0.0);
         Translate : constant Geometry.Matrix := (1.0, 0.0, 0.0, 1.0, 10.0, 20.0);
      begin
         Assert (Near (Geometry.Apply (Geometry.Multiply (Scale, Translate), (1.0, 1.0)), (12.0, 23.0)),
                 "scale then translate");
         Assert (Near (Geometry.Apply (Geometry.Multiply (Translate, Scale), (1.0, 1.0)), (22.0, 63.0)),
                 "translate then scale");
      end;
   end Rotations_And_Coordinates;

   function WW (Text : Wide_Wide_String) return Unbounded_Wide_Wide_String renames To_Unbounded_Wide_Wide_String;

   procedure Metadata_Values (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Pdflib.Metadata;

      function Chr (Code : Natural) return Wide_Wide_Character is (Wide_Wide_Character'Val (Code));
      XMP_Text : constant String :=
        "<?xpacket begin='' id='W5M0MpCehiHzreSzNTczkc9d'?><!DOCTYPE x [<!ENTITY e SYSTEM 'file:///etc/passwd'>]>"
        & "<x:xmpmeta xmlns:x='adobe:ns:meta/'>&e;</x:xmpmeta><?xpacket end='w'?>";
      W   : Writer.Writer;
      Doc : Documents.Document;
      R   : Status;
      Info : Document_Info;
      List : Diagnostics.Diagnostic_List;

      --  The document information strings in each text encoding.
      procedure Info_Texts is
      begin
         Assert (Info.Texts (Title).Text = WW ("Caf" & Chr (16#E9#) & " " & Chr (16#2022#) & Chr (16#0141#)
                                               & Chr (16#20AC#))
                 and then Info.Texts (Title).Encoding = PDF_Doc and then Info.Texts (Title).Valid, "PDFDocEncoding");
         Assert (Info.Texts (Author).Text = WW (Chr (16#E9#) & Chr (16#1F600#))
                 and then Info.Texts (Author).Encoding = UTF_16BE, "UTF-16BE with surrogate pair");
         Assert (Info.Texts (Subject).Text = WW (Chr (16#E9#) & Chr (16#20AC#))
                 and then Info.Texts (Subject).Encoding = UTF_8, "UTF-8 with BOM");
         Assert (not Info.Texts (Keywords).Valid and then Info.Texts (Keywords).Text = WW ([1 => Chr (16#FFFD#)]),
                 "lone surrogate replaced");
         Assert (Info.Texts (Creator).Text = WW ("A"), "language escape removed");
         Assert (not Info.Texts (Producer).Present and then List.Contains (Diag.Object_Malformed),
                 "non-string entry absent with warning");
      end Info_Texts;

      --  The information dates and Trapped.
      procedure Info_Dates is
      begin
         Assert (Info.Creation_Date.Valid and then Info.Creation_Date.Year = 2024 and then Info.Creation_Date.Month = 2
                 and then Info.Creation_Date.Day = 29 and then Info.Creation_Date.Hour = 13
                 and then Info.Creation_Date.Second = 5 and then Info.Creation_Date.Precision = Seconds
                 and then Info.Creation_Date.Zone = Offset and then Info.Creation_Date.Offset_Minutes = 90,
                 "full date with offset");
         Assert (Info.Modification_Date.Valid and then Info.Modification_Date.Precision = Years
                 and then Info.Modification_Date.Zone = Unspecified, "year-only date, no zone invented");
         Assert (Info.Trapped = Trapped, "Trapped");
      end Info_Dates;
   begin
      W.Header ("1.4");
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R /Metadata 4 0 R /Version /1.7 >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 1 1] /Contents 9 0 R >>");
      W.Stream (4, "/Type /Metadata /Subtype /XML", XMP_Text);
      W.Object (5, "<< /Title (Caf" & Character'Val (16#E9#) & " " & Character'Val (16#80#) & Character'Val (16#95#)
                & Character'Val (16#A0#) & ")"
                & " /Author <FEFF00E9D83DDE00> /Subject <EFBBBFC3A9E282AC>"
                & " /Keywords <FEFFD800> /Creator <FEFF001B656E001B0041>"
                & " /Producer 42 /CreationDate (D:20240229133005+01'30') /ModDate (D:2023)"
                & " /Trapped /True >>");
      W.Object (9, "<< /Length 5 >>" & LF & "stream" & LF & "x x x" & LF & "endstream");
      W.Patch ("/Length 5 >>", "/Length 9 >>");   --  page content is deliberately malformed
      W.Classic_Xref ("<< /Size 10 /Root 1 0 R /Info 5 0 R >>");
      Documents.Open_Memory (Doc, W.Bytes, Limits.Default_Profile, R);
      Assert (R = Success, "open: " & R'Image);
      Metadata.Get_Info (Doc, Info, List, R);
      Assert (R = Success, "info: " & R'Image);
      Info_Texts;
      Info_Dates;
      --  Dates.
      Assert (Parse_Date ("D:19991231235959Z").Zone = Universal, "Z");
      Assert (Parse_Date ("D:20200101-05'00").Offset_Minutes = -300, "negative offset without final quote");
      Assert (Parse_Date ("D:20200101-05").Valid, "offset hours only");
      Assert (Parse_Date ("20200101").Valid, "missing D: prefix tolerated");
      Assert (not Parse_Date ("D:20230229").Valid, "29 February 2023 accepted");
      Assert (not Parse_Date ("D:2023133").Valid, "month 13 accepted");
      Assert (not Parse_Date ("D:202301011").Valid, "odd digit count accepted");
      Assert (not Parse_Date ("D:20230101250000").Valid, "hour 25 accepted");
      Assert (not Parse_Date ("D:20230101+").Valid, "sign without hours accepted");
      Assert (not Parse_Date ("D:20230101Z01'00").Valid, "nonzero offset after Z accepted");
      Assert (not Parse_Date ("D:20230101 junk").Valid, "trailing text accepted");
      Assert (not Parse_Date ("D:99").Valid, "two-digit year accepted");
      --  XMP is returned byte for byte and never interpreted.
      declare
         Present : Boolean;
         Bytes   : constant Byte_Array := Metadata.XMP (Doc, Present, R);
      begin
         Assert (R = Success and then Present and then To_String (Bytes) = XMP_Text, "raw XMP bytes");
      end;
      declare
         Small   : Limits.Limit_Profile := Limits.Default_Profile;
         Limited_Doc : Documents.Document;
         Present : Boolean;
      begin
         Small.Decoded_Stream_Bytes := 64;
         Documents.Open_Memory (Limited_Doc, W.Bytes, Small, R);
         Assert (R = Success, "open with small stream limit");
         declare
            Bytes : constant Byte_Array := Metadata.XMP (Limited_Doc, Present, R);
         begin
            Assert (R = Resource_Limit_Exceeded and then Bytes'Length = 0, "XMP limit enforced");
         end;
      end;
      Assert (Metadata.Effective_Version (Doc) = (1, 7), "catalog Version raises header 1.4");
      --  Metadata and page geometry do not touch page content.
      declare
         Page : Pages.Page_Descriptor;
      begin
         Pages.Get (Doc, 1, Page, R);
         Assert (R = Success, "page descriptor without content parsing");
      end;
   end Metadata_Values;

   --  Dates at the edges of their fields, every Trapped form, and info or metadata that cannot be read.
   procedure Metadata_Edges (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Pdflib.Metadata;
      Pages_Body : constant String := "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 1 1] >>";
      Page_Body  : constant String := "<< /Type /Page /Parent 2 0 R >>";
      Doc  : Documents.Document;
      R    : Status;
      Info : Document_Info;
      List : Diagnostics.Diagnostic_List;

      --  Opens a document whose catalog has Catalog_Extra, whose /Info is object 5 (Info_Body) and whose
      --  object 12 cannot be parsed.
      procedure Open (Info_Body : String; Catalog_Extra : String := "") is
      begin
         Documents.Close (Doc);
         Documents.Open_Memory
           (Doc, File ([S ("1"), S ("2"), S ("3"), S ("5"), S ("12")],
                       [S ("<< /Type /Catalog /Pages 2 0 R " & Catalog_Extra & " >>"), S (Pages_Body), S (Page_Body),
                        S (Info_Body), S ("[1 0")], "/Info 5 0 R"),
            Limits.Default_Profile, R);
         Assert (R = Success, "open: " & R'Image);
      end Open;

      procedure Trapped_Is (Value : String; Expected : Trapped_Value) is
      begin
         Open ("<< /Trapped " & Value & " >>");
         Get_Info (Doc, Info, List, R);
         Assert (R = Success and then Info.Trapped = Expected, "Trapped " & Value & ": " & Info.Trapped'Image);
      end Trapped_Is;
   begin
      --  Dates: days per month, minutes, seconds and zone fields out of range, text after the zone.
      Assert (Parse_Date ("D:20230430").Valid and then not Parse_Date ("D:20230431").Valid, "April has 30 days");
      Assert (not Parse_Date ("D:202301011260").Valid, "minute 60 accepted");
      Assert (not Parse_Date ("D:20230101125960").Valid, "second 60 accepted");
      Assert (not Parse_Date ("D:20230101+24").Valid, "zone hour 24 accepted");
      Assert (not Parse_Date ("D:20230101+05'60").Valid, "zone minute 60 accepted");
      Assert (not Parse_Date ("D:20230101+05'00'x").Valid, "text after the zone accepted");
      --  Trapped: names, booleans and anything else.
      Trapped_Is ("/False", Not_Trapped);
      Trapped_Is ("/Unknown", Unknown);
      Trapped_Is ("true", Trapped);
      Trapped_Is ("false", Not_Trapped);
      Trapped_Is ("(yes)", Invalid);
      --  A malformed date is a warning; an entry that cannot be read fails the query.
      Open ("<< /CreationDate (yesterday) >>");
      Get_Info (Doc, Info, List, R);
      Assert (R = Success and then not Info.Creation_Date.Valid and then List.Contains (Diag.Object_Malformed),
              "a malformed date");
      Open ("<< /Title 12 0 R >>");
      Get_Info (Doc, Info, List, R);
      Assert (R = Invalid_Document, "an unreadable title: " & R'Image);
      --  Metadata that is not a stream or cannot be read.
      declare
         Present : Boolean;
      begin
         Open ("<< >>", "/Metadata 5 0 R");
         Assert (XMP (Doc, Present, R)'Length = 0 and then R = Invalid_Document and then not Present,
                 "metadata that is not a stream");
         Open ("<< >>", "/Metadata 12 0 R");
         Assert (XMP (Doc, Present, R)'Length = 0 and then R = Invalid_Document and then not Present,
                 "unreadable metadata");
      end;
      --  A catalog /Version below the header's, or not a version, leaves the header's.
      Open ("<< >>", "/Version /1.0");
      Assert (Effective_Version (Doc) = (1, 7), "an older catalog Version");
      Open ("<< >>", "/Version /x");
      Assert (Effective_Version (Doc) = (1, 7), "a name that is not a version");
   end Metadata_Edges;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Order_And_Inheritance'Access, "P05-01 tree order, inheritance and shared resources");
      Register_Routine (T, Structural_Errors'Access,
                        "P05-02 cycles, Count, rectangles, Rotate, UserUnit and root errors");
      Register_Routine (T, Rotations_And_Coordinates'Access,
                        "P05-03 rotations, box origins, UserUnit, roundtrips and pixel sizes");
      Register_Routine (T, Metadata_Values'Access, "P05-04 P05-05 text strings, dates, raw XMP, no rendering");
      Register_Routine (T, Metadata_Edges'Access,
                        "P05-04 P05-05 date field limits, every Trapped form, unreadable info and metadata, Version");
   end Register_Tests;

end Pdflib.Testing.Test_Pages;
