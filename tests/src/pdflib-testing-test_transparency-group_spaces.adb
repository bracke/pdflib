separate (Pdflib.Testing.Test_Transparency)
procedure Group_Spaces (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   use type Pdflib.Display_Commands.Command_Kind;
   use type Pdflib.Display_Commands.Blending_Space;
   S : R.Surface;

   --  Red, then black at alpha 0.5 over it: in RGB 128 0 0; in CMYK the tints
   --  C 0, M 0.5, Y 0.5, K 0.5, shown 128 64 64 with (1 - c) (1 - k).
   Two_Paints : constant String := "1 0 0 rg 0 0 10 10 re f /H gs 0 g 0 0 10 10 re f";

   --  A 10 x 10 page in the page group Page_Group ("": none) drawing the form
   --  of object 5, a transparency group with the attributes Group painting Content.
   function Group_Page (Group : String; Content : String := Two_Paints; Page_Group : String := "";
                        Resources : String := "") return Byte_Array is
     (File ("/F Do", 10, 10, "/XObject << /F 5 0 R >>",
            [Str ("/Type /XObject /Subtype /Form /BBox [0 0 10 10] /Group << /S /Transparency " & Group & " >>"
                  & " /Resources << /ExtGState << /H << /ca 0.5 >> >> " & Resources & " >>", Content)],
            Page => (if Page_Group'Length > 0 then "/Group << /S /Transparency /CS " & Page_Group & " >> " else "")));

   procedure Expect (Data : Byte_Array; Red, Green, Blue : Natural; Label : String; Tolerance : Natural := 1) is
   begin
      Draw (Data, S, Label);
      Check_Pixel (S, 5, 5, Red, Green, Blue, Tolerance, Label);
   end Expect;

   Gold : constant String :=
     "/ColorSpace << /CS0 [/Separation /Gold /DeviceCMYK << /FunctionType 2 /Domain [0 1] /C0 [0 0 0 0]"
     & " /C1 [0 0.2 0.8 0] /N 1 >>] >>";
begin
   --  D39-01: a gray group (ISO 32000-2 11.6.6): colours are converted to gray when painted, 0.3 red; also
   --  a DeviceGray page group (11.4.7). MuPDF gives 76, Ghostscript its ICC gray, 130.
   Expect (Group_Page ("/I true /CS /DeviceGray", "1 0 0 rg 0 0 10 10 re f"), 77, 77, 77, "gray group");
   Expect (Group_Page ("/I true /CS /DeviceGray", Two_Paints), 38, 38, 38, "gray group, black at half alpha");
   Draw (File ("1 0 0 rg 0 0 10 10 re f", 10, 10, Page => "/Group << /S /Transparency /CS /DeviceGray >> "),
         S, "gray page group");
   Check_Pixel (S, 5, 5, 77, 77, 77, 1, "gray page group");
   --  Not isolated: the group's /CS is ignored, it blends in the page's space.
   Expect (Group_Page ("/CS /DeviceGray", "1 0 0 rg 0 0 10 10 re f"), 255, 0, 0, "a non-isolated group inherits");
   Expect (Group_Page ("/I true /CS /DeviceRGB", Two_Paints), 128, 0, 0, "an RGB group on an RGB page");

   --  D39-02: a CMYK group on an RGB page blends on its own plates and is painted as one object; MuPDF
   --  composes the same tints (it shows them 129 1 1, with 1 - min (1, c + k)).
   Expect (Group_Page ("/I true /CS /DeviceCMYK"), 128, 64, 64, "CMYK group on an RGB page");
   --  Its alpha and blend mode when it is painted: half over white.
   Draw (File ("/G gs /F Do", 10, 10, "/XObject << /F 5 0 R >> /ExtGState << /G << /ca 0.5 >> >>",
               [Str ("/Type /XObject /Subtype /Form /BBox [0 0 10 10] /Group << /S /Transparency /I true"
                     & " /CS /DeviceCMYK >> /Resources << /ExtGState << /H << /ca 0.5 >> >> >>", Two_Paints)]),
         S, "CMYK group at half alpha");
   Check_Pixel (S, 5, 5, 191, 159, 159, 1, "CMYK group composited with the alpha at Do");
   --  Equal tiles: each band composites the group on plates of its own area.
   declare
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      Whole    : R.Surface;
      Tile     : R.Surface;
      Device   : Geometry.Matrix;
      Page     : R.Pixel_Rectangle;
   begin
      Build (Group_Page ("/I true /CS /DeviceCMYK"), List, Messages, Result);
      Assert (Result = Success, "CMYK group build");
      Device := R.Page_Transform (List, 50.0);
      R.Page_Region (List, 50.0, Page, Result);
      R.Render_Tile (List, Device, Page, Whole, Messages, Result);
      R.Render_Tile (List, Device, (2, 3, 4, 3), Tile, Messages, Result);
      Assert (Result = Success and then R.Pixel (Tile, 1, 1) = R.Pixel (Whole, 3, 4), "a tile equals the whole");
   end;

   --  D39-03: an RGB or gray group on a CMYK page group: composited in its own space, its process plates
   --  converted at its end (RGB 0.5 0 0 is C 0.5, M 1, Y 1, K 0 without black generation). As MuPDF.
   Expect (Group_Page ("/I true /CS /DeviceRGB", Page_Group => "/DeviceCMYK"), 128, 0, 0, "RGB group, CMYK page");
   Expect (Group_Page ("/I true /CS /DeviceGray", Page_Group => "/DeviceCMYK"), 38, 38, 38,
           "gray group, CMYK page");
   Expect (Group_Page ("/I true", Page_Group => "/DeviceCMYK"), 128, 64, 64, "without /CS: the page's CMYK");
   --  A spot colour in an RGB group keeps its own plate: Gold alone (C 0, M 0.2, Y 0.8) is 255 204 51,
   --  not shown twice through its alternate.
   Draw (Group_Page ("/I true /CS /DeviceRGB", "/CS0 cs 1 scn 0 0 10 10 re f /H gs 0 0 1 rg 0 0 5 10 re f",
                     Page_Group => "/DeviceCMYK", Resources => Gold), S, "spot in an RGB group");
   Check_Pixel (S, 8, 5, 255, 204, 51, 1, "the spot on its plate");
   Check_Pixel (S, 2, 5, 128, 114, 153, 2, "blue at half alpha over the spot: process from RGB, the spot's plate");

   --  D39-04: nesting. An RGB group in a CMYK group on an RGB page composites in RGB (0.5 0 0), which
   --  the CMYK group takes as C 0.5, M 1, Y 1, K 0; black at half alpha over it there gives C 0.25,
   --  M 0.5, Y 0.5, K 0.5, shown 96 64 64 (all in RGB: 64 0 0).
   Draw (File ("/F Do", 10, 10, "/XObject << /F 5 0 R >>",
               [Str ("/Type /XObject /Subtype /Form /BBox [0 0 10 10] /Group << /S /Transparency /I true"
                     & " /CS /DeviceCMYK >> /Resources << /XObject << /G 6 0 R >> /ExtGState << /H << /ca 0.5 >>"
                     & " >> >>", "/G Do /H gs 0 g 0 0 10 10 re f"),
                Str ("/Type /XObject /Subtype /Form /BBox [0 0 10 10] /Group << /S /Transparency /I true"
                     & " /CS /DeviceRGB >> /Resources << /ExtGState << /H << /ca 0.5 >> >> >>", Two_Paints)]),
         S, "nested groups");
   Check_Pixel (S, 5, 5, 96, 64, 64, 1, "RGB inside CMYK inside RGB");

   --  D39-05: calibrated and ICC-based spaces blend in the device space of as many components, flagged
   --  approximate; the attribute reaches the display list.
   declare
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Group_Page ("/I true /CS [/CalGray << /WhitePoint [0.9505 1 1.089] >>]", "1 0 0 rg 0 0 10 10 re f"),
             List, Messages, Result);
      Assert (Result = Success and then Messages.Flags (Diagnostics.Approximate_Colour), "CalGray: approximated");
      Assert ((for some K in 1 .. DL.Length (List) =>
                 DL.Element (List, K).Kind = Pdflib.Display_Commands.Begin_Group
                 and then DL.Element (List, K).Group_Space = Pdflib.Display_Commands.Blend_Gray),
              "the group's space in its Begin_Group command");
      Build (Group_Page ("/I true /CS /DeviceGray"), List, Messages, Result);
      Assert (Result = Success and then not Messages.Flags (Diagnostics.Approximate_Colour), "DeviceGray: exact");
   end;
   Expect (Group_Page ("/I true /CS [/CalGray << /WhitePoint [0.9505 1 1.089] >>]", "1 0 0 rg 0 0 10 10 re f"),
           77, 77, 77, "CalGray blends in gray");
end Group_Spaces;
