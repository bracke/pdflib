with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Wide_Wide_Fixed;
with AUnit.Assertions;
with Pdflib.Annotations;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Limits;
with Pdflib.Page_Copies.Redactions;
with Pdflib.Testing.Font_Files;
with Pdflib.Testing.Writer;
with Pdflib.Text;
with Zlib;

package body Pdflib.Testing.Test_Redactions is

   use AUnit.Assertions;
   use type Byte;
   use type Zlib.Status_Code;

   package DL renames Pdflib.Display_Lists;
   package FF renames Pdflib.Testing.Font_Files;
   package Red renames Pdflib.Page_Copies.Redactions;
   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte);

   Received : Byte_Vectors.Vector;

   procedure Collect (Data : Byte_Array) is
   begin
      for B of Data loop
         Received.Append (B);
      end loop;
   end Collect;

   function Received_Bytes return Byte_Array is ([for I in 1 .. Natural (Received.Length) => Received (I)]);

   function As_Text (Data : Byte_Array) return String is ([for B of Data => Character'Val (B)]);

   --  The copy's bytes, with every stream inflated where it can be put in its place.
   function Everything return String is
      Raw    : constant String := As_Text (Received_Bytes);
      Plain  : Byte_Vectors.Vector;
      From   : Natural := Raw'First;
   begin
      loop
         declare
            Start : constant Natural := Ada.Strings.Fixed.Index (Raw (From .. Raw'Last), "stream" & ASCII.LF);
         begin
            exit when Start = 0;
            declare
               First : constant Positive := Start + 7;
               Stop  : constant Natural := Ada.Strings.Fixed.Index (Raw (First .. Raw'Last), "endstream");
            begin
               exit when Stop = 0;
               declare
                  Input  : Zlib.Byte_Array (0 .. Stop - 2 - First);
                  Status : Zlib.Status_Code;
               begin
                  for K in Input'Range loop
                     Input (K) := Zlib.Byte (Character'Pos (Raw (First + K)));
                  end loop;
                  declare
                     Output : constant Zlib.Byte_Array := Zlib.Inflate (Input, Status);
                  begin
                     if Status = Zlib.Ok then
                        for B of Output loop
                           Plain.Append (Byte (B));
                        end loop;
                        Plain.Append (10);
                     end if;
                  end;
               end;
               From := Stop + 9;
            end;
         end;
      end loop;
      return Raw & As_Text ([for I in 1 .. Natural (Plain.Length) => Plain (I)]);
   end Everything;

   --  Part in hexadecimal, as the copy writes strings, in upper or lower case.
   function Hex (Part : String; Upper : Boolean) return String is
      Digits_Of : constant String := (if Upper then "0123456789ABCDEF" else "0123456789abcdef");
      Text      : String (1 .. 2 * Part'Length);
   begin
      for K in Part'Range loop
         Text (2 * (K - Part'First) + 1) := Digits_Of (Character'Pos (Part (K)) / 16 + 1);
         Text (2 * (K - Part'First) + 2) := Digits_Of (Character'Pos (Part (K)) mod 16 + 1);
      end loop;
      return Text;
   end Hex;

   --  Whether Whole holds Part as it is or as a hexadecimal string.
   function Has (Whole, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Whole, Part) > 0 or else Ada.Strings.Fixed.Index (Whole, Hex (Part, True)) > 0
      or else Ada.Strings.Fixed.Index (Whole, Hex (Part, False)) > 0);

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D55 redacted copies");
   end Name;

   --  A 200 by 100 page: "Public Secret Words" shown by Tj at (10, 70), "Keep" and "Hidden" by TJ at (10, 50),
   --  an ActualText span, a 4 by 1 image ABCDEFGHIJKL over x 100 .. 140, and two notes, one over "Secret".
   function Page_File return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] /Contents 4 0 R"
                & " /Resources << /Font << /F1 5 0 R >> /XObject << /Im1 6 0 R >> >> /Annots [7 0 R 8 0 R] >>");
      W.Stream (4, "", "BT /F1 12 Tf 10 70 Td (Public Secret Words) Tj ET" & ASCII.LF
                & "BT /F1 12 Tf 10 50 Td [(Keep) -200 (Hidden)] TJ ET" & ASCII.LF
                & "/Span << /ActualText (Classified) >> BDC EMC" & ASCII.LF
                & "q 40 0 0 20 100 10 cm /Im1 Do Q");
      W.Object (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>");
      W.Stream (6, "/Type /XObject /Subtype /Image /Width 4 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8",
                "ABCDEFGHIJKL");
      W.Object (7, "<< /Type /Annot /Subtype /Text /Rect [50 70 60 80] /Contents (Confidential) >>");
      W.Object (8, "<< /Type /Annot /Subtype /Text /Rect [150 80 160 90] /Contents (Shown) >>");
      W.Classic_Xref ("<< /Size 9 /Root 1 0 R >>");
      return W.Bytes;
   end Page_File;

   procedure Open (Doc : in out Documents.Document; Data : Byte_Array) is
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Repair => False);
      Assert (Result = Success, "the document opens " & Result'Image);
      Documents.Set_Standard_Font_Directory (Doc, FF.Fonts_Dir, Result);
      Assert (Result = Success, "font directory: " & Result'Image);
   end Open;

   function Box (X0, Y0, X1, Y1 : Long_Float) return Geometry.Rectangle is ((X0, Y0), (X1, Y1));

   --  The text of page 1 of Doc, or of Region of it.
   function Text_Of (Doc : Documents.Document; Region : Geometry.Rectangle := Box (0.0, 0.0, 0.0, 0.0))
                     return Wide_Wide_String
   is
      List      : DL.Display_List;
      Messages  : Diagnostics.Diagnostic_List;
      Result    : Status;
      Extracted : Pdflib.Text.Extracted_Text;
   begin
      DL.Build (List, Doc, 1, Messages, Result);
      Assert (Result = Success, "build: " & Result'Image);
      if Region.Upper_Right.X > 0.0 then
         Pdflib.Text.Extract_Region (List, Region, Pdflib.Text.Intersecting, Extracted, Messages, Result);
      else
         Pdflib.Text.Extract (List, Extracted, Messages, Result);
      end if;
      Assert (Result = Success, "extract: " & Result'Image);
      return Pdflib.Text.Text (Extracted);
   end Text_Of;

   function Contains (Whole, Part : Wide_Wide_String) return Boolean is
     (Ada.Strings.Wide_Wide_Fixed.Index (Whole, Part) > 0);

   procedure Test_Removed (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc, Copy : Documents.Document;
      Areas     : Red.Area_Vectors.Vector;
      Result    : Status;
      Removed   : Red.Report;
      Notes     : Pdflib.Annotations.Annotation_List;
      Messages  : Diagnostics.Diagnostic_List;
   begin
      Open (Doc, Page_File);
      Assert (Contains (Text_Of (Doc), "Secret") and then Contains (Text_Of (Doc), "Hidden"),
              "the original shows the secret words");
      Areas.Append (Red.Area'(Page => 1, Box => Box (48.0, 68.0, 78.0, 80.0)));    --  "Secret"
      Areas.Append (Red.Area'(Page => 1, Box => Box (42.0, 48.0, 76.0, 60.0)));    --  "Hidden"
      Areas.Append (Red.Area'(Page => 1, Box => Box (100.0, 5.0, 119.0, 35.0)));   --  the image's left half
      Received.Clear;
      Red.Write (Doc, Areas, Collect'Access, Result, Removed);
      Assert (Result = Success, "redaction: " & Result'Image);
      Assert (Removed.Glyphs = 12, "glyphs removed:" & Removed.Glyphs'Image);
      Assert (Removed.Images = 1, "images redacted:" & Removed.Images'Image);
      Assert (Removed.Annotations = 1, "annotations removed:" & Removed.Annotations'Image);
      declare
         All_Text : constant String := Everything;

         procedure Absent (Gone : String) is
         begin
            Assert (not Has (All_Text, Gone), Gone & " is still in the copy");
         end Absent;
      begin
         Absent ("Secret");
         Absent ("Hidden");
         Absent ("Classified");
         Absent ("Confidential");
         Absent ("ABCDEF");
         Absent ("Im1");
         Assert (Has (All_Text, "Shown"), "the other note is kept");
         Assert (Has (All_Text, [1 .. 6 => Character'Val (0)] & "GHIJKL"),
                 "the image's left pixels are black and its right ones kept");
      end;
      Open (Copy, Received_Bytes);
      declare
         Page : constant Wide_Wide_String := Text_Of (Copy);
      begin
         Assert (Contains (Page, "Public") and then Contains (Page, "Words") and then Contains (Page, "Keep"),
                 "the other words are kept");
         Assert (not Contains (Page, "Secret") and then not Contains (Page, "Hidden"), "the secret words are gone");
      end;
      --  "Words" and "Keep" are found where they were.
      Assert (Text_Of (Copy, Box (85.0, 68.0, 130.0, 80.0)) = Text_Of (Doc, Box (85.0, 68.0, 130.0, 80.0))
              and then Contains (Text_Of (Copy, Box (85.0, 68.0, 130.0, 80.0)), "Words")
              and then Text_Of (Copy, Box (8.0, 48.0, 38.0, 60.0)) = Text_Of (Doc, Box (8.0, 48.0, 38.0, 60.0)),
              "the words beside the redacted ones stay in place");
      Pdflib.Annotations.Get_Annotations (Copy, 1, Notes, Messages, Result);
      Assert (Result = Success and then Notes.Length = 1, "one note is left");
   end Test_Removed;

   procedure Test_Refusals (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc     : Documents.Document;
      Areas   : Red.Area_Vectors.Vector;
      Result  : Status;
      Removed : Red.Report;
   begin
      Open (Doc, Page_File);
      Received.Clear;
      Red.Write (Doc, Areas, Collect'Access, Result, Removed);
      Assert (Result = Invalid_Argument and then Received.Is_Empty, "no areas: " & Result'Image);
      Areas.Append (Red.Area'(Page => 2, Box => Box (0.0, 0.0, 10.0, 10.0)));
      Red.Write (Doc, Areas, Collect'Access, Result, Removed);
      Assert (Result = Invalid_Argument and then Received.Is_Empty, "a page outside: " & Result'Image);
      Areas.Clear;
      Areas.Append (Red.Area'(Page => 1, Box => Box (10.0, 10.0, 10.0, 20.0)));
      Red.Write (Doc, Areas, Collect'Access, Result, Removed);
      Assert (Result = Invalid_Argument and then Received.Is_Empty, "an empty box: " & Result'Image);
   end Test_Refusals;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Removed'Access, "D55-01 what lies under an area is removed, the rest kept");
      Register_Routine (T, Test_Refusals'Access, "D55-02 refusals emit nothing");
   end Register_Tests;

end Pdflib.Testing.Test_Redactions;
