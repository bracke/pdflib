with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Strings.Wide_Wide_Fixed;
with Ada.Strings.Wide_Wide_Unbounded;
with AUnit.Assertions;
with Imagelib;
with Imagelib.Encoding;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Limits;
with Pdflib.Page_Copies;
with Pdflib.Pages;
with Pdflib.Rendering;
with Pdflib.Security;
with Pdflib.Internal.Test_Support;
with Pdflib.Testing.Font_Builder;
with Pdflib.Testing.Font_Files;
with Pdflib.Testing.Writer;
with Pdflib.Text;

package body Pdflib.Testing.Test_Stamped_Copies is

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
      return AUnit.Format ("D61 stamped copies");
   end Name;

   --  Three pages 200 by 100 in Helvetica. Page 1 has resources of its own, among them an XObject named
   --  PdflibStamp, and leaves its content scaled by two; page 2 is turned a quarter and inherits its
   --  resources; page 3's content is an array of two streams.
   function Source return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 /MediaBox [0 0 200 100]"
                & " /Resources << /Font << /F1 6 0 R >> >> >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /Contents 7 0 R"
                & " /Resources << /Font << /F1 6 0 R >> /XObject << /PdflibStamp 10 0 R >> >> >>");
      W.Object (4, "<< /Type /Page /Parent 2 0 R /Rotate 90 /Contents 8 0 R >>");
      W.Object (5, "<< /Type /Page /Parent 2 0 R /Contents [9 0 R 11 0 R] >>");
      W.Object (6, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>");
      W.Stream (7, "", "2 0 0 2 0 0 cm BT /F1 10 Tf 10 10 Td (Body) Tj ET");
      W.Stream (8, "", "BT /F1 10 Tf 30 30 Td (Two) Tj ET");
      W.Stream (9, "", "BT /F1 10 Tf");
      W.Stream (10, "/Type /XObject /Subtype /Form /BBox [0 0 1 1]", "");
      W.Stream (11, "", " 40 40 Td (Three) Tj ET");
      W.Classic_Xref ("<< /Size 12 /Root 1 0 R >>");
      return W.Bytes;
   end Source;

   function Choice (Page : Positive; Turn : Copies.Quarter_Turns := 0) return Copies.Page_Choice is
     ((Page => Page, Turn => Turn, others => <>));

   function Text_Stamp
     (Text : Wide_Wide_String; Place : Copies.Stamp_Place; Size : Long_Float := 10.0;
      Gray : Long_Float := 0.0; Opacity : Long_Float := 1.0) return Copies.Page_Stamp
   is ((Text => To_Unbounded_Wide_Wide_String (Text), Place => Place, Size => Size, Gray => Gray,
        Opacity => Opacity));

   procedure Open (Doc : in out Documents.Document; Data : Byte_Array; Password : String := "") is
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Repair => False, Password => Password);
      Assert (Result = Success, "opening gave " & Result'Image);
      --  Helvetica is not embedded: it is drawn with its URW substitute.
      Documents.Set_Standard_Font_Directory (Doc, Pdflib.Testing.Font_Files.Fonts_Dir, Result);
      Assert (Result = Success, "font directory: " & Result'Image);
   end Open;

   --  Writes the pages of Source chosen in Pages with Stamp; Expect is what writing gives.
   procedure Stamped
     (Pages : Copies.Choice_Vectors.Vector; Stamp : Copies.Stamping; Expect : Status := Success;
      Protect : access constant Security.Protection := null)
   is
      Doc : Documents.Document;
      Result : Status;
   begin
      Open (Doc, Source);
      Received.Clear;
      Copies.Write (Doc, Pages, Collect'Access, Result, Protect => Protect, Stamp => Stamp);
      Assert (Result = Expect, "writing gave " & Result'Image & ", not " & Expect'Image);
   end Stamped;

   --  The text of a page of Doc, with its first glyph's box centre and baseline direction where Word starts.
   procedure Find
     (Doc : Documents.Document; Page : Positive; Word : Wide_Wide_String; Found : out Boolean;
      Centre : out Geometry.Point; Direction : out Geometry.Point)
   is
      List : Display_Lists.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result : Status;
      Extracted : Text.Extracted_Text;
   begin
      Display_Lists.Build (List, Doc, Page, Messages, Result);
      Assert (Result = Success, "page" & Page'Image & " draws: " & Result'Image);
      Text.Extract (List, Extracted, Messages, Result);
      Assert (Result = Success, "page" & Page'Image & " text: " & Result'Image);
      declare
         All_Text : constant Wide_Wide_String := Text.Text (Extracted);
         At_Index : constant Natural := Ada.Strings.Wide_Wide_Fixed.Index (All_Text, Word);
      begin
         Found := At_Index > 0;
         Centre := (0.0, 0.0);
         Direction := (1.0, 0.0);
         if Found then
            declare
               C : constant Text.Text_Cluster :=
                 Text.Cluster (Extracted, Text.Cluster_Of (Extracted, At_Index - All_Text'First + 1));
            begin
               Centre := ((C.Box (1).X + C.Box (3).X) / 2.0, (C.Box (1).Y + C.Box (3).Y) / 2.0);
               Direction := (C.Baseline_End.X - C.Baseline_Start.X, C.Baseline_End.Y - C.Baseline_Start.Y);
            end;
         end if;
      end;
   end Find;

   function Holds (Doc : Documents.Document; Page : Positive; Word : Wide_Wide_String) return Boolean is
      Found : Boolean;
      Centre, Direction : Geometry.Point;
   begin
      Find (Doc, Page, Word, Found, Centre, Direction);
      return Found;
   end Holds;

   function Centre_Of (Doc : Documents.Document; Page : Positive; Word : Wide_Wide_String) return Geometry.Point is
      Found : Boolean;
      Centre, Direction : Geometry.Point;
   begin
      Find (Doc, Page, Word, Found, Centre, Direction);
      Assert (Found, "page" & Page'Image & " lacks a stamp of" & Word'Length'Image & " characters");
      return Centre;
   end Centre_Of;

   --  Page numbers and Bates numbers go on every page, blank ones too, and each page keeps its own text.
   procedure Test_Numbers (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc : Documents.Document;
   begin
      Stamped ([Choice (1), Choice (2), Choice (3), (Blank => True, Size => (300.0, 400.0), others => <>)],
               (Stamps => [Text_Stamp ("Page {page} of {pages}", Copies.Bottom_Center),
                           Text_Stamp ("ABC{bates}", Copies.Top_Left)],
                Bates_Start => 41, Bates_Digits => 6, others => <>));
      Open (Doc, Bytes_Of (Received));
      Assert (Pdflib.Pages.Count (Doc) = 4, "four pages");
      for K in 1 .. 4 loop
         declare
            Image : constant Wide_Wide_String := Positive'Wide_Wide_Image (K);
            Bates : constant Wide_Wide_String := Positive'Wide_Wide_Image (40 + K);
         begin
            Assert (Holds (Doc, K, "Page " & Image (2 .. Image'Last) & " of 4"), "page number on page" & K'Image);
            Assert (Holds (Doc, K, "ABC0000" & Bates (2 .. Bates'Last)), "Bates number on page" & K'Image);
         end;
      end loop;
      Assert (Holds (Doc, 1, "Body") and then Holds (Doc, 2, "Two") and then Holds (Doc, 3, "Three"),
              "each page keeps its text");
      Assert (Has ("/PdflibStamp1"), "a name the page's resources do not use");
   end Test_Numbers;

   --  A stamp goes where it is placed on the page as shown: after a page's content that leaves its scale
   --  changed, on a page turned by /Rotate, and on one turned in the copy.
   procedure Test_Places (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc : Documents.Document;
      Stamp : constant Copies.Stamping :=
        (Stamps => [Text_Stamp ("Foot", Copies.Bottom_Center), Text_Stamp ("Head", Copies.Top_Right)],
         others => <>);
      P : Geometry.Point;
   begin
      Stamped ([Choice (1), Choice (2), Choice (3, Turn => 3)], Stamp);
      Open (Doc, Bytes_Of (Received));
      --  Page 1 is 200 by 100: the margin is an eighth of 100.
      P := Centre_Of (Doc, 1, "Foot");
      Assert (P.X in 75.0 .. 100.0 and then P.Y in 12.0 .. 22.0, "footer at the bottom middle:" & P.X'Image
              & P.Y'Image);
      P := Centre_Of (Doc, 1, "Head");
      Assert (P.X in 150.0 .. 190.0 and then P.Y in 75.0 .. 88.0, "header at the top right:" & P.X'Image
              & P.Y'Image);
      --  Pages 2 and 3 show 100 wide and 200 tall.
      for Page in 2 .. 3 loop
         P := Centre_Of (Doc, Page, "Foot");
         Assert (P.X in 25.0 .. 50.0 and then P.Y in 12.0 .. 22.0, "footer on turned page" & Page'Image & ":"
                 & P.X'Image & P.Y'Image);
         P := Centre_Of (Doc, Page, "Head");
         Assert (P.X in 50.0 .. 90.0 and then P.Y in 175.0 .. 188.0, "header on turned page" & Page'Image & ":"
                 & P.X'Image & P.Y'Image);
      end loop;
   end Test_Places;

   --  A watermark runs along the shown page's diagonal, as large as fits, faded.
   procedure Test_Watermark (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc : Documents.Document;
      Found : Boolean;
      Centre, Direction : Geometry.Point;
   begin
      Stamped ([Choice (1)], (Stamps => [Text_Stamp ("DRAFT", Copies.Across, Size => 0.0, Gray => 0.5,
                                                     Opacity => 0.3)], others => <>));
      Assert (Has ("/G1<</ca 0.3/CA 0.3>>") and then Has ("/G1 gs"), "faded through a graphics state");
      Open (Doc, Bytes_Of (Received));
      Find (Doc, 1, "DRAFT", Found, Centre, Direction);
      Assert (Found, "the watermark's text");
      Assert (Direction.X > 0.0 and then Direction.Y / Direction.X in 0.45 .. 0.55, "along the diagonal:"
              & Direction.X'Image & Direction.Y'Image);
      Assert (Centre.X < 100.0 and then Centre.Y < 50.0, "its first letter below and left of the middle");
      Assert (Holds (Doc, 1, "Body"), "over the page's text");
   end Test_Watermark;

   --  Stamps in a protected copy are encrypted with it and read with its password.
   procedure Test_Protected (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc : Documents.Document;
      Lock : aliased Security.Protection;
   begin
      Security.Protect (Lock, "user", "owner");
      Stamped ([Choice (1), Choice (2)], (Stamps => [Text_Stamp ("Confidential {page}", Copies.Top_Center)],
                                          others => <>), Protect => Lock'Access);
      Assert (not Has ("Confidential"), "the stamp's text is not in the clear");
      Open (Doc, Bytes_Of (Received), "user");
      Assert (Holds (Doc, 1, "Confidential 1") and then Holds (Doc, 2, "Confidential 2"), "stamps read decrypted");
   end Test_Protected;

   --  Stamps that break the rules are refused.
   procedure Test_Refusals (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Many : Copies.Stamp_Vectors.Vector;
   begin
      for K in 1 .. Copies.Max_Stamps + 1 loop
         Many.Append (Text_Stamp ("x", Copies.Bottom_Left));
      end loop;
      Stamped ([Choice (1)], (Stamps => Many, others => <>), Invalid_Argument);
      Stamped ([Choice (1)], (Stamps => [Text_Stamp ("Omega " & Wide_Wide_Character'Val (16#3A9#),
                                                     Copies.Bottom_Left)], others => <>), Invalid_Argument);
      Stamped ([Choice (1)], (Stamps => [Text_Stamp ([1 .. Copies.Max_Stamp_Text + 1 => 'x'], Copies.Top_Left)],
                              others => <>), Invalid_Argument);
      Stamped ([Choice (1)], (Stamps => [Text_Stamp ("x", Copies.Top_Left, Size => 0.0)], others => <>),
               Invalid_Argument);
      Stamped ([Choice (1)], (Stamps => [Text_Stamp ("x", Copies.Top_Left, Size => 501.0)], others => <>),
               Invalid_Argument);
      Stamped ([Choice (1)], (Stamps => [Text_Stamp ("x", Copies.Top_Left, Opacity => 1.5)], others => <>),
               Invalid_Argument);
      Stamped ([Choice (1)], (Stamps => [Text_Stamp ("x", Copies.Top_Left, Gray => -0.1)], others => <>),
               Invalid_Argument);
      Stamped ([Choice (1)],
               (Stamps => [Text_Stamp ("Caf" & Wide_Wide_Character'Val (16#E9#) & " "
                                       & Wide_Wide_Character'Val (16#BC#), Copies.Top_Left)],
                others => <>));
   end Test_Refusals;

   --  Stamps in a TrueType font the caller names, embedded, for text Helvetica cannot draw (D64).
   procedure Test_Own_Font (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      package Support renames Pdflib.Internal.Test_Support;
      Font : constant String := Support.Artifact_Dir & "/d64-stamp.ttf";
      Omega : constant Wide_Wide_Character := Wide_Wide_Character'Val (16#3A9#);
      Alef : constant Wide_Wide_Character := Wide_Wide_Character'Val (16#5D0#);
      function In_Font (Text : Wide_Wide_String; File : String := Font) return Copies.Stamping is
        ((Stamps => [Text_Stamp (Text, Copies.Bottom_Center)],
          Font_File => Ada.Strings.Unbounded.To_Unbounded_String (File), others => <>));
      Copy : Documents.Document;
      Lock : aliased Security.Protection;
   begin
      Support.Write_File (Font, Pdflib.Testing.Font_Builder.TrueType (Pdflib.Testing.Font_Builder.Stamp_Unicode));
      Stamped ([Choice (1), Choice (2)], In_Font (Omega & " " & Alef & " {page}"));
      Assert (Has ("/Subtype/Type0") and then Has ("/CIDFontType2") and then Has ("/Identity-H")
              and then Has ("/FontFile2") and then Has ("/ToUnicode") and then Has ("/CIDToGIDMap/Identity"),
              "the font embedded as a Type 0 font");
      Assert (Has ("<00020005000300050001> Tj"), "the glyphs drawn in the order given, the page number in digits");
      Assert (Has ("/W[1[") and then Has ("2[") and then Has ("3["), "the widths of the glyphs used");
      Open (Copy, Bytes_Of (Received));
      Assert (Holds (Copy, 1, [1 => Omega]) and then Holds (Copy, 2, [1 => Alef]),
              "the letters read back through the ToUnicode map");
      Stamped ([Choice (1)], In_Font ("B" & Omega), Unsupported_Feature);
      Stamped ([Choice (1)], In_Font ([1 => Omega], Support.Artifact_Dir & "/d64-missing.ttf"), Unsupported_Feature);
      Support.Write_File (Support.Artifact_Dir & "/d64-broken.ttf", "not a font");
      Stamped ([Choice (1)], In_Font ([1 => Omega], Support.Artifact_Dir & "/d64-broken.ttf"), Unsupported_Feature);
      Security.Protect (Lock, "user", "owner");
      Stamped ([Choice (1)], In_Font (Omega & " {pages}"), Protect => Lock'Access);
      Assert (Has ("/FontFile2") and then not Has ("(Adobe)"), "a protected copy's font strings are encrypted");
   end Test_Own_Font;

   --  A PNG 20 by 10: its left half opaque red, its right half fully transparent.
   function Half_Red return Ada.Strings.Unbounded.Unbounded_String is
      Picture : Imagelib.Image := Imagelib.Blank (20, 10);
      Text : Ada.Strings.Unbounded.Unbounded_String;
   begin
      for Y in 0 .. 9 loop
         for X in 0 .. 9 loop
            Picture.Pixels.Replace_Element (4 * (Y * 20 + X), 255);
            Picture.Pixels.Replace_Element (4 * (Y * 20 + X) + 3, 255);
         end loop;
      end loop;
      for B of Imagelib.Encoding.To_PNG (Picture) loop
         Ada.Strings.Unbounded.Append (Text, Character'Val (B));
      end loop;
      return Text;
   end Half_Red;

   --  The pixel at (X, Y) of a page of Doc as shown, in points from its lower left corner, drawn at 72 DPI.
   function Pixel_At (Doc : Documents.Document; Page : Positive; X, Y : Natural) return Rendering.Pixel_Value is
      List     : Display_Lists.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      Surface  : Rendering.Surface;
   begin
      Display_Lists.Build (List, Doc, Page, Messages, Result);
      Assert (Result = Success, "page" & Page'Image & " draws: " & Result'Image);
      Rendering.Render (List, 72.0, Surface, Messages, Result);
      Assert (Result = Success, "page" & Page'Image & " renders: " & Result'Image);
      return Rendering.Pixel (Surface, X, Surface.Height - 1 - Y);
   end Pixel_At;

   function Red (P : Rendering.Pixel_Value) return Boolean is (P.R > 200 and then P.G < 60 and then P.B < 60);
   function White (P : Rendering.Pixel_Value) return Boolean is (P.R > 200 and then P.G > 200 and then P.B > 200);

   function Picture
     (Page : Natural; X, Y, Width, Height : Long_Float; Opacity : Long_Float := 1.0) return Copies.Page_Picture
   is ((Data => Half_Red, Page => Page, X => X, Y => Y, Width => Width, Height => Height, Opacity => Opacity));

   --  Pictures go in their boxes on the pages as shown, fitted with their proportions kept, transparent
   --  where the picture is, faded when asked; one on its page only, one on every page.
   procedure Test_Pictures (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc : Documents.Document;
      P : Rendering.Pixel_Value;
   begin
      --  On page 1 alone: a 40 by 40 box, so the picture is 40 by 20 from (60, 60). On every page, faded: a
      --  20 by 20 box, the picture 20 by 10 from (10, 5). Page 2 is turned a quarter by /Rotate.
      Stamped ([Choice (1), Choice (2)],
               (Pictures => [Picture (1, 60.0, 50.0, 40.0, 40.0), Picture (0, 10.0, 0.0, 20.0, 20.0, 0.5)],
                others => <>));
      Assert (Has ("/SMask") and then Has ("/PdflibPicture1") and then Has ("/PdflibPicture2"),
              "the pictures as images with their transparency");
      Open (Doc, Bytes_Of (Received));
      Assert (Pdflib.Pages.Count (Doc) = 2, "two pages");
      Assert (Red (Pixel_At (Doc, 1, 70, 70)), "red where the picture's left half is");
      Assert (White (Pixel_At (Doc, 1, 90, 70)), "the page shows where the picture is transparent");
      for Y in 0 .. 1 loop
         P := Pixel_At (Doc, 1, 70, 55 + 30 * Y);
         Assert (White (P), "the picture keeps its proportions: the box's rest is the page's at y" & Y'Image & ":"
                 & P.R'Image & P.G'Image & P.B'Image);
      end loop;
      for Page in 1 .. 2 loop
         P := Pixel_At (Doc, Page, 15, 10);
         Assert (P.R > 200 and then P.G in 90 .. 170 and then P.B in 90 .. 170,
                 "the faded picture on page" & Page'Image & ":" & P.R'Image & P.G'Image & P.B'Image);
         Assert (White (Pixel_At (Doc, Page, 25, 10)), "its transparent half on page" & Page'Image);
      end loop;
      Assert (White (Pixel_At (Doc, 2, 70, 70)), "the first picture on page 1 only");
      Assert (Holds (Doc, 1, "Body") and then Holds (Doc, 2, "Two"), "each page keeps its text");
   end Test_Pictures;

   --  Pictures that break the rules are refused.
   procedure Test_Picture_Refusals (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Many : Copies.Picture_Vectors.Vector;
      Bad : Copies.Page_Picture := Picture (0, 10.0, 10.0, 20.0, 20.0);
   begin
      for K in 1 .. Copies.Max_Stamp_Pictures + 1 loop
         Many.Append (Bad);
      end loop;
      Stamped ([Choice (1)], (Pictures => Many, others => <>), Invalid_Argument);
      Stamped ([Choice (1)], (Pictures => [Picture (2, 10.0, 10.0, 20.0, 20.0)], others => <>), Invalid_Argument);
      Stamped ([Choice (1)], (Pictures => [Picture (0, 10.0, 10.0, 0.0, 20.0)], others => <>), Invalid_Argument);
      Stamped ([Choice (1)], (Pictures => [Picture (0, 10.0, 10.0, 20.0, 20.0, 1.5)], others => <>),
               Invalid_Argument);
      Stamped ([Choice (1)], (Pictures => [Picture (0, 20_000.0, 10.0, 20.0, 20.0)], others => <>),
               Invalid_Argument);
      Bad.Data := Ada.Strings.Unbounded.To_Unbounded_String ("not a picture");
      Stamped ([Choice (1)], (Pictures => [Bad], others => <>), Invalid_Argument);
      Bad.Data := Ada.Strings.Unbounded.Null_Unbounded_String;
      Stamped ([Choice (1)], (Pictures => [Bad], others => <>), Invalid_Argument);
   end Test_Picture_Refusals;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Numbers'Access, "D61-01 page and Bates numbers on every page");
      Register_Routine (T, Test_Places'Access, "D61-02 stamps go where placed on the page as shown");
      Register_Routine (T, Test_Watermark'Access, "D61-03 a watermark along the diagonal, faded");
      Register_Routine (T, Test_Protected'Access, "D61-04 stamps in a protected copy");
      Register_Routine (T, Test_Refusals'Access, "D61-05 stamps that break the rules are refused");
      Register_Routine (T, Test_Own_Font'Access, "D64-01 stamps in an embedded font of the caller's");
      Register_Routine (T, Test_Pictures'Access, "D73-01 pictures in their boxes on the pages as shown, fitted, faded");
      Register_Routine (T, Test_Picture_Refusals'Access, "D73-02 pictures that break the rules are refused");
   end Register_Tests;

end Pdflib.Testing.Test_Stamped_Copies;
