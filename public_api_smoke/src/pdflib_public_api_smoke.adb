with Ada.Command_Line;
with Ada.Text_IO;
with Pdflib;
with Pdflib.Contexts;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Limits;
with Pdflib.Metadata;
with Pdflib.Navigation;
with Pdflib.Pages;
with Pdflib.Rendering;
with Pdflib.Search;
with Pdflib.Security;
with Pdflib.Selection;
with Pdflib.Text;
with Ada.Strings.Unbounded;
with Ada.Strings.Wide_Wide_Unbounded;

--  An external consumer: it withs only public pdflib packages (a with of
--  a private pdflib package would not compile here, because this unit is not a
--  descendant of Pdflib). Each check prints a line; any failure sets a
--  nonzero exit status.
procedure Pdflib_Public_Api_Smoke is
   use type Pdflib.Status;
   use type Pdflib.Byte_Count;
   use type Pdflib.Navigation.Target_Kind;

   Failures : Natural := 0;

   procedure Check (Condition : Boolean; Label : String) is
   begin
      Ada.Text_IO.Put_Line ((if Condition then "ok   " else "FAIL ") & Label);
      if not Condition then
         Failures := Failures + 1;
      end if;
   end Check;

   Context : Pdflib.Contexts.Context;
   Result  : Pdflib.Status;
   List    : Pdflib.Diagnostics.Diagnostic_List;

   LF : constant Character := Character'Val (10);

   --  The smoke document. Page 1 (rotated) holds text in a non-embedded standard font, drawn invisibly
   --  (3 Tr) so no font program is needed, and a link.
   function Smoke_File return String is
      Head : constant String := "%PDF-1.7" & LF;
      Content : constant String := "BT 3 Tr /F1 12 Tf 72 700 Td (Hello pdflib, hello search) Tj ET";
      type Body_List is array (1 .. 6) of Ada.Strings.Unbounded.Unbounded_String;
      function U (Item : String) return Ada.Strings.Unbounded.Unbounded_String
        renames Ada.Strings.Unbounded.To_Unbounded_String;
      Bodies : constant Body_List :=
        [U ("<< /Type /Catalog /Pages 2 0 R >>"),
         U ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
         U ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Rotate 90 /Contents 5 0 R"
            & " /Resources << /Font << /F1 6 0 R >> >> /Annots [<< /Type /Annot /Subtype /Link"
            & " /Rect [72 690 200 715] /A << /S /URI /URI (https://example.org/) >> >>] >>"),
         U ("<< /Title (Smoke) /CreationDate (D:20240102) >>"),
         U ("<< /Length" & Natural'Image (Content'Length) & " >>" & LF & "stream" & LF & Content & LF & "endstream"),
         U ("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>")];
      function Pad (N : Natural) return String is
         S : constant String := Natural'Image (N);
      begin
         return [1 .. 11 - S'Length => '0'] & S (2 .. S'Last);
      end Pad;
      use Ada.Strings.Unbounded;
      Out_Text : Unbounded_String := To_Unbounded_String (Head);
      Table    : Unbounded_String;
   begin
      for K in Bodies'Range loop
         Append (Table, Pad (Length (Out_Text)) & " 00000 n" & Character'Val (13) & LF);
         Append (Out_Text, Natural'Image (K) (2 .. Natural'Image (K)'Last) & " 0 obj" & LF & Bodies (K) & LF
                 & "endobj" & LF);
      end loop;
      return To_String (Out_Text) & "xref" & LF & "0 7" & LF & "0000000000 65535 f" & Character'Val (13) & LF
        & To_String (Table) & "trailer" & LF & "<< /Size 7 /Root 1 0 R /Info 4 0 R >>" & LF & "startxref" & LF
        & Natural'Image (Length (Out_Text)) & LF & "%%EOF" & LF;
   end Smoke_File;

   --  Checks the version, limits, context creation and diagnostics.
   procedure Check_Basics is
   begin
      Check (Pdflib.Version = "0.1.0-dev", "version");
      Check (Pdflib.Limits.Validate (Pdflib.Limits.Default_Profile) = Pdflib.Success, "default limits");
      Pdflib.Contexts.Create (Context, Pdflib.Limits.Default_Profile, Result);
      Check (Result = Pdflib.Success and then Context.Is_Open, "context create");
      List.Add (Pdflib.Diagnostics.Object_Missing, Pdflib.Diagnostics.Error, 42);
      Check (List.Has_Error and then List.Primary_Failure.Offset = 42, "diagnostics");
      Check (Pdflib.Diagnostics.Identifier (Pdflib.Diagnostics.Object_Missing) = "pdf.syntax.object_missing",
             "diagnostic identifier");
   end Check_Basics;

   --  Checks the open document Doc: its state, page 1 and its metadata.
   procedure Check_Document (Doc : Pdflib.Documents.Document) is
      Page          : Pdflib.Pages.Page_Descriptor;
      Width, Height : Natural;
      Info          : Pdflib.Metadata.Document_Info;
      Messages      : Pdflib.Diagnostics.Diagnostic_List;
   begin
      Check (Result = Pdflib.Success and then Doc.Is_Open and then Doc.Minor_Version = 7, "document open");
      Check (not Doc.Was_Repaired, "undamaged document not repaired");
      Check (Pdflib.Pages.Count (Doc) = 1, "page count");
      Check (not Pdflib.Security.Info (Doc).Encrypted, "security info");
      Pdflib.Pages.Get (Doc, 1, Page, Result);
      Check (Result = Pdflib.Success and then Page.Rotation = 90 and then Page.Width = 792.0, "page descriptor");
      Pdflib.Pages.Pixel_Size (Page, 72.0, Width, Height, Result);
      Check (Width = 792 and then Height = 612, "pixel size");
      Pdflib.Metadata.Get_Info (Doc, Info, Messages, Result);
      Check (Result = Pdflib.Success and then Info.Creation_Date.Year = 2024
             and then Ada.Strings.Wide_Wide_Unbounded.Length (Info.Texts (Pdflib.Metadata.Title).Text) = 5,
             "metadata");
   end Check_Document;

   --  Checks the link and the search results of page 1 of Doc.
   procedure Check_Links_And_Search
     (Doc : Pdflib.Documents.Document; Messages : in out Pdflib.Diagnostics.Diagnostic_List)
   is
      Links : Pdflib.Navigation.Link_List;
      Found : Pdflib.Search.Search_Result;
   begin
      Pdflib.Navigation.Get_Links (Doc, 1, Links, Messages, Result);
      Check (Result = Pdflib.Success and then Links.Length = 1
             and then Links.Element (1).Target.Kind = Pdflib.Navigation.External_URI
             and then Ada.Strings.Unbounded.To_String (Links.Element (1).Target.URI) = "https://example.org/",
             "link");
      Pdflib.Search.Find (Doc, "HELLO", 1, 1, Found, Messages, Result, (Case_Fold => True, others => <>));
      Check (Result = Pdflib.Success and then Found.Match_Count = 2 and then Found.Quad_Count (1) = 5
             and then Found.Matched_Text (2) = "hello", "search");
   end Check_Links_And_Search;

   --  Checks the thumbnail of the display list Display after its document was closed.
   procedure Check_Thumbnail
     (Display : Pdflib.Display_Lists.Display_List; Messages : in out Pdflib.Diagnostics.Diagnostic_List)
   is
      Thumb : Pdflib.Rendering.Surface;
   begin
      Pdflib.Rendering.Thumbnail (Display, 64, 64, Thumb, Messages, Result);
      Check (Result = Pdflib.Success and then Thumb.Width = 64 and then Thumb.Height = 50
             and then Pdflib.Rendering."=" (Thumb.Pixel (10, 10), (255, 255, 255, 255)), "thumbnail after close");
   end Check_Thumbnail;

   --  Checks text extraction, hit testing and selection on Display after its document was closed.
   procedure Check_Text
     (Display : Pdflib.Display_Lists.Display_List; Messages : in out Pdflib.Diagnostics.Diagnostic_List)
   is
      Extracted : Pdflib.Text.Extracted_Text;
   begin
      Pdflib.Text.Extract (Display, Extracted, Messages, Result);
      Check (Result = Pdflib.Success and then Pdflib.Text.UTF_8 (Extracted) = "Hello pdflib, hello search"
             and then Pdflib.Text.Is_Complete (Extracted), "text extraction after close");
      declare
         First : constant Pdflib.Text.Text_Cluster := Pdflib.Text.Cluster (Extracted, 1);
         Hit   : constant Pdflib.Selection.Hit :=
           Pdflib.Selection.Hit_Test (Extracted, ((First.Box (1).X + First.Box (3).X) / 2.0,
                                                  (First.Box (1).Y + First.Box (3).Y) / 2.0));
      begin
         Check (Hit.Found and then Hit.Inside and then Hit.Cluster = 1
                and then Pdflib.Selection.Range_Text (Extracted, 1, 6) = "Hello", "hit test and selection");
      end;
   end Check_Text;

   --  Builds the display list of page 1 of Doc, checks it, closes Doc, and checks that the list still
   --  renders and extracts.
   procedure Check_Display_List (Doc : in out Pdflib.Documents.Document) is
      Display  : Pdflib.Display_Lists.Display_List;
      Messages : Pdflib.Diagnostics.Diagnostic_List;
   begin
      Pdflib.Display_Lists.Build (Display, Doc, 1, Messages, Result);
      Check (Result = Pdflib.Success and then Display.Is_Complete, "display list");
      Check_Links_And_Search (Doc, Messages);
      Doc.Close;
      Check (Display.Is_Built and then Display.Page_Width = 792.0, "display list survives close");
      Check_Thumbnail (Display, Messages);
      Check_Text (Display, Messages);
   end Check_Display_List;

   --  Opens Data, checks the document, then checks that Data damaged is rejected without repair and
   --  repaired otherwise.
   procedure Check_Smoke_File (Data : in out Pdflib.Byte_Array) is
      Doc : Pdflib.Documents.Document;
   begin
      Pdflib.Documents.Open_Memory (Doc, Data, Context, Result, Password => "unused");
      Check_Document (Doc);
      Check_Display_List (Doc);
      Check (not Doc.Is_Open and then Context.Live_Bytes = 0, "document close");
      Data (Data'First) := 0;
      Pdflib.Documents.Open_Memory (Doc, Data, Context, Result, Repair => False);
      Check (Result = Pdflib.Invalid_Document and then not Doc.Is_Open, "invalid document");
      Pdflib.Documents.Open_Memory (Doc, Data, Context, Result);
      Check (Result = Pdflib.Success and then Doc.Was_Repaired, "damaged document repaired");
      Doc.Close;
   end Check_Smoke_File;
begin
   Check_Basics;
   declare
      Text : constant String := Smoke_File;
      Data : Pdflib.Byte_Array (1 .. Text'Length);
   begin
      for K in Text'Range loop
         Data (K) := Character'Pos (Text (K));
      end loop;
      Check_Smoke_File (Data);
   end;
   Context.Destroy;
   Check (not Context.Is_Open, "context destroy");

   if Failures > 0 then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Pdflib_Public_Api_Smoke;
