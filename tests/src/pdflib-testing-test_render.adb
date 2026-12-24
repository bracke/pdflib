with Ada.Unchecked_Conversion;
with AUnit.Assertions;
with Interfaces;
with Pdflib.Cancellation;
with Pdflib.Contexts;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Limits;
with Pdflib.Pages;
with Pdflib.Rendering;
with Pdflib.Testing.Unchecked_Calls;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Render is
   use AUnit.Assertions;
   use Pdflib.Testing.Writer;
   use type Pdflib.Rendering.Pixel_Value;
   use type Pdflib.Byte;

   package DL renames Pdflib.Display_Lists;
   package R renames Pdflib.Rendering;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P07 software path renderer and surfaces");
   end Name;

   Resources : constant String :=
     "<< /ExtGState << /Half << /ca 0.5 /CA 0.5 >> >> /Font << /F1 << /Type /Font /Subtype /Type1"
     & " /BaseFont /Helvetica >> >> >>";

   function Page_File (Content : String; Media : String; Extra : String) return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox " & Media & " /Resources " & Resources
                & " /Contents 4 0 R " & Extra & " >>");
      W.Stream (4, "", Content);
      W.Classic_Xref ("<< /Size 5 /Root 1 0 R >>");
      return W.Bytes;
   end Page_File;

   procedure Compile
     (List    : in out DL.Display_List;
      Content : String;
      Media   : String := "[0 0 100 100]";
      Extra   : String := "";
      Mode    : DL.Build_Mode := DL.Strict;
      Profile : Limits.Limit_Profile := Limits.Default_Profile)
   is
      Doc      : Documents.Document;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Documents.Open_Memory (Doc, Page_File (Content, Media, Extra), Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
      DL.Build (List, Doc, 1, Messages, Result, Mode);
      Assert (Result in Success | Incomplete_Rendering, "build " & Content & ": " & Result'Image);
   end Compile;

   function Options (Samples : R.Antialiasing := R.Aliased_1x1) return R.Render_Options is
     ((Samples => Samples, others => <>));

   procedure Draw
     (Content : String;
      Target  : in out R.Surface;
      Samples : R.Antialiasing := R.Aliased_1x1;
      Media   : String := "[0 0 100 100]";
      Extra   : String := "")
   is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Compile (List, Content, Media, Extra);
      R.Render (List, 72.0, Target, Messages, Result, Options (Samples));
      Assert (Result = Success, "render " & Content & ": " & Result'Image);
   end Draw;

   --  Pixel at canonical-y-up convenience: device row = Height - 1 - Row_From_Bottom.
   function Grey (S : R.Surface; X, Y : Natural) return Natural is (Natural (R.Pixel (S, X, Y).R));

   function Dark (S : R.Surface; X, Y : Natural) return Boolean is (Grey (S, X, Y) < 128);

   function Count_Dark (S : R.Surface) return Natural is
      N : Natural := 0;
   begin
      for Y in 0 .. R.Height (S) - 1 loop
         for X in 0 .. R.Width (S) - 1 loop
            if Dark (S, X, Y) then
               N := N + 1;
            end if;
         end loop;
      end loop;
      return N;
   end Count_Dark;

   --  Device row of the pixel whose center is at canonical Y (page height H).
   function Row (Y : Long_Float; H : Natural := 100) return Natural is (Natural (Long_Float (H) - Y - 0.5));

   function Same (A, B : R.Surface) return Boolean is (R.Bytes (A) = R.Bytes (B));

   ------------------------------------------------------------------

   procedure Fills (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S, S2 : R.Surface;

      --  Winding rules with holes, a bowtie and a pentagram.
      procedure Holes_And_Crossings is
      begin
         --  Winding rules with holes: same orientation (winding 2) and reversed (winding 0).
         Draw ("10 10 80 80 re 30 30 40 40 re f", S);
         Assert (Dark (S, 50, 50), "nonzero fills same-orientation hole");
         Draw ("10 10 80 80 re 30 30 40 40 re f*", S);
         Assert (not Dark (S, 50, 50) and then Dark (S, 15, 50), "even-odd hole");
         Draw ("10 10 80 80 re 30 30 m 30 70 l 70 70 l 70 30 l h f", S);
         Assert (not Dark (S, 50, 50) and then Dark (S, 15, 50), "nonzero reversed hole");
         --  Self intersections: a bowtie, and a pentagram whose center has winding 2.
         Draw ("0 0 m 100 100 l 100 0 l 0 100 l h f", S);
         Assert (Dark (S, 5, 50) and then Dark (S, 95, 50) and then not Dark (S, 50, 5) and then not Dark (S, 50, 95),
                 "bowtie");
         Draw ("50 95 m 76.5 13.5 l 7 64 l 93 64 l 23.5 13.5 l h f", S);
         Assert (Dark (S, 50, 50) and then Dark (S, 50, 10), "pentagram nonzero");
         Draw ("50 95 m 76.5 13.5 l 7 64 l 93 64 l 23.5 13.5 l h f*", S);
         Assert (not Dark (S, 50, 50) and then Dark (S, 50, 10), "pentagram even-odd");
      end Holes_And_Crossings;

      --  Curve shorthands, flatness, colour and alpha.
      procedure Curves_And_Colours is
      begin
         --  Cubic shorthand equals the explicit control points; fill closes implicitly.
         Draw ("10 10 m 10 10 90 20 90 90 c f", S, R.Grid_4x4);
         Draw ("10 10 m 90 20 90 90 v f", S2, R.Grid_4x4);
         Assert (Same (S, S2), "v uses the current point");
         Draw ("10 10 m 20 90 90 90 90 90 c h f", S, R.Grid_4x4);
         Draw ("10 10 m 20 90 90 90 y f", S2, R.Grid_4x4);
         Assert (Same (S, S2), "y uses the end point; implicit closure");
         Assert (Count_Dark (S) > 1000, "curve area painted");
         --  Curve flatness: a circle approximation stays within the device tolerance.
         Draw ("50 10 m 72.0914 10 90 27.9086 90 50 c 90 72.0914 72.0914 90 50 90 c"
               & " 27.9086 90 10 72.0914 10 50 c 10 27.9086 27.9086 10 50 10 c f", S, R.Grid_8x8);
         Assert (Grey (S, 50, 50) = 0 and then Grey (S, 89, 50) < 255 and then Grey (S, 91, 50) = 255, "circle");
         --  Colour and alpha.
         Draw ("1 0 0 rg 0 0 50 50 re f /Half gs 0 0 1 rg 0 0 100 100 re f", S);
         Assert (R.Pixel (S, 10, 90) = (128, 0, 128, 255), "alpha over red" & R.Pixel (S, 10, 90).R'Image);
         Assert (R.Pixel (S, 90, 10) = (128, 128, 255, 255), "alpha over white");
         Draw ("0 0 0 1 k 0 0 10 10 re f 0.5 g 20 20 10 10 re f", S);
         Assert (R.Pixel (S, 5, 95) = (0, 0, 0, 255) and then R.Pixel (S, 25, 75) = (128, 128, 128, 255),
                 "device colours");
      end Curves_And_Colours;
   begin
      Draw ("10 10 20 30 re f", S);
      Assert (R.Width (S) = 100 and then R.Height (S) = 100, "surface size");
      Assert (Count_Dark (S) = 600, "rectangle pixel count" & Count_Dark (S)'Image);
      for Y in 0 .. 99 loop
         for X in 0 .. 99 loop
            Assert (Dark (S, X, Y) = (X in 10 .. 29 and then Y in 60 .. 89), "rectangle pixel" & X'Image & Y'Image);
         end loop;
      end loop;
      Assert (R.Pixel (S, 10, 60) = (0, 0, 0, 255) and then R.Pixel (S, 0, 0) = (255, 255, 255, 255), "colours");
      --  Analytic triangle: no pixel center lies on an edge.
      Draw ("0 0 m 100 0 l 0 50 l f", S);
      for Y in 0 .. 99 loop
         for X in 0 .. 99 loop
            Assert (Dark (S, X, Y) = (99.5 - Long_Float (Y) < 50.0 - (Long_Float (X) + 0.5) / 2.0),
                    "triangle pixel" & X'Image & Y'Image);
         end loop;
      end loop;
      --  Antialiased half-covered column.
      Draw ("10.5 10 10 10 re f", S, R.Grid_4x4);
      Assert (Grey (S, 10, Row (15.0)) = 128 and then Grey (S, 11, Row (15.0)) = 0
              and then Grey (S, 20, Row (15.0)) = 128, "half coverage" & Grey (S, 10, Row (15.0))'Image);
      Draw ("10.5 10 10 10 re f", S, R.Grid_8x8);
      Assert (Grey (S, 10, Row (15.0)) = 128, "8x8 half coverage");
      Holes_And_Crossings;
      Curves_And_Colours;
   end Fills;

   procedure Strokes (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : R.Surface;

      --  Dashes and phase, nonuniform transforms and hairlines.
      procedure Dashes_And_Scales is
      begin
         --  Dash and phase.
         Draw ("2 w [10 10] 0 d 0 50 m 100 50 l S", S);
         Assert (Dark (S, 2, Row (50.5)) and then Dark (S, 7, Row (50.5)) and then not Dark (S, 12, Row (50.5))
                 and then not Dark (S, 17, Row (50.5)) and then Dark (S, 22, Row (50.5)), "dash");
         Draw ("2 w [10 10] 5 d 0 50 m 100 50 l S", S);
         Assert (Dark (S, 2, Row (50.5)) and then not Dark (S, 7, Row (50.5)) and then not Dark (S, 12, Row (50.5))
                 and then Dark (S, 17, Row (50.5)), "dash phase");
         Assert (Count_Dark (S) = 2 * 50, "dash coverage" & Count_Dark (S)'Image);
         Draw ("1 J 4 w [0 10] 0 d 5 50 m 95 50 l S", S);
         Assert (Dark (S, 5, Row (50.5)) and then Dark (S, 15, Row (50.5)) and then not Dark (S, 10, Row (50.5)),
                 "zero-length dashes with round caps are dots");
         --  Nonuniform transform: the pen is scaled per axis.
         Draw ("2 w 1 0 0 4 0 0 cm 10 10 m 90 10 l S", S);
         Assert (Count_Dark (S) = 80 * 8, "nonuniform stroke width" & Count_Dark (S)'Image);
         Draw ("2 w 4 0 0 1 0 0 cm 2.5 10 m 22.5 10 l S", S);
         Assert (Count_Dark (S) = 80 * 2, "x-scaled stroke keeps y width" & Count_Dark (S)'Image);
         --  Zero width is a one-pixel hairline at any scale.
         Draw ("0 w 10 50.5 m 90 50.5 l S", S);
         Assert (Count_Dark (S) = 80, "hairline" & Count_Dark (S)'Image);
         Draw ("0 w 1 0 0 10 0 0 cm 10 5.05 m 90 5.05 l S", S);
         Assert (Count_Dark (S) = 80, "hairline under scale" & Count_Dark (S)'Image);
      end Dashes_And_Scales;
   begin
      Draw ("10 w 10 50 m 90 50 l S", S);
      Assert (Count_Dark (S) = 800, "butt cap" & Count_Dark (S)'Image);
      Draw ("2 J 10 w 10 50 m 90 50 l S", S);
      Assert (Count_Dark (S) = 900, "square cap" & Count_Dark (S)'Image);
      Draw ("1 J 10 w 10 50 m 90 50 l S", S);
      Assert (Dark (S, 6, Row (50.5)) and then not Dark (S, 5, Row (54.5)) and then Dark (S, 93, Row (50.5)),
              "round cap");
      --  Joins at an apex (10 10) (50 80) (90 10), width 10: miter tip at
      --  y = 90.08, bevel top at 82.48, round top at 85.
      Draw ("10 w 0 j 10 10 m 50 80 l 90 10 l S", S);
      Assert (Dark (S, 50, Row (88.5)) and then not Dark (S, 50, Row (90.5)), "miter tip");
      Draw ("10 w 0 j 2 M 10 10 m 50 80 l 90 10 l S", S);
      Assert (not Dark (S, 50, Row (88.5)) and then not Dark (S, 50, Row (84.5)), "miter limit falls back to bevel");
      Draw ("10 w 1 j 10 10 m 50 80 l 90 10 l S", S);
      Assert (Dark (S, 50, Row (84.5)) and then not Dark (S, 50, Row (86.5)), "round join");
      Draw ("10 w 2 j 10 10 m 50 80 l 90 10 l S", S);
      Assert (not Dark (S, 50, Row (84.5)) and then Dark (S, 50, Row (81.5)), "bevel join");
      --  Closed path joins at the start point, no caps.
      Draw ("10 w 20 20 m 80 20 l 80 80 l 20 80 l h S", S);
      Assert (Dark (S, 16, Row (16.0)) and then not Dark (S, 50, 50), "closed square stroke with miter corner");
      Dashes_And_Scales;
      --  Degenerate subpaths: dots only with round caps.
      Draw ("1 J 10 w 50 50 m 50 50 l S", S);
      Assert (Dark (S, 50, 50) and then Count_Dark (S) in 60 .. 90, "round dot" & Count_Dark (S)'Image);
      Draw ("1 J 10 w 50 50 m h S", S);
      Assert (Dark (S, 50, 50), "closed single point dot");
      Draw ("10 w 50 50 m 50 50 l S 2 J 50 50 m h S 40 40 m S", S);
      Assert (Count_Dark (S) = 0, "butt/square degenerate and lone moveto paint nothing");
      Draw ("10 w 0 0 0 0 0 0 cm 10 10 m 90 90 l S 0 0 100 100 re f", S);
      Assert (Count_Dark (S) = 0, "singular CTM paints nothing");
      --  Fill and stroke paint both without double alpha in the stroke.
      Draw ("/Half gs 10 w 0 0 1 RG 20 20 m 80 20 l 80 30 l S", S);
      Assert (R.Pixel (S, 80, Row (22.0)) = (128, 128, 255, 255), "overlapping stroke pieces painted once");
      Draw ("1 0 0 rg 0 0 1 RG 4 w 20 20 60 60 re B", S);
      Assert (R.Pixel (S, 50, 50) = (255, 0, 0, 255) and then R.Pixel (S, 20, 50) = (0, 0, 255, 255), "B");
   end Strokes;

   procedure Clips (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : R.Surface;

      --  A form's BBox clips its content.
      procedure Form_BBox_Clip is
         W        : Writer.Writer;
         List     : DL.Display_List;
         Doc      : Documents.Document;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
      begin
         W.Header;
         W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
         W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
         W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Contents 4 0 R"
                   & " /Resources << /XObject << /F 5 0 R >> >> >>");
         W.Stream (4, "", "1 0 0 1 10 10 cm /F Do 0 0 5 5 re f");
         W.Stream (5, "/Type /XObject /Subtype /Form /BBox [0 0 20 20]", "0 0 100 100 re f");
         W.Classic_Xref ("<< /Size 6 /Root 1 0 R >>");
         Documents.Open_Memory (Doc, W.Bytes, Limits.Default_Profile, Result);
         DL.Build (List, Doc, 1, Messages, Result);
         R.Render (List, 72.0, S, Messages, Result, Options);
         Assert (Result = Success and then Count_Dark (S) = 400 + 0, "form BBox clip" & Count_Dark (S)'Image);
      end Form_BBox_Clip;

      --  Rotation, CropBox and UserUnit place the content.
      procedure Page_Geometry is
      begin
         --  Rotation: user (0..10, 0..10) of a 200 x 100 page rotated 90 lands top-left.
         Draw ("0 0 10 10 re f", S, Media => "[0 0 200 100]", Extra => "/Rotate 90");
         Assert (R.Width (S) = 100 and then R.Height (S) = 200, "rotated size");
         Assert (Count_Dark (S) = 100 and then Dark (S, 0, 0) and then Dark (S, 9, 9) and then not Dark (S, 10, 0),
                 "rotated placement");
         Draw ("0 0 10 10 re f", S, Media => "[0 0 200 100]", Extra => "/Rotate 270");
         Assert (Dark (S, 99, 199) and then Count_Dark (S) = 100, "rotate 270 placement");
         --  CropBox: canonical origin at the crop corner; outside content clipped.
         Draw ("40 0 20 10 re f", S, Media => "[0 0 200 100]", Extra => "/CropBox [50 0 150 100]");
         Assert (R.Width (S) = 100 and then Count_Dark (S) = 100 and then Dark (S, 0, 99) and then Dark (S, 9, 90),
                 "crop box" & Count_Dark (S)'Image);
         --  UserUnit scales user space.
         Draw ("0 0 10 10 re f", S, Media => "[0 0 50 50]", Extra => "/UserUnit 2");
         Assert (R.Width (S) = 100 and then Count_Dark (S) = 400, "UserUnit" & Count_Dark (S)'Image);
      end Page_Geometry;
   begin
      Draw ("0 0 50 100 re W n 0 0 100 50 re W n 0 0 100 100 re f", S);
      Assert (Count_Dark (S) = 2500 and then Dark (S, 10, 90) and then not Dark (S, 60, 90)
              and then not Dark (S, 10, 10), "clip intersection");
      Draw ("q 0 0 50 50 re W n Q 0 0 100 100 re f", S);
      Assert (Count_Dark (S) = 10_000, "clip restored by Q");
      Draw ("q 0 0 50 50 re W n q 0 0 10 10 re W n Q 20 20 10 10 re f Q 60 60 10 10 re f", S);
      Assert (Count_Dark (S) = 200, "nested clip restore" & Count_Dark (S)'Image);
      Draw ("0 0 50.5 100 re W n 0 0 100 100 re f", S, R.Grid_4x4);
      Assert (Grey (S, 50, 50) = 128 and then Grey (S, 49, 50) = 0, "antialiased clip edge");
      --  Two partial clips intersect per sample: 0.25 coverage, not 0.5 * 0.75.
      Draw ("0 0 50.5 100 re W n 50.25 0 50 100 re W n 0 0 100 100 re f", S, R.Grid_4x4);
      Assert (Grey (S, 50, 50) = 191, "sample-exact clip intersection" & Grey (S, 50, 50)'Image);
      Draw ("0 0 50.5 100 re W n 0 0 100 100 re 0 0 50.5 100 re f*", S, R.Grid_4x4);
      Assert (Grey (S, 50, 50) = 255 and then Grey (S, 60, 50) = 255, "clip and coverage of same edge");
      --  Form BBox clip.
      Form_BBox_Clip;
      Page_Geometry;
   end Clips;

   procedure Buffers (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      Region   : constant R.Pixel_Rectangle := (0, 0, 10, 4);
      Device   : Geometry.Matrix;
      Canary   : constant Byte := 16#AA#;

      --  Render_Into: argument checks, pixel bytes and untouched padding.
      procedure Strided_Buffers is
         Buffer : Byte_Array (1 .. 4 * 43) := [others => Canary];
      begin
         --  Stride too small, buffer too short, overflowing sizes.
         R.Render_Into (List, Device, Region, Buffer, 39, Messages, Result);
         Assert (Result = Invalid_Argument and then Buffer = [Buffer'Range => Canary], "small stride");
         R.Render_Into (List, Device, (0, 0, 10, 5), Buffer, 43, Messages, Result);
         Assert (Result = Invalid_Argument and then Buffer = [Buffer'Range => Canary], "short buffer");
         R.Render_Into (List, Device, (0, 0, Natural'Last, Natural'Last), Buffer, Positive'Last, Messages, Result);
         Assert (Result = Invalid_Argument and then Buffer = [Buffer'Range => Canary], "overflowing size");
         R.Render_Into (List, Device, (0, 0, 0, 4), Buffer, 43, Messages, Result);
         Assert (Result = Invalid_Argument, "empty region");
         --  Padding bytes are never written.
         R.Render_Into (List, Device, Region, Buffer, 43, Messages, Result);
         Assert (Result = Success, "render into: " & Result'Image);
         for Row_Index in 0 .. 3 loop
            for K in 1 .. 40 loop
               Assert (Buffer (Row_Index * 43 + K) = (if K mod 4 = 0 then 255 else 0), "pixel byte");
            end loop;
            for K in 41 .. 43 loop
               Assert (Buffer (Row_Index * 43 + K) = Canary, "padding canary");
            end loop;
         end loop;
      end Strided_Buffers;

      --  RGB8 output, its opaque background rule and a cancelled render.
      procedure RGB8_And_Cancel is
         Buffer : Byte_Array (1 .. 30 * 4) := [others => Canary];
         Opts   : R.Render_Options := Options;
         Token  : aliased Cancellation.Token;
      begin
         Opts.Format := R.RGB8;
         R.Render_Into (List, Device, Region, Buffer, 30, Messages, Result, Opts);
         Assert (Result = Success and then Buffer (1 .. 3) = [0, 0, 0], "RGB8");
         Buffer := [others => Canary];
         Opts.Background := R.Transparent;
         R.Render_Into (List, Device, Region, Buffer, 30, Messages, Result, Opts);
         Assert (Result = Invalid_Argument and then Buffer (1) = Canary, "RGB8 needs an opaque background");
         Cancellation.Request (Token);
         Opts.Background := R.Opaque_White;
         R.Render_Into (List, Device, Region, Buffer, 30, Messages, Result, Opts, Token'Unchecked_Access);
         Assert (Result = Cancelled and then Buffer = [Buffer'Range => Canary], "cancelled render leaves buffer");
      end RGB8_And_Cancel;

      --  Transparent background, premultiplied alpha and a background colour.
      procedure Backgrounds is
         S    : R.Surface;
         Opts : R.Render_Options := Options;
      begin
         Compile (List, "/Half gs 1 0 0 rg 0 0 50 100 re f");
         Opts.Background := R.Transparent;
         R.Render (List, 72.0, S, Messages, Result, Opts);
         Assert (R.Pixel (S, 10, 10) = (128, 0, 0, 128) and then R.Pixel (S, 60, 10) = (0, 0, 0, 0), "premultiplied");
         Opts.Background := R.Opaque_Colour;
         Opts.Background_Red := 0.0;
         R.Render (List, 72.0, S, Messages, Result, Opts);
         Assert (R.Pixel (S, 60, 10) = (0, 255, 255, 255), "background colour");
      end Backgrounds;

      --  Output pixel and work limits, and memory released after failure.
      procedure Limits_And_Cleanup is
         Ctx  : Contexts.Context;
         Doc  : Documents.Document;
         P    : Limits.Limit_Profile := Limits.Default_Profile;
         S    : R.Surface;
         L2   : DL.Display_List;
         Base : Byte_Count;
      begin
         P.Output_Pixels := 5_000;
         Contexts.Create (Ctx, P, Result);
         Documents.Open_Memory (Doc, Page_File ("0 0 10 10 re f", "[0 0 100 100]", ""), Ctx, Result);
         DL.Build (L2, Doc, 1, Messages, Result);
         Documents.Close (Doc);
         Base := Contexts.Live_Bytes (Ctx);
         R.Render (L2, 72.0, S, Messages, Result, Options);
         Assert (Result = Resource_Limit_Exceeded and then R.Is_Empty (S), "output pixel limit");
         Assert (Contexts.Live_Bytes (Ctx) = Base, "failed render released memory");
         R.Render (L2, 36.0, S, Messages, Result, Options);
         Assert (Result = Success and then R.Width (S) = 50, "render after document close");
         Assert (Contexts.Live_Bytes (Ctx) > Base, "owned surface accounted");
         R.Clear (S);
         Assert (Contexts.Live_Bytes (Ctx) = Base, "surface release");
         P := Limits.Default_Profile;
         P.Operation_Work_Bytes := 100_000;
         Compile (L2, "0 0 10 10 re f", Profile => P);
         R.Render (L2, 72.0, S, Messages, Result, Options);
         Assert (Result = Resource_Limit_Exceeded and then R.Is_Empty (S), "work limit");
         Assert (Messages.Has_Error, "limit diagnostic");
      end Limits_And_Cleanup;

      --  Best-effort lists render as incomplete.
      procedure Best_Effort_List is
         S : R.Surface;
      begin
         Compile (List, "0 0 10 10 re f BT /F1 10 Tf (x) Tj ET", Mode => DL.Best_Effort);
         R.Render (List, 72.0, S, Messages, Result, Options);
         Assert (Result = Incomplete_Rendering and then Count_Dark (S) = 100, "incomplete rendering");
         Assert (Messages.Flags (Diagnostics.Unsupported_Visible_Content), "flag");
      end Best_Effort_List;

      --  Thumbnail keeps the aspect ratio and rotation.
      procedure Thumbnails is
         S : R.Surface;
      begin
         Compile (List, "0 0 10 10 re f", Media => "[0 0 200 100]");
         R.Thumbnail (List, 50, 50, S, Messages, Result, Options);
         Assert (Result = Success and then R.Width (S) = 50 and then R.Height (S) = 25, "thumbnail size");
         Assert (Dark (S, 0, 24) and then Dark (S, 1, 23) and then not Dark (S, 3, 24), "thumbnail content");
         Compile (List, "0 0 10 10 re f", Media => "[0 0 200 100]", Extra => "/Rotate 90");
         R.Thumbnail (List, 50, 50, S, Messages, Result, Options);
         Assert (Result = Success and then R.Width (S) = 25 and then R.Height (S) = 50, "rotated thumbnail");
      end Thumbnails;
   begin
      Compile (List, "0 0 0 rg 0 0 100 100 re f");
      Device := R.Page_Transform (List, 72.0);
      Strided_Buffers;
      RGB8_And_Cancel;
      --  Transparent background and premultiplied alpha.
      Backgrounds;
      --  Limits and failure cleanup.
      Limits_And_Cleanup;
      --  Best-effort lists render as incomplete.
      Best_Effort_List;
      --  Thumbnail keeps the aspect ratio and rotation.
      Thumbnails;
   end Buffers;

   procedure Tiles (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Content : constant String :=
        "q 5 5 80 80 re W n 1 0 0 rg 50 10 m 95 10 95 90 50 90 c 5 90 5 10 50 10 c f Q"
        & " 0 0 1 RG 3 w 1 j [7 3] 2 d 10 20 m 30 80 l 60 15 l 90 70 l S"
        & " /Half gs 0 1 0 rg 0.3 0.1 -0.1 0.3 40 30 cm 0 0 m 100 0 l 50 80 l h f*"
        & " 0 w 0 g 0 0 m 100 100 l S";
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Compile (List, Content);
      for Samples in R.Antialiasing loop
         declare
            Device : constant Geometry.Matrix := R.Page_Transform (List, 97.0);
            Whole  : R.Surface;
            Page   : R.Pixel_Rectangle;
            Opts   : constant R.Render_Options := Options (Samples);
         begin
            R.Page_Region (List, 97.0, Page, Result);
            R.Render_Tile (List, Device, Page, Whole, Messages, Result, Opts);
            Assert (Result = Success, "whole");
            declare
               Bytes : constant Byte_Array := R.Bytes (Whole);
               Y     : Natural := 0;
            begin
               while Y < Page.Height loop
                  declare
                     X : Natural := 0;
                     H : constant Positive := Natural'Min (13, Page.Height - Y);
                  begin
                     while X < Page.Width loop
                        declare
                           W    : constant Positive := Natural'Min (17, Page.Width - X);
                           Tile : R.Surface;
                        begin
                           R.Render_Tile (List, Device, (X, Y, W, H), Tile, Messages, Result, Opts);
                           Assert (Result = Success, "tile");
                           for TY in 0 .. H - 1 loop
                              for TX in 0 .. W - 1 loop
                                 declare
                                    Base : constant Positive := 1 + ((Y + TY) * Page.Width + X + TX) * 4;
                                    P    : constant R.Pixel_Value := R.Pixel (Tile, TX, TY);
                                 begin
                                    Assert (P = (Bytes (Base), Bytes (Base + 1), Bytes (Base + 2), Bytes (Base + 3)),
                                            "tile pixel differs at" & Natural'Image (X + TX) & Natural'Image (Y + TY)
                                            & " grid " & Samples'Image);
                                 end;
                              end loop;
                           end loop;
                           X := X + W;
                        end;
                     end loop;
                     Y := Y + H;
                  end;
               end loop;
            end;
         end;
      end loop;
      --  Tiles outside the page and with negative origins are background.
      declare
         Tile : R.Surface;
      begin
         R.Render_Tile (List, R.Page_Transform (List, 72.0), (-20, -20, 10, 10), Tile, Messages, Result, Options);
         Assert (Result = Success and then Count_Dark (Tile) = 0 and then R.Pixel (Tile, 0, 0) = (255, 255, 255, 255),
                 "off-page tile");
      end;
      --  Subdivision and edge limits fail instead of approximating.
      declare
         P    : Limits.Limit_Profile := Limits.Default_Profile;
         S    : R.Surface;
         L2   : DL.Display_List;
      begin
         P.Curve_Subdivision_Depth := 1;
         Compile (L2, "10 10 m 10 90 90 90 90 10 c f", Profile => P);
         R.Render (L2, 72.0, S, Messages, Result, Options);
         Assert (Result = Resource_Limit_Exceeded and then R.Is_Empty (S), "subdivision depth");
         P := Limits.Default_Profile;
         P.Path_Segments := 10;
         Compile (L2, "10 10 m 10 90 90 90 90 10 c f", Profile => P);
         R.Render (L2, 72.0, S, Messages, Result, Options);
         Assert (Result = Resource_Limit_Exceeded, "flattened segment budget");
         --  A huge curve far outside is culled exactly, not subdivided.
         Compile (L2, "-9000000 -9000000 m -9000000 9000000 9000000 9000000 9000000 -9000000 c f 0 0 10 10 re f");
         R.Render (L2, 72.0, S, Messages, Result, Options);
         Assert (Result = Success, "culled huge curve: " & Result'Image);
      end;
      declare
         Doc  : Documents.Document;
      begin
         Documents.Open_Memory (Doc, Page_File ("0 0 m 20000000 1 l S", "[0 0 100 100]", ""),
                                Limits.Default_Profile, Result);
         DL.Build (List, Doc, 1, Messages, Result);
         Assert (Result = Resource_Limit_Exceeded, "coordinate magnitude");
         Documents.Close (Doc);
         Documents.Open_Memory (Doc, Page_File ("1000000 0 0 1000000 0 0 cm 1000000 0 0 1000000 0 0 cm"
                                & " 1000000 0 0 1000000 0 0 cm 1000000 0 0 1000000 0 0 cm"
                                & " 1000000 0 0 1000000 0 0 cm 1000000 0 0 1000000 0 0 cm", "[0 0 100 100]", ""),
                                Limits.Default_Profile, Result);
         DL.Build (List, Doc, 1, Messages, Result);
         Assert (Result = Resource_Limit_Exceeded, "matrix ceiling");
      end;
   end Tiles;

   --  Surface accessors, resolutions and regions that are refused, and surfaces past the context's live bytes.
   procedure Surface_Edges (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use type R.Pixel_Format;
      use type R.Pixel_Rectangle;
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      S        : R.Surface;
      Region   : R.Pixel_Rectangle;
   begin
      Compile (List, "0 0 0 rg 0 0 100 100 re f");
      R.Render (List, 72.0, S, Messages, Result);
      Assert (Result = Success and then R.Format (S) = R.RGBA8_Premultiplied and then R.Area (S) = (0, 0, 100, 100),
              "format and area of a page render");
      R.Render_Tile (List, R.Page_Transform (List, 72.0), (20, 30, 10, 5), S, Messages, Result);
      Assert (Result = Success and then R.Area (S) = (20, 30, 10, 5), "area of a tile");
      --  Refused: no resolution, a resolution whose pixel size overflows, a region past Integer'Last.
      R.Render (List, 0.0, S, Messages, Result);
      Assert (Result = Invalid_Argument and then R.Is_Empty (S), "0 dpi");
      R.Render (List, 1.0E300, S, Messages, Result);
      Assert (Result = Invalid_Argument and then R.Is_Empty (S), "a resolution beyond Natural'Last pixels");
      R.Page_Region (List, 1.0E300, Region, Result);
      Assert (Result = Invalid_Argument, "the page region at that resolution");
      R.Render_Tile (List, R.Page_Transform (List, 72.0), (Integer'Last - 5, 0, 10, 10), S, Messages, Result);
      Assert (Result = Invalid_Argument and then R.Is_Empty (S), "a region past Integer'Last");
      --  Surfaces are accounted in the context: once its live bytes are held, a render fails cleanly.
      declare
         Ctx      : Contexts.Context;
         Doc      : Documents.Document;
         P        : Limits.Limit_Profile := Limits.Default_Profile;
         Held     : array (1 .. 40) of R.Surface;
         Rendered : Natural := 0;
      begin
         P.Total_Live_Bytes := 1_000_000;
         P.Document_Live_Bytes := 100_000;
         P.Memory_Source_Bytes := 100_000;
         P.Cache_Bytes := 50_000;
         P.Operation_Work_Bytes := 500_000;
         Contexts.Create (Ctx, P, Result);
         Assert (Result = Success, "context: " & Result'Image);
         Documents.Open_Memory (Doc, Page_File ("0 0 0 rg 0 0 100 100 re f", "[0 0 100 100]", ""), Ctx, Result);
         Assert (Result = Success, "open: " & Result'Image);
         DL.Build (List, Doc, 1, Messages, Result);
         Assert (Result = Success, "build: " & Result'Image);
         for K in Held'Range loop
            R.Render (List, 72.0, Held (K), Messages, Result, Options);
            exit when Result /= Success;
            Rendered := Rendered + 1;
         end loop;
         Assert (Result = Resource_Limit_Exceeded and then Messages.Contains (Diagnostics.Limit_Exceeded)
                 and then R.Is_Empty (Held (Rendered + 1)), "past the live bytes after" & Rendered'Image);
         Assert (Rendered > 0, "the first surfaces fit");
         for K in 1 .. Rendered loop
            R.Clear (Held (K));
         end loop;
         R.Render (List, 72.0, Held (1), Messages, Result, Options);
         Assert (Result = Success, "released surfaces make room again");
      end;
   end Surface_Edges;

   --  P07-02 stroke edges: a dash phase beyond the first dash, zero-length
   --  dashes with projecting caps, a line after closepath, and the segment
   --  budget exhausted while stroking (segments, joins, dashes).
   --  Non-finite caller values (an infinity or a NaN) are Invalid_Argument
   --  at every entry point taking a resolution or a device matrix, never a
   --  failed validity check inside. The values are made from IEEE bits: no
   --  scalar of the test holds them.
   procedure Non_Finite_Arguments (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      type Words is array (1 .. 6) of Interfaces.Unsigned_64;
      function To_Matrix is new Ada.Unchecked_Conversion (Words, Geometry.Matrix);
      Bits : constant array (1 .. 3) of Interfaces.Unsigned_64 :=
        [16#7FF0_0000_0000_0000#, 16#FFF0_0000_0000_0000#, 16#7FF8_0000_0000_0000#];   --  +Inf, -Inf, NaN
      One  : constant Interfaces.Unsigned_64 := 16#3FF0_0000_0000_0000#;
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      S        : R.Surface;
      Region   : R.Pixel_Rectangle;
      Buffer   : Byte_Array (1 .. 400) := [others => 0];
      Doc      : Documents.Document;
      Page     : Pages.Page_Descriptor;
      Width, Height : Natural;
   begin
      Compile (List, "0 0 0 rg 0 0 100 100 re f");
      Documents.Open_Memory (Doc, Page_File ("0 0 0 rg 0 0 100 100 re f", "[0 0 100 100]", ""),
                             Limits.Default_Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
      Pages.Get (Doc, 1, Page, Result);
      Assert (Result = Success, "page: " & Result'Image);
      for Value of Bits loop
         declare
            Label : constant String := " of bits" & Value'Image;
            Other : DL.Display_List;
         begin
            Unchecked_Calls.Render (List, Value, S, Messages, Result);
            Assert (Result = Invalid_Argument and then R.Is_Empty (S), "Render at a DPI" & Label);
            Unchecked_Calls.Page_Region (List, Value, Region, Result);
            Assert (Result = Invalid_Argument, "Page_Region at a DPI" & Label);
            Unchecked_Calls.Pixel_Size (Page, Value, Width, Height, Result);
            Assert (Result = Invalid_Argument and then Width = 0 and then Height = 0, "Pixel_Size at a DPI" & Label);
            Unchecked_Calls.Build (Other, Doc, Value, Messages, Result);
            Assert (Result = Invalid_Argument and then not Other.Is_Built, "Build at an image resolution" & Label);
            for Slot in 1 .. 6 loop
               declare
                  M      : Words := [One, 0, 0, One, 0, 0];
                  Device : Geometry.Matrix;
               begin
                  M (Slot) := Value;
                  Device := To_Matrix (M);
                  R.Render_Tile (List, Device, (0, 0, 10, 10), S, Messages, Result);
                  Assert (Result = Invalid_Argument and then R.Is_Empty (S)
                          and then Diagnostics.Contains (Messages, Diagnostics.Invalid_Argument_Value),
                          "Render_Tile, matrix entry" & Slot'Image & Label);
                  R.Render_Into (List, Device, (0, 0, 10, 10), Buffer, 40, Messages, Result);
                  Assert (Result = Invalid_Argument, "Render_Into, matrix entry" & Slot'Image & Label);
               end;
            end loop;
         end;
      end loop;
   end Non_Finite_Arguments;

   procedure Stroke_Edges (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S        : R.Surface;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      --  Phase 4 of [3 2]: one unit of gap, then the dash from x = 1 to 4.
      Draw ("4 w [3 2] 4 d 0 50 m 100 50 l S", S);
      Assert (not Dark (S, 0, Row (50.0)) and then Dark (S, 2, Row (50.0)) and then not Dark (S, 5, Row (50.0))
              and then Dark (S, 7, Row (50.0)), "dash phase past the first dash");
      --  Zero-length dashes are squares along the path with projecting caps.
      Draw ("2 J 4 w [0 10] 0 d 0 50 m 100 50 l S", S);
      Assert (Dark (S, 10, Row (50.0)) and then Dark (S, 11, Row (51.0)) and then not Dark (S, 5, Row (50.0))
              and then not Dark (S, 10, Row (54.0)), "zero-length dashes with square caps");
      Draw ("[0 10] 0 d 4 w 0 50 m 100 50 l S", S);
      Assert (Count_Dark (S) = 0, "zero-length dashes with butt caps paint nothing");
      --  After h the current point is the subpath's start; l continues from there.
      Draw ("4 w 10 10 m 50 10 l h 10 50 l S", S);
      Assert (Dark (S, 10, Row (30.0)) and then Dark (S, 30, Row (10.0)), "line after closepath");
      --  A DeviceCMYK fill.
      Draw ("0 1 1 0 k 0 0 10 10 re f", S);
      Assert (R.Pixel (S, 5, 95) = (255, 0, 0, 255), "DeviceCMYK red");
      --  A singular image matrix paints nothing.
      Draw ("q 0 0 0 0 0 0 cm BI /W 1 /H 1 /BPC 8 /CS /G ID x EI Q", S);
      Assert (Count_Dark (S) = 0, "singular image matrix");
      --  The segment budget covers stroke polygons, joins and dashes.
      declare
         type Text_Access is access constant String;
         type Budget_Case is record
            Segments : Positive;
            Content  : Text_Access;
         end record;
         Cases : constant array (1 .. 5) of Budget_Case :=
           [(10, new String'("4 w 0 0 m 10 0 l 20 5 l 30 0 l S")),     --  the second segment's polygon
            (12, new String'("4 w 0 0 m 10 0 l 20 5 l S")),            --  the join of an open polyline
            (15, new String'("4 w 0 0 m 10 0 l 20 5 l h S")),          --  the first join of a closed one
            (3, new String'("4 w [5 5] 0 d 0 50 m 100 50 l S")),       --  the first dash's polygon
            (5, new String'("4 w [5 5] 0 d 0 50 m 100 50 l S"))];      --  the first dash boundary
      begin
         for C of Cases loop
            declare
               P    : Limits.Limit_Profile := Limits.Default_Profile;
               List : DL.Display_List;
               Out_S : R.Surface;
            begin
               P.Path_Segments := Pdflib.Limits.Count_Limit (C.Segments);
               Compile (List, C.Content.all, Profile => P);
               R.Render (List, 72.0, Out_S, Messages, Result, Options);
               Assert (Result = Resource_Limit_Exceeded and then R.Is_Empty (Out_S)
                       and then Messages.Contains (Diagnostics.Limit_Exceeded),
                       "stroke budget" & C.Segments'Image & " " & C.Content.all & ": " & Result'Image);
            end;
         end loop;
      end;
   end Stroke_Edges;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Fills'Access, "P07-01 analytic fills, winding rules, holes, self intersections, curves");
      Register_Routine (T, Strokes'Access, "P07-02 caps, joins, miter fallback, dashes, transforms, hairlines");
      Register_Routine (T, Stroke_Edges'Access,
                        "P07-02 dash phase, zero-length dashes, line after h, CMYK, singular image, stroke budget");
      Register_Routine (T, Clips'Access, "P07-03 clip intersection and restore, antialiased edges, crop, rotation");
      Register_Routine (T, Buffers'Access, "P07-04 caller buffers, canaries, formats, backgrounds, cleanup");
      Register_Routine (T, Non_Finite_Arguments'Access,
                        "P07-04 infinite and NaN resolutions and device matrices are Invalid_Argument");
      Register_Routine (T, Surface_Edges'Access,
                        "P07-04 surface format and area, refused resolutions and regions, surfaces past live bytes");
      Register_Routine (T, Tiles'Access, "P07-05 tiles equal whole render; subdivision and edge limits");
   end Register_Tests;

end Pdflib.Testing.Test_Render;
