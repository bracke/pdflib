separate (Pdflib.Internal.Render_Engine.Execute)
procedure Draw_Image (Item : DC.Command; Override : Boolean; Override_Colour : RGB) is
   M     : constant Geometry.Matrix := Geometry.Multiply (Item.Transform, Current);
   Inv   : Geometry.Matrix;
   Valid : Boolean;
   Image : constant Images.Image_Access := Image_Cache.Get (Data.Images (Item.Image));
   Fill  : constant RGB := (if Override then Override_Colour else Paint_Rgb (Item.Fill_Colour));
   Mask  : Float_Access;
   View  : constant CP.Plate_View := Sampled_View;
   --  On the plates, an image whose components mark plates paints its tint plane (SPECIFICATION D33).
   Tinted : constant Boolean := View.First > 0 and then not Image.Stencil and then Image.Tints /= null;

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

   --  The tints of the image at (U, V) as the plates of View.
   function Tint_Values (U, V : Long_Float; Smooth : Boolean) return RGB is
      Values : Colour_Spaces.Value_Array := [others => 0.0];
   begin
      for K in 1 .. Image.Tint_Count loop
         Values (K) := Long_Float (Sample (Image.Tints, Image.Width, Image.Height, Image.Tint_Count, K, U, V, Smooth));
      end loop;
      return View_Rgb (CP.Plate_Colour (View, Values, Image.Tint_Count), View);
   end Tint_Values;

   --  Keeps the samples of Scratch (the image's unit square) at which the
   --  stencil marks: its value there, interpolated with /Interpolate, is at
   --  least one half.
   procedure Stencil_Coverage is
      Box : constant Scan.Pixel_Box := Touched;
   begin
      for Y in Box.Y0 .. Box.Y1 loop
         Op.Charge (Byte_Count (Box.X1 - Box.X0 + 1) * Byte_Count (Grid * Grid), Result);
         if Result /= Success then
            return;
         end if;
         for X in Box.X0 .. Box.X1 loop
            declare
               Index : constant Natural := Y * Area.Width + X;
               Bits  : Unsigned_64 := Scratch (Index);
            begin
               for B in 0 .. Grid * Grid - 1 loop
                  if (Bits and Shift_Left (1, B)) /= 0 then
                     declare
                        At_Sample : constant Geometry.Point :=
                          Geometry.Apply (Inv, (Long_Float (Area.X0 + X) + (Long_Float (B mod Grid) + 0.5)
                                                / Long_Float (Grid),
                                                Long_Float (Area.Y0 + Y) + (Long_Float (B / Grid) + 0.5)
                                                / Long_Float (Grid)));
                     begin
                        if Sample (Image.Alpha, Image.Width, Image.Height, 1, 1, At_Sample.X, At_Sample.Y,
                                   Image.Interpolate) < 0.5
                        then
                           Bits := Bits and not Shift_Left (1, B);
                        end if;
                     end;
                  end if;
               end loop;
               Scratch (Index) := Bits;
            end;
         end loop;
      end loop;
   end Stencil_Coverage;

   --  The colour C and alpha A of the image at (U, V).
   procedure Sample_Pixel (U, V : Long_Float; C : out RGB; A : out Float) is
      Smooth : constant Boolean := Image.Interpolate;
   begin
      A := 1.0;
      if Image.Stencil then
         C := Fill;
         A := Sample (Image.Alpha, Image.Width, Image.Height, 1, 1, U, V, Smooth);
      else
         if Tinted then
            C := Tint_Values (U, V, Smooth);
         else
            C := Sample_Rgb ((Sample (Image.Colour, Image.Width, Image.Height, 3, 1, U, V, Smooth),
                              Sample (Image.Colour, Image.Width, Image.Height, 3, 2, U, V, Smooth),
                              Sample (Image.Colour, Image.Width, Image.Height, 3, 3, U, V, Smooth)));
         end if;
         if Image.Alpha /= null then
            A := Sample (Image.Alpha, Image.Width, Image.Height, 1, 1, U, V, Smooth);
         end if;
      end if;
      if Image.Mask /= null then
         A := A * Sample (Image.Mask, Image.Mask_Width, Image.Mask_Height, 1, 1, U, V, Image.Mask_Interpolate);
      end if;
   end Sample_Pixel;
   --  Composites the image's samples over the pixels of Scratch and the clip.
   procedure Composite_Samples is
      Clip : constant Scan.Mask_Access := Clips.Last_Element;
   begin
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
                     C      : RGB;
                     A      : Float;
                     Shape, Opacity : Float;
                  begin
                     Sample_Pixel (Center.X, Center.Y, C, A);
                     if A > 0.0 then
                        Split (Float (Scan.Population (Bits)) / Samples, Float (Item.Fill_Alpha),
                               Mask_Value (Mask, Index), Item.Alpha_Is_Shape, Shape, Opacity);
                        Composite (Index, Shape, Opacity * A, C, Item.Blend);
                     end if;
                  end;
               end if;
            end;
         end loop;
      end loop;
   end Composite_Samples;

begin
   if not Finite (M) then
      Limit;
      return;
   end if;
   Geometry.Invert (M, Inv, Valid);
   if not Valid then
      return;   --  a singular image matrix paints nothing
   end if;
   Mask_For (Item.Soft_Mask, Mask);
   if Result /= Success then
      return;
   end if;
   Cover_Box (M, 0.0, 0.0, 1.0, 1.0);
   if Result /= Success or else Touched.Empty then
      return;
   end if;
   if Image.Stencil and then Item.Fill_Pattern /= 0 then
      --  A stencil mask painted with a pattern (ISO 32000-2 8.9.6.2): the
      --  pattern paints where the mask marks, as a path fill paints its shape.
      Stencil_Coverage;
      if Result = Success then
         Paint_Path (Item, False, Override, Override_Colour, Covered => True);
      end if;
      return;
   end if;
   Composite_Samples;
end Draw_Image;
