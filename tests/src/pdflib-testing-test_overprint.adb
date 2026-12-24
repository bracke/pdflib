with Ada.Strings.Unbounded;
with Interfaces;
with AUnit.Assertions;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Limits;
with Pdflib.Rendering;
with Pdflib.Testing.ICC_Builder;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Overprint is
   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Interfaces.Unsigned_8;
   use type Pdflib.Rendering.Pixel_Value;

   package DL renames Pdflib.Display_Lists;
   package IB renames Pdflib.Testing.ICC_Builder;
   package R renames Pdflib.Rendering;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D33 overprint simulation");
   end Name;

   ------------------------------------------------------------------
   --  Helpers

   --  An extra object, numbered from 5 in list order.
   type Extra is record
      Dict   : Unbounded_String;
      Data   : Unbounded_String;
      Stream : Boolean := False;
   end record;

   type Extra_List is array (Positive range <>) of Extra;

   function Str (Dict, Data : String) return Extra is
     ((To_Unbounded_String (Dict), To_Unbounded_String (Data), True));


   --  Graphics states: O1 overprints in nonzero mode, O0 in mode 0; Fo only
   --  the fill, Op_Default by /OP alone, Stroke_Only /OP true /op false; Lu
   --  and Hu with the non-separable modes Luminosity and Hue, Tr with an
   --  inverting transfer function.
   States : constant String :=
     "/ExtGState << /O1 << /OP true /op true /OPM 1 >> /O0 << /OP true /op true /OPM 0 >>"
     & " /Fo << /op true /OPM 1 >> /Od << /OP true /OPM 1 >> /Ox << /OP true /op false /OPM 1 >>"
     & " /Mu << /OP true /op true /OPM 1 /BM /Multiply >> /Sc << /OP true /op true /OPM 1 /BM /Screen >>"
     & " /Ha << /OP true /op true /OPM 1 /ca 0.5 >> /Bh << /OP true /op true /OPM 1 /ca 0.5 /CA 0.5 >>"
     & " /Hn << /ca 0.5 >> /Lu << /OP true /op true /OPM 1 /BM /Luminosity >>"
     & " /Hu << /OP true /op true /OPM 1 /BM /Hue >>"
     & " /Tr << /OP true /op true /OPM 1 /TR << /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >> >> >>";

   --  Gold: a spot colorant shown as CMYK (0, 0.3, 1, 0) at tint 1.
   Gold_Tint : constant String := "<< /FunctionType 2 /Domain [0 1] /C0 [0 0 0 0] /C1 [0 0.3 1 0] /N 1 >>";

   Spaces : constant String :=
     "/ColorSpace << /Gold [/Separation /Gold /DeviceCMYK " & Gold_Tint & "]"
     & " /Cy [/Separation /Cyan /DeviceCMYK << /FunctionType 2 /Domain [0 1] /C0 [0 0 0 0] /C1 [1 0 0 0] /N 1 >>]"
     & " /Al [/Separation /All /DeviceCMYK << /FunctionType 2 /Domain [0 1] /C0 [0 0 0 0] /C1 [1 1 1 1] /N 1 >>]"
     & " /No [/Separation /None /DeviceCMYK << /FunctionType 2 /Domain [0 1] /C0 [0 0 0 0] /C1 [1 1 1 1] /N 1 >>]"
     & " /DN [/DeviceN [/Magenta /Gold] /DeviceCMYK 5 0 R] /Ix [/Indexed /DeviceCMYK 0 <00800000>] >>";

   --  The tint transform of /DN (object 5): magenta and gold in CMYK.
   Two_Tints : constant Extra :=
     Str ("/FunctionType 0 /Domain [0 1 0 1] /Range [0 1 0 1 0 1 0 1] /Size [2 2] /BitsPerSample 8",
          [Character'Val (0), Character'Val (0), Character'Val (0), Character'Val (0),
           Character'Val (0), Character'Val (255), Character'Val (0), Character'Val (0),
           Character'Val (0), Character'Val (77), Character'Val (255), Character'Val (0),
           Character'Val (0), Character'Val (255), Character'Val (255), Character'Val (0)]);

   --  A 10 x 10 page; Intents is the catalog's /OutputIntents value ("" for none).
   function File
     (Content   : String;
      Resources : String := States & " " & Spaces;
      Objects   : Extra_List := [1 => Two_Tints];
      Intents   : String := "") return Byte_Array
   is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R" & (if Intents = "" then "" else " /OutputIntents " & Intents)
                & " >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 10 10] /Resources << " & Resources
                & " >> /Contents 4 0 R >>");
      W.Stream (4, "", Content);
      for K in Objects'Range loop
         if Objects (K).Stream then
            W.Stream (5 + K - Objects'First, To_String (Objects (K).Dict), To_String (Objects (K).Data));
         else
            W.Object (5 + K - Objects'First, To_String (Objects (K).Dict));
         end if;
      end loop;
      W.Classic_Xref ("<< /Size" & Natural'Image (5 + Objects'Length) & " /Root 1 0 R >>");
      return W.Bytes;
   end File;

   type Outcome is record
      Pixel    : R.Pixel_Value;
      Messages : Diagnostics.Diagnostic_List;
      Bytes    : Unbounded_String;
   end record;

   --  Builds (Strict) and renders Data; the pixel at (X, Y).
   function Run
     (Data : Byte_Array; Simulate : Boolean := True; X : Natural := 5; Y : Natural := 5; Label : String := "")
      return Outcome
   is
      Doc    : Documents.Document;
      List   : DL.Display_List;
      S      : R.Surface;
      Render : Diagnostics.Diagnostic_List;
      Result : Status;
      Item   : Outcome;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
      Assert (Result = Success, Label & " open: " & Result'Image);
      DL.Build (List, Doc, 1, Item.Messages, Result);
      Assert (Result = Success, Label & " build: " & Result'Image & " " & Item.Messages.Primary_Failure.Id'Image);
      R.Render (List, 72.0, S, Render, Result, (Simulate_Overprint => Simulate, others => <>));
      Assert (Result = Success, "render: " & Result'Image & " " & Render.Primary_Failure.Id'Image);
      Item.Messages.Append (Render);
      Item.Pixel := R.Pixel (S, X, Y);
      for B of R.Bytes (S) loop
         Append (Item.Bytes, Character'Val (B));
      end loop;
      return Item;
   end Run;

   --  Asserts that the pixel of Data at (X, Y) is (Red, Green, Blue) within Tolerance.
   procedure Expect
     (Data : Byte_Array; Red, Green, Blue : Natural; Label : String; Simulate : Boolean := True;
      X : Natural := 5; Y : Natural := 5; Tolerance : Natural := 0)
   is
      P : constant R.Pixel_Value := Run (Data, Simulate, X, Y, Label).Pixel;

      function Near (Got : Byte; Want : Natural) return Boolean is (abs (Integer (Got) - Want) <= Tolerance);
   begin
      Assert (Near (P.R, Red) and then Near (P.G, Green) and then Near (P.B, Blue) and then P.A = 255,
              Label & ": got" & P.R'Image & P.G'Image & P.B'Image & P.A'Image & ", want" & Red'Image
              & Green'Image & Blue'Image);
   end Expect;

   --  Cyan 0.4 over the page.
   Cyan_Backdrop : constant String := "0.4 0 0 0 k 0 0 10 10 re f ";

   --  Gold 0.6 over the page.
   Gold_Backdrop : constant String := "/Gold cs 0.6 scn 0 0 10 10 re f ";

   ------------------------------------------------------------------
   --  D33-01

   procedure Process_Colours (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Magenta : constant String := "0 0.5 0 0 k 0 0 10 10 re f";
   begin
      --  Nonzero mode keeps the cyan the magenta does not specify; mode 0 replaces every process plate.
      Expect (File (Cyan_Backdrop & "/O1 gs " & Magenta), 153, 128, 255, "OPM 1 keeps cyan");
      Expect (File (Cyan_Backdrop & "/O0 gs " & Magenta), 255, 128, 255, "OPM 0 erases cyan");
      Expect (File (Cyan_Backdrop & Magenta), 255, 128, 255, "no overprint");
      Expect (File (Cyan_Backdrop & "/O1 gs 0 0 0 0 k 0 0 10 10 re f"), 153, 255, 255,
              "OPM 1 with every component zero leaves the backdrop");
      Expect (File (Cyan_Backdrop & "/O1 gs 0 0.2 0 0.4 k 0 0 10 10 re f"), 92, 122, 153, "OPM 1 cyan kept under K");
      --  Simulate_Overprint False: the knockout result, built in Strict without an Unsupported report.
      declare
         Item : constant Outcome := Run (File (Cyan_Backdrop & "/O1 gs " & Magenta), Simulate => False);
      begin
         Assert (Item.Pixel.R = 255 and then Item.Pixel.G = 128 and then Item.Pixel.B = 255, "knockout when off");
         Assert (not Item.Messages.Flags (Diagnostics.Unsupported_Visible_Content), "no Unsupported report");
      end;
      Assert (Run (File (Cyan_Backdrop & "/O1 gs " & Magenta)).Messages.Flags (Diagnostics.Approximate_Colour),
              "the simulation flags Approximate_Colour");
      --  DeviceGray and DeviceRGB are process colours: every process plate is painted.
      Expect (File (Cyan_Backdrop & "/O1 gs 0.5 g 0 0 10 10 re f"), 128, 128, 128, "gray replaces cyan");
      Expect (File (Cyan_Backdrop & "/O1 gs 1 0 0 rg 0 0 10 10 re f"), 255, 0, 0, "RGB replaces cyan");
      --  Nonzero mode is for DeviceCMYK given directly: not for Indexed over it.
      Expect (File (Cyan_Backdrop & "/O1 gs /Ix cs 0 sc 0 0 10 10 re f"),
              255, 127, 255, "Indexed CMYK replaces cyan");
   end Process_Colours;

   ------------------------------------------------------------------
   --  D33-02

   procedure Colorants (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      --  A process colorant named in a Separation paints that plate alone.
      Expect (File ("0 0.5 0 0 k 0 0 10 10 re f /O0 gs /Cy cs 0.4 scn 0 0 10 10 re f"), 153, 128, 255,
              "Separation Cyan over magenta");
      Expect (File ("0 0.5 0 0 k 0 0 10 10 re f /Cy cs 0.4 scn 0 0 10 10 re f /O1 gs 0 0 0 0 k 0 0 10 1 re f"),
              153, 255, 255, "Separation Cyan without overprint erases magenta");
      --  A spot over process colour, and process colour over a spot: separations multiplied (10.8.3).
      Expect (File (Cyan_Backdrop & "/O0 gs " & Gold_Backdrop), 153, 209, 102, "gold over cyan");
      Expect (File (Gold_Backdrop & "/O1 gs " & Cyan_Backdrop), 153, 209, 102, "cyan over gold");
      Expect (File (Gold_Backdrop & "/O1 gs " & Cyan_Backdrop), 153, 255, 255, "cyan over gold, off",
              Simulate => False);
      Expect (File (Cyan_Backdrop & "/O0 gs " & Gold_Backdrop), 255, 209, 102, "gold over cyan, off",
              Simulate => False);
      --  DeviceRGB over a spot keeps the spot (Table 146: any process space).
      Expect (File (Gold_Backdrop & "/O1 gs 0.6 0.8 1 rg 0 0 10 10 re f"), 153, 167, 102, "RGB over gold");
      --  DeviceN: magenta and gold painted, cyan and black kept.
      Expect (File ("0.5 0 0 0.2 k 0 0 10 10 re f /O0 gs /DN cs 0.4 0.7 scn 0 0 10 10 re f"), 102, 95, 59,
              "DeviceN over CMYK", Tolerance => 1);
      --  /All paints every plate; a later invisible overprint makes this a plate page.
      Expect (File ("0 0.5 0 0 k 0 0 10 10 re f /Gold cs 1 scn 0 0 10 10 re f /O0 gs /Al cs 0.3 scn"
                    & " 0 0 10 10 re f /O1 gs 0 0 0 0 k 0 0 1 1 re f"), 125, 113, 85, "/All", Tolerance => 1);
      --  /None marks nothing.
      Expect (File (Cyan_Backdrop & "/O0 gs /No cs 1 scn 0 0 10 10 re f"), 153, 255, 255, "/None");
   end Colorants;

   ------------------------------------------------------------------
   --  D33-03

   procedure Stroke_And_Fill (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      --  Fills the left half and strokes a line over the right half in magenta, under State.
      function Both (State : String) return Byte_Array is
        (File (Cyan_Backdrop & "/" & State & " gs 0 0.5 0 0 k 0 0.5 0 0 K 0 0 5 10 re f 4 w 7.5 0 m 7.5 10 l S"));
   begin
      Expect (Both ("Fo"), 153, 128, 255, "op true: the fill overprints", X => 2);
      Expect (Both ("Fo"), 255, 128, 255, "OP false: the stroke knocks out", X => 7);
      Expect (Both ("Ox"), 255, 128, 255, "op false: the fill knocks out", X => 2);
      Expect (Both ("Ox"), 153, 128, 255, "OP true: the stroke overprints", X => 7);
      Expect (Both ("Od"), 153, 128, 255, "op defaults to OP: the fill", X => 2);
      Expect (Both ("Od"), 153, 128, 255, "op defaults to OP: the stroke", X => 7);
   end Stroke_And_Fill;

   ------------------------------------------------------------------
   --  D33-04

   procedure Images_Shadings_Text (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Image : constant Extra :=
        Str ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceRGB",
             [Character'Val (153), Character'Val (255), Character'Val (255)]);
      Stencil : constant Extra :=
        Str ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 1 /ImageMask true",
             [1 => Character'Val (0)]);
      Shading : constant String :=
        " /Shading << /Sh << /ShadingType 2 /ColorSpace /DeviceCMYK /Coords [0 0 10 0] /Function"
        & " << /FunctionType 2 /Domain [0 1] /C0 [0.4 0 0 0] /C1 [0.4 0 0 0] /N 1 >> >>"
        & " /Sm << /ShadingType 2 /ColorSpace /DeviceCMYK /Coords [0 0 10 0] /Function"
        & " << /FunctionType 2 /Domain [0 1] /C0 [0 0.5 0 0] /C1 [0 0.5 0 0] /N 1 >> >> >>";
      Font : constant String :=
        " /Font << /F << /Type /Font /Subtype /Type3 /FontBBox [0 0 1000 1000] /FontMatrix [0.001 0 0 0.001 0 0]"
        & " /CharProcs << /sq 6 0 R >> /Encoding << /Type /Encoding /Differences [65 /sq] >> /FirstChar 65"
        & " /LastChar 65 /Widths [1000] >> >>";
      Square : constant Extra := Str ("", "1000 0 0 0 1000 1000 d1 0 0 1000 1000 re f");
   begin
      --  An image paints the process plates, keeping the spots when overprinting.
      Expect (File (Gold_Backdrop & "/O1 gs q 10 0 0 10 0 0 cm /Im Do Q",
                    States & " " & Spaces & " /XObject << /Im 6 0 R >>", [Two_Tints, Image]),
              153, 209, 102, "image over gold");
      Expect (File (Gold_Backdrop & "q 10 0 0 10 0 0 cm /Im Do Q",
                    States & " " & Spaces & " /XObject << /Im 6 0 R >>", [Two_Tints, Image]),
              153, 255, 255, "image over gold without overprint");
      --  A stencil mask paints the current colour, in nonzero mode too.
      Expect (File (Cyan_Backdrop & "/O1 gs 0 0.5 0 0 k q 10 0 0 10 0 0 cm /Im Do Q",
                    States & " " & Spaces & " /XObject << /Im 6 0 R >>", [Two_Tints, Stencil]),
              153, 128, 255, "stencil mask in nonzero mode");
      --  A shading, in its own DeviceCMYK colour.
      Expect (File (Gold_Backdrop & "/O1 gs /Sh sh", States & " " & Spaces & Shading), 153, 209, 102,
              "shading over gold");
      Expect (File (Cyan_Backdrop & "/O1 gs /Sm sh", States & " " & Spaces & Shading), 255, 128, 255,
              "nonzero mode does not apply to shadings");
      --  Text: a Type3 square in magenta, overprinting cyan.
      Expect (File (Cyan_Backdrop & "/O1 gs 0 0.5 0 0 k BT /F 10 Tf 0 0 Td (A) Tj ET",
                    States & " " & Spaces & Font, [Two_Tints, Square]), 153, 128, 255, "text");
   end Images_Shadings_Text;

   ------------------------------------------------------------------
   --  D33-05

   procedure Transparency (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      --  The page calls form 6, a transparency group (Isolated: /I) that overprints magenta.
      function Grouped (Isolated : Boolean) return Byte_Array is
        (File (Cyan_Backdrop & "/Fm Do", States & " " & Spaces & " /XObject << /Fm 6 0 R >>",
               [Two_Tints,
                Str ("/Type /XObject /Subtype /Form /BBox [0 0 10 10] /Group << /S /Transparency"
                     & (if Isolated then " /I true" else "") & " >> /Resources << " & States & " >>",
                     "/O1 gs 0 0.5 0 0 k 0 0 10 10 re f")]));
   begin
      Expect (Grouped (False), 153, 128, 255, "non-isolated group: the backdrop cyan is kept");
      Expect (Grouped (True), 255, 128, 255, "isolated group: the group paints every plate");
      --  A blend mode other than Normal: the implicit non-isolated group of 11.7.4.3.
      Expect (File ("0.5 0 0 0 k 0 0 10 10 re f /Mu gs 0 0.5 0 0 k 0 0 10 10 re f"), 64, 128, 255,
              "Multiply with overprint");
      Expect (File ("0.5 0 0 0 k 0 0 10 10 re f /Sc gs 0 0.5 0 0 k 0 0 10 10 re f"), 191, 255, 255,
              "Screen with overprint");
      Expect (File ("0.5 0 0 0 k 0 0 10 10 re f /Ha gs 0 0.5 0 0 k 0 0 10 10 re f"), 128, 191, 255,
              "constant alpha with overprint");
      --  Fill and stroke as one object (11.7.4.4): where they overlap, magenta 0.25, not 0.375.
      Expect (File ("0.5 0 0 0 k 0 0 10 10 re f /Bh gs 0 0.5 0 0 k 0 0.5 0 0 K 4 w 2 2 6 6 re B"), 128, 191, 255,
              "fill and stroke overlap", X => 2);
      Expect (File ("0.5 0 0 0 k 0 0 10 10 re f /Bh gs 0 0.5 0 0 k 0 0.5 0 0 K 4 w 2 2 6 6 re B"), 128, 191, 255,
              "fill alone");
   end Transparency;

   ------------------------------------------------------------------
   --  D33-06

   procedure Unchanged_And_Limits (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Mixed : constant String :=
        Cyan_Backdrop & "/Gold cs 0.6 scn 0 0 5 5 re f 1 0 0 rg 5 5 5 5 re f /Hn gs 0 0.2 0 0.1 k 2 2 6 6 re f";

      --  Nine spot colorants, each painting a pixel; the ninth has no plate.
      function Nine return String is
         Text  : Unbounded_String;
         Names : Unbounded_String;
      begin
         for K in 1 .. 9 loop
            Append (Names, " /S" & Character'Val (48 + K) & " [/Separation /N" & Character'Val (48 + K)
                    & " /DeviceCMYK << /FunctionType 2 /Domain [0 1] /C0 [0 0 0 0] /C1 [0 0 1 0] /N 1 >>]");
            Append (Text, "/S" & Character'Val (48 + K) & " cs 1 scn" & K'Image & " 0 1 1 re f ");
         end loop;
         return "/ColorSpace <<" & To_String (Names) & " >> " & To_String (Text);
      end Nine;

      Spots : constant String := Nine;
      Split : constant Natural := Ada.Strings.Unbounded.Index (To_Unbounded_String (Spots), ">> ");
   begin
      --  A page that does not overprint renders alike either way; so does mode 0 CMYK without spots.
      Assert (Run (File (Mixed)).Bytes = Run (File (Mixed), Simulate => False).Bytes, "no overprint: unchanged");
      Assert (Run (File (Cyan_Backdrop & "/O0 gs 0 0.5 0 0 k 0 0 10 10 re f")).Bytes
              = Run (File (Cyan_Backdrop & "/O0 gs 0 0.5 0 0 k 0 0 10 10 re f"), Simulate => False).Bytes,
              "overprint without effect: unchanged");
      Assert (Run (File (Mixed & " /O1 gs 0 0 1 0 k 0 0 10 10 re f")).Bytes
              /= Run (File (Mixed & " /O1 gs 0 0 1 0 k 0 0 10 10 re f"), Simulate => False).Bytes,
              "overprint: simulated");
      --  More than eight spot colorants: the ninth shows through its alternate as a process colour.
      Expect (File (Spots (Split + 3 .. Spots'Last) & Cyan_Backdrop & "/O1 gs /S9 cs 0.6 scn 0 0 10 10 re f",
                    States & " " & Spots (1 .. Split + 1)), 255, 255, 102, "ninth spot: no plate");
      Expect (File (Spots (Split + 3 .. Spots'Last) & Cyan_Backdrop & "/O1 gs /S8 cs 0.6 scn 0 0 10 10 re f",
                    States & " " & Spots (1 .. Split + 1)), 153, 255, 102, "eighth spot: a plate");
      --  With a CMYK output intent: process plates through its profile; paint that does not
      --  overprint looks as without the simulation.
      declare
         Intent : constant String := "[<< /Type /OutputIntent /S /GTS_PDFX /OutputConditionIdentifier (T)"
           & " /DestOutputProfile 6 0 R >>]";
         Data   : constant Byte_Array :=
           File ("0.2 0.4 0.1 0 k 0 0 5 10 re f /O1 gs 0 0 0.6 0 k 5 0 5 10 re f 0 0.5 0 0 k 0 0 10 1 re f",
                 Objects => [Two_Tints, Str ("/N 4", IB.CMYK_Press ("1"))], Intents => Intent);
         On     : constant R.Pixel_Value := Run (Data, X => 2).Pixel;
         Off    : constant R.Pixel_Value := Run (Data, Simulate => False, X => 2).Pixel;
      begin
         Assert (abs (Integer (On.R) - Integer (Off.R)) <= 1 and then abs (Integer (On.G) - Integer (Off.G)) <= 1
                 and then abs (Integer (On.B) - Integer (Off.B)) <= 1, "output intent: knockout area alike");
         Assert (Run (Data, X => 5, Y => 9).Pixel /= Run (Data, Simulate => False, X => 5, Y => 9).Pixel,
                 "output intent: overprint area simulated");
      end;
   end Unchanged_And_Limits;

   ------------------------------------------------------------------
   --  D33-07

   --  Non-separable modes on plates (11.3.5.3, 11.7.4.2): C, M and Y blend
   --  as complementary RGB, K from the backdrop (Hue) or the source (Luminosity).
   procedure Nonseparable_Modes (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      --  Backdrop C 0.5; magenta 0.5 keeps C, Y and K (OPM 1). Cb = (0.5, 1, 1), the kept source
      --  Cs = (0.5, 0.5, 1); SetLum (Cb, 0.555) = (0.205, 0.705, 0.705).
      Expect (File ("0.5 0 0 0 k 0 0 10 10 re f /Lu gs 0 0.5 0 0 k 0 0 10 10 re f"), 52, 180, 180,
              "Luminosity with overprint");
      --  Backdrop C 0.3 K 0.4; source M 0.5 K 0.8 keeps C and Y. Hue of Cs = (0.7, 0.5, 1) with the
      --  saturation 0.3 and luminosity 0.91 of Cb = (0.7, 1, 1): (0.92987, 0.883117, 1); K stays 0.4.
      Expect (File ("0.3 0 0 0.4 k 0 0 10 10 re f /Hu gs 0 0.5 0 0.8 k 0 0 10 10 re f"), 142, 135, 153,
              "Hue with overprint: K from the backdrop");
   end Nonseparable_Modes;

   ------------------------------------------------------------------
   --  D33-08

   --  Transfer functions (D32) on plate pages: applied to the RGB result,
   --  from the topmost fully opaque object.
   procedure Transfer_On_Plates (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Page : constant Byte_Array := File (Cyan_Backdrop & "/Tr gs 0 0.4 0 0 k 0 0 10 5 re f");
   begin
      --  Overprint gives (0.6, 0.6, 1), inverted by the transfer.
      Expect (Page, 102, 102, 0, "overprint, then the transfer", Y => 8);
      Expect (Page, 153, 255, 255, "the backdrop alone: identity", Y => 2);
      Expect (Page, 0, 102, 0, "knockout, then the transfer", Simulate => False, Y => 8);
   end Transfer_On_Plates;

   ------------------------------------------------------------------
   --  D33-09

   --  Images whose components mark plates paint their own tints: DeviceCMYK
   --  with its black, Separation and DeviceN on the colorants' plates.
   procedure Sampled_Images (T : in out AUnit.Test_Cases.Test_Case'Class) is separate;

   ------------------------------------------------------------------
   --  D33-10

   --  Shadings whose components mark plates paint their own values: axial,
   --  radial, function-based and mesh shadings, by sh and as patterns.
   procedure Sampled_Shadings (T : in out AUnit.Test_Cases.Test_Case'Class) is separate;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Process_Colours'Access,
                        "D33-01 DeviceCMYK with OPM 0 and 1 over a CMYK backdrop; gray, RGB, Indexed; option off");
      Register_Routine (T, Colorants'Access,
                        "D33-02 Separation and DeviceN colorants, process names, spots, /All and /None");
      Register_Routine (T, Stroke_And_Fill'Access, "D33-03 OP for strokes, op for fills, op defaulting to OP");
      Register_Routine (T, Images_Shadings_Text'Access, "D33-04 images, stencil masks, shadings and text");
      Register_Routine (T, Transparency'Access,
                        "D33-05 transparency groups, blend modes, alpha, fill and stroke as one object");
      Register_Routine (T, Unchanged_And_Limits'Access,
                        "D33-06 pages without overprint unchanged; more than eight spots; output intent");
      Register_Routine (T, Nonseparable_Modes'Access, "D33-07 non-separable blend modes on plates");
      Register_Routine (T, Transfer_On_Plates'Access, "D33-08 transfer functions on plate pages");
      Register_Routine (T, Sampled_Images'Access,
                        "D33-09 CMYK, Separation and DeviceN images on their plates; Decode, masks, JPEG, cache");
      Register_Routine (T, Sampled_Shadings'Access,
                        "D33-10 Separation, DeviceN and CMYK shadings on their plates, by sh and as patterns");
   end Register_Tests;

end Pdflib.Testing.Test_Overprint;
