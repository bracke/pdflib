separate (Pdflib.Testing.Test_Navigation)
procedure Fixed_Appearances (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);

   --  A 100 x 100 page with one annotation of flags F and Rect, whose
   --  appearance is a red 10 x 10 square mapped onto Rect.
   function Page (F : String; Rect : String; Rotate : String := "") return Byte_Array is
     (File ([1 => O ("<< /Type /Catalog /Pages 2 0 R >>"),
             2 => O ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
             3 => O ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100]" & Rotate & " /Annots [4 0 R] >>"),
             4 => O ("<< /Type /Annot /Subtype /Square /Rect [" & Rect & "] /F " & F & " /AP << /N 5 0 R >> >>"),
             5 => S (Red_Square, "1 0 0 rg 0 0 10 10 re f")]));

   procedure Render_At (Data : Byte_Array; DPI : Long_Float; Target : in out R.Surface; Label : String) is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Data, List, Messages, Result);
      Assert (Result = Success, Label & " build: " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
      R.Render (List, DPI, Target, Messages, Result);
      Assert (Result = Success, Label & " render: " & Result'Image);
   end Render_At;

   --  Red pixels of a surface inside the pixel box [X0, X1) x [Y0, Y1), and outside it.
   procedure Expect_Red_Box (Target : R.Surface; X0, Y0, X1, Y1 : Natural; Label : String) is
      Inside, Outside : Natural := 0;
   begin
      for Y in 0 .. R.Height (Target) - 1 loop
         for X in 0 .. R.Width (Target) - 1 loop
            if Colour_At (Target, X, Y) = 'r' then
               if X in X0 .. X1 - 1 and then Y in Y0 .. Y1 - 1 then
                  Inside := Inside + 1;
               else
                  Outside := Outside + 1;
               end if;
            end if;
         end loop;
      end loop;
      Assert (Inside = (X1 - X0) * (Y1 - Y0) and then Outside = 0,
              Label & ": red inside" & Inside'Image & " of" & Natural'Image ((X1 - X0) * (Y1 - Y0))
              & ", outside" & Outside'Image);
   end Expect_Red_Box;

   Surface   : R.Surface;
   No_Zoom   : constant Byte_Array := Page ("12", "10 60 30 80");
   Zoomed    : constant Byte_Array := Page ("4", "10 60 30 80");
begin
   --  At 72 dpi (magnification 1) NoZoom changes nothing: Rect is 20 x 20 px with its corner at (10, 20).
   Render_At (No_Zoom, 72.0, Surface, "NoZoom 72 dpi");
   Expect_Red_Box (Surface, 10, 20, 30, 40, "NoZoom at 72 dpi");
   --  At 144 dpi the ordinary appearance doubles; NoZoom keeps 20 x 20 px about the corner (20, 40).
   Render_At (Zoomed, 144.0, Surface, "zoomed 144 dpi");
   Expect_Red_Box (Surface, 20, 40, 60, 80, "ordinary at 144 dpi");
   Render_At (No_Zoom, 144.0, Surface, "NoZoom 144 dpi");
   Expect_Red_Box (Surface, 20, 40, 40, 60, "NoZoom at 144 dpi");
   --  At 36 dpi it stays 20 x 20 px too, growing from the corner (5, 10).
   Render_At (No_Zoom, 36.0, Surface, "NoZoom 36 dpi");
   Expect_Red_Box (Surface, 5, 10, 25, 30, "NoZoom at 36 dpi");
   --  Tiles equal the whole page with a NoZoom appearance across tile edges.
   declare
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      Whole    : R.Surface;
      Device   : Geometry.Matrix;
   begin
      Build (No_Zoom, List, Messages, Result);
      R.Render (List, 144.0, Whole, Messages, Result);
      Device := R.Page_Transform (List, 144.0);
      for TY in 0 .. 3 loop
         for TX in 0 .. 3 loop
            declare
               Tile : R.Surface;
            begin
               R.Render_Tile (List, Device, (X => 50 * TX + 7 * (TX mod 2), Y => 50 * TY, Width => 50,
                                             Height => 50), Tile, Messages, Result);
               Assert (Result = Success, "tile render " & Result'Image);
               for Y in 0 .. 49 loop
                  for X in 0 .. 49 loop
                     declare
                        GX : constant Natural := 50 * TX + 7 * (TX mod 2) + X;
                        GY : constant Natural := 50 * TY + Y;
                     begin
                        if GX < R.Width (Whole) and then GY < R.Height (Whole) then
                           Assert (R."=" (R.Pixel (Tile, X, Y), R.Pixel (Whole, GX, GY)), "NoZoom tile differs at"
                                   & GX'Image & GY'Image);
                        end if;
                     end;
                  end loop;
               end loop;
            end;
         end loop;
      end loop;
   end;
   --  NoRotate on a page rotated 90 degrees: user Rect [10 10 30 20] has its corner (10, 20) at canonical
   --  (20, 90); the appearance stays 20 wide and 10 high, hanging from there (pixels x 20 .. 40, y 10 .. 20).
   Render_At (Page ("4", "10 10 30 20", " /Rotate 90"), 72.0, Surface, "rotated");
   Expect_Red_Box (Surface, 10, 10, 20, 30, "rotated with the page");
   Render_At (Page ("20", "10 10 30 20", " /Rotate 90"), 72.0, Surface, "NoRotate");
   Expect_Red_Box (Surface, 20, 10, 40, 20, "NoRotate on a rotated page");
   --  NoRotate without a rotation changes nothing.
   Render_At (Page ("20", "10 60 30 80"), 72.0, Surface, "NoRotate unrotated");
   Expect_Red_Box (Surface, 10, 20, 30, 40, "NoRotate on an unrotated page");
   --  Both, at 144 dpi: upright and 20 x 10 px from the corner's pixel (40, 20).
   Render_At (Page ("28", "10 10 30 20", " /Rotate 90"), 144.0, Surface, "NoZoom NoRotate");
   Expect_Red_Box (Surface, 40, 20, 60, 30, "NoZoom and NoRotate at 144 dpi");
   --  Rotate 180: the corner (10, 20) is at canonical (90, 80); upright, the appearance runs off the page's
   --  right edge, so pixels x 90 .. 100, y 20 .. 30 remain.
   Render_At (Page ("20", "10 10 30 20", " /Rotate 180"), 72.0, Surface, "NoRotate 180");
   Expect_Red_Box (Surface, 90, 20, 100, 30, "NoRotate at 180");
   --  Rotate 270: canonical (100 - y, x), so the corner is at (80, 10); pixels x 80 .. 100, y 90 .. 100.
   Render_At (Page ("20", "10 10 30 20", " /Rotate 270"), 72.0, Surface, "NoRotate 270");
   Expect_Red_Box (Surface, 80, 90, 100, 100, "NoRotate at 270");
   --  A note without an appearance stream, as Acrobat writes them (NoZoom and NoRotate): its drawn icon
   --  stays inside the 20 x 20 px box at the corner at 144 dpi.
   declare
      Note : constant Byte_Array :=
        File ([1 => O ("<< /Type /Catalog /Pages 2 0 R >>"),
               2 => O ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
               3 => O ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Annots [4 0 R] >>"),
               4 => O ("<< /Type /Annot /Subtype /Text /Rect [10 60 30 80] /F 28 /C [1 1 0] /Contents (n) >>")]);
      Inside, Outside : Natural := 0;
   begin
      Render_At (Note, 144.0, Surface, "note");
      for Y in 0 .. R.Height (Surface) - 1 loop
         for X in 0 .. R.Width (Surface) - 1 loop
            if Colour_At (Surface, X, Y) /= 'w' then
               if X in 20 .. 39 and then Y in 40 .. 59 then
                  Inside := Inside + 1;
               else
                  Outside := Outside + 1;
               end if;
            end if;
         end loop;
      end loop;
      Assert (Inside > 100 and then Outside = 0,
              "note icon at 144 dpi: inside" & Inside'Image & ", outside" & Outside'Image);
   end;
end Fixed_Appearances;
