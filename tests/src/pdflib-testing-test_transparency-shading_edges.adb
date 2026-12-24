separate (Pdflib.Testing.Test_Transparency)
procedure Shading_Edges (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   S      : R.Surface;
   Grey_F : constant String := "<< /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 1 >>";
   RGB_F  : constant String := "<< /FunctionType 2 /Domain [0 1] /C0 [1 0 0] /C1 [0 0 1] /N 1 >>";
   Broken : constant Extra := Obj ("<< /Broken");

   function Page (Shading : String; Content : String := "/Sh sh") return Byte_Array is
     (File (Content, 20, 20, "/Shading << /Sh 5 0 R >> /Pattern << /P << /PatternType 2 /Shading 5 0 R >> >>",
            [Obj (Shading), Broken]));

   function Axial (Extra_Entries : String) return String is
     ("<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 20 0] /Function " & RGB_F & " " & Extra_Entries
      & " >>");

   procedure Invalid (Data : Byte_Array; Id : Diagnostics.Code; Label : String) is
   begin
      Expect_Failure (Data, Invalid_Document, Id, Label);
   end Invalid;

   Mal : constant Diagnostics.Code := Diagnostics.Object_Malformed;
   Pat : constant Diagnostics.Code := Diagnostics.Pattern_Invalid;

   --  Mesh streams whose data ends inside a vertex or patch, or between them.
   function Mesh (Kind : Positive; Data : String; Extra_Entries : String := "") return Byte_Array is
     (File ("/Sh sh", 200, 200, "/Shading << /Sh 5 0 R >>",
            [Str ("/ShadingType" & Kind'Image & Extra_Entries
                  & (if Kind = 5 then " /VerticesPerRow 2" else " /BitsPerFlag 8") & RGB_Mesh, Data)]));

   procedure Damaged (Data : Byte_Array; Label : String) is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Expect_Failure (Data, Invalid_Document, Pat, Label);
      Build (Data, List, Messages, Result, DL.Best_Effort);
      Assert (Result = Incomplete_Rendering and then Messages.Contains (Pat), Label & " Best_Effort: "
              & Result'Image);
   end Damaged;

   W1, W2, W3, W4, W5, W6 : Bit_Writer;
begin
   Invalid (Page ("<< /ShadingType 6 0 R /ColorSpace /DeviceRGB >>"), Mal, "ShadingType unresolvable");
   Invalid (Page ("<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords 6 0 R /Function " & RGB_F & " >>"), Mal,
            "Coords unresolvable");
   Invalid (Page ("<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 /x 0] /Function " & RGB_F & " >>"), Pat,
            "Coords with a name");
   Invalid (Page ("<< /ShadingType 2 /ColorSpace 6 0 R /Coords [0 0 1 0] /Function " & RGB_F & " >>"), Mal,
            "ColorSpace unresolvable");
   Invalid (Page ("<< /ShadingType 3 /ColorSpace /DeviceRGB /Coords [0 0 -1 0 0 5] /Function " & RGB_F & " >>"),
            Pat, "negative radius");
   Invalid (Page (Axial ("/Extend 6 0 R")), Mal, "Extend unresolvable");
   Invalid (Page (Axial ("/BBox [0 0 1]")), Pat, "BBox of three numbers");
   Invalid (Page (Axial ("/Background [1]")), Pat, "Background of one component in RGB");
   Invalid (Page ("<< /ShadingType 1 /ColorSpace /DeviceRGB /Domain [1 0 0 1] /Function " & RGB_F & " >>"), Pat,
            "Domain decreasing");
   Invalid (Page ("<< /ShadingType 1 /ColorSpace /DeviceRGB /Matrix [1 0 0] /Function " & RGB_F & " >>"), Pat,
            "Matrix of three numbers");
   Invalid (Page ("<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 1 0] /Function [" & Grey_F
                  & " 6 0 R " & Grey_F & "] >>"), Mal, "Function array with an unresolvable member");
   Invalid (Page ("<< /ShadingType 4 /ColorSpace /DeviceRGB /BitsPerCoordinate 8 /BitsPerComponent 8"
                  & " /BitsPerFlag 8 /Decode [0 1 0 1 0 1 0 1 0 1] >>"), Pat, "mesh shading not a stream");
   Invalid (File ("/Sh sh", 20, 20, "/Shading << /Sh 5 0 R >>",
                  [Str ("/ShadingType 4 /ColorSpace /DeviceRGB /BitsPerCoordinate 6 0 R /BitsPerComponent 8"
                        & " /BitsPerFlag 8 /Decode [0 1 0 1 0 1 0 1 0 1]", ""), Broken]),
            Mal, "BitsPerCoordinate unresolvable");
   Invalid (Page ("<< /PatternType 2 >>", "/Pattern cs /P scn 0 0 1 1 re f"), Pat, "pattern without Shading");
   Expect_Failure (File ("/Pattern cs /P scn 0 0 1 1 re f", 20, 20,
                         "/Pattern << /P << /PatternType 2 /Shading 5 0 R >> >>", [Broken]),
                   Invalid_Document, Mal, "pattern Shading unresolvable");
   Expect_Failure (File ("/Sh sh", 200, 200, "/Shading << /Sh 5 0 R >>",
                         [Str ("/ShadingType 4 /BitsPerFlag 8 /Filter /FlateDecode" & RGB_Mesh, "garbage")]),
                   Invalid_Document, Diagnostics.Filter_Data_Corrupt, "undecodable mesh");
   --  Damaged mesh data.
   Put (W1, 0, 8);
   Put (W1, 100, 16);
   Damaged (Mesh (4, Data (W1)), "type 4 vertex cut inside its coordinates");
   Vertex (W2, 0, 10.0, 10.0, [1.0, 0.0, 0.0]);
   Damaged (Mesh (4, Data (W2)), "type 4 triangle of one vertex");
   Vertex (W3, No_Flag, 10.0, 10.0, [1.0, 0.0, 0.0]);
   Damaged (Mesh (5, Data (W3)), "type 5 row of one vertex");
   Put (W4, 100, 16);
   Damaged (Mesh (5, Data (W4)), "type 5 vertex cut inside its coordinates");
   Put (W5, 0, 8);
   for K in 1 .. 3 loop
      Vertex (W5, No_Flag, 10.0 * Long_Float (K), 10.0, []);
   end loop;
   Damaged (Mesh (6, Data (W5)), "type 6 patch of three points");
   Put (W6, 0, 8);
   for K in 1 .. 14 loop
      Vertex (W6, No_Flag, 10.0 * Long_Float (K), 10.0, []);
   end loop;
   Damaged (Mesh (7, Data (W6)), "type 7 patch cut inside its interior points");
   --  Truncated Flate mesh data: Best_Effort keeps the decoded triangles.
   declare
      Packed   : constant String := Seeds.Flate (Gouraud);
      Cut      : constant Byte_Array :=
        File ("/Sh sh", 200, 200, "/Shading << /Sh 5 0 R >>",
              [Str ("/ShadingType 4 /BitsPerFlag 8 /Filter /FlateDecode" & RGB_Mesh,
                    Packed (Packed'First .. Packed'Last - 8))]);
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Cut, List, Messages, Result, DL.Best_Effort);
      Assert (Result = Incomplete_Rendering and then Messages.Contains (Diagnostics.Stream_Truncated_Kept),
              "truncated mesh data kept: " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
   end;
   --  An Indexed mesh's Background is an index; of the wrong length it is invalid.
   declare
      Indexed : constant String := "/ShadingType 4 /ColorSpace [/Indexed /DeviceRGB 1 <FF0000 0000FF>]"
        & " /BitsPerCoordinate 16 /BitsPerComponent 8 /BitsPerFlag 8 /Decode [0 200 0 200 0 1]";
      Small : Bit_Writer;
   begin
      Vertex (Small, 0, 0.0, 0.0, [0.0]);
      Vertex (Small, 0, 10.0, 0.0, [0.0]);
      Vertex (Small, 0, 0.0, 10.0, [0.0]);
      Draw (Mesh_Page (Indexed & " /Background [1]", Data (Small), "/Pattern cs /P scn 0 0 200 200 re f",
                       "/Pattern << /P << /PatternType 2 /Shading 5 0 R >> >>"), S, "indexed Background");
      Check_Pixel (S, 100, 100, 0, 0, 255, 0, "Background entry 1 of the Indexed space");
      Expect_Failure (Mesh_Page (Indexed & " /Background [0 1]", Data (Small)), Invalid_Document, Pat,
                      "Indexed Background of two numbers");
   end;
   --  Degenerate geometry paints nothing; a radial pair whose quadratic is linear paints.
   Draw (Page ("<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords [5 5 5 5] /Extend [true true] /Function "
               & RGB_F & " >>"), S, "degenerate axis");
   Check_Pixel (S, 10, 10, 255, 255, 255, 0, "a degenerate axis paints nothing");
   Draw (Page ("<< /ShadingType 3 /ColorSpace /DeviceRGB /Coords [0 10 0 10 10 10] /Function " & RGB_F
               & " /Extend [true true] >>"), S, "linear radial");
   Check_Pixel (S, 15, 10, 57, 0, 198, 8, "touching circles: the linear root");
   declare
      Content : constant String := "1 0 0 0 0 0 cm /Sh sh";
   begin
      Draw (Page (Axial (""), Content), S, "singular axial");
      Check_Pixel (S, 10, 10, 255, 255, 255, 0, "a singular space paints no axial shading");
      Draw (File (Content, 20, 20, "/Shading << /Sh << /ShadingType 1 /ColorSpace /DeviceRGB /Function 5 0 R >> >>",
                  [Str ("/FunctionType 0 /Domain [0 1 0 1] /Range [0 1 0 1 0 1] /Size [2 2] /BitsPerSample 8",
                        [for K in 1 .. 12 => Character'Val (if K mod 3 = 1 then 255 else 0)])]), S,
            "singular function-based");
      Check_Pixel (S, 10, 10, 255, 255, 255, 0, "a singular space paints no function-based shading");
      Draw (Mesh_Page (Coons_Dict & " /BBox [0 0 200 200]", Coons, Content), S, "singular mesh");
      Check_Pixel (S, 36, 120, 255, 255, 255, 0, "a singular space paints no mesh");
   end;
   Draw (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & RGB_Mesh, Gouraud, "1 0 0 1 1000 1000 cm /Sh sh"), S,
         "mesh off the page");
   Check_Pixel (S, 130, 179, 255, 255, 255, 0, "a mesh off the page paints nothing");
   --  A zero-area triangle paints nothing; an edge through sample centres is exact.
   declare
      W : Bit_Writer;
      Half : constant String :=
        " /ColorSpace /DeviceRGB /BitsPerCoordinate 8 /BitsPerComponent 8 /Decode [0 127.5 0 127.5 0 1 0 1 0 1]";
      procedure Half_Vertex (X2, Y2 : Natural) is
      begin
         Put (W, 0, 8);
         Put (W, X2, 8);
         Put (W, Y2, 8);
         Put (W, 255, 8);
         Put (W, 0, 8);
         Put (W, 0, 8);
      end Half_Vertex;
   begin
      Half_Vertex (20, 20);
      Half_Vertex (100, 100);
      Half_Vertex (180, 180);
      Half_Vertex (20, 199);   --  y 99.5: device row 100's centre
      Half_Vertex (180, 199);
      Half_Vertex (100, 250);
      Draw (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & Half, Data (W)), S, "degenerate and exact edges");
      Check_Pixel (S, 50, 150, 255, 255, 255, 0, "a zero-area triangle paints nothing");
      Check_Pixel (S, 50, 99, 255, 0, 0, 0, "inside above the horizontal edge");
      Check_Pixel (S, 50, 101, 255, 255, 255, 0, "below the horizontal edge");
   end;
end Shading_Edges;
