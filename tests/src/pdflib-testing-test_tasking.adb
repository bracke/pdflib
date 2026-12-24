with Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with AUnit.Assertions;
with Jpeglib.Encoding;
with Jpeglib.Images;
with Jpeglib.Results;
with Jpeglib.Streams;
with Pdflib.Cancellation;
with Pdflib.Contexts;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Cancellation_Hooks;
with Pdflib.Internal.DCT;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Image_Cache;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Test_Support;
with Pdflib.Limits;
with Pdflib.Navigation;
with Pdflib.Pages;
with Pdflib.Rendering;
with Pdflib.Testing.Font_Builder;
with Pdflib.Testing.Font_Files;
with Pdflib.Testing.Writer;
with Pdflib.Text;

package body Pdflib.Testing.Test_Tasking is
   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   package DL renames Pdflib.Display_Lists;
   package R renames Pdflib.Rendering;
   package Cache renames Pdflib.Internal.Image_Cache;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P14 tasking, cache, cancellation, tiles and limits");
   end Name;

   ------------------------------------------------------------------
   --  Fixtures

   --  A 64 x 64 RGB image whose samples depend on Seed.
   function Image_Data (Seed : Natural) return String is
      Data : String (1 .. 64 * 64 * 3);
   begin
      for Y in 0 .. 63 loop
         for X in 0 .. 63 loop
            for C in 0 .. 2 loop
               Data (1 + (Y * 64 + X) * 3 + C) := Character'Val ((X * 4 + Y * (C + 1) + Seed * 37) mod 256);
            end loop;
         end loop;
      end loop;
      return Data;
   end Image_Data;

   Image_Dict : constant String := "/Type /XObject /Subtype /Image /Width 64 /Height 64 /BitsPerComponent 8"
     & " /ColorSpace /DeviceRGB /Interpolate true";

   --  Four pages, rotated 0/90/180/270, with text in an embedded TrueType
   --  font (filled, as a clip, in a group and in the annotation appearance);
   --  pages 1-3 share image A (object 20),
   --  page 2 also uses image B (21), page 3 image C (22), page 4 only C. Each page has a
   --  transparency group, a soft mask, a tiling pattern, a radial shading,
   --  clips and an annotation appearance.
   function Rich_File return Byte_Array is
      W : Writer.Writer;
      function Content (Image : String) return String is
        ("q 0.9 0 0 0.9 4 3 cm 0 0 72 54 re W n /Sh sh Q"
         & " q /SM gs /Pattern cs /P1 scn 6 6 40 30 re f Q"
         & " q 40 0 0 30 30 20 cm /" & Image & " Do Q"
         & " q /Mul gs 0 0 1 rg 20 10 30 35 re f Q"
         & " q 0.5 0 0 0.5 10 30 cm /Grp Do Q"
         & " BT /F1 9 Tf 0 0 0.6 rg 6 44 Td (ABC DA) Tj ET"
         & " q BT /F1 14 Tf 7 Tr 30 4 Td (AB) Tj ET 1 0.5 0 rg 28 2 34 14 re f Q");
      Common : constant String := Content ("ImA");
      Res : constant String :=
        "/Shading << /Sh << /ShadingType 3 /ColorSpace /DeviceRGB /Coords [36 27 0 36 27 40] /Extend [false true]"
        & " /Function << /FunctionType 2 /Domain [0 1] /C0 [1 1 0.8] /C1 [0 0.4 0.2] /N 1 >> >> >>"
        & " /Pattern << /P1 30 0 R >> /XObject << /ImA 20 0 R /ImB 21 0 R /ImC 22 0 R /Grp 31 0 R >>"
        & " /ExtGState << /SM << /SMask << /S /Luminosity /G 32 0 R >> >> /Mul << /BM /Multiply /ca 0.7 >>"
        & " /Half << /ca 0.5 >> >> /Font << /F1 50 0 R >>";
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R 6 0 R] /Count 4 /MediaBox [0 0 72 54]"
                & " /Resources << " & Res & " >> >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /Contents 10 0 R /Annots [40 0 R] >>");
      W.Object (4, "<< /Type /Page /Parent 2 0 R /Rotate 90 /Contents 11 0 R >>");
      W.Object (5, "<< /Type /Page /Parent 2 0 R /Rotate 180 /Contents 12 0 R >>");
      W.Object (6, "<< /Type /Page /Parent 2 0 R /Rotate 270 /Contents 13 0 R >>");
      W.Stream (10, "", Common);
      W.Stream (11, "", Common & " q 20 0 0 20 45 5 cm /ImB Do Q");
      W.Stream (12, "", Common & " q 20 0 0 20 45 5 cm /ImC Do Q");
      W.Stream (13, "", Content ("ImC"));
      W.Stream (20, Image_Dict, Image_Data (1));
      W.Stream (21, Image_Dict, Image_Data (2));
      W.Stream (22, Image_Dict, Image_Data (3));
      W.Stream (30, "/PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 6 6] /XStep 6 /YStep 6 /Resources << >>",
                "1 0 0 rg 0 0 3 3 re f 0 0.6 0 rg 3 3 3 3 re f");
      W.Stream (31, "/Type /XObject /Subtype /Form /BBox [0 0 50 50] /Group << /S /Transparency /K true >>"
                & " /Resources << /ExtGState << /H << /ca 0.5 >> >> /Font << /F1 50 0 R >> >>",
                "/H gs 0 g 0 0 30 30 re f 20 20 30 30 re f 1 0 0 rg BT /F1 16 Tf 4 4 Td (CA) Tj ET");
      W.Stream (32, "/Type /XObject /Subtype /Form /BBox [0 0 72 54] /Group << /S /Transparency /CS /DeviceGray >>"
                & " /Resources << /Shading << /G << /ShadingType 2 /ColorSpace /DeviceGray /Coords [0 0 72 0]"
                & " /Function << /FunctionType 2 /Domain [0 1] /C0 [0.2] /C1 [1] /N 1 >> >> >> >>", "/G sh");
      W.Object (40, "<< /Type /Annot /Subtype /Square /Rect [50 30 70 50] /F 4 /AP << /N 41 0 R >> >>");
      W.Stream (41, "/Type /XObject /Subtype /Form /BBox [0 0 10 10] /Resources << /Font << /F1 50 0 R >> >>",
                "1 0 1 rg 1 1 8 8 re f 0 g BT /F1 6 Tf 2 2 Td (D) Tj ET");
      W.Object (50, "<< /Type /Font /Subtype /TrueType /BaseFont /TestTT /FirstChar 32 /LastChar 97 /Widths "
                & Font_Files.Widths & " /Encoding /WinAnsiEncoding /FontDescriptor 51 0 R >>");
      W.Object (51, "<< /Type /FontDescriptor /FontName /TestTT /Flags 32" & Font_Files.Descriptor_Tail
                & " /FontFile2 52 0 R >>");
      W.Stream (52, "", Font_Builder.TrueType (Font_Builder.Unicode_And_Mac));
      W.Classic_Xref ("<< /Size 53 /Root 1 0 R >>");
      return W.Bytes;
   end Rich_File;

   Roomy : constant Limits.Limit_Profile :=
     (Limits.Default_Profile with delta Max_Concurrent_Operations => 32);

   procedure Open (Doc : in out Documents.Document; Profile : Limits.Limit_Profile := Roomy) is
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Rich_File, Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
   end Open;

   --  Builds and renders a page at DPI; returns the RGBA bytes (empty on failure).
   function Render_Page (Doc : Documents.Document; Page : Positive; DPI : Long_Float := 96.0) return Byte_Array is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      Target   : R.Surface;
   begin
      DL.Build (List, Doc, Page, Messages, Result);
      if Result /= Success then
         return [];
      end if;
      R.Render (List, DPI, Target, Messages, Result);
      if Result /= Success then
         return [];
      end if;
      return R.Bytes (Target);
   end Render_Page;

   function Render_List (List : DL.Display_List) return Byte_Array is
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      Target   : R.Surface;
   begin
      R.Render (List, 96.0, Target, Messages, Result);
      Assert (Result = Success, "render list");
      return R.Bytes (Target);
   end Render_List;

   function State_Of (Doc : Documents.Document) return Internal.Document_State.State_Access is
     (Internal.Document_State.Get (Doc));

   --  The text of a page with every cluster's quad and mapping source, as
   --  one string (empty on failure); Order as given.
   function Text_Signature (Doc : Documents.Document; Page : Positive;
                            Order : Pdflib.Text.Text_Order := Pdflib.Text.Reading_Order) return String
   is
      List     : DL.Display_List;
      Target   : Pdflib.Text.Extracted_Text;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      Sig      : Unbounded_String;
   begin
      DL.Build (List, Doc, Page, Messages, Result);
      if Result /= Success then
         return "";
      end if;
      Pdflib.Text.Extract (List, Target, Messages, Result, (Order => Order, others => <>));
      if Result /= Success then
         return "";
      end if;
      Append (Sig, Pdflib.Text.UTF_8 (Target));
      for K in 1 .. Pdflib.Text.Cluster_Count (Target) loop
         declare
            C : constant Pdflib.Text.Text_Cluster := Pdflib.Text.Cluster (Target, K);
         begin
            Append (Sig, "|" & C.Source'Image & C.Text_First'Image & C.Text_Last'Image);
            for P of C.Box loop
               Append (Sig, P.X'Image & P.Y'Image);
            end loop;
         end;
      end loop;
      return To_String (Sig);
   end Text_Signature;

   ------------------------------------------------------------------
   --  P14-01 concurrent work equals serial work

   type Byte_Array_Access is access constant Byte_Array;

   type Reference_Set is array (1 .. 4) of Byte_Array_Access;

   type String_Access is access constant String;
   type Text_Set is array (1 .. 4) of String_Access;

   task type Worker (Doc : not null access constant Documents.Document; Seed : Positive) is
      entry Start (References : Reference_Set; Texts : Text_Set);
      entry Report (Equal : out Boolean);
   end Worker;

   task body Worker is
      Expected : Reference_Set;
      Text_Of  : Text_Set;
      Same     : Boolean := True;
   begin
      accept Start (References : Reference_Set; Texts : Text_Set) do
         Expected := References;
         Text_Of := Texts;
      end Start;
      for Round in 1 .. 3 loop
         for K in 0 .. 3 loop
            declare
               Page : constant Positive := 1 + (K + Seed + Round) mod 4;
            begin
               --  Alternate render-then-extract and extract-then-render.
               if (Round + K) mod 2 = 0 then
                  Same := Same and then Render_Page (Doc.all, Page) = Expected (Page).all;
                  Same := Same and then Text_Signature (Doc.all, Page) = Text_Of (Page).all;
               else
                  Same := Same and then Text_Signature (Doc.all, Page) = Text_Of (Page).all;
                  Same := Same and then Render_Page (Doc.all, Page) = Expected (Page).all;
               end if;
            end;
         end loop;
      end loop;
      accept Report (Equal : out Boolean) do
         Equal := Same;
      end Report;
   exception
      --  An exception in a task body is otherwise silent and Report would never be accepted, leaving the
      --  test waiting: every exception is reported as unequal output.
      when others =>  --  AQ: audited exception boundary
         accept Report (Equal : out Boolean) do
            Equal := False;
         end Report;
   end Worker;

   procedure Concurrent_Equals_Serial (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Shared     : aliased Documents.Document;
      Other      : aliased Documents.Document;
      Serial     : aliased Documents.Document;
      References : Reference_Set;
      Texts      : Text_Set;
   begin
      --  Serial references from a separate document (cold cache).
      Open (Serial);
      for Page in 1 .. 4 loop
         References (Page) := new Byte_Array'(Render_Page (Serial, Page));
         Assert (References (Page)'Length > 0, "serial render of page" & Page'Image);
         Texts (Page) := new String'(Text_Signature (Serial, Page));
         Assert (Texts (Page)'Length > 0, "serial extraction of page" & Page'Image);
      end loop;
      Assert (Texts (1).all (1 .. 6) = "ABC DA", "page text extracted: " & Texts (1).all);
      Assert (References (1).all /= References (2).all, "pages differ");
      Open (Shared);
      Open (Other);
      declare
         type Worker_Access is access Worker;   --  the tasks' master is this block
         Workers : constant array (1 .. 4) of Worker_Access :=
           [new Worker (Shared'Access, 1), new Worker (Shared'Access, 2), new Worker (Shared'Access, 3),
            new Worker (Other'Access, 4)];
         Equal   : Boolean;
      begin
         for W of Workers loop
            W.Start (References, Texts);
         end loop;
         for K in Workers'Range loop
            select
               Workers (K).Report (Equal);
            or
               delay 300.0;
               Assert (False, "worker" & K'Image & " hung");
            end select;
            Assert (Equal, "worker" & K'Image & " output differs from serial");
         end loop;
      end;
      --  Repeated builds reuse the decoded images of the shared document.
      Assert (Cache.Length (State_Of (Shared).Images) = 3, "three images cached");
      Assert (Render_Page (Shared, 1) = References (1).all, "warm build equals cold build");
      Assert (Text_Signature (Shared, 1) = Texts (1).all, "warm extraction equals cold extraction");
   end Concurrent_Equals_Serial;

   ------------------------------------------------------------------
   --  P14-02 cache pressure, pins and accounting

   procedure Cache_Pressure (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Probe    : Documents.Document;
      Footprint : Byte_Count;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      --  The footprint of one image.
      Open (Probe);
      declare
         List : DL.Display_List;
      begin
         DL.Build (List, Probe, 1, Messages, Result);
         Assert (Result = Success, "probe");
         Footprint := Cache.Used_Bytes (State_Of (Probe).Images);
         Assert (Footprint > 64 * 64 * 3, "image footprint");
         Assert (Cache.Pinned (State_Of (Probe).Images) = 1, "an image used by a live list is pinned");
      end;
      Assert (Cache.Pinned (State_Of (Probe).Images) = 0, "released list unpins");
      Documents.Close (Probe);
      declare
         Context : Contexts.Context;
         Doc     : Documents.Document;
         Profile : constant Limits.Limit_Profile :=
           (Roomy with delta Cache_Bytes => Footprint + Footprint / 2);
         First   : DL.Display_List;
         Second  : DL.Display_List;
         Base    : Byte_Count;
      begin
         Contexts.Create (Context, Profile, Result);
         Assert (Result = Success, "context");
         Base := Contexts.Live_Bytes (Context);
         Documents.Open_Memory (Doc, Rich_File, Context, Result);
         Assert (Result = Success, "open");
         --  Page 1 caches A and pins it.
         DL.Build (First, Doc, 1, Messages, Result);
         Assert (Result = Success and then Cache.Length (State_Of (Doc).Images) = 1, "A cached");
         --  Page 2 needs A (hit) and B: no room, A is pinned, so B stays private.
         DL.Build (Second, Doc, 2, Messages, Result);
         Assert (Result = Success, "page 2");
         Assert (Cache.Length (State_Of (Doc).Images) = 1 and then Cache.Evictions (State_Of (Doc).Images) = 0,
                 "pinned entry not evicted");
         Assert (Cache.Used_Bytes (State_Of (Doc).Images) <= Profile.Cache_Bytes, "cache within Cache_Bytes");
         --  With both lists released, C replaces the least recently used entry.
         DL.Clear (First);
         DL.Clear (Second);
         Assert (Cache.Pinned (State_Of (Doc).Images) = 0, "nothing pinned");
         DL.Build (First, Doc, 4, Messages, Result);   --  page 4 uses only C
         Assert (Result = Success, "page 4");
         Assert (Cache.Evictions (State_Of (Doc).Images) >= 1 and then Cache.Length (State_Of (Doc).Images) = 1,
                 "LRU eviction under pressure");
         --  The list keeps its images after the document closes.
         declare
            Before : constant Byte_Array := Render_List (First);
            After  : R.Surface;
         begin
            Documents.Close (Doc);
            R.Render (First, 96.0, After, Messages, Result);
            Assert (Result = Success and then R.Bytes (After) = Before, "detached snapshot after Close");
         end;
         DL.Clear (First);
         Assert (Contexts.Live_Bytes (Context) = Base, "every reservation released:"
                 & Contexts.Live_Bytes (Context)'Image & " vs" & Base'Image);
         --  A build that fails for lack of memory releases what it reserved:
         --  the context total leaves room for the open document and about
         --  one and a half images, with caching disabled, so page 2 (two
         --  images) cannot be built.
         declare
            Probe2  : Contexts.Context;
            Doc2    : Documents.Document;
            Opened  : Byte_Count;
         begin
            Contexts.Create (Probe2, Roomy, Result);
            Documents.Open_Memory (Doc2, Rich_File, Probe2, Result);
            Assert (Result = Success, "probe open");
            Opened := Contexts.Live_Bytes (Probe2);
            Documents.Close (Doc2);
            declare
               Total    : constant Byte_Count := Opened + Footprint + Footprint / 2;
               Tight    : constant Limits.Limit_Profile :=
                 (Roomy with delta Total_Live_Bytes => Total, Document_Live_Bytes => Total,
                                   Operation_Work_Bytes => Total, Memory_Source_Bytes => Rich_File'Length,
                                   Cache_Bytes => 1);
               Small    : Documents.Document;
               List     : DL.Display_List;
               Context2 : Contexts.Context;
            begin
               Contexts.Create (Context2, Tight, Result);
               Assert (Result = Success, "tight context: " & Result'Image);
               Documents.Open_Memory (Small, Rich_File, Context2, Result);
               Assert (Result = Success, "tight open: " & Result'Image);
               Base := Contexts.Live_Bytes (Context2);
               DL.Build (List, Small, 2, Messages, Result);
               Assert (Result = Resource_Limit_Exceeded, "page 2 does not fit: " & Result'Image);
               Assert (not List.Is_Built, "no partial list");
               Assert (Cache.Length (State_Of (Small).Images) = 0, "nothing cached");
               Assert (Contexts.Live_Bytes (Context2) = Base, "failed build released its reservations");
            end;
         end;
      end;
   end Cache_Pressure;

   ------------------------------------------------------------------
   --  P14-03 cancellation

   --  A page that takes minutes to render unless cancelled.
   function Heavy_File return Byte_Array is
      W       : Writer.Writer;
      Content : Unbounded_String;
   begin
      for K in 1 .. 4_000 loop
         Append (Content, "0." & Character'Val (Character'Pos ('0') + K mod 10) & " g 0 0 500 500 re f ");
      end loop;
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 500 500] /Contents 4 0 R >>");
      W.Stream (4, "", To_String (Content));
      W.Classic_Xref ("<< /Size 5 /Root 1 0 R >>");
      return W.Bytes;
   end Heavy_File;

   --  One page of text in the test font: Lines Tj operators of Glyphs "A"s
   --  each, at Size points (one line per Tj at the same origin when Size is
   --  large, so every glyph covers most of the page).
   function Text_File (Lines, Glyphs : Positive; Size : Positive) return Byte_Array is
      W       : Writer.Writer;
      Content : Unbounded_String;
      Run     : constant String (1 .. Glyphs) := [others => 'A'];
   begin
      Append (Content, "BT /F1" & Size'Image & " Tf");
      for K in 1 .. Lines loop
         Append (Content, " 0 0 0." & Character'Val (Character'Pos ('0') + K mod 10) & " rg 1 0 0 1 0"
                 & Natural'Image ((K * 7) mod 480) & " Tm (" & Run & ") Tj");
      end loop;
      Append (Content, " ET");
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 500 500] /Contents 4 0 R"
                & " /Resources << /Font << /F1 50 0 R >> >> >>");
      W.Stream (4, "", To_String (Content));
      W.Object (50, "<< /Type /Font /Subtype /TrueType /BaseFont /TestTT /FirstChar 32 /LastChar 97 /Widths "
                & Font_Files.Widths & " /Encoding /WinAnsiEncoding /FontDescriptor 51 0 R >>");
      W.Object (51, "<< /Type /FontDescriptor /FontName /TestTT /Flags 32" & Font_Files.Descriptor_Tail
                & " /FontFile2 52 0 R >>");
      W.Stream (52, "", Font_Builder.TrueType (Font_Builder.Unicode_And_Mac));
      W.Classic_Xref ("<< /Size 53 /Root 1 0 R >>");
      return W.Bytes;
   end Text_File;

   --  A Size x Size RGB baseline JPEG of noise.
   function Noise_JPEG (Size : Positive) return Byte_Array is
      Input   : aliased Jpeglib.Streams.Byte_Array := [1 .. Size * Size * 3 => 0];
      procedure Free is new Ada.Unchecked_Deallocation
        (Jpeglib.Streams.Byte_Array, Jpeglib.Streams.Byte_Array_Access);
      Storage : Jpeglib.Streams.Byte_Array_Access := new Jpeglib.Streams.Byte_Array (1 .. Size * Size * 4 + 65_536);
      Target  : aliased Jpeglib.Streams.Fixed_Buffer_Destination;
      Coder   : Jpeglib.Encoding.Encoder;
      Outcome : Jpeglib.Results.Result;
      Seed    : Natural := 7;
   begin
      for K in Input'Range loop
         Seed := (Seed * 1_103 + 4_721) mod 65_521;
         Input (K) := Jpeglib.Byte ((Seed + K / 3) mod 256);
      end loop;
      Jpeglib.Streams.Open (Target, Storage);
      Jpeglib.Encoding.Initialize (Coder, Target'Access, (Quality => 90, others => <>));
      Outcome := Jpeglib.Encoding.Encode_Image
        (Coder, (Descriptor => (Width => Jpeglib.Image_Width (Size), Height => Jpeglib.Image_Height (Size),
                                Format => Jpeglib.Images.RGB_24, Stride => Jpeglib.Row_Stride (Size * 3),
                                Accessible_Bytes => Jpeglib.Byte_Count (Input'Length)),
                 Storage => Input'Unchecked_Access));
      Assert (Jpeglib.Results.Succeeded (Outcome), "noise JPEG encode");
      declare
         Last   : constant Natural := Natural (Jpeglib.Streams.Offset (Target));
         Result : Byte_Array (1 .. Last);
      begin
         for K in 1 .. Last loop
            Result (K) := Byte (Storage (K));
         end loop;
         Free (Storage);
         return Result;
      end;
   end Noise_JPEG;

   task type Renderer (List : not null access constant DL.Display_List; Token : Cancellation.Token_Access) is
      entry Report (Result : out Status; Empty : out Boolean);
   end Renderer;

   task body Renderer is
      Target   : R.Surface;
      Messages : Diagnostics.Diagnostic_List;
      Outcome  : Status;
   begin
      R.Render (List.all, 300.0, Target, Messages, Outcome, Cancel => Token);
      accept Report (Result : out Status; Empty : out Boolean) do
         Result := Outcome;
         Empty := R.Is_Empty (Target);
      end Report;
   end Renderer;

   procedure Cancellation_Points (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Token    : aliased Cancellation.Token;
      Doc      : Documents.Document;
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Open (Doc);
      --  Before the operation starts.
      Cancellation.Request (Token);
      DL.Build (List, Doc, 1, Messages, Result, Cancel => Token'Unchecked_Access);
      Assert (Result = Cancelled and then not List.Is_Built, "build cancelled");
      Assert (Messages.Contains (Diagnostics.Operation_Cancelled), "cancel diagnostic");
      Assert (Cache.Length (State_Of (Doc).Images) = 0, "a cancelled decode caches nothing");
      --  The cache is not poisoned: the next build is complete and equal to a fresh one.
      Cancellation.Reset (Token);
      declare
         Fresh : Documents.Document;
      begin
         Open (Fresh);
         Assert (Render_Page (Doc, 1) = Render_Page (Fresh, 1), "after cancellation output is unchanged");
      end;
      --  Queries poll the token too.
      declare
         Page  : Pages.Page_Descriptor;
         Items : DL.Display_List;
      begin
         Cancellation.Request (Token);
         DL.Build (Items, Doc, 2, Messages, Result, DL.Best_Effort, Token'Unchecked_Access);
         Assert (Result = Cancelled, "best-effort build cancelled");
         declare
            Outline : Navigation.Outline_List;
         begin
            Navigation.Get_Outline (Doc, Outline, Messages, Result, Token'Unchecked_Access);
            Assert (Result = Cancelled, "navigation query cancelled");
         end;
         Cancellation.Reset (Token);
         Pages.Get (Doc, 1, Page, Result);
         Assert (Result = Success, "queries after cancellation");
      end;
      --  During a long render, requested from another task: the one test of
      --  a cross-task request. Its timing has a wide margin (the render takes
      --  minutes, the request comes after 0.2 s, and either way the result
      --  must be Cancelled); the exact points are tested below with
      --  Cancellation_Hooks.
      declare
         Heavy : Documents.Document;
         Long  : aliased DL.Display_List;
         Empty : Boolean;
      begin
         Documents.Open_Memory (Heavy, Heavy_File, Roomy, Result);
         Assert (Result = Success, "heavy open");
         DL.Build (Long, Heavy, 1, Messages, Result);
         Assert (Result = Success, "heavy build");
         Documents.Close (Heavy);   --  the snapshot is detached
         declare
            Job : Renderer (Long'Access, Token'Unchecked_Access);
         begin
            delay 0.2;
            Cancellation.Request (Token);
            select
               Job.Report (Result, Empty);
            or
               delay 60.0;
               Assert (False, "cancelled render did not stop");
            end select;
            Assert (Result = Cancelled and then Empty, "render cancelled mid-way, no partial surface: " & Result'Image);
         end;
      end;
      --  Exact cancellation points (Internal.Cancellation_Hooks, no timing):
      --  each piece of work runs once counting its polls (the first is the
      --  operation's start), is then cancelled at its second, middle and last
      --  poll, must return Cancelled with no partial result each time, and
      --  afterwards runs to the same result again.
      declare
         package Hooks renames Internal.Cancellation_Hooks;
         Probe : constant Cancellation.Token_Access := Token'Unchecked_Access;

         type Work_Access is access procedure (Outcome : out Status; Nothing : out Boolean; Same : out Boolean);

         --  Cancels at every poll from the second when Every, else at the
         --  second, the middle and the last; Least is the fewest polls the
         --  uncancelled run must make.
         procedure Sweep (Label : String; Work : not null Work_Access; Every : Boolean := False;
                          Least : Positive := 3)
         is
            Outcome : Status;
            Nothing : Boolean;
            Same    : Boolean;
            Polls   : Natural;

            procedure Cancel_At (Point : Positive) is
            begin
               Cancellation.Reset (Token);
               Hooks.Arm (Probe, Point);
               Work (Outcome, Nothing, Same);
               Assert (Outcome = Cancelled and then Nothing,
                       Label & " cancelled at poll" & Point'Image & " of" & Polls'Image & ": " & Outcome'Image);
               Assert (Hooks.Observed (Probe) >= Point, Label & " stopped at the poll that saw the request");
            end Cancel_At;
         begin
            --  A warm-up run, so the counted run and the cancelled ones do the
            --  same work (caches filled by a first run poll no more).
            Hooks.Disarm (Probe);
            Cancellation.Reset (Token);
            Work (Outcome, Nothing, Same);
            Assert (Outcome = Success, Label & " warm-up: " & Outcome'Image);
            Hooks.Arm (Probe, 0);
            Work (Outcome, Nothing, Same);
            Polls := Hooks.Observed (Probe);
            Assert (Outcome = Success, Label & " uncancelled: " & Outcome'Image);
            Assert (Polls >= Least, Label & " polls while it works:" & Polls'Image);
            if Every then
               for Point in 2 .. Polls loop
                  Cancel_At (Point);
               end loop;
            else
               Cancel_At (2);
               Cancel_At (Natural'Max (2, Polls / 2));
               Cancel_At (Polls);
            end if;
            Hooks.Disarm (Probe);
            Cancellation.Reset (Token);
            Work (Outcome, Nothing, Same);
            Assert (Outcome = Success and then Same, Label & " after cancellations equals the first run");
         end Sweep;

         Glyph_Doc  : Documents.Document;
         Glyphs     : aliased DL.Display_List;
         Many_Doc   : aliased Documents.Document;
         Many       : aliased DL.Display_List;
         Rich_Reference : Byte_Array_Access;
         Reference  : Byte_Array_Access;
         Text_First : String_Access;
         JPEG_Data  : constant Byte_Array := Noise_JPEG (1_200);
         JPEG_Pixels : Byte_Array_Access;

         --  Glyph rasterization: big glyphs at 150 dpi.
         procedure Render_Glyphs (Outcome : out Status; Nothing : out Boolean; Same : out Boolean) is
            Target : R.Surface;
         begin
            R.Render (Glyphs, 150.0, Target, Messages, Outcome, Cancel => Probe);
            Nothing := R.Is_Empty (Target);
            Same := False;
            if Outcome = Success then
               if Reference = null then
                  Reference := new Byte_Array'(R.Bytes (Target));
               end if;
               Same := R.Bytes (Target) = Reference.all;
            end if;
         end Render_Glyphs;

         --  Glyph placement and outline lookup: 100,000 glyphs.
         procedure Build_Many (Outcome : out Status; Nothing : out Boolean; Same : out Boolean) is
            List : DL.Display_List;
         begin
            DL.Build (List, Many_Doc, 1, Messages, Outcome, Cancel => Probe);
            Nothing := not List.Is_Built;
            Same := Outcome = Success and then List.Is_Complete and then DL.Length (List) = DL.Length (Many);
         end Build_Many;

         --  Extraction of the 100,000 glyphs in reading order.
         procedure Extract_Many (Outcome : out Status; Nothing : out Boolean; Same : out Boolean) is
            Target : Pdflib.Text.Extracted_Text;
         begin
            Pdflib.Text.Extract (Many, Target, Messages, Outcome, Cancel => Probe);
            Nothing := Pdflib.Text.Length (Target) = 0 and then Pdflib.Text.Cluster_Count (Target) = 0;
            Same := False;
            if Outcome = Success then
               if Text_First = null then
                  Text_First := new String'(Pdflib.Text.UTF_8 (Target));
               end if;
               Same := Pdflib.Text.UTF_8 (Target) = Text_First.all
                 and then Pdflib.Text.Cluster_Count (Target) = 100_000;
            end if;
         end Extract_Many;

         --  The rich page 1 of a freshly opened document: font loading, text,
         --  image decode and caching, annotation, every time.
         procedure Build_Rich (Outcome : out Status; Nothing : out Boolean; Same : out Boolean) is
            Doc  : Documents.Document;
            List : DL.Display_List;
         begin
            Open (Doc);
            DL.Build (List, Doc, 1, Messages, Outcome, Cancel => Probe);
            Nothing := not List.Is_Built and then Cache.Length (State_Of (Doc).Images) = 0;
            Same := False;
            if Outcome = Success then
               if Rich_Reference = null then
                  Rich_Reference := new Byte_Array'(Render_List (List));
               end if;
               Same := Render_List (List) = Rich_Reference.all and then Cache.Length (State_Of (Doc).Images) = 1;
            end if;
         end Build_Rich;

         --  A JPEG decode alone, in its own operation.
         procedure Decode_JPEG (Outcome : out Status; Nothing : out Boolean; Same : out Boolean) is
            Env    : Internal.Test_Support.Environment;
            Output : Internal.Byte_Buffers.Owned;
            Width, Height, Components : Natural;
            Before : Byte_Count;
         begin
            Internal.Test_Support.Start (Env, Roomy);
            Env.Op.Finish;
            Env.Op.Start (Env.Context.Session, Roomy, Probe, Result => Outcome);
            Nothing := True;
            Same := False;
            if Outcome /= Success then
               return;
            end if;
            Before := Contexts.Live_Bytes (Env.Context);
            Internal.DCT.Decode (Env.Op, JPEG_Data, Internal.Objects.Null_Value, Output, Width, Height, Components,
                                 Outcome);
            Nothing := Output.Is_Empty and then Contexts.Live_Bytes (Env.Context) = Before;
            if Outcome = Success then
               if JPEG_Pixels = null then
                  JPEG_Pixels := new Byte_Array'(Output.Data.all);
               end if;
               Same := Width = 1_200 and then Components = 3 and then Output.Data.all = JPEG_Pixels.all;
            end if;
         end Decode_JPEG;
      begin
         Documents.Open_Memory (Glyph_Doc, Text_File (Lines => 20, Glyphs => 3, Size => 400), Roomy, Result);
         Assert (Result = Success, "big-glyph open");
         DL.Build (Glyphs, Glyph_Doc, 1, Messages, Result);
         Assert (Result = Success, "big-glyph build: " & Result'Image);
         Documents.Close (Glyph_Doc);   --  a detached snapshot
         Sweep ("glyph rasterization", Render_Glyphs'Unrestricted_Access);

         Documents.Open_Memory (Many_Doc, Text_File (Lines => 50, Glyphs => 2_000, Size => 1), Roomy, Result);
         Assert (Result = Success, "many-glyph open");
         DL.Build (Many, Many_Doc, 1, Messages, Result);
         Assert (Result = Success, "many-glyph build: " & Result'Image);
         Sweep ("glyph-heavy build", Build_Many'Unrestricted_Access);
         Sweep ("text extraction", Extract_Many'Unrestricted_Access);

         --  Every poll of a cold small page: a cancelled build caches no image
         --  and leaves nothing half-loaded, whichever poll sees the request.
         Sweep ("rich page build, every poll", Build_Rich'Unrestricted_Access, Every => True, Least => 2);

         --  jpeglib polls the operation inside the decode (each 4,096 input
         --  bytes and reconstruction row): far more polls than the start
         --  and the copy out could make, and cancelling at the second poll
         --  stops inside jpeglib.
         Sweep ("JPEG decode", Decode_JPEG'Unrestricted_Access, Least => 1_200 / 8);
      end;
   end Cancellation_Points;

   ------------------------------------------------------------------
   --  P14-04 tiles equal the whole render

   procedure Tiles_Equal_Whole (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc      : Documents.Document;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      type Size is record
         W, H : Positive;
      end record;
      Sizes : constant array (1 .. 5) of Size := [(7, 5), (16, 16), (33, 9), (1, 64), (64, 3)];
   begin
      Open (Doc);
      for Page in 1 .. 4 loop
         declare
            List   : DL.Display_List;
            Device : Geometry.Matrix;
            Region : R.Pixel_Rectangle;
            Whole  : R.Surface;
         begin
            DL.Build (List, Doc, Page, Messages, Result);
            Assert (Result = Success, "build");
            Device := R.Page_Transform (List, 133.0);
            R.Page_Region (List, 133.0, Region, Result);
            R.Render_Tile (List, Device, Region, Whole, Messages, Result);
            Assert (Result = Success, "whole");
            for S of Sizes loop
               declare
                  Y : Natural := 0;
               begin
                  while Y < Region.Height loop
                     declare
                        X : Natural := 0;
                        H : constant Positive := Natural'Min (S.H, Region.Height - Y);
                     begin
                        while X < Region.Width loop
                           declare
                              W    : constant Positive := Natural'Min (S.W, Region.Width - X);
                              Tile : R.Surface;
                           begin
                              R.Render_Tile (List, Device, (X, Y, W, H), Tile, Messages, Result);
                              Assert (Result = Success, "tile");
                              for TY in 0 .. H - 1 loop
                                 for TX in 0 .. W - 1 loop
                                    if R."/=" (R.Pixel (Tile, TX, TY), R.Pixel (Whole, X + TX, Y + TY)) then
                                       Assert (False, "page" & Page'Image & " tile" & S.W'Image & S.H'Image
                                               & " differs at" & Natural'(X + TX)'Image & Natural'(Y + TY)'Image);
                                    end if;
                                 end loop;
                              end loop;
                           end;
                           X := X + S.W;
                        end loop;
                     end;
                     Y := Y + S.H;
                  end loop;
               end;
            end loop;
         end;
      end loop;
   end Tiles_Equal_Whole;

   ------------------------------------------------------------------
   --  P14-05 aggregate limits, admission and no callbacks under lock

   package Visitors is
      type Nested_Visitor (Doc : not null access constant Documents.Document) is new DL.Visitor with record
         Calls  : Natural := 0;
         Failed : Boolean := False;
      end record;

      overriding procedure Visit_Command
        (Self : in out Nested_Visitor; List : DL.Display_List'Class; Index : Positive; Item : Display_Commands.Command);
   end Visitors;

   package body Visitors is
      overriding procedure Visit_Command
        (Self : in out Nested_Visitor; List : DL.Display_List'Class; Index : Positive; Item : Display_Commands.Command)
      is
         pragma Unreferenced (Index, Item);
         Page     : Pages.Page_Descriptor;
         Other    : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
         Target   : R.Surface;
      begin
         Self.Calls := Self.Calls + 1;
         if Self.Calls <= 2 then
            --  Re-entering the library from a callback must work: no lock is held.
            Pages.Get (Self.Doc.all, 1, Page, Result);
            Self.Failed := Self.Failed or else Result /= Success;
            DL.Build (Other, Self.Doc.all, 2, Messages, Result);
            Self.Failed := Self.Failed or else Result /= Success;
            R.Render (DL.Display_List (List), 24.0, Target, Messages, Result);
            Self.Failed := Self.Failed or else Result /= Success;
         end if;
      end Visit_Command;
   end Visitors;

   use Visitors;

   procedure Limits_And_Locks (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      --  Maximum active operations.
      declare
         Doc     : Documents.Document;
         Profile : constant Limits.Limit_Profile := (Roomy with delta Max_Concurrent_Operations => 2);
         Page    : Pages.Page_Descriptor;
         List    : DL.Display_List;
      begin
         Open (Doc, Profile);
         declare
            One, Two : Internal.Budgets.Operation;
         begin
            Internal.Document_State.Begin_Query (State_Of (Doc), One, null, Result);
            Assert (Result = Success, "first operation");
            Internal.Document_State.Begin_Query (State_Of (Doc), Two, null, Result);
            Assert (Result = Success, "second operation");
            Pages.Get (Doc, 1, Page, Result);
            Assert (Result = Resource_Limit_Exceeded, "third operation refused: " & Result'Image);
            DL.Build (List, Doc, 1, Messages, Result);
            Assert (Result = Resource_Limit_Exceeded and then not List.Is_Built, "build refused");
            Assert (Messages.Contains (Diagnostics.Limit_Exceeded), "refusal has a diagnostic");
         end;
         Pages.Get (Doc, 1, Page, Result);
         Assert (Result = Success, "admission reopens when operations finish");
      end;
      --  The context's aggregate byte limit covers every document.
      declare
         Context : Contexts.Context;
         Docs    : array (1 .. 3) of Documents.Document;
         Lists   : array (1 .. 3) of DL.Display_List;
         Size    : constant Byte_Count := Rich_File'Length;
         Refused : Boolean := False;
      begin
         Contexts.Create (Context, (Roomy with delta Total_Live_Bytes => 3 * Size + 40_000,
                                                    Document_Live_Bytes => 3 * Size + 40_000,
                                                    Memory_Source_Bytes => Size,
                                                    Operation_Work_Bytes => 3 * Size + 40_000,
                                                    Cache_Bytes => 1_000), Result);
         Assert (Result = Success, "context: " & Result'Image);
         for K in Docs'Range loop
            Documents.Open_Memory (Docs (K), Rich_File, Context, Result);
            if Result = Success then
               DL.Build (Lists (K), Docs (K), 1, Messages, Result);
            end if;
            Refused := Refused or else Result = Resource_Limit_Exceeded;
            Assert (Result in Success | Resource_Limit_Exceeded, "aggregate: " & Result'Image);
         end loop;
         Assert (Refused, "the aggregate limit stops the third document's work");
         Assert (Contexts.Live_Bytes (Context) <= 3 * Size + 40_000, "never above the aggregate");
      end;
      --  Visitor callbacks run outside every lock.
      declare
         Doc  : aliased Documents.Document;
         List : DL.Display_List;
      begin
         Open (Doc);
         DL.Build (List, Doc, 1, Messages, Result);
         Assert (Result = Success, "build");
         declare
            V : Nested_Visitor (Doc'Access);
         begin
            DL.Visit (List, V);
            Assert (V.Calls = DL.Length (List) and then not V.Failed, "re-entrant calls from a visitor");
         end;
      end;
   end Limits_And_Locks;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Concurrent_Equals_Serial'Access,
                        "P14-01 concurrent builds and renders on shared and separate documents equal serial output");
      Register_Routine (T, Cache_Pressure'Access,
                        "P14-02 cache pressure, pinned entries kept, LRU eviction, reservations released");
      Register_Routine (T, Cancellation_Points'Access,
                        "P14-03 cancellation before and during work, no poisoned cache, detached snapshots");
      Register_Routine (T, Tiles_Equal_Whole'Access,
                        "P14-04 tiles of rotated transparency/pattern/shading/image pages equal the whole render");
      Register_Routine (T, Limits_And_Locks'Access,
                        "P14-05 active-operation and aggregate limits, re-entrant visitor (no callback under lock)");
   end Register_Tests;

end Pdflib.Testing.Test_Tasking;
