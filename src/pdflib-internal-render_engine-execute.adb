separate (Pdflib.Internal.Render_Engine)
procedure Execute
  (Data       : Display_Data.Snapshot;
   Device     : Geometry.Matrix;
   Area       : Scan.Region;
   Grid       : Scan.Grid_Size;
   Background : Colour;
   Pixels     : in out Float_Array;
   Transfers  : Transfer_Map_Access;
   Conditions : Optional_Content_States.Flags_Access;
   Op         : in out Budgets.Operation;
   Result     : out Status;
   Pass       : Natural := 0;
   Overprint  : Boolean := True)
is
   Cells       : constant Natural := Area.Width * Area.Height;
   Mask_Bytes  : constant Byte_Count := Byte_Count (Cells) * 8;
   Samples     : constant Float := Float (Grid * Grid);
   All_Samples : constant Unsigned_64 :=
     (if Grid * Grid = 64 then Unsigned_64'Last else Shift_Left (1, Grid * Grid) - 1);
   Clips       : Mask_Stacks.Vector;
   Scratch     : Scan.Mask_Access;
   Touched     : Scan.Pixel_Box;
   Budget      : Natural := Natural (Op.Profile.Path_Segments);
   Depth       : constant Natural := Natural (Op.Profile.Curve_Subdivision_Depth);
   Reserved    : Byte_Count := 0;
   Approximate : Boolean := False;
   Layers      : Layer_Vectors.Vector;
   Mask_Cache  : Mask_Caches.Vector;
   Tiles_Used  : Long_Long_Integer := 0;
   Pieces_Used : Long_Long_Integer := 0;      --  mesh triangles and patch pieces, against Shading_Pieces
   Current     : Geometry.Matrix := Device;   --  space of the running program to device
   Unzoomed    : Geometry.Matrix := Device;   --  Current outside a NoZoom appearance
   In_Fixed    : Boolean := False;            --  inside a NoZoom appearance
   Plate_Pass  : Natural := Pass;             --  0: RGB; else the plates rendered (D33), 0 inside soft masks
   Paint       : DD.Ink := DD.Default_Ink;    --  the ink of the paint being composited
   Black       : Natural := 0;   --  its BG and UCR set (Data.Blacks), 0: none (SPECIFICATION D37)
   Marking     : Boolean := False;            --  painting records Mark_Id in Transfers (11.7.5.2)
   Mark_Id     : Natural := 0;                --  transfer set of the elementary object painted, 0: default
   In_Converted : Natural := 0;   --  depth of RGB sub-runs of groups on the plates (Rgb_Group)

   --  The blending space of the page (SPECIFICATION D39): the plates' CMYK,
   --  else gray for a DeviceGray page group, else RGB.
   Root_Space : constant DC.Blending_Space :=
     (if Pass > 0 then DC.Blend_CMYK elsif Data.Gray_Group then DC.Blend_Gray else DC.Blend_RGB);

   --  The blending space of the layer painted into.
   function Space_Of_Target return DC.Blending_Space is
     (if Layers.Is_Empty then Root_Space else Layers (Layers.Last_Index).Space);

   --  C converted to gray (ISO 32000-2 10.4.2.2), as three equal components.
   function Gray_Of (C : RGB) return RGB is
      G : constant Float := Clip_Unit (0.3 * C.R + 0.59 * C.G + 0.11 * C.B);
   begin
      return (G, G, G);
   end Gray_Of;

   ------------------------------------------------------------------
   --  Accounted buffers

   procedure Limit is
   begin
      Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
   end Limit;

   procedure New_Floats (Length : Natural; Item : out Float_Access) is
      Bytes : constant Byte_Count := Byte_Count (Length) * 4;
   begin
      Item := null;
      Op.Reserve_Work (Bytes, Result);
      if Result /= Success then
         Limit;
         return;
      end if;
      Reserved := Reserved + Bytes;
      Item := new Float_Array'(0 .. Length - 1 => 0.0);
   end New_Floats;

   procedure Dispose (Item : in out Float_Access) is
   begin
      if Item /= null then
         Op.Release_Work (Byte_Count (Item'Length) * 4);
         Reserved := Reserved - Byte_Count (Item'Length) * 4;
         Free_Floats (Item);
      end if;
   end Dispose;

   procedure New_Mask (Item : out Scan.Mask_Access) is
   begin
      Item := null;
      Op.Reserve_Work (Mask_Bytes, Result);
      if Result = Success then
         Reserved := Reserved + Mask_Bytes;
         Item := new Scan.Mask_Array'(0 .. Cells - 1 => 0);
      else
         Limit;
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
      for L of Layers loop
         declare
            Item : Layer := L;
         begin
            Free_Floats (Item.Pixels);
            Free_Floats (Item.Initial);
            Free_Floats (Item.Group_Alpha);
            Free_Floats (Item.Converted);
         end;
      end loop;
      Layers.Clear;
      for M of Mask_Cache loop
         declare
            Item : Cached_Mask := M;
         begin
            Free_Floats (Item.Values);
         end;
      end loop;
      Mask_Cache.Clear;
      if Reserved > 0 then
         Op.Release_Work (Reserved);
         Reserved := 0;
      end if;
   end Clean;

   function Cull_Box (Margin : Long_Float) return Paths.Box is
     ((X0 => Long_Float (Area.X0) - Margin, Y0 => Long_Float (Area.Y0) - Margin,
       X1 => Long_Float (Area.X0) + Long_Float (Area.Width) + Margin,
       Y1 => Long_Float (Area.Y0) + Long_Float (Area.Height) + Margin));

   --  The process tints of RGB colour R, G, B (ISO 32000-2 10.4.2.4): the
   --  complements, with the black generation and undercolour removal of the
   --  current paint's set Black; without one, no black and no removal.
   function Rgb_Tints (R, G, B : Float) return DD.Plate_Tints is
      Cyan    : constant Float := 1.0 - R;
      Magenta : constant Float := 1.0 - G;
      Yellow  : constant Float := 1.0 - B;
      K       : constant Float := Float'Min (Cyan, Float'Min (Magenta, Yellow));
      Removal : Float := 0.0;
      Key     : Float := 0.0;

      function Unit (Value : Float) return Float is (Float'Min (1.0, Float'Max (0.0, Value)));
   begin
      if Black /= 0 then
         Removal := DD.Apply (Data.Blacks (Black).Removal, K);
         Key := DD.Apply (Data.Blacks (Black).Black, K);
      end if;
      return [Unit (Cyan - Removal), Unit (Magenta - Removal), Unit (Yellow - Removal), Unit (Key), others => 0.0];
   end Rgb_Tints;

   --  The subtractive process tints a colour stands for on the plates (SPECIFICATION D33).
   function Process_Tints (C : DC.Colour) return DD.Plate_Tints is
     (case C.Space is
         when DC.Device_Gray => [4 => 1.0 - Float (C.Components (1)), others => 0.0],
         when DC.Device_RGB  =>
           Rgb_Tints (Float (C.Components (1)), Float (C.Components (2)), Float (C.Components (3))),
         when DC.Device_CMYK =>
           [Float (C.Components (1)), Float (C.Components (2)), Float (C.Components (3)),
            Float (C.Components (4)), others => 0.0]);

   --  The additive values of the plates of the current pass.
   function Pass_Values (Tints : DD.Plate_Tints) return RGB is
      First : constant DD.Plate := 3 * (Plate_Pass - 1) + 1;
   begin
      return (1.0 - Tints (First), 1.0 - Tints (First + 1), 1.0 - Tints (First + 2));
   end Pass_Values;

   function To_Rgb (C : DC.Colour) return RGB is
   begin
      if Plate_Pass > 0 then
         return Pass_Values (Process_Tints (C));
      end if;
      case C.Space is
         when DC.Device_Gray =>
            return (Float (C.Components (1)), Float (C.Components (1)), Float (C.Components (1)));
         when DC.Device_RGB =>
            return (Float (C.Components (1)), Float (C.Components (2)), Float (C.Components (3)));
         when DC.Device_CMYK =>
            Approximate := True;
            return (Float ((1.0 - C.Components (1)) * (1.0 - C.Components (4))),
                    Float ((1.0 - C.Components (2)) * (1.0 - C.Components (4))),
                    Float ((1.0 - C.Components (3)) * (1.0 - C.Components (4))));
      end case;
   end To_Rgb;

   --  The colour of the current paint in C: on the plates, its ink.
   function Paint_Rgb (C : DC.Colour) return RGB is
   begin
      if Plate_Pass = 0 and then In_Converted > 0 and then Paint.Process then
         --  In an RGB group on the plates: only the paint's process part, its
         --  spot colorants being on their own plates (SPECIFICATION D39).
         return Shown_Process (Data, [Paint.Tints (1), Paint.Tints (2), Paint.Tints (3), Paint.Tints (4)]);
      elsif Plate_Pass = 0 then
         return To_Rgb (C);
      end if;
      declare
         Tints : DD.Plate_Tints := Paint.Tints;
      begin
         if not Paint.Process then
            Tints (1 .. 4) := Process_Tints (C) (1 .. 4);
         end if;
         return Pass_Values (Tints);
      end;
   end Paint_Rgb;

   --  An image sample of RGB colour C: on the plates, its process tints (no spots).
   function Sample_Rgb (C : RGB) return RGB is
     (if Plate_Pass = 0 then C else Pass_Values (Rgb_Tints (C.R, C.G, C.B)));

   --  The plates of the current pass for an image or shading whose ink
   --  gives its colour values per pixel (Paint.Sampled); else No_Plates.
   function Sampled_View return CP.Plate_View is
     (if Plate_Pass > 0 and then Paint.Sampled
      then (First => 3 * (Plate_Pass - 1) + 1, Last => 4 + Functions.Spots (Data.Functions), Plates => Paint.Channels)
      else CP.No_Plates);

   --  The RGB triple of colour C as seen in View: the plate values themselves, else To_Rgb.
   function View_Rgb (C : DC.Colour; View : CP.Plate_View) return RGB is
     (if View.First > 0 then (Float (C.Components (1)), Float (C.Components (2)), Float (C.Components (3)))
      else To_Rgb (C));

   --  The Background of shading S as seen in View.
   function Background_Rgb (S : Shadings.Shading; View : CP.Plate_View) return RGB is
     (if View.First > 0
      then View_Rgb (CP.Plate_Colour (View, S.Background_Values, Colour_Spaces.Value_Components (S.Space)), View)
      else To_Rgb (S.Background));

   --  Selects the fill or stroke ink of Item for the next paint.
   procedure Select_Ink (Item : DC.Command; Stroking : Boolean) is
   begin
      Black := Item.Black_Generation;
      if Item.Ink = 0 then
         Paint := DD.Default_Ink;
      elsif Stroking then
         Paint := Data.Inks (Item.Ink).Stroke;
      else
         Paint := Data.Inks (Item.Ink).Fill;
      end if;
      if not Overprint then
         Paint.Keep := [others => False];   --  plates without the overprint simulation: knockout
      end if;
      if In_Converted > 0 and then Paint.Sampled then
         Approximate := True;   --  an image or shading marking plates in an RGB group: its RGB samples
      end if;
   end Select_Ink;

   ------------------------------------------------------------------
   --  Compositing

   --  Composite on the plates (Plate_Pass > 0): as Composite's Into, with the
   --  compatible overprint blend mode for the plates Paint keeps (ISO 32000-2
   --  11.7.4.3) and Normal for spot plates under a mode that is not white-preserving (11.7.4.2).
   procedure Into_Plates
     (T      : in out Float_Array;
      Index  : Natural;
      Init   : Float_Access;
      Group  : Float_Access;
      Knock  : Boolean;
      Shape  : Float;
      Opacity : Float;
      Source : RGB;
      Mode   : DC.Blend_Mode) is separate;

   --  Composites a source of colour Source, shape Shape (coverage) and
   --  opacity Opacity at pixel Index of the top layer with Mode.
   procedure Composite (Index : Natural; Shape, Opacity : Float; Source : RGB; Mode : DC.Blend_Mode) is

      --  In a gray group, colours are converted to gray when painted (11.6.6).
      Colour : constant RGB :=
        (if Plate_Pass = 0 and then Space_Of_Target = DC.Blend_Gray then Gray_Of (Source) else Source);

      procedure Into (T : in out Float_Array; Init : Float_Access; Group : Float_Access; Knock : Boolean) is
         Base : constant Natural := Index * 4;
         S    : constant Channels := [Colour.R, Colour.G, Colour.B];

         --  The straight colour of premultiplied P at Base with alpha A.
         function Straight (P : Float_Array; A : Float) return Channels is
           ([for K in Channels'Range => (if A > 0.0 then Clip_Unit (P (Base + K) / A) else 0.0)]);
      begin
         if Plate_Pass > 0 then
            Into_Plates (T, Index, Init, Group, Knock, Shape, Opacity, Source, Mode);
         elsif not Knock then
            declare
               As : constant Float := Shape * Opacity;
               Ab : constant Float := T (Base + 3);
               B  : Channels;
            begin
               if As <= 0.0 then
                  return;
               end if;
               B := Blend (Mode, Straight (T, Ab), S);
               for K in 0 .. 2 loop
                  declare
                     Mix : constant Float := (1.0 - Ab) * S (K) + Ab * B (K);
                  begin
                     T (Base + K) := (1.0 - As) * T (Base + K) + As * Mix;
                  end;
               end loop;
               T (Base + 3) := Ab + As - Ab * As;
               if Group /= null then
                  Group (Index) := Group (Index) + As - Group (Index) * As;
               end if;
            end;
         else
            --  Knockout: composite with the group's initial backdrop and
            --  replace earlier group content in proportion to the shape.
            declare
               A0 : constant Float := (if Init = null then 0.0 else Init (Base + 3));
               As : constant Float := Opacity;
               B  : Channels;
            begin
               if Shape <= 0.0 then
                  return;
               end if;
               B := Blend (Mode, (if Init = null then [others => 0.0] else Straight (Init.all, A0)), S);
               for K in 0 .. 2 loop
                  declare
                     P0  : constant Float := (if Init = null then 0.0 else Init (Base + K));
                     Mix : constant Float := (1.0 - A0) * S (K) + A0 * B (K);
                     P1  : constant Float := (1.0 - As) * P0 + As * Mix;
                  begin
                     T (Base + K) := (1.0 - Shape) * T (Base + K) + Shape * P1;
                  end;
               end loop;
               T (Base + 3) := (1.0 - Shape) * T (Base + 3) + Shape * (A0 + As - A0 * As);
               if Group /= null then
                  Group (Index) := (1.0 - Shape) * Group (Index) + Shape * As;
               end if;
            end;
         end if;
      end Into;
   begin
      if Marking and then Shape > 0.0 then
         Transfers (Transfers'First + Index) := Mark_Id;   --  the topmost elementary object here
      end if;
      if Layers.Is_Empty then
         Into (Pixels, null, null, False);
      else
         declare
            L : constant Layer := Layers.Last_Element;
         begin
            Into (L.Pixels.all, L.Initial, L.Group_Alpha, L.Knockout);
         end;
      end if;
   end Composite;

   --  Shape and opacity of a paint with constant alpha Alpha, soft mask
   --  value Mask and the AIS flag.
   procedure Split (Coverage, Alpha, Mask : Float; Shape_Alpha : Boolean; Shape, Opacity : out Float) is
   begin
      if Shape_Alpha then
         Shape := Coverage * Alpha * Mask;
         Opacity := 1.0;
      else
         Shape := Coverage;
         Opacity := Alpha * Mask;
      end if;
   end Split;

   procedure Push_Layer
     (Isolated, Knockout : Boolean;
      Alpha              : Float;
      Mode               : DC.Blend_Mode;
      Mask               : Float_Access;
      Space              : DC.Blending_Space := DC.Inherited)
   is
      L : Layer;
   begin
      L.Space := (if Space = DC.Inherited then Space_Of_Target else Space);
      if Natural (Layers.Length) >= Natural (Op.Profile.Transparency_Group_Depth) then
         Limit;
         return;
      end if;
      New_Floats (Cells * 4, L.Pixels);
      if Result /= Success then
         return;
      end if;
      if not Isolated then
         New_Floats (Cells * 4, L.Initial);
         if Result = Success then
            New_Floats (Cells, L.Group_Alpha);
         end if;
         if Result /= Success then
            Dispose (L.Pixels);
            Dispose (L.Initial);
            return;
         end if;
         if Layers.Is_Empty then
            L.Pixels.all := Pixels;
         else
            L.Pixels.all := Layers.Last_Element.Pixels.all;
         end if;
         L.Initial.all := L.Pixels.all;
      end if;
      L.Knockout := Knockout;
      L.Alpha := Alpha;
      L.Mode := Mode;
      L.Mask := Mask;
      Layers.Append (L);
   end Push_Layer;

   --  Pops the top layer and composites it onto the layer below.
   procedure Pop_Layer (Paint : Boolean := True) is separate;

   ------------------------------------------------------------------
   --  Geometry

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
      M       : constant Geometry.Matrix := Geometry.Multiply (Item.Transform, Current);
      Lines   : Paths.Polygon_Set;
      Shapes  : Paths.Polygon_Set;
      Margin  : Long_Float := 1.0;
   begin
      if not Finite (M) then
         Limit;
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
         Limit;
         return;
      end if;
      if Stroking then
         Paths.Stroke (Lines, Item.Stroke, Dash_List (Item), M, Tolerance, Shapes, Budget, Result);
         if Result /= Success then
            Limit;
            return;
         end if;
      else
         Paths.Transform (Lines, M);
         Shapes := Lines;
      end if;
      Scan.Fill (Shapes, (if Stroking then DC.Nonzero else Rule), Area, Grid, Scratch.all, Touched, Op, Result);
   end Coverage;

   --  Scan converts the parallelogram image of a rectangle under M into Scratch.
   procedure Cover_Box (M : Geometry.Matrix; X0, Y0, X1, Y1 : Long_Float) is
      Box : Paths.Polygon_Set;
   begin
      Box.Contours.Append (Paths.Contour'(First => 1, Count => 4, Closed => True));
      Box.Points.Append (Geometry.Apply (M, (X0, Y0)));
      Box.Points.Append (Geometry.Apply (M, (X1, Y0)));
      Box.Points.Append (Geometry.Apply (M, (X1, Y1)));
      Box.Points.Append (Geometry.Apply (M, (X0, Y1)));
      Scan.Fill (Box, DC.Nonzero, Area, Grid, Scratch.all, Touched, Op, Result);
   end Cover_Box;

   --  Pushes Scratch AND the current clip as the new clip.
   procedure Push_Scratch_Clip is
      Fresh : Scan.Mask_Access;
      Top   : constant Scan.Mask_Access := Clips.Last_Element;
   begin
      New_Mask (Fresh);
      if Result /= Success then
         return;
      end if;
      if not Touched.Empty then
         for Y in Touched.Y0 .. Touched.Y1 loop
            declare
               subtype Across is Natural range Y * Area.Width + Touched.X0 .. Y * Area.Width + Touched.X1;
               To    : Scan.Mask_Array renames Fresh (Across);
               Shape : Scan.Mask_Array renames Scratch (Across);
               Clip  : Scan.Mask_Array renames Top (Across);
            begin
               for Index in Across loop
                  To (Index) := Shape (Index) and Clip (Index);
               end loop;
            end;
         end loop;
      end if;
      Clips.Append (Fresh);
   end Push_Scratch_Clip;

   ------------------------------------------------------------------
   --  Programs (page content, pattern cells, soft-mask groups)

   procedure Run (From_Main : Boolean; First, Count : Natural; Override : Boolean; Override_Colour : RGB);

   --  Evaluates soft mask Id (not cached yet) in RGB.
   procedure Mask_In_RGB (Id : Positive; Values : out Float_Access);

   --  Evaluates soft mask Id and caches it.
   procedure Compute_Mask (Id : Positive; Values : out Float_Access);

   --  The soft mask Id evaluated over the area for the current program
   --  space (cached per Id and space); null for Id 0.
   procedure Mask_For (Id : Natural; Values : out Float_Access) is
   begin
      Values := null;
      Result := Success;
      if Id = 0 then
         return;
      end if;
      for Entry_Item of Mask_Cache loop
         if Entry_Item.Id = Id and then Entry_Item.Device = Current then
            Values := Entry_Item.Values;
            return;
         end if;
      end loop;
      --  A soft mask is computed in RGB, also on the plates (ISO 32000-2 11.7.3).
      Mask_In_RGB (Id, Values);
   end Mask_For;

   procedure Mask_In_RGB (Id : Positive; Values : out Float_Access) is
      Saved_Pass  : constant Natural := Plate_Pass;
      Saved_Paint : constant DD.Ink := Paint;
   begin
      Plate_Pass := 0;
      Paint := DD.Default_Ink;
      Compute_Mask (Id, Values);
      Plate_Pass := Saved_Pass;
      Paint := Saved_Paint;
   end Mask_In_RGB;

   procedure Compute_Mask (Id : Positive; Values : out Float_Access) is separate;

   function Mask_Value (Mask : Float_Access; Index : Natural) return Float is
     (if Mask = null then 1.0 else Mask (Index));

   --  Paints Scratch AND clip in a solid colour.
   procedure Paint_Solid (Source : RGB; Alpha : Float; Mask : Float_Access; Mode : DC.Blend_Mode; AIS : Boolean) is
      Clip : constant Scan.Mask_Access := Clips.Last_Element;
   begin
      if Touched.Empty or else (Alpha <= 0.0 and then not AIS) then
         return;
      end if;
      for Y in Touched.Y0 .. Touched.Y1 loop
         for X in Touched.X0 .. Touched.X1 loop
            declare
               Index : constant Natural := Y * Area.Width + X;
               Bits  : constant Unsigned_64 := Scratch (Index) and Clip (Index);
               Shape, Opacity : Float;
            begin
               if Bits /= 0 then
                  Split (Float (Scan.Population (Bits)) / Samples, Alpha, Mask_Value (Mask, Index), AIS,
                         Shape, Opacity);
                  Composite (Index, Shape, Opacity, Source, Mode);
               end if;
            end;
         end loop;
      end loop;
   end Paint_Solid;

   --  Paints Scratch (or, with Whole_Clip, everything) AND clip with mesh
   --  shading S under M in the block X0 .. X1, Y0 .. Y1: the mesh is drawn
   --  into a colour and sample buffer first (later pieces over earlier ones),
   --  which is then composited once per pixel. The buffer has a ring of one
   --  pixel around the block, so that whether a pixel is interior does not
   --  depend on the block (tiles equal whole renders).
   procedure Paint_Mesh
     (S : Shadings.Shading; M : Geometry.Matrix; Alpha : Float; Mask : Float_Access; Mode : DC.Blend_Mode;
      AIS : Boolean; Use_Background : Boolean; Whole_Clip : Boolean; X0, Y0, X1, Y1 : Integer) is separate;

   --  Paints Scratch (or, with Whole_Clip, everything) AND clip with the
   --  function-based shading S under M in the block X0 .. X1, Y0 .. Y1: the
   --  coverage is that of the Domain's parallelogram on the sample grid,
   --  the colour that at the pixel centre clamped to the Domain.
   procedure Paint_Function_Based
     (S : Shadings.Shading; M : Geometry.Matrix; Alpha : Float; Mask : Float_Access; Mode : DC.Blend_Mode;
      AIS : Boolean; Use_Background : Boolean; Whole_Clip : Boolean; X0, Y0, X1, Y1 : Integer) is separate;

   --  Paints Scratch AND clip with shading S under M (shading space to device).
   procedure Paint_Shaded
     (S : Shadings.Shading; M : Geometry.Matrix; Alpha : Float; Mask : Float_Access; Mode : DC.Blend_Mode;
      AIS : Boolean; Use_Background : Boolean; Whole_Clip : Boolean) is separate;

   --  Fills or strokes Item in its colour or pattern. With Covered, Scratch and
   --  Touched already hold the shape (a stencil mask painted with a pattern).
   procedure Paint_Path
     (Item : DC.Command; Stroking : Boolean; Override : Boolean; Override_Colour : RGB; Covered : Boolean := False)
   is separate;

   --  Paints an image over the unit square of the command's user space.
   --  Coverage of the square uses the ordinary sample grid; the colour of
   --  a pixel is the image sampled at the pixel center (nearest sample,
   --  or bilinear when /Interpolate is true), so tiles match whole renders.
   procedure Draw_Image (Item : DC.Command; Override : Boolean; Override_Colour : RGB) is separate;

   procedure Push_Clip (Item : DC.Command) is
   begin
      Coverage (Item, False, Item.Rule);
      if Result /= Success then
         return;
      end if;
      Push_Scratch_Clip;
   end Push_Clip;

   --  Pops up to Count clips, never below the program's entry depth Clip_Depth.
   procedure Pop_Clips (Count, Clip_Depth : Natural) is
   begin
      for N in 1 .. Count loop
         exit when Natural (Clips.Length) <= Clip_Depth;   --  never below the program's entry
         Drop_Mask;
      end loop;
   end Pop_Clips;

   --  The transfer set an elementary object of the page records where it
   --  paints: its own if it is fully opaque (ISO 32000-2 11.7.5.2), else 0.
   --  Painted with a tiling pattern, every object of the cell must be so too.
   function Mark_For (Item : DC.Command; Stroking : Boolean) return Natural is
      Pattern : constant Natural := (if Stroking then Item.Stroke_Pattern else Item.Fill_Pattern);
      Opaque : Boolean :=
        Item.Transfer /= 0 and then Item.Blend = DC.Normal and then Item.Soft_Mask = 0
        and then (if Stroking then Item.Stroke_Alpha else Item.Fill_Alpha) = 1.0
        and then (Pattern = 0 or else Data.Patterns (Pattern).Opaque);
   begin
      if Opaque and then Item.Kind = DC.Draw_Image then
         declare
            Image : constant Images.Image_Access := Image_Cache.Get (Data.Images (Item.Image));
         begin
            Opaque := not Image.Soft_Mask;   --  an image with an SMask is not fully opaque
         end;
      end if;
      for L of Layers loop
         Opaque := Opaque and then L.Alpha = 1.0 and then L.Mode = DC.Normal and then L.Mask = null;
      end loop;
      return (if Opaque then Item.Transfer else 0);
   end Mark_For;

   --  Fills then strokes Item, each with its ink.
   procedure Fill_Then_Stroke (Item : DC.Command; From_Main : Boolean; Override : Boolean; Override_Colour : RGB)
   is
   begin
      Select_Ink (Item, False);
      Paint_Path (Item, False, Override, Override_Colour);
      if Result = Success then
         if From_Main and then Marking then
            Mark_Id := Mark_For (Item, Stroking => True);
         end if;
         Select_Ink (Item, True);
         Paint_Path (Item, True, Override, Override_Colour);
      end if;
   end Fill_Then_Stroke;

   --  Whether Item, filled and stroked on the plates, is one overprinting
   --  object of ISO 32000-2 11.7.4.4 that differs from a fill then a stroke:
   --  both inks keep plates, equal alphas, and an alpha, blend mode or soft mask.
   function Overprint_Group (Item : DC.Command) return Boolean is
     (Plate_Pass > 0 and then Overprint and then Item.Ink /= 0
      and then (for some K of Data.Inks (Item.Ink).Fill.Keep => K)
      and then (for some K of Data.Inks (Item.Ink).Stroke.Keep => K)
      and then Item.Fill_Alpha = Item.Stroke_Alpha
      and then (Item.Fill_Alpha < 1.0 or else Item.Blend /= DC.Normal or else Item.Soft_Mask /= 0));

   --  B, B*, b, b* and text modes 2 and 6 that overprint (11.7.4.4): fill
   --  and stroke at alpha 1 in a non-isolated, non-knockout group composited
   --  with the alpha, blend mode and soft mask of Item.
   procedure Paint_Overprint_Group
     (Item : DC.Command; From_Main : Boolean; Override : Boolean; Override_Colour : RGB) is separate;

   --  Fill_Path, Stroke_Path and Fill_And_Stroke_Path.
   procedure Path_Command (Item : DC.Command; From_Main : Boolean; Override : Boolean; Override_Colour : RGB) is
   begin
      case Item.Kind is
         when DC.Fill_Path =>
            Select_Ink (Item, False);
            Paint_Path (Item, False, Override, Override_Colour);
         when DC.Stroke_Path =>
            Select_Ink (Item, True);
            Paint_Path (Item, True, Override, Override_Colour);
         when others =>   --  DC.Fill_And_Stroke_Path
            if Overprint_Group (Item) then
               Paint_Overprint_Group (Item, From_Main, Override, Override_Colour);
            else
               Fill_Then_Stroke (Item, From_Main, Override, Override_Colour);
            end if;
      end case;
   end Path_Command;

   --  Paint_Shading: the shading over the whole clip.
   procedure Shading_Command (Item : DC.Command) is
      Mask : Float_Access;
   begin
      Mask_For (Item.Soft_Mask, Mask);
      if Result = Success then
         Paint_Shaded (Data.Shadings (Item.Shading), Geometry.Multiply (Item.Transform, Current),
                       Float (Item.Fill_Alpha), Mask, Item.Blend, Item.Alpha_Is_Shape,
                       Use_Background => False, Whole_Clip => True);
      end if;
   end Shading_Command;

   --  The index of the End_Group closing the group begun at Index (past the
   --  program's end when it is not closed).
   function Group_End (From_Main : Boolean; Index : Natural) return Natural is separate;

   --  Removes the top layer, its pixels moved to Into.
   procedure Take_Layer (Into : out Float_Access) is
      L : Layer := Layers.Last_Element;
   begin
      Layers.Delete_Last;
      Into := L.Pixels;
      Dispose (L.Initial);
      Dispose (L.Group_Alpha);
      Dispose (L.Converted);
   end Take_Layer;

   --  On the plates, a group blending in RGB or gray inside CMYK: the group
   --  composited in its own space (Converted), its process plates taken from
   --  it when it ends (SPECIFICATION D39).
   procedure Rgb_Group
     (Item : DC.Command; From_Main : Boolean; Index : Natural; Override : Boolean; Override_Colour : RGB;
      Converted : out Float_Access) is separate;

   --  In RGB or gray, a group blending in CMYK: composited on its own process
   --  and spot plates, shown in RGB and painted as one object (SPECIFICATION
   --  D39); Next is the command after its End_Group.
   procedure Plated_Group
     (Item : DC.Command; From_Main : Boolean; Index : Natural; Override : Boolean; Override_Colour : RGB;
      Next : out Natural) is separate;

   --  Begin_Group: a transparency group layer, in its blending space.
   procedure Group_Command
     (Item : DC.Command; From_Main : Boolean; Index : Natural; Override : Boolean; Override_Colour : RGB;
      Next : in out Natural)
   is
      Mask      : Float_Access;
      Wanted    : constant DC.Blending_Space := Item.Group_Space;
      Now       : constant DC.Blending_Space := Space_Of_Target;
      Converted : Float_Access;
   begin
      if Plate_Pass = 0 and then Wanted = DC.Blend_CMYK and then Now /= DC.Blend_CMYK then
         Plated_Group (Item, From_Main, Index, Override, Override_Colour, Next);
         return;
      end if;
      if Plate_Pass > 0 and then Wanted in DC.Blend_Gray | DC.Blend_RGB and then Now = DC.Blend_CMYK then
         Rgb_Group (Item, From_Main, Index, Override, Override_Colour, Converted);
         if Result /= Success then
            Dispose (Converted);
            return;
         end if;
      end if;
      Mask_For (Item.Soft_Mask, Mask);
      if Result = Success then
         Push_Layer (Item.Isolated, Item.Knockout, Float (Item.Fill_Alpha), Item.Blend, Mask, Wanted);
      end if;
      if Result = Success and then Converted /= null then
         Layers (Layers.Last_Index).Converted := Converted;
         Layers (Layers.Last_Index).Black := Item.Black_Generation;
      else
         Dispose (Converted);
      end if;
   end Group_Command;

   --  Begin_Annotation. NoZoom (ISO 32000-2 12.5.3): the appearance keeps the size it has at
   --  magnification 1 (72 dpi per canonical unit), about its /Rect's
   --  upper-left corner. The magnification is the device transform's.
   procedure Begin_Annotation (Item : DC.Command; From_Main : Boolean) is separate;

   --  End_Annotation: leaves a NoZoom appearance.
   procedure End_Annotation (From_Main : Boolean) is
   begin
      if In_Fixed and then From_Main then
         Current := Unzoomed;
         In_Fixed := False;
      end if;
   end End_Annotation;

   --  Executes one command of a program entered at clip depth Clip_Depth.
   procedure Command
     (Item       : DC.Command;
      From_Main  : Boolean;
      Index      : Natural;
      Clip_Depth : Natural;
      Override   : Boolean;
      Override_Colour : RGB;
      Next       : in out Natural) is
   begin
      if From_Main then
         --  Page content: an elementary object records its transfer set;
         --  pattern cells and mask groups keep that of the object using them.
         Marking := Transfers /= null
           and then Item.Kind in DC.Fill_Path | DC.Stroke_Path | DC.Fill_And_Stroke_Path | DC.Draw_Image
                               | DC.Paint_Shading;
         Mark_Id := (if Marking then Mark_For (Item, Stroking => Item.Kind = DC.Stroke_Path) else 0);
      end if;
      case Item.Kind is
         when DC.Fill_Path | DC.Stroke_Path | DC.Fill_And_Stroke_Path =>
            Path_Command (Item, From_Main, Override, Override_Colour);
         when DC.Push_Clip =>
            Push_Clip (Item);
         when DC.Pop_Clip =>
            Pop_Clips (Item.Count, Clip_Depth);
         when DC.Draw_Image =>
            Select_Ink (Item, False);
            Draw_Image (Item, Override, Override_Colour);
         when DC.Paint_Shading =>
            Select_Ink (Item, False);
            Shading_Command (Item);
         when DC.Begin_Group =>
            Group_Command (Item, From_Main, Index, Override, Override_Colour, Next);
         when DC.End_Group =>
            Pop_Layer;
         when DC.Begin_Annotation =>
            Begin_Annotation (Item, From_Main);
         when DC.End_Annotation =>
            End_Annotation (From_Main);
         when DC.Begin_Form | DC.End_Form | DC.Text_Run
            | DC.Begin_Marked_Content | DC.End_Marked_Content
            | DC.Marked_Point =>
            null;   --  structure only; a text run's glyphs follow it as path commands
      end case;
   end Command;

   procedure Run (From_Main : Boolean; First, Count : Natural; Override : Boolean; Override_Colour : RGB) is
      Clip_Depth : constant Natural := Natural (Clips.Length);
      K          : Natural := First;
   begin
      while K <= First + Count - 1 loop
         Op.Charge (16, Result);
         exit when Result /= Success;
         declare
            Item : constant DC.Command := (if From_Main then Data.Commands (K) else Data.Programs (K));
            Next : Natural := K + 1;
         begin
            --  Optional content that the usage settings hide is skipped (SPECIFICATION D34).
            if Optional_Content_States.Is_Shown (Conditions, Item.Visibility) then
               Command (Item, From_Main, K, Clip_Depth, Override, Override_Colour, Next);
            end if;
            K := Natural'Max (K + 1, Next);
         end;
         exit when Result /= Success;
      end loop;
      while Result = Success and then Natural (Clips.Length) > Clip_Depth loop
         Drop_Mask;
      end loop;
   end Run;

begin
   Result := Success;
   if Transfers /= null then
      Transfers (Transfers'First .. Transfers'First + Cells - 1) := [others => 0];   --  the page default
   end if;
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
      Clean;
      return;
   end if;
   --  Initial clip: the canonical page rectangle.
   declare
      First : Scan.Mask_Access;
   begin
      New_Mask (First);
      if Result /= Success then
         Clean;
         return;
      end if;
      Clips.Append (First);
      Cover_Box (Device, 0.0, 0.0, Data.Page_Width, Data.Page_Height);
      if Result /= Success then
         Clean;
         return;
      end if;
      First.all := Scratch.all;
   end;
   Run (True, 1, Natural (Data.Commands.Length), False, (0.0, 0.0, 0.0));
   if Approximate then
      Op.Messages.Flag (Diagnostics.Approximate_Colour);
   end if;
   Clean;
end Execute;
