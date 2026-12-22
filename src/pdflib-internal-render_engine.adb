with Ada.Containers.Vectors;
with Ada.Unchecked_Deallocation;
with Interfaces;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Internal.Images;
with Pdflib.Internal.Paths;

package body Pdflib.Internal.Render_Engine is

   use Interfaces;
   use type Pdflib.Display_Commands.Command_Kind;
   use type Pdflib.Display_Commands.Colour_Space_Kind;
   use type Pdflib.Display_Commands.Line_Join;

   package DC renames Pdflib.Display_Commands;

   procedure Free_Floats is new Ada.Unchecked_Deallocation (Float_Array, Float_Access);

   procedure Free (Item : in out Float_Access) is
   begin
      Free_Floats (Item);
   end Free;

   package Mask_Stacks is new Ada.Containers.Vectors (Positive, Scan.Mask_Access, Scan."=");

   --  Device-space flattening tolerance in pixels (§12.1).
   Tolerance : constant := 0.125;

   function Finite (M : Geometry.Matrix) return Boolean is
     (Geometry.Is_Finite (M.A) and then Geometry.Is_Finite (M.B) and then Geometry.Is_Finite (M.C)
      and then Geometry.Is_Finite (M.D) and then Geometry.Is_Finite (M.E) and then Geometry.Is_Finite (M.F));

   procedure Execute
     (Data       : Display_Data.Snapshot;
      Device     : Geometry.Matrix;
      Area       : Scan.Region;
      Grid       : Scan.Grid_Size;
      Background : Colour;
      Pixels     : in out Float_Array;
      Op         : in out Budgets.Operation;
      Result     : out Status)
   is
      Cells       : constant Natural := Area.Width * Area.Height;
      Mask_Bytes  : constant Byte_Count := Byte_Count (Cells) * 8;
      Samples     : constant Float := Float (Grid * Grid);
      Clips       : Mask_Stacks.Vector;
      Scratch     : Scan.Mask_Access;
      Touched     : Scan.Pixel_Box;
      Budget      : Natural := Natural (Op.Profile.Path_Segments);
      Depth       : constant Natural := Natural (Op.Profile.Curve_Subdivision_Depth);
      Reserved    : Byte_Count := 0;
      Approximate : Boolean := False;

      procedure Clean is
      begin
         Scan.Free (Scratch);
         for M of Clips loop
            declare
               Item : Scan.Mask_Access := M;
            begin
               Scan.Free (Item);
            end;
         end loop;
         Clips.Clear;
         if Reserved > 0 then
            Op.Release_Work (Reserved);
            Reserved := 0;
         end if;
      end Clean;

      procedure New_Mask (Item : out Scan.Mask_Access) is
      begin
         Item := null;
         Op.Reserve_Work (Mask_Bytes, Result);
         if Result = Success then
            Reserved := Reserved + Mask_Bytes;
            Item := new Scan.Mask_Array'(0 .. Cells - 1 => 0);
         end if;
      end New_Mask;

      procedure Drop_Mask is
         Item : Scan.Mask_Access := Clips.Last_Element;
      begin
         Clips.Delete_Last;
         Scan.Free (Item);
         Op.Release_Work (Mask_Bytes);
         Reserved := Reserved - Mask_Bytes;
      end Drop_Mask;

      function Cull_Box (Margin : Long_Float) return Paths.Box is
        ((X0 => Long_Float (Area.X0) - Margin, Y0 => Long_Float (Area.Y0) - Margin,
          X1 => Long_Float (Area.X0) + Long_Float (Area.Width) + Margin,
          Y1 => Long_Float (Area.Y0) + Long_Float (Area.Height) + Margin));

      function To_Rgb (C : DC.Colour; Alpha : Long_Float) return Colour is
         R, G, B : Long_Float;
         A       : constant Float := Float (Alpha);
      begin
         case C.Space is
            when DC.Device_Gray =>
               R := C.Components (1);
               G := R;
               B := R;
            when DC.Device_RGB =>
               R := C.Components (1);
               G := C.Components (2);
               B := C.Components (3);
            when DC.Device_CMYK =>
               R := (1.0 - C.Components (1)) * (1.0 - C.Components (4));
               G := (1.0 - C.Components (2)) * (1.0 - C.Components (4));
               B := (1.0 - C.Components (3)) * (1.0 - C.Components (4));
               Approximate := True;
         end case;
         return (Float (R) * A, Float (G) * A, Float (B) * A, A);
      end To_Rgb;

      --  Composites Paint (premultiplied, alpha included) over the pixels
      --  covered by Scratch within Touched and the current clip.
      procedure Paint (Source : Colour) is
         Clip : constant Scan.Mask_Access := Clips.Last_Element;
      begin
         if Touched.Empty or else Source.A <= 0.0 then
            return;
         end if;
         for Y in Touched.Y0 .. Touched.Y1 loop
            for X in Touched.X0 .. Touched.X1 loop
               declare
                  Index : constant Natural := Y * Area.Width + X;
                  Bits  : constant Unsigned_64 := Scratch (Index) and Clip (Index);
               begin
                  if Bits /= 0 then
                     declare
                        Coverage : constant Float := Float (Scan.Population (Bits)) / Samples;
                        Keep     : constant Float := 1.0 - Source.A * Coverage;
                        Base     : constant Natural := Index * 4;
                     begin
                        Pixels (Base) := Source.R * Coverage + Pixels (Base) * Keep;
                        Pixels (Base + 1) := Source.G * Coverage + Pixels (Base + 1) * Keep;
                        Pixels (Base + 2) := Source.B * Coverage + Pixels (Base + 2) * Keep;
                        Pixels (Base + 3) := Source.A * Coverage + Pixels (Base + 3) * Keep;
                     end;
                  end if;
               end;
            end loop;
         end loop;
      end Paint;

      function Dash_List (Item : DC.Command) return Paths.Length_List is
         Result_List : Paths.Length_List (1 .. Item.Stroke.Dash.Count);
      begin
         for K in Result_List'Range loop
            Result_List (K) := Data.Dashes (Item.Stroke.Dash.First + K - 1);
         end loop;
         return Result_List;
      end Dash_List;

      --  Scan converts the command's path as filled (Stroking = False) or
      --  stroked into Scratch.
      procedure Coverage (Item : DC.Command; Stroking : Boolean; Rule : DC.Fill_Rule) is
         M       : constant Geometry.Matrix := Geometry.Multiply (Item.Transform, Device);
         Lines   : Paths.Polygon_Set;
         Shapes  : Paths.Polygon_Set;
         Margin  : Long_Float := 1.0;
      begin
         if not Finite (M) then
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         if Stroking then
            if Item.Stroke.Width > 0.0 then
               Margin := 2.0 + Item.Stroke.Width * 0.5 * Paths.Maximum_Scale (M)
                 * Long_Float'Max (1.5, (if Item.Stroke.Join = DC.Miter_Join then Item.Stroke.Miter_Limit else 1.5));
            else
               Margin := 2.0;
            end if;
         end if;
         Paths.Flatten
           (Data, Item.Path, M, Tolerance, Depth,
            Cull      => not Stroking or else Item.Stroke.Dash.Count = 0,
            Bounds    => Cull_Box (Margin),
            Output    => Lines,
            Budget    => Budget,
            Result    => Result);
         if Result /= Success then
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         if Stroking then
            Paths.Stroke (Lines, Item.Stroke, Dash_List (Item), M, Tolerance, Shapes, Budget, Result);
            if Result /= Success then
               Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
               return;
            end if;
         else
            Paths.Transform (Lines, M);
            Shapes := Lines;
         end if;
         Scan.Fill (Shapes, (if Stroking then DC.Nonzero else Rule), Area, Grid, Scratch.all, Touched, Op, Result);
      end Coverage;

      --  Paints an image over the unit square of the command's user space.
      --  Coverage of the square uses the ordinary sample grid; the colour of
      --  a pixel is the image sampled at the pixel center (nearest sample,
      --  or bilinear when /Interpolate is true), so tiles match whole renders.
      procedure Draw_Image (Item : DC.Command) is
         M     : constant Geometry.Matrix := Geometry.Multiply (Item.Transform, Device);
         Inv   : Geometry.Matrix;
         Valid : Boolean;
         Image : constant Images.Image_Access := Data.Images (Item.Image);
         Clip  : constant Scan.Mask_Access := Clips.Last_Element;
         Fill  : constant Colour := To_Rgb (Item.Fill_Colour, 1.0);
         Square : Paths.Polygon_Set;

         --  Sample of a plane with Channels bytes per pixel at (U, V).
         function Sample
           (Plane : Byte_Array_Access; W, H, Channels, Channel : Positive; U, V : Long_Float; Smooth : Boolean)
            return Float
         is
            SX : constant Long_Float := Long_Float'Max (0.0, Long_Float'Min (1.0, U)) * Long_Float (W);
            SY : constant Long_Float := (1.0 - Long_Float'Max (0.0, Long_Float'Min (1.0, V))) * Long_Float (H);

            function At_Pixel (X, Y : Integer) return Float is
               CX : constant Natural := Natural (Integer'Max (0, Integer'Min (W - 1, X)));
               CY : constant Natural := Natural (Integer'Max (0, Integer'Min (H - 1, Y)));
            begin
               return Float (Plane (Plane'First + (CY * W + CX) * Channels + Channel - 1)) / 255.0;
            end At_Pixel;
         begin
            if not Smooth then
               return At_Pixel (Integer (Long_Float'Floor (SX)), Integer (Long_Float'Floor (SY)));
            end if;
            declare
               FX : constant Long_Float := SX - 0.5;
               FY : constant Long_Float := SY - 0.5;
               X0 : constant Integer := Integer (Long_Float'Floor (FX));
               Y0 : constant Integer := Integer (Long_Float'Floor (FY));
               TX : constant Float := Float (FX - Long_Float (X0));
               TY : constant Float := Float (FY - Long_Float (Y0));
               Top    : constant Float := At_Pixel (X0, Y0) * (1.0 - TX) + At_Pixel (X0 + 1, Y0) * TX;
               Bottom : constant Float := At_Pixel (X0, Y0 + 1) * (1.0 - TX) + At_Pixel (X0 + 1, Y0 + 1) * TX;
            begin
               return Top * (1.0 - TY) + Bottom * TY;
            end;
         end Sample;
      begin
         if not Finite (M) then
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         Geometry.Invert (M, Inv, Valid);
         if not Valid then
            return;   --  a singular image matrix paints nothing
         end if;
         Square.Contours.Append (Paths.Contour'(First => 1, Count => 4, Closed => True));
         Square.Points.Append (Geometry.Apply (M, (0.0, 0.0)));
         Square.Points.Append (Geometry.Apply (M, (1.0, 0.0)));
         Square.Points.Append (Geometry.Apply (M, (1.0, 1.0)));
         Square.Points.Append (Geometry.Apply (M, (0.0, 1.0)));
         Scan.Fill (Square, DC.Nonzero, Area, Grid, Scratch.all, Touched, Op, Result);
         if Result /= Success or else Touched.Empty then
            return;
         end if;
         for Y in Touched.Y0 .. Touched.Y1 loop
            Op.Charge (Byte_Count (Touched.X1 - Touched.X0 + 1), Result);
            if Result /= Success then
               return;
            end if;
            for X in Touched.X0 .. Touched.X1 loop
               declare
                  Index : constant Natural := Y * Area.Width + X;
                  Bits  : constant Unsigned_64 := Scratch (Index) and Clip (Index);
               begin
                  if Bits /= 0 then
                     declare
                        Center : constant Geometry.Point :=
                          Geometry.Apply (Inv, (Long_Float (Area.X0 + X) + 0.5, Long_Float (Area.Y0 + Y) + 0.5));
                        U      : constant Long_Float := Center.X;
                        V      : constant Long_Float := Center.Y;
                        Smooth : constant Boolean := Image.Interpolate;
                        R, G, B : Float;
                        A      : Float := Float (Item.Fill_Alpha);
                     begin
                        if Image.Stencil then
                           R := Fill.R;
                           G := Fill.G;
                           B := Fill.B;
                           A := A * Sample (Image.Alpha, Image.Width, Image.Height, 1, 1, U, V, Smooth);
                        else
                           R := Sample (Image.Colour, Image.Width, Image.Height, 3, 1, U, V, Smooth);
                           G := Sample (Image.Colour, Image.Width, Image.Height, 3, 2, U, V, Smooth);
                           B := Sample (Image.Colour, Image.Width, Image.Height, 3, 3, U, V, Smooth);
                           if Image.Alpha /= null then
                              A := A * Sample (Image.Alpha, Image.Width, Image.Height, 1, 1, U, V, Smooth);
                           end if;
                        end if;
                        if Image.Mask /= null then
                           A := A * Sample (Image.Mask, Image.Mask_Width, Image.Mask_Height, 1, 1, U, V,
                                            Image.Mask_Interpolate);
                        end if;
                        if A > 0.0 then
                           declare
                              Coverage : constant Float := Float (Scan.Population (Bits)) / Samples;
                              Weight   : constant Float := A * Coverage;
                              Keep     : constant Float := 1.0 - Weight;
                              Base     : constant Natural := Index * 4;
                           begin
                              Pixels (Base) := R * Weight + Pixels (Base) * Keep;
                              Pixels (Base + 1) := G * Weight + Pixels (Base + 1) * Keep;
                              Pixels (Base + 2) := B * Weight + Pixels (Base + 2) * Keep;
                              Pixels (Base + 3) := Weight + Pixels (Base + 3) * Keep;
                           end;
                        end if;
                     end;
                  end if;
               end;
            end loop;
         end loop;
      end Draw_Image;

      procedure Push_Clip (Item : DC.Command) is
         Fresh : Scan.Mask_Access;
         Top   : constant Scan.Mask_Access := Clips.Last_Element;
      begin
         Coverage (Item, False, Item.Rule);
         if Result /= Success then
            return;
         end if;
         New_Mask (Fresh);
         if Result /= Success then
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         if not Touched.Empty then
            for Y in Touched.Y0 .. Touched.Y1 loop
               for X in Touched.X0 .. Touched.X1 loop
                  Fresh (Y * Area.Width + X) := Scratch (Y * Area.Width + X) and Top (Y * Area.Width + X);
               end loop;
            end loop;
         end if;
         Clips.Append (Fresh);
      end Push_Clip;

   begin
      Result := Success;
      for K in 0 .. Cells - 1 loop
         Pixels (4 * K) := Background.R;
         Pixels (4 * K + 1) := Background.G;
         Pixels (4 * K + 2) := Background.B;
         Pixels (4 * K + 3) := Background.A;
      end loop;
      if not Finite (Device) then
         Result := Invalid_Argument;
         return;
      end if;
      New_Mask (Scratch);
      if Result /= Success then
         Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         Clean;
         return;
      end if;
      --  Initial clip: the canonical page rectangle.
      declare
         Page  : Paths.Polygon_Set;
         First : Scan.Mask_Access;
      begin
         Page.Contours.Append (Paths.Contour'(First => 1, Count => 4, Closed => True));
         Page.Points.Append (Geometry.Apply (Device, (0.0, 0.0)));
         Page.Points.Append (Geometry.Apply (Device, (Data.Page_Width, 0.0)));
         Page.Points.Append (Geometry.Apply (Device, (Data.Page_Width, Data.Page_Height)));
         Page.Points.Append (Geometry.Apply (Device, (0.0, Data.Page_Height)));
         New_Mask (First);
         if Result /= Success then
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            Clean;
            return;
         end if;
         Clips.Append (First);
         declare
            Box : Scan.Pixel_Box;
         begin
            Scan.Fill (Page, DC.Nonzero, Area, Grid, First.all, Box, Op, Result);
         end;
         if Result /= Success then
            Clean;
            return;
         end if;
      end;
      for Item of Data.Commands loop
         Op.Charge (16, Result);
         exit when Result /= Success;
         case Item.Kind is
            when DC.Fill_Path =>
               Coverage (Item, False, Item.Rule);
               if Result = Success then
                  Paint (To_Rgb (Item.Fill_Colour, Item.Fill_Alpha));
               end if;
            when DC.Stroke_Path =>
               Coverage (Item, True, DC.Nonzero);
               if Result = Success then
                  Paint (To_Rgb (Item.Stroke_Colour, Item.Stroke_Alpha));
               end if;
            when DC.Fill_And_Stroke_Path =>
               Coverage (Item, False, Item.Rule);
               if Result = Success then
                  Paint (To_Rgb (Item.Fill_Colour, Item.Fill_Alpha));
                  Coverage (Item, True, DC.Nonzero);
               end if;
               if Result = Success then
                  Paint (To_Rgb (Item.Stroke_Colour, Item.Stroke_Alpha));
               end if;
            when DC.Push_Clip =>
               Push_Clip (Item);
            when DC.Pop_Clip =>
               for N in 1 .. Item.Count loop
                  exit when Natural (Clips.Length) <= 1;   --  the page clip stays
                  Drop_Mask;
               end loop;
            when DC.Draw_Image =>
               Draw_Image (Item);
            when DC.Begin_Form | DC.End_Form | DC.Text_Run | DC.Begin_Marked_Content | DC.End_Marked_Content
               | DC.Marked_Point =>
               null;   --  structure only; text runs are not drawable before phase 8
         end case;
         exit when Result /= Success;
      end loop;
      if Approximate then
         Op.Messages.Flag (Diagnostics.Approximate_Colour);
      end if;
      Clean;
   end Execute;

end Pdflib.Internal.Render_Engine;
