separate (Pdflib.Testing.Test_Transparency)
procedure Mesh_Shadings (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   S : R.Surface;

   --  Type 4 vertices with a t value through the Function.
   procedure Free_Form_Function is
      W : Bit_Writer;
   begin
      Vertex (W, 0, 20.0, 20.0, [0.0]);
      Vertex (W, 0, 180.0, 40.0, [1.0]);
      Vertex (W, 0, 60.0, 180.0, [0.5]);
      Draw (Mesh_Page ("/ShadingType 4 /ColorSpace /DeviceRGB /BitsPerFlag 8" & T_Mesh & Red_Blue, Data (W)), S,
            "free-form with Function");
      Check_Pixel (S, 152, 143, 35, 0, 219, 3, "type 4 t through the Function");
      Check_Pixel (S, 65, 143, 169, 0, 85, 3, "type 4 t through the Function, second point");
   end Free_Form_Function;

   --  Records that are not whole bytes start each vertex at a byte boundary.
   procedure Unaligned_Records is
      W : Bit_Writer;
      type Row is array (1 .. 4) of Natural;
      Vertices : constant array (1 .. 4) of Row := [[0, 10, 10, 0], [0, 90, 10, 128], [0, 50, 90, 255],
                                                    [1, 90, 90, 60]];
   begin
      for V of Vertices loop
         Put (W, V (1), 2);
         Put (W, V (2), 8);
         Put (W, V (3), 8);
         Put (W, V (4), 8);
         Align (W);
      end loop;
      Draw (File ("/Sh sh", 100, 100, "/Shading << /Sh 5 0 R >>",
                  [Str ("/ShadingType 4 /ColorSpace /DeviceGray /BitsPerCoordinate 8 /BitsPerComponent 8"
                        & " /BitsPerFlag 2 /Decode [0 255 0 255 0 1]", Data (W))]), S, "byte boundaries");
      Check_Grey (S, 50, 50, 159, 2, "aligned vertices, first triangle");
      Check_Grey (S, 30, 80, 56, 2, "aligned vertices, first triangle low");
      Check_Grey (S, 80, 20, 114, 2, "aligned vertices, flag 1 triangle");
   end Unaligned_Records;

   --  Indexed vertex colours are looked up, then interpolated.
   procedure Indexed_Vertices is
      W : Bit_Writer;
   begin
      Put (W, 0, 8);
      Vertex (W, No_Flag, 10.0, 10.0, []);
      Put (W, 0, 8);
      Put (W, 0, 8);
      Vertex (W, No_Flag, 190.0, 30.0, []);
      Put (W, 1, 8);
      Put (W, 0, 8);
      Vertex (W, No_Flag, 80.0, 190.0, []);
      Put (W, 2, 8);
      Draw (Mesh_Page ("/ShadingType 4 /ColorSpace [/Indexed /DeviceRGB 2 <FF0000 00FF00 0000FF>]"
                       & " /BitsPerCoordinate 16 /BitsPerComponent 8 /BitsPerFlag 8 /Decode [0 200 0 200 0 255]",
                       Data (W)), S, "indexed");
      Check_Pixel (S, 30, 180, 219, 25, 11, 3, "Indexed colours interpolated after lookup");
      Check_Pixel (S, 100, 120, 73, 94, 88, 3, "Indexed interior");
   end Indexed_Vertices;

   --  Type 5 lattices: three rows of four vertices, the middle row shifted.
   procedure Lattice is
      W : Bit_Writer;
   begin
      for Row in 0 .. 2 loop
         for Column in 0 .. 3 loop
            Vertex (W, No_Flag, 10.0 + Long_Float (Column) * 60.0 + (if Row = 1 then 10.0 else 0.0),
                    10.0 + Long_Float (Row) * 90.0, [Long_Float ((Row * 4 + Column) mod 5) / 4.0]);
         end loop;
      end loop;
      Draw (Mesh_Page ("/ShadingType 5 /ColorSpace /DeviceGray /VerticesPerRow 4" & T_Mesh, Data (W)), S,
            "lattice");
      Check_Grey (S, 65, 143, 72, 3, "type 5 lower row");
      Check_Grey (S, 65, 28, 197, 3, "type 5 upper row");
      Check_Grey (S, 36, 120, 190, 3, "type 5 shifted vertex");
   end Lattice;

   --  A type 5 lattice with a t value through the Function.
   procedure Lattice_Function is
      W : Bit_Writer;
   begin
      for Row in 0 .. 1 loop
         for Column in 0 .. 2 loop
            Vertex (W, No_Flag, 10.0 + Long_Float (Column) * 90.0, 10.0 + Long_Float (Row) * 180.0,
                    [Long_Float (Column + Row) / 3.0]);
         end loop;
      end loop;
      Draw (Mesh_Page ("/ShadingType 5 /ColorSpace /DeviceRGB /VerticesPerRow 3" & T_Mesh
                       & " /Function << /FunctionType 2 /Domain [0 1] /C0 [0 1 0] /C1 [1 0 1] /N 2 >>",
                       Data (W)), S, "lattice with Function");
      Check_Pixel (S, 94, 166, 31, 223, 31, 3, "type 5 t through the Function");
      Check_Pixel (S, 181, 74, 184, 70, 184, 3, "type 5 t through the Function, second point");
   end Lattice_Function;

   --  Type 7: a tensor-product patch with its own interior points.
   procedure Tensor_Patch is
      W : Bit_Writer;
      type Pair is array (1 .. 2) of Long_Float;
      Points : constant array (1 .. 16) of Pair :=
        [[20.0, 20.0], [60.0, 80.0], [20.0, 130.0], [20.0, 180.0], [80.0, 150.0], [130.0, 190.0],
         [180.0, 180.0], [170.0, 130.0], [150.0, 80.0], [180.0, 20.0], [130.0, 40.0], [80.0, 30.0],
         [100.0, 60.0], [20.0, 100.0], [180.0, 100.0], [100.0, 140.0]];
   begin
      Put (W, 0, 8);
      for P of Points loop
         Vertex (W, No_Flag, P (1), P (2), []);
      end loop;
      for C of Real_List'[1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0] loop
         Put (W, Natural (C * 255.0), 8);
      end loop;
      Draw (Mesh_Page ("/ShadingType 7 /BitsPerFlag 8" & RGB_Mesh, Data (W)), S, "tensor");
      Check_Pixel (S, 123, 28, 6, 97, 159, 3, "type 7 upper part");
      Check_Pixel (S, 94, 143, 213, 118, 112, 3, "type 7 lower part");
      Check_Pixel (S, 36, 97, 127, 127, 4, 3, "type 7 left part");
   end Tensor_Patch;

   --  Type 1: a 2 x 2 sampled RGB function over the Domain mapped by Matrix.
   procedure Sampled_Function is
      Function_Based : constant Byte_Array :=
        File ("/Sh sh", 200, 200, "/Shading << /Sh << /ShadingType 1 /ColorSpace /DeviceRGB /Domain [0 1 0 1]"
              & " /Matrix [150 0 30 150 10 20] /Function 5 0 R >> >>",
              [Str ("/FunctionType 0 /Domain [0 1 0 1] /Range [0 1 0 1 0 1] /Size [2 2] /BitsPerSample 8",
                    Character'Val (0) & Character'Val (0) & Character'Val (0) & Character'Val (255)
                    & Character'Val (0) & Character'Val (0) & Character'Val (0) & Character'Val (255)
                    & Character'Val (0) & Character'Val (255) & Character'Val (255) & Character'Val (255))]);
   begin
      Draw (Function_Based, S, "function-based");
      Check_Pixel (S, 65, 120, 73, 102, 29, 3, "type 1 interior");
      Check_Pixel (S, 123, 143, 180, 62, 44, 3, "type 1 second point");
      Check_Pixel (S, 5, 194, 255, 255, 255, 0, "type 1 paints nothing outside its Domain");
   end Sampled_Function;

   --  Later triangles paint over earlier ones.
   procedure Painting_Order is
      W : Bit_Writer;
   begin
      Vertex (W, 0, 0.0, 0.0, [1.0, 0.0, 0.0]);
      Vertex (W, 0, 200.0, 0.0, [1.0, 0.0, 0.0]);
      Vertex (W, 0, 0.0, 200.0, [1.0, 0.0, 0.0]);
      Vertex (W, 0, 0.0, 0.0, [0.0, 0.0, 1.0]);
      Vertex (W, 0, 100.0, 0.0, [0.0, 0.0, 1.0]);
      Vertex (W, 0, 0.0, 100.0, [0.0, 0.0, 1.0]);
      Draw (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & RGB_Mesh, Data (W)), S, "order");
      Check_Pixel (S, 20, 180, 0, 0, 255, 0, "the later triangle on top");
      Check_Pixel (S, 60, 120, 255, 0, 0, 0, "the earlier triangle elsewhere");
   end Painting_Order;

   --  Antialiased mesh edges leave no seam on the shared diagonal at any grid.
   procedure Antialiased_Edges is
      W : Bit_Writer;
      type Grid_Case is record
         Samples          : R.Antialiasing;
         Right, Top, Both : Natural;   --  green and blue at (50, 100), (30, 20), (50, 20)
      end record;
      Cases : constant array (1 .. 4) of Grid_Case :=
        [(R.Aliased_1x1, 255, 0, 255), (R.Grid_2x2, 128, 128, 191), (R.Grid_4x4, 191, 64, 207),
         (R.Grid_8x8, 191, 64, 207)];
      Seam  : Boolean;
   begin
      Vertex (W, 0, 20.0, 20.0, [1.0, 0.0, 0.0]);
      Vertex (W, 0, 50.3, 20.0, [1.0, 0.0, 0.0]);
      Vertex (W, 0, 50.3, 179.7, [1.0, 0.0, 0.0]);
      Vertex (W, 0, 20.0, 20.0, [1.0, 0.0, 0.0]);
      Vertex (W, 0, 50.3, 179.7, [1.0, 0.0, 0.0]);
      Vertex (W, 0, 20.0, 179.7, [1.0, 0.0, 0.0]);
      for G of Cases loop
         Draw (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & RGB_Mesh, Data (W)), S, "mesh edges " & G.Samples'Image,
               Options => (R.Default_Options with delta Samples => G.Samples));
         Check_Pixel (S, 50, 100, 255, G.Right, G.Right, 1, "mesh right edge " & G.Samples'Image);
         Check_Pixel (S, 30, 20, 255, G.Top, G.Top, 1, "mesh top edge " & G.Samples'Image);
         Check_Pixel (S, 50, 20, 255, G.Both, G.Both, 1, "mesh corner " & G.Samples'Image);
         Check_Pixel (S, 51, 100, 255, 255, 255, 0, "outside the mesh " & G.Samples'Image);
         Seam := False;
         for Y in 21 .. 179 loop
            for X in 20 .. 49 loop
               if R.Pixel (S, X, Y) /= (255, 0, 0, 255) then
                  Seam := True;
               end if;
            end loop;
         end loop;
         Assert (not Seam, "no seam along the shared diagonal " & G.Samples'Image);
      end loop;
      --  A shading pattern blends the edge with its Background (0.25 red over blue).
      Draw (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8 /Background [0 0 1]" & RGB_Mesh, Data (W),
                       "/Pattern cs /P scn 0 0 200 200 re f",
                       "/Pattern << /P << /PatternType 2 /Shading 5 0 R >> >>"),
            S, "mesh edge over Background");
      Check_Pixel (S, 50, 100, 64, 0, 191, 1, "mesh edge over Background");
      Check_Pixel (S, 51, 100, 0, 0, 255, 0, "Background beyond the edge");
      Check_Pixel (S, 35, 100, 255, 0, 0, 0, "mesh inside");
   end Antialiased_Edges;

   --  Type 1: the Domain's parallelogram is antialiased the same way.
   procedure Antialiased_Domain is
      Red : constant String :=
        Character'Val (255) & Character'Val (0) & Character'Val (0) & Character'Val (255) & Character'Val (0)
        & Character'Val (0) & Character'Val (255) & Character'Val (0) & Character'Val (0) & Character'Val (255)
        & Character'Val (0) & Character'Val (0);
   begin
      Draw (File ("/Sh sh", 200, 200, "/Shading << /Sh << /ShadingType 1 /ColorSpace /DeviceRGB"
                  & " /Matrix [30.3 0 0 159.7 20 20] /Function 5 0 R >> >>",
                  [Str ("/FunctionType 0 /Domain [0 1 0 1] /Range [0 1 0 1 0 1] /Size [2 2] /BitsPerSample 8",
                        Red)]), S, "type 1 edges");
      Check_Pixel (S, 50, 100, 255, 191, 191, 1, "type 1 right edge");
      Check_Pixel (S, 30, 20, 255, 64, 64, 1, "type 1 top edge");
      Check_Pixel (S, 35, 100, 255, 0, 0, 0, "type 1 inside");
      Check_Pixel (S, 51, 100, 255, 255, 255, 0, "type 1 outside");
      Draw (File ("/Pattern cs /P scn 0 0 200 200 re f", 200, 200, "/Pattern << /P << /PatternType 2 /Shading"
                  & " << /ShadingType 1 /ColorSpace /DeviceRGB /Background [0 0 1] /Matrix [30.3 0 0 159.7 20 20]"
                  & " /Function 5 0 R >> >> >>",
                  [Str ("/FunctionType 0 /Domain [0 1 0 1] /Range [0 1 0 1 0 1] /Size [2 2] /BitsPerSample 8",
                        Red)]), S, "type 1 edges over Background");
      Check_Pixel (S, 50, 100, 64, 0, 191, 1, "type 1 edge over Background");
      Check_Pixel (S, 51, 100, 0, 0, 255, 0, "type 1 Background beyond the edge");
      Check_Pixel (S, 35, 100, 255, 0, 0, 0, "type 1 inside over Background");
   end Antialiased_Domain;

   --  Patch pieces subdivided to different depths leave no holes or light seams.
   procedure Subdivision_Seams is
      W : Bit_Writer;
      type Pair is array (1 .. 2) of Long_Float;
      type Pairs is array (Positive range <>) of Pair;
      Holes : Natural := 0;

      procedure Patch (Flag : Natural; Points : Pairs; Colours : Natural) is
      begin
         Put (W, Flag, 8);
         for P of Points loop
            Vertex (W, No_Flag, P (1), P (2), []);
         end loop;
         for K in 1 .. Colours loop
            Put (W, 0, 8);
         end loop;
      end Patch;
   begin
      Patch (0, [[20.3, 20.6], [10.0, 50.0], [30.0, 80.0], [20.2, 100.7], [50.0, 110.0], [70.0, 90.0],
                 [100.4, 100.1], [110.0, 70.0], [90.0, 40.0], [100.6, 20.3], [70.0, 30.0], [50.0, 10.0]], 12);
      Patch (2, [[130.0, 90.0], [150.0, 100.0], [180.0, 100.0], [190.5, 70.5], [170.0, 40.0], [190.0, 20.0],
                 [160.0, 10.0], [130.0, 25.0]], 6);
      Draw (Mesh_Page (Coons_Dict, Data (W)), S, "black patches");
      for Y in 2 .. 197 loop
         for X in 2 .. 197 loop
            if R.Pixel (S, X, Y).R /= 0 then
               declare
                  Black : Natural := 0;
               begin
                  for DY in -2 .. 2 loop
                     for DX in -2 .. 2 loop
                        if R.Pixel (S, X + DX, Y + DY).R = 0 then
                           Black := Black + 1;
                        end if;
                     end loop;
                  end loop;
                  if Black >= 20 then
                     Holes := Holes + 1;
                  end if;
               end;
            end if;
         end loop;
      end loop;
      Assert (Holes = 0, "patch cracks:" & Holes'Image);
   end Subdivision_Seams;

   --  Folded patches leave no pinholes or crack lines at any resolution and grid.
   procedure Folded_Patches is
      type Pair is array (1 .. 2) of Long_Float;
      type Net is array (0 .. 3, 0 .. 3) of Pair;   --  p (i, j): i along u, j along v
      type Setting is record
         Resolution : Long_Float;
         Samples    : R.Antialiasing;
      end record;
      Wide : constant String :=
        " /ColorSpace /DeviceRGB /BitsPerCoordinate 16 /BitsPerComponent 8"
        & " /Decode [-400 600 -400 600 0 1 0 1 0 1]";
      Settings : constant array (1 .. 7) of Setting :=
        [(72.0, R.Aliased_1x1), (72.0, R.Grid_2x2), (72.0, R.Grid_4x4), (72.0, R.Grid_8x8),
         (150.0, R.Grid_2x2), (150.0, R.Grid_8x8), (300.0, R.Grid_4x4)];
      type Index_Pair is array (1 .. 2) of Natural;
      Boundary_Order : constant array (1 .. 12) of Index_Pair :=
        [[0, 0], [0, 1], [0, 2], [0, 3], [1, 3], [2, 3], [3, 3], [3, 2], [3, 1], [3, 0], [2, 0], [1, 0]];
      Interior_Order : constant array (1 .. 4) of Index_Pair := [[1, 1], [1, 2], [2, 2], [2, 1]];
      type Mesh_Fold is record
         Points : Net;
         Tensor : Boolean;
      end record;

      procedure Point (W : in out Bit_Writer; P : Pair) is
      begin
         Put (W, Natural (Long_Float'Rounding ((P (1) + 400.0) / 1000.0 * 65_535.0)), 16);
         Put (W, Natural (Long_Float'Rounding ((P (2) + 400.0) / 1000.0 * 65_535.0)), 16);
      end Point;

      --  Flag 0, the twelve boundary points in stream order, with Tensor the
      --  four interior ones, then the corner colours (RGB, 0 or 1 each).
      function Patch_Data (P : Net; Tensor : Boolean; Colours : Real_List) return String is
         W : Bit_Writer;
      begin
         Put (W, 0, 8);
         for Index of Boundary_Order loop
            Point (W, P (Index (1), Index (2)));
         end loop;
         if Tensor then
            for Index of Interior_Order loop
               Point (W, P (Index (1), Index (2)));
            end loop;
         end if;
         for C of Colours loop
            Put (W, Natural (C * 255.0), 8);
         end loop;
         return Data (W);
      end Patch_Data;

      --  Non-black pixels mostly surrounded by black (pinholes, crack lines);
      --  Where names the first.
      function Cracks (S : R.Surface; Where : out Unbounded_String) return Natural is
         Count : Natural := 0;
      begin
         Where := Null_Unbounded_String;
         for Y in 2 .. R.Height (S) - 3 loop
            for X in 2 .. R.Width (S) - 3 loop
               if R.Pixel (S, X, Y) /= (0, 0, 0, 255) then
                  declare
                     Black : Natural := 0;
                  begin
                     for DY in -2 .. 2 loop
                        for DX in -2 .. 2 loop
                           if R.Pixel (S, X + DX, Y + DY).R = 0 then
                              Black := Black + 1;
                           end if;
                        end loop;
                     end loop;
                     if Black >= 20 then
                        if Count = 0 then
                           Where := To_Unbounded_String (X'Image & Y'Image & R.Pixel (S, X, Y).R'Image);
                        end if;
                        Count := Count + 1;
                     end if;
                  end;
               end if;
            end loop;
         end loop;
         return Count;
      end Cracks;

      --  A Coons patch whose left and right edges rise above the top edge and
      --  come back (a flap covered twice, outside the outline's nonzero region),
      --  its top edge curved more than its bottom one, and a tensor patch whose
      --  interior points pull the surface far beyond its boundary.
      Flap : constant Net :=
        [[[20.0, 20.0], [10.0, 60.0], [30.0, 300.0], [20.0, 160.0]],
         [[73.0, 20.0], [0.0, 0.0], [0.0, 0.0], [260.0, 185.0]],
         [[126.0, 20.0], [0.0, 0.0], [0.0, 0.0], [-60.0, 135.0]],
         [[180.0, 20.0], [190.0, 60.0], [170.0, 280.0], [180.0, 160.0]]];
      Pulled : constant Net :=
        [[[20.0, 20.0], [20.0, 70.0], [20.0, 130.0], [20.0, 180.0]],
         [[70.0, 20.0], [420.0, -150.0], [380.0, 330.0], [70.0, 180.0]],
         [[130.0, 20.0], [-250.0, 60.0], [500.0, 190.0], [130.0, 180.0]],
         [[180.0, 20.0], [180.0, 70.0], [180.0, 130.0], [180.0, 180.0]]];
      Black : constant Real_List (1 .. 12) := [others => 0.0];
      Folds : constant array (1 .. 2) of Mesh_Fold := [(Flap, False), (Pulled, True)];
      S     : R.Surface;
   begin
      for Folded of Folds loop
         for Run of Settings loop
            declare
               Label    : constant String :=
                 (if Folded.Tensor then "folded tensor" else "folded coons") & Run.Resolution'Image
                 & Run.Samples'Image;
               List     : DL.Display_List;
               Messages : Diagnostics.Diagnostic_List;
               Result   : Status;
            begin
               Build (File ("/Sh sh", 240, 240, "/Shading << /Sh 5 0 R >>",
                            [Str ("/ShadingType" & (if Folded.Tensor then " 7" else " 6") & " /BitsPerFlag 8"
                                  & Wide, Patch_Data (Folded.Points, Folded.Tensor, Black))]),
                      List, Messages, Result);
               Assert (Result = Success, Label & " build");
               R.Render (List, Run.Resolution, S, Messages, Result,
                         (R.Default_Options with delta Samples => Run.Samples));
               Assert (Result = Success, Label & " render");
               declare
                  Where : Unbounded_String;
                  Found : constant Natural := Cracks (S, Where);
               begin
                  Assert (Found = 0, Label & " cracks:" & Found'Image & " first at" & To_String (Where));
               end;
            end;
         end loop;
      end loop;
      --  Where a patch folds, the point with the larger v is painted over the
      --  others, and for equal v the one with the larger u (ISO 32000-2
      --  8.7.4.5.7). First a patch folded in v and sheared (its sheets meet at
      --  different u), red at v = 0 and blue at v = 1; then one folded in u, red
      --  at u = 0 and blue at u = 1. The expected parameter at a pixel centre is
      --  the largest root of the folding cubic (whose curve is the other
      --  coordinate's, solved by bisection), checked where it is stable within
      --  a pixel.
      declare
         type Control is array (0 .. 3) of Long_Float;
         Fold  : constant Control := [20.0, 260.0, -60.0, 180.0];
         Along : constant Control := [20.0, 370.0, 30.0, 380.0];   --  monotone, strongly curved
         Line  : constant Control := [20.0, 73.0 + 1.0 / 3.0, 126.0 + 2.0 / 3.0, 180.0];

         type Root_List is record
            Count : Natural := 0;
            T     : Real_List (1 .. 6) := [others => 0.0];
         end record;
         type Root_Table is array (Integer range <>) of Root_List;

         function Cubic (T : Long_Float) return Long_Float is
           ((1.0 - T) ** 3 * Fold (0) + 3.0 * T * (1.0 - T) ** 2 * Fold (1)
            + 3.0 * T ** 2 * (1.0 - T) * Fold (2) + T ** 3 * Fold (3));

         --  The parameters T in [0, 1] with Cubic (T) = Value, by bisection.
         function Roots (Value : Long_Float) return Root_List is
            Steps : constant := 2_000;
            List  : Root_List;
         begin
            for K in 0 .. Steps - 1 loop
               declare
                  Low  : Long_Float := Long_Float (K) / Long_Float (Steps);
                  High : Long_Float := Long_Float (K + 1) / Long_Float (Steps);
               begin
                  if (Cubic (Low) - Value) * (Cubic (High) - Value) <= 0.0 and then List.Count < 6 then
                     for Unused in 1 .. 40 loop
                        declare
                           Middle : constant Long_Float := (Low + High) / 2.0;
                        begin
                           if (Cubic (Low) - Value) * (Cubic (Middle) - Value) <= 0.0 then
                              High := Middle;
                           else
                              Low := Middle;
                           end if;
                        end;
                     end loop;
                     List.Count := List.Count + 1;
                     List.T (List.Count) := Low;
                  end if;
               end;
            end loop;
            return List;
         end Roots;

         --  Folded in v: x = Along (u) + 40 v, y = Fold (v); folded in u:
         --  x = Fold (u), y = Line (v). Pixel centres along the folding axis
         --  are Index + 0.5; the largest root whose other coordinate Other
         --  lies on the patch (Along and Line are monotone), or -1.0.
         procedure Check_Order (Points : Net; Folded_V : Boolean; Label : String) is
            Colours  : constant Real_List :=
              (if Folded_V then [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0]
               else [1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0]);
            Wrong    : Natural := 0;
            Checked  : Natural := 0;
         begin
            Draw (File ("/Sh sh", 440, 220, "/Shading << /Sh 5 0 R >>",
                        [Str ("/ShadingType 6 /BitsPerFlag 8" & Wide, Patch_Data (Points, False, Colours))]),
                  S, Label);
            declare
               Last  : constant Natural := (if Folded_V then R.Height (S) else R.Width (S));
               Table : Root_Table (-1 .. Last);

               function Expected (Index : Integer; Other : Long_Float) return Long_Float is
                  Best : Long_Float := -1.0;
               begin
                  for K in 1 .. Table (Index).Count loop
                     declare
                        T : constant Long_Float := Table (Index).T (K);
                     begin
                        if (if Folded_V then Other - 40.0 * T in Along (0) .. Along (3)
                            else Other in Line (0) .. Line (3))
                        then
                           Best := Long_Float'Max (Best, T);
                        end if;
                     end;
                  end loop;
                  return Best;
               end Expected;
            begin
               for Index in Table'Range loop
                  Table (Index) := Roots (if Folded_V then 220.0 - (Long_Float (Index) + 0.5)
                                          else Long_Float (Index) + 0.5);
               end loop;
               for Y in 0 .. R.Height (S) - 1 loop
                  for X in 0 .. R.Width (S) - 1 loop
                     declare
                        CX     : constant Long_Float := Long_Float (X) + 0.5;
                        CY     : constant Long_Float := 220.0 - (Long_Float (Y) + 0.5);
                        Axis   : constant Integer := (if Folded_V then Y else X);
                        Other  : constant Long_Float := (if Folded_V then CX else CY);
                        T      : constant Long_Float := Expected (Axis, Other);
                        Stable : Boolean := T >= 0.0;
                     begin
                        for Offset in -1 .. 1 loop
                           Stable := Stable and then abs (Expected (Axis + Offset, Other) - T) < 0.02
                             and then abs (Expected (Axis, Other + Long_Float (Offset)) - T) < 0.02;
                        end loop;
                        if Stable then
                           Checked := Checked + 1;
                           if abs (Integer (R.Pixel (S, X, Y).R) - Integer (Long_Float'Rounding (255.0 * (1.0 - T))))
                             > 6
                             or else abs (Integer (R.Pixel (S, X, Y).B) - Integer (Long_Float'Rounding (255.0 * T)))
                             > 6
                           then
                              Wrong := Wrong + 1;
                           end if;
                        end if;
                     end;
                  end loop;
               end loop;
            end;
            Assert (Checked > 5_000, Label & " pixels checked:" & Checked'Image);
            Assert (Wrong = 0, Label & " pixels not showing the largest parameter:" & Wrong'Image);
         end Check_Order;

         Folded_In_V : Net;
         Folded_In_U : Net;
      begin
         for I in 0 .. 3 loop
            for J in 0 .. 3 loop
               --  A Coons patch with these boundaries is exactly that surface.
               Folded_In_V (I, J) := [Along (I) + 40.0 * Long_Float (J) / 3.0, Fold (J)];
               Folded_In_U (I, J) := [Fold (I), Line (J)];
            end loop;
         end loop;
         Check_Order (Folded_In_V, True, "fold in v");
         Check_Order (Folded_In_U, False, "fold in u");
      end;
   end Folded_Patches;

   --  Malformed and damaged mesh data.
   procedure Malformed_Meshes is
      Good   : constant String := Gouraud;
      Cut    : constant String := Good (Good'First .. Good'Last - 3);   --  the last vertex incomplete
      Bad_First : Bit_Writer;
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Expect_Failure (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & RGB_Mesh, Cut), Invalid_Document,
                      Diagnostics.Pattern_Invalid, "truncated mesh, Strict");
      Build (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & RGB_Mesh, Cut), List, Messages, Result,
             Mode => DL.Best_Effort);
      Assert (Result = Incomplete_Rendering, "truncated mesh, Best_Effort: " & Result'Image);
      Assert (Messages.Contains (Diagnostics.Pattern_Invalid), "truncated mesh warning");
      R.Render (List, 72.0, S, Messages, Result);
      Check_Pixel (S, 120, 99, 30, 57, 197, 3, "complete triangles drawn");
      Check_Pixel (S, 120, 19, 255, 255, 255, 0, "the incomplete triangle is not drawn");
      Expect_Failure (Mesh_Page (Coons_Dict, Coons (1 .. 60)), Invalid_Document, Diagnostics.Pattern_Invalid,
                      "truncated patch");
      Vertex (Bad_First, 1, 0.0, 0.0, [0.0, 0.0, 0.0]);
      Expect_Failure (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & RGB_Mesh, Data (Bad_First)), Invalid_Document,
                      Diagnostics.Pattern_Invalid, "first edge flag not 0");
      Expect_Failure (Mesh_Page ("/ShadingType 6 /BitsPerFlag 8" & RGB_Mesh, Data (Bad_First)), Invalid_Document,
                      Diagnostics.Pattern_Invalid, "first patch flag not 0");
      Expect_Failure (Mesh_Page ("/ShadingType 4 /BitsPerFlag 3" & RGB_Mesh, Good), Invalid_Document,
                      Diagnostics.Pattern_Invalid, "BitsPerFlag 3");
      Expect_Failure (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8 /ColorSpace /DeviceRGB /BitsPerCoordinate 7"
                                 & " /BitsPerComponent 8 /Decode [0 200 0 200 0 1 0 1 0 1]", Good),
                      Invalid_Document, Diagnostics.Pattern_Invalid, "BitsPerCoordinate 7");
      Expect_Failure (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8 /ColorSpace /DeviceRGB /BitsPerCoordinate 16"
                                 & " /BitsPerComponent 8 /Decode [0 200 0 200 0 1]", Good),
                      Invalid_Document, Diagnostics.Pattern_Invalid, "short Decode");
      Expect_Failure (Mesh_Page ("/ShadingType 5 /VerticesPerRow 1" & RGB_Mesh, Good), Invalid_Document,
                      Diagnostics.Pattern_Invalid, "VerticesPerRow 1");
      Expect_Failure (Mesh_Page ("/ShadingType 4 /ColorSpace [/Indexed /DeviceRGB 0 <000000>] /BitsPerFlag 8"
                                 & T_Mesh & Red_Blue, Good), Invalid_Document, Diagnostics.Pattern_Invalid,
                      "Indexed with a Function");
      Expect_Failure (File ("/Sh sh", 1, 1, "/Shading << /Sh << /ShadingType 4 /ColorSpace /DeviceGray >> >>"),
                      Invalid_Document, Diagnostics.Pattern_Invalid, "mesh shading without stream");
      Expect_Failure (File ("/Sh sh", 1, 1, "/Shading << /Sh << /ShadingType 1 /ColorSpace /DeviceGray /Function "
                            & Linear & " >> >>"), Invalid_Document, Diagnostics.Function_Invalid,
                      "type 1 with a one-input function");
      Expect_Failure (File ("/Sh sh", 1, 1, "/Shading << /Sh << /ShadingType 1 /ColorSpace /DeviceGray"
                            & " /Matrix [0 0 0 0 0 0] /Function " & Linear & " >> >>"), Invalid_Document,
                      Diagnostics.Pattern_Invalid, "type 1 singular Matrix");
   end Malformed_Meshes;

   --  Tiles equal the whole render.
   procedure Mesh_Tiles is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Mesh_Page (Coons_Dict & " /Background [0.5 0.5 0.5]", Coons, "/Pattern cs /P scn 5 5 190 190 re f",
                        "/Pattern << /P << /PatternType 2 /Shading 5 0 R >> >>"), List, Messages, Result);
      declare
         Device : constant Geometry.Matrix := R.Page_Transform (List, 97.0);
         Whole  : R.Surface;
         Page   : R.Pixel_Rectangle;
         Y      : Natural := 0;
      begin
         R.Page_Region (List, 97.0, Page, Result);
         R.Render_Tile (List, Device, Page, Whole, Messages, Result);
         Assert (Result = Success, "whole mesh render " & Result'Image);
         while Y < Page.Height loop
            declare
               X : Natural := 0;
               H : constant Positive := Natural'Min (37, Page.Height - Y);
            begin
               while X < Page.Width loop
                  declare
                     W    : constant Positive := Natural'Min (41, Page.Width - X);
                     Tile : R.Surface;
                  begin
                     R.Render_Tile (List, Device, (X, Y, W, H), Tile, Messages, Result);
                     Assert (Result = Success, "mesh tile");
                     for TY in 0 .. H - 1 loop
                        for TX in 0 .. W - 1 loop
                           Assert (R.Pixel (Tile, TX, TY) = R.Pixel (Whole, X + TX, Y + TY),
                                   "mesh tile pixel" & Natural'(X + TX)'Image & Natural'(Y + TY)'Image);
                        end loop;
                     end loop;
                  end;
                  X := X + 41;
               end loop;
            end;
            Y := Y + 37;
         end loop;
      end;
   end Mesh_Tiles;

   --  Shading_Pieces bounds the triangles and patch pieces of a render.
   procedure Piece_Bounds is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      Tight    : constant Limits.Limit_Profile := (Limits.Default_Profile with delta Shading_Pieces => 2);
   begin
      Build (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & RGB_Mesh, Gouraud), List, Messages, Result,
             Profile => Tight);
      Assert (Result = Success, "pieces build");
      R.Render (List, 72.0, S, Messages, Result);
      Assert (Result = Resource_Limit_Exceeded and then Messages.Contains (Diagnostics.Limit_Exceeded),
              "three triangles over Shading_Pieces 2: " & Result'Image);
      Build (Mesh_Page (Coons_Dict, Coons), List, Messages, Result,
             Profile => (Limits.Default_Profile with delta Shading_Pieces => 50));
      R.Render (List, 72.0, S, Messages, Result);
      Assert (Result = Resource_Limit_Exceeded, "patch pieces over Shading_Pieces 50: " & Result'Image);
      Build (Mesh_Page (Coons_Dict, Coons), List, Messages, Result,
             Profile => (Limits.Default_Profile with delta Shading_Pieces => 50_000));
      R.Render (List, 72.0, S, Messages, Result);
      Assert (Result = Success, "patch pieces within Shading_Pieces 50 000: " & Result'Image);
      Assert (Limits.Validate ((Limits.Default_Profile with delta Shading_Pieces => 1_000_000_001))
              = Invalid_Argument, "Shading_Pieces above its maximum");
   end Piece_Bounds;
begin
   --  Expected values are MuPDF 1.23.10's at interior pixels where Poppler 24.02
   --  agrees within 4 (pdflib within 2 of both).
   Draw (Mesh_Page ("/ShadingType 4 /BitsPerFlag 8" & RGB_Mesh, Gouraud), S, "free-form");
   Check_Pixel (S, 130, 179, 69, 154, 31, 3, "type 4 first triangle");
   Check_Pixel (S, 120, 99, 30, 57, 197, 3, "type 4 flag 1 triangle");
   Check_Pixel (S, 170, 29, 173, 255, 54, 3, "type 4 flag 2 triangle");
   Check_Pixel (S, 60, 9, 255, 255, 255, 0, "type 4 outside the mesh");
   Free_Form_Function;
   --  Records that are not whole bytes: each vertex starts at a byte boundary (26 bits
   --  used of 32), as Poppler reads it; expected values are Poppler's (SPECIFICATION D29).
   Unaligned_Records;
   --  Indexed vertex colours are looked up, then interpolated (as pdf.js does; Poppler
   --  interpolates the index, SPECIFICATION D29).
   Indexed_Vertices;
   --  Type 5 lattices: three rows of four vertices, the middle row shifted.
   Lattice;
   Lattice_Function;
   --  Type 6 with shared edges; (123, 143) is where both references are 9 off the
   --  exact Coons surface, which pdflib follows (colour of the surface point solved
   --  numerically: 157 140 144).
   Draw (Mesh_Page (Coons_Dict, Coons), S, "coons");
   Check_Pixel (S, 36, 120, 74, 164, 29, 4, "type 6 first patch");
   Check_Pixel (S, 152, 74, 237, 98, 178, 3, "type 6 flag 2 patch");
   Check_Pixel (S, 152, 166, 54, 145, 234, 3, "type 6 flag 1 patch");
   Check_Pixel (S, 123, 143, 157, 140, 144, 2, "type 6 exact surface");
   --  Type 7: a tensor-product patch with its own interior points.
   Tensor_Patch;
   --  Type 1: a 2 x 2 sampled RGB function over the Domain mapped by Matrix.
   Sampled_Function;
   --  A mesh shading pattern fills the path, with Background where the mesh is not.
   Draw (Mesh_Page (Coons_Dict & " /Background [0.5 0.5 0.5]", Coons, "/Pattern cs /P scn 5 5 190 190 re f",
                    "/Pattern << /P << /PatternType 2 /Shading 5 0 R >> >>"), S, "mesh pattern");
   Check_Pixel (S, 36, 5, 128, 128, 128, 1, "mesh pattern Background");
   Check_Pixel (S, 152, 51, 221, 121, 180, 3, "mesh pattern interior");
   Check_Pixel (S, 2, 2, 255, 255, 255, 0, "outside the filled path");
   --  sh ignores Background and respects the clip and BBox.
   Draw (Mesh_Page (Coons_Dict & " /Background [0.5 0.5 0.5] /BBox [0 0 100 200]", Coons,
                    "0 0 140 200 re W n /Sh sh"), S, "mesh sh clip");
   Check_Pixel (S, 36, 5, 255, 255, 255, 0, "sh ignores Background");
   Check_Pixel (S, 36, 120, 74, 164, 29, 4, "inside clip and BBox");
   Check_Pixel (S, 123, 143, 255, 255, 255, 0, "outside the BBox");
   Check_Pixel (S, 152, 74, 255, 255, 255, 0, "outside the clip");
   --  Later triangles paint over earlier ones.
   Painting_Order;
   --  Antialiased mesh edges: a red rectangle of two triangles from x = 20 to 50.3
   --  and device y = 20.3 to 180. Pixel 50 holds the right edge at 0.3 of its
   --  width, row 20 the top edge at 0.3 of its height: the coverage is the share
   --  of the grid's samples left of (below) the edge; the shared diagonal leaves
   --  no seam at any grid.
   Antialiased_Edges;
   --  Type 1: the Domain's parallelogram is antialiased the same way.
   Antialiased_Domain;
   --  Adjacent patch pieces subdivided to different depths leave no holes or
   --  light seams: every pixel mostly surrounded by black is black.
   Subdivision_Seams;
   --  Folded patches (SPECIFICATION D29): each patch is drawn as a uniform grid
   --  whose cells share their grid points, so a fold leaves no pinholes or crack
   --  lines, at any resolution and sample grid. Coordinates are decoded over
   --  [-400 600] so control points can lie far outside the page.
   Folded_Patches;
   --  Malformed and damaged data.
   Malformed_Meshes;
   --  Tiles equal the whole render (the patch grids do not depend on the tile).
   Mesh_Tiles;
   --  Shading_Pieces bounds the triangles and patch pieces of a render.
   Piece_Bounds;
end Mesh_Shadings;
