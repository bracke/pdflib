with Ada.Command_Line;
with Ada.Text_IO;
with Pdflib;
with Pdflib.Contexts;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Limits;
with Pdflib.Metadata;
with Pdflib.Pages;
with Pdflib.Rendering;
with Pdflib.Text;
with Ada.Strings.Wide_Wide_Unbounded;

--  An external consumer: it withs only public pdflib packages (a with of
--  Pdflib.Internal.* would not compile here, because this unit is not a
--  descendant of Pdflib). Each check prints a line; any failure sets a
--  nonzero exit status.
procedure Pdflib_Public_Api_Smoke is
   use type Pdflib.Status;
   use type Pdflib.Byte_Count;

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
begin
   Check (Pdflib.Version = "0.1.0-dev", "version");
   Check (Pdflib.Limits.Validate (Pdflib.Limits.Default_Profile) = Pdflib.Success, "default limits");
   Pdflib.Contexts.Create (Context, Pdflib.Limits.Default_Profile, Result);
   Check (Result = Pdflib.Success and then Context.Is_Open, "context create");
   List.Add (Pdflib.Diagnostics.Object_Missing, Pdflib.Diagnostics.Error, 42);
   Check (List.Has_Error and then List.Primary_Failure.Offset = 42, "diagnostics");
   Check (Pdflib.Diagnostics.Identifier (Pdflib.Diagnostics.Object_Missing) = "pdf.syntax.object_missing",
          "diagnostic identifier");
   declare
      LF   : constant Character := Character'Val (10);
      Head : constant String := "%PDF-1.7" & LF;
      O1   : constant String := "1 0 obj" & LF & "<< /Type /Catalog /Pages 2 0 R >>" & LF & "endobj" & LF;
      O2   : constant String := "2 0 obj" & LF & "<< /Type /Pages /Kids [3 0 R] /Count 1 >>" & LF & "endobj" & LF;
      O3   : constant String := "3 0 obj" & LF & "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Rotate 90 >>"
        & LF & "endobj" & LF;
      O4   : constant String := "4 0 obj" & LF & "<< /Title (Smoke) /CreationDate (D:20240102) >>" & LF & "endobj"
        & LF;
      function Pad (N : Natural) return String is
         S : constant String := Natural'Image (N);
      begin
         return [1 .. 11 - S'Length => '0'] & S (2 .. S'Last);
      end Pad;
      Xref : constant Natural := Head'Length + O1'Length + O2'Length + O3'Length + O4'Length;
      Text : constant String := Head & O1 & O2 & O3 & O4 & "xref" & LF & "0 5" & LF
        & "0000000000 65535 f" & Character'Val (13) & LF
        & Pad (Head'Length) & " 00000 n" & Character'Val (13) & LF
        & Pad (Head'Length + O1'Length) & " 00000 n" & Character'Val (13) & LF
        & Pad (Head'Length + O1'Length + O2'Length) & " 00000 n" & Character'Val (13) & LF
        & Pad (Head'Length + O1'Length + O2'Length + O3'Length) & " 00000 n" & Character'Val (13) & LF
        & "trailer" & LF & "<< /Size 5 /Root 1 0 R /Info 4 0 R >>" & LF & "startxref" & LF & Natural'Image (Xref) & LF
        & "%%EOF" & LF;
      Data : Pdflib.Byte_Array (1 .. Text'Length);
      Doc  : Pdflib.Documents.Document;
   begin
      for K in Text'Range loop
         Data (K) := Character'Pos (Text (K));
      end loop;
      Pdflib.Documents.Open_Memory (Doc, Data, Context, Result);
      Check (Result = Pdflib.Success and then Doc.Is_Open and then Doc.Minor_Version = 7, "document open");
      Check (Pdflib.Pages.Count (Doc) = 1, "page count");
      declare
         Page          : Pdflib.Pages.Page_Descriptor;
         Width, Height : Natural;
         Info          : Pdflib.Metadata.Document_Info;
         Messages      : Pdflib.Diagnostics.Diagnostic_List;
      begin
         Pdflib.Pages.Get (Doc, 1, Page, Result);
         Check (Result = Pdflib.Success and then Page.Rotation = 90 and then Page.Width = 792.0, "page descriptor");
         Pdflib.Pages.Pixel_Size (Page, 72.0, Width, Height, Result);
         Check (Width = 792 and then Height = 612, "pixel size");
         Pdflib.Metadata.Get_Info (Doc, Info, Messages, Result);
         Check (Result = Pdflib.Success and then Info.Creation_Date.Year = 2024
                and then Ada.Strings.Wide_Wide_Unbounded.Length (Info.Texts (Pdflib.Metadata.Title).Text) = 5,
                "metadata");
      end;
      declare
         List     : Pdflib.Display_Lists.Display_List;
         Messages : Pdflib.Diagnostics.Diagnostic_List;
      begin
         Pdflib.Display_Lists.Build (List, Doc, 1, Messages, Result);
         Check (Result = Pdflib.Success and then List.Is_Complete and then List.Length = 0, "display list");
         Doc.Close;
         Check (List.Is_Built and then List.Page_Width = 792.0, "display list survives close");
         declare
            Thumb : Pdflib.Rendering.Surface;
         begin
            Pdflib.Rendering.Thumbnail (List, 64, 64, Thumb, Messages, Result);
            Check (Result = Pdflib.Success and then Thumb.Width = 64 and then Thumb.Height = 50
                   and then Pdflib.Rendering."=" (Thumb.Pixel (10, 10), (255, 255, 255, 255)), "thumbnail after close");
         end;
         declare
            Extracted : Pdflib.Text.Extracted_Text;
         begin
            Pdflib.Text.Extract (List, Extracted, Messages, Result);
            Check (Result = Pdflib.Success and then Pdflib.Text.Length (Extracted) = 0
                   and then Pdflib.Text.Is_Complete (Extracted), "text extraction after close");
         end;
      end;
      Check (not Doc.Is_Open and then Context.Live_Bytes = 0, "document close");
      Data (1) := 0;
      Pdflib.Documents.Open_Memory (Doc, Data, Context, Result);
      Check (Result = Pdflib.Invalid_Document and then not Doc.Is_Open, "invalid document");
   end;
   Context.Destroy;
   Check (not Context.Is_Open, "context destroy");

   if Failures > 0 then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Pdflib_Public_Api_Smoke;
