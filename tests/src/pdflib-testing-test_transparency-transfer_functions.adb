separate (Pdflib.Testing.Test_Transparency)
procedure Transfer_Functions (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   S : R.Surface;

   Invert : constant String := "<< /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >>";
   Square : constant String := "<< /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 2 >>";
   Zero   : constant String := "<< /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [0] /N 1 >>";
   Colour : constant String := " 0.2 0.5 0.8 rg 0 0 1 1 re f";

   --  A 1 x 1 page painting Colour after gs with the entries Dict.
   function State (Dict : String; Content : String := Colour) return Byte_Array is
     (File ("/G gs" & Content, 1, 1, "/ExtGState << /G << " & Dict & " >> >>"));

   procedure Expect_Build (Data : Byte_Array; Mode : DL.Build_Mode; Expected : Status; Label : String) is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Data, List, Messages, Result, Mode);
      Assert (Result = Expected, Label & ": " & Result'Image);
      Assert (Messages.Contains (Diagnostics.Function_Invalid), Label & ": Function_Invalid");
   end Expect_Build;
begin
   --  ISO 32000-2 10.5: one function for every component.
   Draw (State ("/TR " & Invert), S, "single");
   Check_Pixel (S, 0, 0, 204, 128, 51, 1, "D32 a single transfer function applies to red, green and blue");
   Draw (State ("/TR " & Square), S, "square");
   Check_Pixel (S, 0, 0, 10, 64, 163, 1, "D32 x squared");
   --  An array of four: red, green, blue, gray; the RGB device uses the first three.
   Draw (State ("/TR [" & Invert & " " & Square & " " & Invert & " " & Zero & "]"), S, "array");
   Check_Pixel (S, 0, 0, 204, 64, 51, 1, "D32 an array of four: red, green, blue, the gray unused");
   Draw (State ("/TR [/Identity " & Invert & " /Identity " & Zero & "]"), S, "array identity");
   Check_Pixel (S, 0, 0, 51, 128, 204, 1, "D32 Identity inside the array");
   --  TR2 takes precedence over TR in the same dictionary.
   Draw (State ("/TR " & Invert & " /TR2 " & Square), S, "tr2");
   Check_Pixel (S, 0, 0, 10, 64, 163, 1, "D32 TR2 overrides TR");
   Draw (State ("/TR2 " & Square & " /TR " & Invert), S, "tr2 order");
   Check_Pixel (S, 0, 0, 10, 64, 163, 1, "D32 TR2 overrides TR whatever the key order");
   Draw (State ("/TR " & Invert & " /TR2 /Default"), S, "tr2 default");
   Check_Pixel (S, 0, 0, 51, 128, 204, 1, "D32 TR2 /Default overrides TR");
   --  Identity and Default restore the page's (identity) transfer.
   Draw (File ("/G gs /I gs" & Colour, 1, 1, "/ExtGState << /G << /TR " & Invert & " >> /I << /TR /Identity >> >>"),
         S, "identity");
   Check_Pixel (S, 0, 0, 51, 128, 204, 1, "D32 TR /Identity");
   Draw (File ("/G gs /D gs" & Colour, 1, 1, "/ExtGState << /G << /TR " & Invert & " >> /D << /TR2 /Default >> >>"),
         S, "default");
   Check_Pixel (S, 0, 0, 51, 128, 204, 1, "D32 TR2 /Default");
   Draw (File ("q /G gs Q" & Colour, 1, 1, "/ExtGState << /G << /TR " & Invert & " >> >>"), S, "restore");
   Check_Pixel (S, 0, 0, 51, 128, 204, 1, "D32 Q restores the transfer function");
   --  A shared indirect function and Type 0 and 3 functions.
   Draw (File ("/G gs" & Colour & " /H gs 0.2 0.5 0.8 rg 1 0 1 1 re f", 2, 1,
               "/ExtGState << /G << /TR 5 0 R >> /H << /TR [5 0 R 5 0 R 5 0 R 5 0 R] >> >>",
               [Obj (Invert)]), S, "shared");
   Check_Pixel (S, 0, 0, 204, 128, 51, 1, "D32 indirect function");
   Check_Pixel (S, 1, 0, 204, 128, 51, 1, "D32 the same function in an array");
   Draw (File ("/G gs" & Colour, 1, 1, "/ExtGState << /G << /TR 5 0 R >> >>",
               [Str ("/FunctionType 0 /Domain [0 1] /Range [0 1] /Size [2] /BitsPerSample 8",
                     Character'Val (255) & Character'Val (0))]), S, "sampled");
   Check_Pixel (S, 0, 0, 204, 128, 51, 1, "D32 Type 0 transfer function");
   Draw (State ("/TR << /FunctionType 3 /Domain [0 1] /Bounds [0.3] /Encode [0 1 0.3 1] /Functions [" & Zero & " "
                & Invert & "] >>"), S, "stitching");
   Check_Pixel (S, 0, 0, 0, 128, 51, 1, "D32 Type 3 transfer function");

   --  Images and shadings are transferred too.
   Draw (File ("/G gs q 2 0 0 1 0 0 cm /Im Do Q", 2, 1, "/ExtGState << /G << /TR " & Invert
               & " >> >> /XObject << /Im 5 0 R >>",
               [Str ("/Type /XObject /Subtype /Image /Width 2 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceRGB",
                     Character'Val (255) & Character'Val (0) & Character'Val (0)
                     & Character'Val (51) & Character'Val (128) & Character'Val (204))]), S, "image");
   Check_Pixel (S, 0, 0, 0, 255, 255, 1, "D32 image transferred");
   Check_Pixel (S, 1, 0, 204, 127, 51, 1, "D32 image transferred");
   declare
      Shading : constant String := "/Shading << /Sh << /ShadingType 2 /ColorSpace /DeviceGray /Coords [0 0 10 0]"
        & " /Function << /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 1 >> >> >>";
      Plain   : R.Surface;
   begin
      Draw (File ("/Sh sh", 10, 1, Shading), Plain, "shading");
      Draw (File ("/G gs /Sh sh", 10, 1, "/ExtGState << /G << /TR " & Invert & " >> >> " & Shading), S, "shading");
      for X in 0 .. 9 loop
         Check_Grey (S, X, 0, 255 - Natural (R.Pixel (Plain, X, 0).R), 1, "D32 shading transferred");
      end loop;
   end;

   --  Transparency (11.7.5.2): the transfer of the topmost elementary object
   --  applies where it is fully opaque; elsewhere the page default.
   Draw (State ("/TR " & Invert & " /ca 0.5"), S, "translucent");
   Check_Pixel (S, 0, 0, 153, 191, 230, 1, "D32 a translucent object uses the default transfer");
   Draw (State ("/TR " & Invert & " /BM /Multiply"), S, "blend");
   Check_Pixel (S, 0, 0, 51, 128, 204, 1, "D32 an object with a blend mode uses the default transfer");
   Draw (File ("/G gs 0 0 1 1 re f /N gs 0.2 0.5 0.8 rg 0 0 1 1 re f", 1, 1,
               "/ExtGState << /G << /TR " & Invert & " >> /N << /TR /Identity >> >>"), S, "topmost");
   Check_Pixel (S, 0, 0, 51, 128, 204, 1, "D32 the topmost object's transfer");
   Draw (File ("/G gs 0.2 0.5 0.8 rg 0 0 1 1 re f /H gs 0 g 0 0 1 1 re f", 1, 1,
               "/ExtGState << /G << /TR " & Invert & " >> /H << /ca 0.5 >> >>"), S, "covered");
   Check_Pixel (S, 0, 0, 26, 64, 102, 1, "D32 covered by a translucent object: default transfer");
   declare
      function Group_Page (Before : String) return Byte_Array is
        (File (Before & " /Fm Do", 1, 1,
               "/XObject << /Fm 5 0 R >> /ExtGState << /H << /ca 0.5 >> >>",
               [Str ("/Type /XObject /Subtype /Form /BBox [0 0 1 1] /Group << /S /Transparency >>"
                     & " /Resources << /ExtGState << /G << /TR " & Invert & " >> >> >>", "/G gs" & Colour)]));
   begin
      Draw (Group_Page (""), S, "opaque group");
      Check_Pixel (S, 0, 0, 204, 128, 51, 1, "D32 inside an opaque group the object's transfer applies");
      Draw (Group_Page ("/H gs"), S, "translucent group");
      Check_Pixel (S, 0, 0, 153, 191, 230, 1, "D32 inside a translucent group the default applies");
   end;
   --  A soft mask's group does not decide the transfer; an image with an SMask is not opaque.
   Draw (File ("/G gs /M gs" & Colour, 1, 1, "/ExtGState << /G << /TR " & Invert & " >> /M << /SMask << /S"
               & " /Luminosity /G 5 0 R >> >> >>",
               [Str ("/Type /XObject /Subtype /Form /BBox [0 0 1 1] /Group << /S /Transparency >>"
                     & " /Resources << /ExtGState << /N << /TR /Identity >> >> >>", "/N gs 1 g 0 0 1 1 re f")]),
         S, "soft mask");
   Check_Pixel (S, 0, 0, 51, 128, 204, 1, "D32 a soft-masked object uses the default transfer");
   Draw (File ("/G gs /Im Do", 1, 1, "/ExtGState << /G << /TR " & Invert & " >> >> /XObject << /Im 5 0 R >>",
               [Str ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceRGB"
                     & " /SMask 6 0 R", Character'Val (51) & Character'Val (128) & Character'Val (204)),
                Str ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray",
                     [1 => Character'Val (255)])]), S, "smask image");
   Check_Pixel (S, 0, 0, 51, 128, 204, 1, "D32 an image with an SMask uses the default transfer");

   --  After the output profile's conversion: linear output 128 inverted.
   declare
      Profile : constant String := ICC_Builder.RGB_Matrix;
      Linear  : Colour_Profiles.Output_Profile;
      Result  : Status;
   begin
      Colour_Profiles.Load ([for K in 1 .. Profile'Length => Character'Pos (Profile (Profile'First + K - 1))],
                            Colour_Profiles.Relative_Colorimetric, Linear, Result);
      Assert (Result = Success, "D32 output profile");
      Draw (State ("/TR " & Invert, " 0.73725 g 0 0 1 1 re f"), S, "output profile",
            R.Render_Options'(Output => Linear, others => <>));
      Check_Grey (S, 0, 0, 127, 2, "D32 transfer applies in the output device space");
   end;

   --  Tiles equal the whole render.
   declare
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      Whole    : R.Surface;
      Tile     : R.Surface;
   begin
      Build (File ("/G gs 0.2 0.5 0.8 rg 0 0 3 2 re f /H gs 0 0 1 1 re f", 3, 2,
                   "/ExtGState << /G << /TR " & Invert & " >> /H << /ca 0.5 >> >>"), List, Messages, Result);
      Assert (Result = Success, "tiles build");
      R.Render (List, 72.0, Whole, Messages, Result);
      for Y in 0 .. 1 loop
         for X in 0 .. 2 loop
            R.Render_Tile (List, R.Page_Transform (List, 72.0), (X, Y, 1, 1), Tile, Messages, Result);
            Assert (Result = Success and then R.Pixel (Tile, 0, 0) = R.Pixel (Whole, X, Y), "D32 tile equals whole");
         end loop;
      end loop;
   end;

   --  Invalid functions: one input and one output are required.
   Expect_Failure (State ("/TR << /FunctionType 2 /Domain [0 1] /C0 [0 0] /C1 [1 1] /N 1 >>"), Invalid_Document,
                   Diagnostics.Function_Invalid, "D32 two outputs");
   Expect_Failure (State ("/TR << /FunctionType 2 /Domain [0 1 0 1] /C0 [0] /C1 [1] /N 1 >>"), Invalid_Document,
                   Diagnostics.Function_Invalid, "D32 two inputs");
   Expect_Failure (State ("/TR [" & Invert & " " & Invert & " " & Invert & "]"), Invalid_Document,
                   Diagnostics.Function_Invalid, "D32 an array of three");
   Expect_Failure (State ("/TR 5"), Invalid_Document, Diagnostics.Function_Invalid, "D32 a number");
   Expect_Build (State ("/TR << /FunctionType 2 /Domain [0 1] /C0 [0 0] /C1 [1 1] /N 1 >>"), DL.Best_Effort,
                 Invalid_Document, "D32 two outputs, Best_Effort");
   declare
      Unknown : constant Byte_Array :=
        File ("/G gs" & Colour, 1, 1, "/ExtGState << /G << /TR 5 0 R >> >>",
              [Str ("/FunctionType 4 /Domain [0 1] /Range [0 1] /Filter /Zip", "{ 1 exch sub }")]);
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Expect_Failure (Unknown, Unsupported_Feature, Diagnostics.Filter_Unknown, "D32 unknown filter, Strict");
      Build (Unknown, List, Messages, Result, DL.Best_Effort);
      Assert (Result = Incomplete_Rendering and then not DL.Is_Complete (List),
              "D32 unknown filter, Best_Effort: incomplete");
      Assert (Messages.Contains (Diagnostics.Filter_Unknown),
              "D32 unknown filter, Best_Effort: Filter_Unknown");
      R.Render (List, 72.0, S, Messages, Result);
      Check_Pixel (S, 0, 0, 51, 128, 204, 1, "D32 unknown filter, Best_Effort: the identity kept");
   end;
end Transfer_Functions;
