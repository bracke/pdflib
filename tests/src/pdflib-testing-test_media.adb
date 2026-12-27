with Ada.Containers.Vectors;
with Ada.Strings.Wide_Wide_Unbounded;
with AUnit.Assertions;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Limits;
with Pdflib.Media;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Media is

   use AUnit.Assertions;
   use Ada.Strings.Wide_Wide_Unbounded;
   use type Pdflib.Media.Media_Kind;
   use type Pdflib.Media.Sound_Encoding;
   use type Byte;

   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte);

   Received : Byte_Vectors.Vector;

   procedure Collect (Data : Byte_Array) is
   begin
      for B of Data loop
         Received.Append (B);
      end loop;
   end Collect;

   function Text_Of (V : Byte_Vectors.Vector) return String is
     ([for I in 1 .. Natural (V.Length) => Character'Val (V (I))]);

   function Wide (Text : Unbounded_Wide_Wide_String) return Wide_Wide_String renames To_Wide_Wide_String;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D54 media");
   end Name;

   --  Page 1: a Screen annotation whose selector rendition skips a clip without data, and a Movie
   --  annotation naming an external file. Page 2 (turned a quarter): a Sound annotation, a RichMedia
   --  annotation with one asset, a Screen annotation reached through /AA and a clip section, and a
   --  Screen annotation without a rendition.
   function Source return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Annots [5 0 R 6 0 R] >>");
      W.Object (4, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] /Rotate 90"
                & " /Annots [7 0 R 8 0 R 9 0 R 10 0 R] >>");
      W.Object (5, "<< /Type /Annot /Subtype /Screen /Rect [10 20 110 80] /T (Screen one) /Contents (Plays intro)"
                & " /A << /S /Rendition /R << /S /SR /R [<< /S /MR /C << /S /MCD >> >>"
                & " << /S /MR /C << /S /MCD /CT (video/webm) /N (Intro) /D 11 0 R >> >>] >> >> >>");
      W.Object (6, "<< /Type /Annot /Subtype /Movie /Rect [0 0 50 50] /T (Film) /Movie << /F (external.mov) >> >>");
      W.Stream (12, "/Type /EmbeddedFile /Subtype /video#2Fwebm /Params << /Size 5 >>", "VIDEO");
      W.Object (11, "<< /Type /Filespec /F (intro.webm) /EF << /F 12 0 R >> >>");
      W.Stream (13, "/Type /Sound /R 8000 /C 2 /B 16 /E /Signed /Filter /ASCIIHexDecode", "41424344>");
      W.Object (7, "<< /Type /Annot /Subtype /Sound /Rect [10 20 30 40] /T (Beep) /Sound 13 0 R >>");
      W.Object (8, "<< /Type /Annot /Subtype /RichMedia /Rect [0 0 10 10]"
                & " /RichMediaContent << /Assets << /Names [(clip.mp4) 14 0 R] >> >> >>");
      W.Object (14, "<< /Type /Filespec /UF (clip.mp4) /EF << /F 15 0 R >> >>");
      W.Stream (15, "/Type /EmbeddedFile", "MP4");
      W.Object (9, "<< /Type /Annot /Subtype /Screen /Rect [0 0 10 10] /T (Later)"
                & " /AA << /PO << /S /Rendition /R << /S /MR /C << /S /MCS /D << /S /MCD /D (far.ogv) >> >> >> >> >> >>");
      W.Object (10, "<< /Type /Annot /Subtype /Screen /Rect [0 0 10 10] >>");
      W.Classic_Xref ("<< /Size 16 /Root 1 0 R >>");
      return W.Bytes;
   end Source;

   procedure Open (Doc : in out Documents.Document; Data : Byte_Array) is
      Result : Status;
   begin
      Doc.Open_Memory (Data, Limits.Default_Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
   end Open;

   procedure Check_Clip (Item : Media.Media_Info) is
   begin
      Assert (Item.Kind = Media.Clip and then Wide (Item.Name) = "Intro" and then Wide (Item.Media_Type) = "video/webm"
              and then Wide (Item.Description) = "Plays intro" and then Item.Page = 1, "screen clip");
      Assert (Item.Embedded and then Item.Size_Known and then Item.Size = 5 and then Length (Item.Location) = 0,
              "screen clip data");
      Assert (Item.Placed and then abs (Item.Rect.Lower_Left.X - 10.0) < 1.0E-9
              and then abs (Item.Rect.Upper_Right.Y - 80.0) < 1.0E-9, "screen place");
   end Check_Clip;

   procedure Check_Sound (Item : Media.Media_Info) is
   begin
      Assert (Item.Kind = Media.Sound and then Wide (Item.Name) = "Beep" and then Item.Page = 2
              and then Item.Embedded, "sound");
      Assert (Item.Format.Rate = 8_000 and then Item.Format.Channels = 2 and then Item.Format.Bits = 16
              and then Item.Format.Encoding = Media.Signed and then not Item.Format.Compressed, "sound format");
      --  Turned a quarter: default x 10 .. 30, y 20 .. 40 shows at x 20 .. 40, y 170 .. 190.
      Assert (abs (Item.Rect.Lower_Left.X - 20.0) < 1.0E-9 and then abs (Item.Rect.Upper_Right.Y - 190.0) < 1.0E-9,
              "sound place, turned page");
   end Check_Sound;

   procedure Listing (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc    : Documents.Document;
      List   : Media.Media_List;
      Log    : Diagnostics.Diagnostic_List;
      Result : Status;
   begin
      Open (Doc, Source);
      Media.Get_Media (Doc, List, Log, Result);
      Assert (Result = Success and then List.Length = 5, "five media:" & List.Length'Image & " " & Result'Image);
      Check_Clip (List.Element (1));
      Assert (List.Element (2).Kind = Media.Movie and then Wide (List.Element (2).Name) = "external.mov"
              and then not List.Element (2).Embedded and then Wide (List.Element (2).Location) = "external.mov",
              "external movie");
      Check_Sound (List.Element (3));
      Assert (List.Element (4).Kind = Media.Rich_Media and then Wide (List.Element (4).Name) = "clip.mp4"
              and then List.Element (4).Embedded and then List.Element (4).Page = 2, "rich media asset");
      Assert (List.Element (5).Kind = Media.Clip and then Wide (List.Element (5).Name) = "far.ogv"
              and then Wide (List.Element (5).Location) = "far.ogv" and then not List.Element (5).Embedded,
              "clip section through /AA");
      Doc.Close;
   end Listing;

   procedure Reading (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc    : Documents.Document;
      Log    : Diagnostics.Diagnostic_List;
      Result : Status;
   begin
      Open (Doc, Source);
      Received.Clear;
      Media.Read_Media (Doc, 1, Collect'Access, Log, Result);
      Assert (Result = Success and then Text_Of (Received) = "VIDEO", "clip bytes");
      Received.Clear;
      Media.Read_Media (Doc, 3, Collect'Access, Log, Result);
      Assert (Result = Success and then Text_Of (Received) = "ABCD", "sound samples, decoded");
      Received.Clear;
      Media.Read_Media (Doc, 4, Collect'Access, Log, Result);
      Assert (Result = Success and then Text_Of (Received) = "MP4", "asset bytes");
      Received.Clear;
      Media.Read_Media (Doc, 2, Collect'Access, Log, Result);
      Assert (Result = Invalid_Argument and then Received.Is_Empty, "external movie refused");
      Media.Read_Media (Doc, 6, Collect'Access, Log, Result);
      Assert (Result = Invalid_Argument and then Received.Is_Empty, "no sixth entry");
      Doc.Close;
   end Reading;

   --  A selector rendition that names itself, and a clip section that names itself, end without
   --  listing anything.
   procedure Cycles (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc    : Documents.Document;
      List   : Media.Media_List;
      Log    : Diagnostics.Diagnostic_List;
      Result : Status;
      W      : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Annots [4 0 R 5 0 R] >>");
      W.Object (4, "<< /Type /Annot /Subtype /Screen /Rect [0 0 10 10] /A << /S /Rendition /R 6 0 R >> >>");
      W.Object (5, "<< /Type /Annot /Subtype /Screen /Rect [0 0 10 10]"
                & " /A << /S /Rendition /R << /S /MR /C 7 0 R >> >> >>");
      W.Object (6, "<< /S /SR /R [6 0 R] >>");
      W.Object (7, "<< /S /MCS /D 7 0 R >>");
      W.Classic_Xref ("<< /Size 8 /Root 1 0 R >>");
      Open (Doc, W.Bytes);
      Media.Get_Media (Doc, List, Log, Result);
      Assert (Result = Success and then List.Length = 0, "cycles end: " & Result'Image);
      Doc.Close;
   end Cycles;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Listing'Access, "D54-01 listing");
      Register_Routine (T, Reading'Access, "D54-02 reading");
      Register_Routine (T, Cycles'Access, "D54-03 cycles");
   end Register_Tests;

end Pdflib.Testing.Test_Media;
