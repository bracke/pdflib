with Ada.Numerics.Long_Elementary_Functions;
with Ada.Containers.Vectors;
with Ada.Numerics.Elementary_Functions;
with Ada.Unchecked_Deallocation;
with Interfaces;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Internal.Functions;
with Pdflib.Internal.Image_Cache;
with Pdflib.Internal.Images;
with Pdflib.Internal.Paths;
with Pdflib.Internal.Shadings;

package body Pdflib.Internal.Render_Engine is

   use Interfaces;
   use type Pdflib.Display_Commands.Command_Kind;
   use type Pdflib.Display_Commands.Colour_Space_Kind;
   use type Pdflib.Display_Commands.Line_Join;
   use type Pdflib.Display_Commands.Blend_Mode;
   use type Pdflib.Internal.Display_Data.Pattern_Kind;
   use type Pdflib.Internal.Display_Data.Mask_Kind;
   use type Pdflib.Internal.Functions.Function_Id;
   use type Pdflib.Geometry.Matrix;

   package DC renames Pdflib.Display_Commands;
   package DD renames Pdflib.Internal.Display_Data;
   package Math renames Ada.Numerics.Elementary_Functions;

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

   type RGB is record
      R, G, B : Float := 0.0;
   end record;

   function Clip_Unit (V : Float) return Float is (Float'Max (0.0, Float'Min (1.0, V)));

   ---------------------------------------------------------------------------
   --  Separable blend functions (ISO 32000-2 11.3.5.2)

   function Screen (Cb, Cs : Float) return Float is (Cb + Cs - Cb * Cs);

   function Hard_Light (Cb, Cs : Float) return Float is
     (if Cs <= 0.5 then Cb * 2.0 * Cs else Screen (Cb, 2.0 * Cs - 1.0));

   function Blend (Mode : DC.Blend_Mode; Cb, Cs : Float) return Float is
   begin
      case Mode is
         when DC.Normal =>
            return Cs;
         when DC.Multiply =>
            return Cb * Cs;
         when DC.Screen =>
            return Screen (Cb, Cs);
         when DC.Overlay =>
            return Hard_Light (Cb => Cs, Cs => Cb);   --  Overlay is HardLight with the operands exchanged
         when DC.Darken =>
            return Float'Min (Cb, Cs);
         when DC.Lighten =>
            return Float'Max (Cb, Cs);
         when DC.Color_Dodge =>
            if Cb <= 0.0 then
               return 0.0;
            elsif Cs >= 1.0 then
               return 1.0;
            else
               return Float'Min (1.0, Cb / (1.0 - Cs));
            end if;
         when DC.Color_Burn =>
            if Cb >= 1.0 then
               return 1.0;
            elsif Cs <= 0.0 then
               return 0.0;
            else
               return 1.0 - Float'Min (1.0, (1.0 - Cb) / Cs);
            end if;
         when DC.Hard_Light =>
            return Hard_Light (Cb, Cs);
         when DC.Soft_Light =>
            if Cs <= 0.5 then
               return Cb - (1.0 - 2.0 * Cs) * Cb * (1.0 - Cb);
            else
               declare
                  D : constant Float :=
                    (if Cb <= 0.25 then ((16.0 * Cb - 12.0) * Cb + 4.0) * Cb else Math.Sqrt (Cb));
               begin
                  return Cb + (2.0 * Cs - 1.0) * (D - Cb);
               end;
            end if;
         when DC.Difference =>
            return abs (Cb - Cs);
         when DC.Exclusion =>
            return Cb + Cs - 2.0 * Cb * Cs;
      end case;
   end Blend;

   ---------------------------------------------------------------------------

   type Layer is record
      Pixels      : Float_Access;   --  premultiplied RGBA
      Initial     : Float_Access;   --  backdrop at the group start (null: transparent)
      Group_Alpha : Float_Access;   --  alpha of the group alone (null: Pixels alpha)
      Knockout    : Boolean := False;
      Alpha       : Float := 1.0;
      Mode        : DC.Blend_Mode := DC.Normal;
      Mask        : Float_Access;   --  borrowed from the mask cache
   end record;

   package Layer_Vectors is new Ada.Containers.Vectors (Positive, Layer);

   type Cached_Mask is record
      Id     : Positive := 1;
      Device : Geometry.Matrix := Geometry.Identity;
      Values : Float_Access;
   end record;

   package Mask_Caches is new Ada.Containers.Vectors (Positive, Cached_Mask);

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

      function To_Rgb (C : DC.Colour) return RGB is
      begin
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

      ------------------------------------------------------------------
      --  Compositing

      --  Composites a source of colour Source, shape Shape (coverage) and
      --  opacity Opacity at pixel Index of the top layer with Mode.
      procedure Composite (Index : Natural; Shape, Opacity : Float; Source : RGB; Mode : DC.Blend_Mode) is

         procedure Into (T : in out Float_Array; Init : Float_Access; Group : Float_Access; Knock : Boolean) is
            Base : constant Natural := Index * 4;
            S    : constant array (0 .. 2) of Float := [Source.R, Source.G, Source.B];
         begin
            if not Knock then
               declare
                  As : constant Float := Shape * Opacity;
                  Ab : constant Float := T (Base + 3);
               begin
                  if As <= 0.0 then
                     return;
                  end if;
                  for K in 0 .. 2 loop
                     declare
                        Cb  : constant Float := (if Ab > 0.0 then Clip_Unit (T (Base + K) / Ab) else 0.0);
                        Mix : constant Float := (1.0 - Ab) * S (K) + Ab * Blend (Mode, Cb, S (K));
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
               begin
                  if Shape <= 0.0 then
                     return;
                  end if;
                  for K in 0 .. 2 loop
                     declare
                        P0  : constant Float := (if Init = null then 0.0 else Init (Base + K));
                        C0  : constant Float := (if A0 > 0.0 then Clip_Unit (P0 / A0) else 0.0);
                        Mix : constant Float := (1.0 - A0) * S (K) + A0 * Blend (Mode, C0, S (K));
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

      procedure Push_Layer (Isolated, Knockout : Boolean; Alpha : Float; Mode : DC.Blend_Mode; Mask : Float_Access)
      is
         L : Layer;
      begin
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
      procedure Pop_Layer (Paint : Boolean := True) is
         L : Layer := Layers.Last_Element;
      begin
         Layers.Delete_Last;
         if Paint then
            for Y in 0 .. Area.Height - 1 loop
               Op.Charge (Byte_Count (Area.Width), Result);
               exit when Result /= Success;
               for X in 0 .. Area.Width - 1 loop
                  declare
                     I    : constant Natural := Y * Area.Width + X;
                     Base : constant Natural := I * 4;
                     P    : Float_Array renames L.Pixels.all;
                     As   : Float;
                     C    : RGB;
                  begin
                     if L.Group_Alpha = null then
                        As := P (Base + 3);
                        if As > 0.0 then
                           C := (Clip_Unit (P (Base) / As), Clip_Unit (P (Base + 1) / As),
                                 Clip_Unit (P (Base + 2) / As));
                        end if;
                     else
                        --  Non-isolated: remove the backdrop contribution.
                        As := L.Group_Alpha (I);
                        if As > 0.0 then
                           declare
                              An : constant Float := P (Base + 3);
                              A0 : constant Float := L.Initial (Base + 3);
                              F  : constant Float := A0 / As - A0;

                              function Channel (K : Natural) return Float is
                                 Cn : constant Float := (if An > 0.0 then P (Base + K) / An else 0.0);
                                 C0 : constant Float := (if A0 > 0.0 then L.Initial (Base + K) / A0 else 0.0);
                              begin
                                 return Clip_Unit (Cn + (Cn - C0) * F);
                              end Channel;
                           begin
                              C := (Channel (0), Channel (1), Channel (2));
                           end;
                        end if;
                     end if;
                     if As > 0.0 then
                        Composite (I, 1.0, As * L.Alpha * (if L.Mask = null then 1.0 else L.Mask (I)), C, L.Mode);
                     end if;
                  end;
               end loop;
            end loop;
         end if;
         Dispose (L.Pixels);
         Dispose (L.Initial);
         Dispose (L.Group_Alpha);
      end Pop_Layer;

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
               for X in Touched.X0 .. Touched.X1 loop
                  Fresh (Y * Area.Width + X) := Scratch (Y * Area.Width + X) and Top (Y * Area.Width + X);
               end loop;
            end loop;
         end if;
         Clips.Append (Fresh);
      end Push_Scratch_Clip;

      ------------------------------------------------------------------
      --  Programs (page content, pattern cells, soft-mask groups)

      procedure Run (From_Main : Boolean; First, Count : Natural; Override : Boolean; Override_Colour : RGB);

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
         declare
            M     : constant DD.Soft_Mask := Data.Masks (Id);
            Full  : Scan.Mask_Access;
            Saved : constant Geometry.Matrix := Current;
            Back  : constant RGB := To_Rgb (M.Backdrop);
         begin
            New_Floats (Cells, Values);
            if Result /= Success then
               return;
            end if;
            New_Mask (Full);
            if Result /= Success then
               Dispose (Values);
               return;
            end if;
            Full.all := [others => All_Samples];
            Clips.Append (Full);
            Push_Layer (True, False, 1.0, DC.Normal, null);
            if Result /= Success then
               Drop_Mask;
               Dispose (Values);
               return;
            end if;
            Current := Geometry.Multiply (M.Matrix, Saved);
            Run (False, M.Program.First, M.Program.Count, False, (0.0, 0.0, 0.0));
            Current := Saved;
            if Result /= Success then
               Pop_Layer (Paint => False);
               Drop_Mask;
               Dispose (Values);
               return;
            end if;
            declare
               P : Float_Array renames Layers.Last_Element.Pixels.all;
            begin
               for I in 0 .. Cells - 1 loop
                  declare
                     A : constant Float := P (4 * I + 3);
                     V : Float;
                  begin
                     if M.Kind = DD.Alpha_Mask then
                        V := A;
                     else
                        --  The group over an opaque backdrop of BC, then its luminosity.
                        V := 0.30 * (P (4 * I) + (1.0 - A) * Back.R) + 0.59 * (P (4 * I + 1) + (1.0 - A) * Back.G)
                          + 0.11 * (P (4 * I + 2) + (1.0 - A) * Back.B);
                     end if;
                     V := Clip_Unit (V);
                     if M.Transfer /= Functions.No_Function then
                        declare
                           Output : Functions.Value_Array (1 .. 1);
                        begin
                           Functions.Evaluate (Data.Functions, M.Transfer, [1 => Long_Float (V)], Output);
                           V := Clip_Unit (Float (Output (1)));
                        end;
                     end if;
                     Values (I) := V;
                  end;
               end loop;
            end;
            Pop_Layer (Paint => False);
            Drop_Mask;
            Mask_Cache.Append (Cached_Mask'(Id => Id, Device => Current, Values => Values));
         end;
      end Mask_For;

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
         AIS : Boolean; Use_Background : Boolean; Whole_Clip : Boolean; X0, Y0, X1, Y1 : Integer)
      is
         Clip       : constant Scan.Mask_Access := Clips.Last_Element;
         Background : constant Boolean := Use_Background and then S.Has_Background;
         BX0        : Integer := X0;
         BY0        : Integer := Y0;
         BX1        : Integer := X1;
         BY1        : Integer := Y1;
         Buffer     : Float_Access;      --  per buffer pixel R, G, B and state (State_None, _Edge, _Centre)
         Covers     : Scan.Mask_Access;  --  per buffer pixel the samples the mesh covers
         Cover_Bytes : Byte_Count := 0;

         State_Edge   : constant Float := 1.0;   --  coloured by a triangle covering samples only
         State_Centre : constant Float := 2.0;   --  coloured by a triangle covering the centre

         function Within (V : Long_Float; Low, High : Integer) return Integer is
           (Integer (Long_Float'Max (Long_Float (Low), Long_Float'Min (Long_Float (High), V))));
      begin
         if not Background then
            --  Only the mesh's own device bounds can be painted.
            declare
               LX, LY, HX, HY : Long_Float;
            begin
               Shadings.Bounds (S, M, LX, LY, HX, HY);
               if LX > HX or else not (Geometry.Is_Finite (LX) and then Geometry.Is_Finite (LY)
                                       and then Geometry.Is_Finite (HX) and then Geometry.Is_Finite (HY))
               then
                  return;
               end if;
               BX0 := Within (Long_Float'Floor (LX) - Long_Float (Area.X0), X0, X1 + 1);
               BY0 := Within (Long_Float'Floor (LY) - Long_Float (Area.Y0), Y0, Y1 + 1);
               BX1 := Within (Long_Float'Ceiling (HX) - Long_Float (Area.X0), X0 - 1, X1);
               BY1 := Within (Long_Float'Ceiling (HY) - Long_Float (Area.Y0), Y0 - 1, Y1);
               if BX0 > BX1 or else BY0 > BY1 then
                  return;
               end if;
            end;
         end if;
         declare
            Columns : constant Positive := BX1 - BX0 + 3;   --  the block and its ring
            Rows    : constant Positive := BY1 - BY0 + 3;

            function Covered (Column, Row : Natural) return Unsigned_64 is (Covers (Row * Columns + Column));

            function Centre_Painted (Column, Row : Natural) return Boolean is
              (Buffer (4 * (Row * Columns + Column) + 3) = State_Centre);

            procedure Cover (Column, Row : Natural; Samples : Unsigned_64) is
            begin
               Covers (Row * Columns + Column) := Covers (Row * Columns + Column) or Samples;
            end Cover;

            procedure Put (Column, Row : Natural; C : DC.Colour; Centre : Boolean) is
               Base : constant Natural := 4 * (Row * Columns + Column);
               V    : constant RGB := To_Rgb (C);
            begin
               Buffer (Base) := Clip_Unit (V.R);
               Buffer (Base + 1) := Clip_Unit (V.G);
               Buffer (Base + 2) := Clip_Unit (V.B);
               Buffer (Base + 3) := (if Centre then State_Centre else State_Edge);
            end Put;

            procedure Draw is new Shadings.Rasterize (Covered, Centre_Painted, Cover, Put);

            --  Adds to the samples of every coloured buffer pixel those inside
            --  the outline of a patch (its four boundary curves, flattened at
            --  parameters k / N fixed by each curve's own control points, so a
            --  curve shared by two patches gives both the same points), inside
            --  BBox: the triangles of adjacent pieces subdivided to different
            --  depths leave cracks the outline covers.
            procedure Outline_Coverage is
               Stride  : constant Positive := Shadings.Patch_Stride (S);
               Lines   : Paths.Polygon_Set;
               Outline : Scan.Mask_Access;
               Box     : Scan.Pixel_Box;
               Bytes   : constant Byte_Count := Byte_Count (Columns) * Byte_Count (Rows) * 8;
               Inv     : Geometry.Matrix := Geometry.Identity;
               Valid   : Boolean := True;
               Unbounded : Boolean := False;
               K       : Positive := 1;

               --  Appends B (k / N) for k in 0 .. N - 1 of the cubic Q0 .. Q3 with
               --  the terms summed in an order that reversing the curve keeps.
               procedure Curve (Q0, Q1, Q2, Q3 : Geometry.Point) is
                  function Second (A, B, C : Geometry.Point) return Long_Float is
                    (Long_Float'Max (abs ((A.X + C.X) - 2.0 * B.X), abs ((A.Y + C.Y) - 2.0 * B.Y)));
                  D : constant Long_Float := Long_Float'Max (Second (Q0, Q1, Q2), Second (Q1, Q2, Q3));
                  N : Positive := 1;
               begin
                  if not Geometry.Is_Finite (D) then
                     Unbounded := True;   --  such pieces are skipped by Rasterize too
                     return;
                  end if;
                  --  Uniform steps deviate at most 0.75 D / N ** 2 from the curve.
                  if D > 0.0 then
                     N := Positive (Long_Float'Min (1024.0, Long_Float'Max
                       (1.0, Long_Float'Ceiling (Ada.Numerics.Long_Elementary_Functions.Sqrt (0.75 * D / 0.02)))));
                  end if;
                  if Budget < N then
                     Result := Resource_Limit_Exceeded;
                     return;
                  end if;
                  Budget := Budget - N;
                  for J in 0 .. N - 1 loop
                     declare
                        T  : constant Long_Float := Long_Float (J) / Long_Float (N);
                        U  : constant Long_Float := Long_Float (N - J) / Long_Float (N);
                        W0 : constant Long_Float := U * U * U;
                        W1 : constant Long_Float := 3.0 * (U * U) * T;
                        W2 : constant Long_Float := 3.0 * (T * T) * U;
                        W3 : constant Long_Float := T * T * T;
                     begin
                        Lines.Points.Append
                          (Geometry.Point'((W0 * Q0.X + W3 * Q3.X) + (W1 * Q1.X + W2 * Q2.X),
                            (W0 * Q0.Y + W3 * Q3.Y) + (W1 * Q1.Y + W2 * Q2.Y)));
                     end;
                  end loop;
               end Curve;
            begin
               if S.Has_BBox then
                  Geometry.Invert (M, Inv, Valid);
                  if not Valid then
                     return;
                  end if;
               end if;
               while K + Stride - 1 <= Natural (S.Mesh.Length) loop
                  declare
                     function P (I, J : Natural) return Geometry.Point is
                       (Geometry.Apply (M, (S.Mesh (K + 2 * (4 * I + J)), S.Mesh (K + 2 * (4 * I + J) + 1))));
                     First : constant Positive := Natural (Lines.Points.Length) + 1;
                  begin
                     Curve (P (0, 0), P (0, 1), P (0, 2), P (0, 3));
                     if Result = Success then
                        Curve (P (0, 3), P (1, 3), P (2, 3), P (3, 3));
                     end if;
                     if Result = Success then
                        Curve (P (3, 3), P (3, 2), P (3, 1), P (3, 0));
                     end if;
                     if Result = Success then
                        Curve (P (3, 0), P (2, 0), P (1, 0), P (0, 0));
                     end if;
                     if Result /= Success then
                        Limit;
                        return;
                     elsif Unbounded then
                        return;   --  no outline: the triangles alone give the coverage
                     end if;
                     Lines.Contours.Append
                       (Paths.Contour'(First => First, Count => Natural (Lines.Points.Length) - First + 1,
                                       Closed => True));
                  end;
                  K := K + Stride;
               end loop;
               Op.Reserve_Work (Bytes, Result);
               if Result /= Success then
                  Limit;
                  return;
               end if;
               Outline := new Scan.Mask_Array'(0 .. Columns * Rows - 1 => 0);
               Scan.Fill (Lines, DC.Nonzero, (Area.X0 + BX0 - 1, Area.Y0 + BY0 - 1, Columns, Rows), Grid,
                          Outline.all, Box, Op, Result);
               if Result = Success and then not Box.Empty then
                  for Row in Box.Y0 .. Box.Y1 loop
                     for Column in Box.X0 .. Box.X1 loop
                        declare
                           Cell  : constant Natural := Row * Columns + Column;
                           Extra : Unsigned_64 := Outline (Cell) and not Covers (Cell);
                        begin
                           if Extra /= 0 and then Buffer (4 * Cell + 3) > 0.0 then
                              if S.Has_BBox then
                                 for Bit in 0 .. Grid * Grid - 1 loop
                                    if (Extra and Shift_Left (1, Bit)) /= 0 then
                                       declare
                                          Q : constant Geometry.Point := Geometry.Apply
                                            (Inv, (Long_Float (Area.X0 + BX0 - 1 + Column)
                                                     + (Long_Float (Bit mod Grid) + 0.5) / Long_Float (Grid),
                                                   Long_Float (Area.Y0 + BY0 - 1 + Row)
                                                     + (Long_Float (Bit / Grid) + 0.5) / Long_Float (Grid)));
                                       begin
                                          if not (Q.X >= S.BBox.Lower_Left.X and then Q.X <= S.BBox.Upper_Right.X
                                                  and then Q.Y >= S.BBox.Lower_Left.Y
                                                  and then Q.Y <= S.BBox.Upper_Right.Y)
                                          then
                                             Extra := Extra and not Shift_Left (1, Bit);
                                          end if;
                                       end;
                                    end if;
                                 end loop;
                              end if;
                              Covers (Cell) := Covers (Cell) or Extra;
                           end if;
                        end;
                     end loop;
                  end loop;
               end if;
               Scan.Free (Outline);
               Op.Release_Work (Bytes);
            end Outline_Coverage;

            procedure Release is
               use type Scan.Mask_Access;
            begin
               Dispose (Buffer);
               if Covers /= null then
                  Scan.Free (Covers);
                  Op.Release_Work (Cover_Bytes);
                  Reserved := Reserved - Cover_Bytes;
               end if;
            end Release;
         begin
            New_Floats (4 * Columns * Rows, Buffer);
            if Result /= Success then
               return;
            end if;
            Cover_Bytes := Byte_Count (Columns) * Byte_Count (Rows) * 8;
            Op.Reserve_Work (Cover_Bytes, Result);
            if Result /= Success then
               Limit;
               Release;
               return;
            end if;
            Reserved := Reserved + Cover_Bytes;
            Covers := new Scan.Mask_Array'(0 .. Columns * Rows - 1 => 0);
            Draw (S, Data.Functions, M, Area.X0 + BX0 - 1, Area.Y0 + BY0 - 1, Columns, Rows, Grid, 0.5, Depth,
                  Pieces_Used, Op, Result);
            if Result = Success and then S.Kind in Shadings.Patches and then Grid > 1 then
               Outline_Coverage;
            end if;
            if Result /= Success then
               Release;
               return;
            end if;
            for Y in BY0 .. BY1 loop
               Op.Charge (Byte_Count (Columns) * 4, Result);
               exit when Result /= Success;
               for X in BX0 .. BX1 loop
                  declare
                     Index : constant Natural := Y * Area.Width + X;
                     Bits  : constant Unsigned_64 :=
                       (if Whole_Clip then Clip (Index) else Scratch (Index) and Clip (Index));
                     Cell  : constant Natural := (Y - BY0 + 1) * Columns + (X - BX0 + 1);
                     Base  : constant Natural := 4 * Cell;
                     State : constant Float := Buffer (Base + 3);
                     Mesh_Bits : Unsigned_64;
                     Shape, Opacity : Float;
                     Source : RGB;
                  begin
                     if Bits /= 0 and then (State > 0.0 or else Background) then
                        --  A pixel whose centre and whose eight neighbours' centres the mesh
                        --  covers is interior and fully covered: cracks between adjacent
                        --  patch pieces never show as seams.
                        Mesh_Bits := Covers (Cell);
                        if State = State_Centre then
                           declare
                              Interior : Boolean := True;
                           begin
                              for DY in -1 .. 1 loop
                                 for DX in -1 .. 1 loop
                                    if Buffer (4 * (Cell + DY * Columns + DX) + 3) /= State_Centre then
                                       Interior := False;
                                    end if;
                                 end loop;
                              end loop;
                              if Interior then
                                 Mesh_Bits := All_Samples;
                              end if;
                           end;
                        end if;
                        if not Background then
                           Mesh_Bits := Mesh_Bits and Bits;
                           if Mesh_Bits /= 0 then
                              Split (Float (Scan.Population (Mesh_Bits)) / Samples, Alpha, Mask_Value (Mask, Index),
                                     AIS, Shape, Opacity);
                              Composite (Index, Shape, Opacity, (Buffer (Base), Buffer (Base + 1), Buffer (Base + 2)),
                                         Mode);
                           end if;
                        else
                           --  The mesh over its Background, by the share of the painted samples it covers.
                           Mesh_Bits := Mesh_Bits and Bits;
                           if State = 0.0 or else Mesh_Bits = 0 then
                              Source := To_Rgb (S.Background);
                           elsif Mesh_Bits = Bits then
                              Source := (Buffer (Base), Buffer (Base + 1), Buffer (Base + 2));
                           else
                              declare
                                 F    : constant Float :=
                                   Float (Scan.Population (Mesh_Bits)) / Float (Scan.Population (Bits));
                                 Back : constant RGB := To_Rgb (S.Background);
                              begin
                                 Source := (F * Buffer (Base) + (1.0 - F) * Clip_Unit (Back.R),
                                            F * Buffer (Base + 1) + (1.0 - F) * Clip_Unit (Back.G),
                                            F * Buffer (Base + 2) + (1.0 - F) * Clip_Unit (Back.B));
                              end;
                           end if;
                           Split (Float (Scan.Population (Bits)) / Samples, Alpha, Mask_Value (Mask, Index), AIS,
                                  Shape, Opacity);
                           Composite (Index, Shape, Opacity, Source, Mode);
                        end if;
                     end if;
                  end;
               end loop;
            end loop;
            Release;
         end;
      end Paint_Mesh;

      --  Paints Scratch (or, with Whole_Clip, everything) AND clip with the
      --  function-based shading S under M in the block X0 .. X1, Y0 .. Y1: the
      --  coverage is that of the Domain's parallelogram on the sample grid,
      --  the colour that at the pixel centre clamped to the Domain.
      procedure Paint_Function_Based
        (S : Shadings.Shading; M : Geometry.Matrix; Alpha : Float; Mask : Float_Access; Mode : DC.Blend_Mode;
         AIS : Boolean; Use_Background : Boolean; Whole_Clip : Boolean; X0, Y0, X1, Y1 : Integer)
      is
         Clip       : constant Scan.Mask_Access := Clips.Last_Element;
         Background : constant Boolean := Use_Background and then S.Has_Background;
         Back       : constant RGB := (if Background then To_Rgb (S.Background) else (0.0, 0.0, 0.0));
         Inv        : Geometry.Matrix;
         Matrix     : Geometry.Matrix;
         Valid      : Boolean;
         Domain     : Scan.Mask_Access;
         Box        : Scan.Pixel_Box;
         Corners    : Paths.Polygon_Set;
      begin
         Geometry.Invert (M, Inv, Valid);
         if Valid then
            Geometry.Invert (S.Inverse, Matrix, Valid);   --  Domain space to shading space
         end if;
         if not Valid then
            return;
         end if;
         declare
            Map : constant Geometry.Matrix := Geometry.Multiply (Matrix, M);
         begin
            if not Finite (Map) then
               Limit;
               return;
            end if;
            Corners.Contours.Append (Paths.Contour'(First => 1, Count => 4, Closed => True));
            Corners.Points.Append (Geometry.Apply (Map, (S.Coords (1), S.Coords (3))));
            Corners.Points.Append (Geometry.Apply (Map, (S.Coords (2), S.Coords (3))));
            Corners.Points.Append (Geometry.Apply (Map, (S.Coords (2), S.Coords (4))));
            Corners.Points.Append (Geometry.Apply (Map, (S.Coords (1), S.Coords (4))));
         end;
         New_Mask (Domain);
         if Result /= Success then
            return;
         end if;
         Scan.Fill (Corners, DC.Nonzero, Area, Grid, Domain.all, Box, Op, Result);
         for Y in Y0 .. Y1 loop
            exit when Result /= Success;
            Op.Charge (Byte_Count (X1 - X0 + 1) * 4, Result);
            exit when Result /= Success;
            for X in X0 .. X1 loop
               declare
                  Index : constant Natural := Y * Area.Width + X;
                  Bits  : constant Unsigned_64 :=
                    (if Whole_Clip then Clip (Index) else Scratch (Index) and Clip (Index));
                  Inner : constant Unsigned_64 := Bits and Domain (Index);
               begin
                  if Inner /= 0 or else (Bits /= 0 and then Background) then
                     declare
                        P       : constant Geometry.Point :=
                          Geometry.Apply (Inv, (Long_Float (Area.X0 + X) + 0.5, Long_Float (Area.Y0 + Y) + 0.5));
                        C       : DC.Colour;
                        Defined : Boolean := False;
                        Source  : RGB;
                        Shape, Opacity : Float;
                     begin
                        if Inner /= 0 then
                           Shadings.Colour_At (S, Data.Functions, P, C, Defined, Clamp => True);
                        end if;
                        if not Background then
                           if Defined then
                              Split (Float (Scan.Population (Inner)) / Samples, Alpha, Mask_Value (Mask, Index), AIS,
                                     Shape, Opacity);
                              Composite (Index, Shape, Opacity, To_Rgb (C), Mode);
                           end if;
                        else
                           --  The shading over its Background, by the share of the painted samples it covers.
                           if not Defined then
                              Source := Back;
                           elsif Inner = Bits then
                              Source := To_Rgb (C);
                           else
                              declare
                                 F : constant Float := Float (Scan.Population (Inner)) / Float (Scan.Population (Bits));
                                 V : constant RGB := To_Rgb (C);
                              begin
                                 Source := (F * V.R + (1.0 - F) * Back.R, F * V.G + (1.0 - F) * Back.G,
                                            F * V.B + (1.0 - F) * Back.B);
                              end;
                           end if;
                           Split (Float (Scan.Population (Bits)) / Samples, Alpha, Mask_Value (Mask, Index), AIS,
                                  Shape, Opacity);
                           Composite (Index, Shape, Opacity, Source, Mode);
                        end if;
                     end;
                  end if;
               end;
            end loop;
         end loop;
         Scan.Free (Domain);
         Op.Release_Work (Mask_Bytes);
         Reserved := Reserved - Mask_Bytes;
      end Paint_Function_Based;

      --  Paints Scratch AND clip with shading S under M (shading space to device).
      procedure Paint_Shaded
        (S : Shadings.Shading; M : Geometry.Matrix; Alpha : Float; Mask : Float_Access; Mode : DC.Blend_Mode;
         AIS : Boolean; Use_Background : Boolean; Whole_Clip : Boolean)
      is
         Clip  : constant Scan.Mask_Access := Clips.Last_Element;
         Inv   : Geometry.Matrix;
         Valid : Boolean;
         Y0, Y1, X0, X1 : Integer;
      begin
         Geometry.Invert (M, Inv, Valid);
         if not Valid then
            return;   --  a singular space paints nothing
         end if;
         if Whole_Clip then
            Y0 := 0;
            Y1 := Area.Height - 1;
            X0 := 0;
            X1 := Area.Width - 1;
         elsif Touched.Empty then
            return;
         else
            Y0 := Touched.Y0;
            Y1 := Touched.Y1;
            X0 := Touched.X0;
            X1 := Touched.X1;
         end if;
         if Shadings.Is_Mesh (S) then
            Paint_Mesh (S, M, Alpha, Mask, Mode, AIS, Use_Background, Whole_Clip, X0, Y0, X1, Y1);
            return;
         end if;
         if S.Kind in Shadings.Function_Based and then Grid > 1 then
            Paint_Function_Based (S, M, Alpha, Mask, Mode, AIS, Use_Background, Whole_Clip, X0, Y0, X1, Y1);
            return;
         end if;
         for Y in Y0 .. Y1 loop
            Op.Charge (Byte_Count (X1 - X0 + 1) * 4, Result);
            exit when Result /= Success;
            for X in X0 .. X1 loop
               declare
                  Index : constant Natural := Y * Area.Width + X;
                  Bits  : constant Unsigned_64 :=
                    (if Whole_Clip then Clip (Index) else Scratch (Index) and Clip (Index));
               begin
                  if Bits /= 0 then
                     declare
                        P       : constant Geometry.Point :=
                          Geometry.Apply (Inv, (Long_Float (Area.X0 + X) + 0.5, Long_Float (Area.Y0 + Y) + 0.5));
                        C       : DC.Colour;
                        Defined : Boolean;
                        Shape, Opacity : Float;
                     begin
                        Shadings.Colour_At (S, Data.Functions, P, C, Defined);
                        if not Defined and then Use_Background and then S.Has_Background then
                           C := S.Background;
                           Defined := True;
                        end if;
                        if Defined then
                           Split (Float (Scan.Population (Bits)) / Samples, Alpha, Mask_Value (Mask, Index), AIS,
                                  Shape, Opacity);
                           Composite (Index, Shape, Opacity, To_Rgb (C), Mode);
                        end if;
                     end;
                  end if;
               end;
            end loop;
         end loop;
      end Paint_Shaded;

      --  Fills or strokes Item in its colour or pattern.
      procedure Paint_Path (Item : DC.Command; Stroking : Boolean; Override : Boolean; Override_Colour : RGB) is
         Pattern_Id : constant Natural := (if Stroking then Item.Stroke_Pattern else Item.Fill_Pattern);
         Alpha      : constant Float := Float (if Stroking then Item.Stroke_Alpha else Item.Fill_Alpha);
         Colour     : constant DC.Colour := (if Stroking then Item.Stroke_Colour else Item.Fill_Colour);
         Mask       : Float_Access;
      begin
         Mask_For (Item.Soft_Mask, Mask);
         if Result /= Success then
            return;
         end if;
         Coverage (Item, Stroking, (if Stroking then DC.Nonzero else Item.Rule));
         if Result /= Success then
            return;
         end if;
         if Pattern_Id = 0 then
            Paint_Solid ((if Override then Override_Colour else To_Rgb (Colour)), Alpha, Mask, Item.Blend,
                         Item.Alpha_Is_Shape);
            return;
         end if;
         declare
            P : constant DD.Pattern := Data.Patterns (Pattern_Id);
         begin
            if P.Kind = DD.Shaded then
               Paint_Shaded (Data.Shadings (P.Shading), Geometry.Multiply (P.Matrix, Current), Alpha, Mask,
                             Item.Blend, Item.Alpha_Is_Shape, Use_Background => True, Whole_Clip => False);
               return;
            end if;
            if Touched.Empty then
               return;
            end if;
            --  Tiling: the cells, clipped to the painted shape, form an
            --  isolated group composited with the paint's alpha and mode.
            declare
               Cell_Base : constant Geometry.Matrix := Geometry.Multiply (P.Matrix, Current);
               Inv       : Geometry.Matrix;
               Valid     : Boolean;
               Lo_X, Hi_X, Lo_Y, Hi_Y : Long_Float;
               Box       : constant Scan.Pixel_Box := Touched;
               Cell_Colour : constant RGB := To_Rgb (Colour);
            begin
               Geometry.Invert (Cell_Base, Inv, Valid);
               if not Valid or else not Finite (Cell_Base) then
                  return;
               end if;
               --  Pattern-space bounds of the painted device box.
               declare
                  Corners : constant array (1 .. 4) of Geometry.Point :=
                    [Geometry.Apply (Inv, (Long_Float (Area.X0 + Box.X0), Long_Float (Area.Y0 + Box.Y0))),
                     Geometry.Apply (Inv, (Long_Float (Area.X0 + Box.X1 + 1), Long_Float (Area.Y0 + Box.Y0))),
                     Geometry.Apply (Inv, (Long_Float (Area.X0 + Box.X1 + 1), Long_Float (Area.Y0 + Box.Y1 + 1))),
                     Geometry.Apply (Inv, (Long_Float (Area.X0 + Box.X0), Long_Float (Area.Y0 + Box.Y1 + 1)))];
               begin
                  Lo_X := Corners (1).X;
                  Hi_X := Corners (1).X;
                  Lo_Y := Corners (1).Y;
                  Hi_Y := Corners (1).Y;
                  for C of Corners loop
                     Lo_X := Long_Float'Min (Lo_X, C.X);
                     Hi_X := Long_Float'Max (Hi_X, C.X);
                     Lo_Y := Long_Float'Min (Lo_Y, C.Y);
                     Hi_Y := Long_Float'Max (Hi_Y, C.Y);
                  end loop;
               end;
               declare
                  --  Cells K with [B0 + K S, B1 + K S] meeting [Lo, Hi].
                  procedure Span (B0, B1, S, Lo, Hi : Long_Float; First, Last : out Long_Float) is
                  begin
                     if S > 0.0 then
                        First := Long_Float'Ceiling ((Lo - B1) / S);
                        Last := Long_Float'Floor ((Hi - B0) / S);
                     else
                        First := Long_Float'Ceiling ((Hi - B0) / S);
                        Last := Long_Float'Floor ((Lo - B1) / S);
                     end if;
                  end Span;
                  I0, I1, J0, J1 : Long_Float;
               begin
                  Span (P.BBox (1), P.BBox (3), P.X_Step, Lo_X, Hi_X, I0, I1);
                  Span (P.BBox (2), P.BBox (4), P.Y_Step, Lo_Y, Hi_Y, J0, J1);
                  if I1 < I0 or else J1 < J0 then
                     return;
                  end if;
                  if (I1 - I0 + 1.0) * (J1 - J0 + 1.0)
                    > Long_Float (Op.Profile.Pattern_Tiles) - Long_Float (Tiles_Used)
                  then
                     Limit;
                     return;
                  end if;
                  Tiles_Used := Tiles_Used + Long_Long_Integer ((I1 - I0 + 1.0) * (J1 - J0 + 1.0));
                  Push_Scratch_Clip;
                  if Result /= Success then
                     return;
                  end if;
                  Push_Layer (True, False, Alpha, Item.Blend, Mask);
                  if Result /= Success then
                     Drop_Mask;
                     return;
                  end if;
                  for J in Long_Long_Integer (J0) .. Long_Long_Integer (J1) loop
                     for I in Long_Long_Integer (I0) .. Long_Long_Integer (I1) loop
                        declare
                           Cell  : constant Geometry.Matrix :=
                             Geometry.Multiply ((1.0, 0.0, 0.0, 1.0, Long_Float (I) * P.X_Step,
                                                 Long_Float (J) * P.Y_Step), Cell_Base);
                           Saved : constant Geometry.Matrix := Current;
                        begin
                           Cover_Box (Cell, P.BBox (1), P.BBox (2), P.BBox (3), P.BBox (4));
                           if Result = Success then
                              Push_Scratch_Clip;
                           end if;
                           if Result = Success then
                              Current := Cell;
                              Run (False, P.Program.First, P.Program.Count, P.Uncoloured, Cell_Colour);
                              Current := Saved;
                              Drop_Mask;
                           end if;
                        end;
                        exit when Result /= Success;
                     end loop;
                     exit when Result /= Success;
                  end loop;
                  if Result = Success then
                     Pop_Layer (Paint => True);
                  else
                     Pop_Layer (Paint => False);
                  end if;
                  Drop_Mask;
               end;
            end;
         end;
      end Paint_Path;

      --  Paints an image over the unit square of the command's user space.
      --  Coverage of the square uses the ordinary sample grid; the colour of
      --  a pixel is the image sampled at the pixel center (nearest sample,
      --  or bilinear when /Interpolate is true), so tiles match whole renders.
      procedure Draw_Image (Item : DC.Command; Override : Boolean; Override_Colour : RGB) is
         M     : constant Geometry.Matrix := Geometry.Multiply (Item.Transform, Current);
         Inv   : Geometry.Matrix;
         Valid : Boolean;
         Image : constant Images.Image_Access := Image_Cache.Get (Data.Images (Item.Image));
         Fill  : constant RGB := (if Override then Override_Colour else To_Rgb (Item.Fill_Colour));
         Mask  : Float_Access;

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
         declare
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
                           U      : constant Long_Float := Center.X;
                           V      : constant Long_Float := Center.Y;
                           Smooth : constant Boolean := Image.Interpolate;
                           C      : RGB;
                           A      : Float := 1.0;
                           Shape, Opacity : Float;
                        begin
                           if Image.Stencil then
                              C := Fill;
                              A := Sample (Image.Alpha, Image.Width, Image.Height, 1, 1, U, V, Smooth);
                           else
                              C := (Sample (Image.Colour, Image.Width, Image.Height, 3, 1, U, V, Smooth),
                                    Sample (Image.Colour, Image.Width, Image.Height, 3, 2, U, V, Smooth),
                                    Sample (Image.Colour, Image.Width, Image.Height, 3, 3, U, V, Smooth));
                              if Image.Alpha /= null then
                                 A := Sample (Image.Alpha, Image.Width, Image.Height, 1, 1, U, V, Smooth);
                              end if;
                           end if;
                           if Image.Mask /= null then
                              A := A * Sample (Image.Mask, Image.Mask_Width, Image.Mask_Height, 1, 1, U, V,
                                               Image.Mask_Interpolate);
                           end if;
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
         end;
      end Draw_Image;

      procedure Push_Clip (Item : DC.Command) is
      begin
         Coverage (Item, False, Item.Rule);
         if Result /= Success then
            return;
         end if;
         Push_Scratch_Clip;
      end Push_Clip;

      procedure Run (From_Main : Boolean; First, Count : Natural; Override : Boolean; Override_Colour : RGB) is
         Clip_Depth : constant Natural := Natural (Clips.Length);
      begin
         for K in First .. First + Count - 1 loop
            Op.Charge (16, Result);
            exit when Result /= Success;
            declare
               Item : constant DC.Command := (if From_Main then Data.Commands (K) else Data.Programs (K));
            begin
               case Item.Kind is
                  when DC.Fill_Path =>
                     Paint_Path (Item, False, Override, Override_Colour);
                  when DC.Stroke_Path =>
                     Paint_Path (Item, True, Override, Override_Colour);
                  when DC.Fill_And_Stroke_Path =>
                     Paint_Path (Item, False, Override, Override_Colour);
                     if Result = Success then
                        Paint_Path (Item, True, Override, Override_Colour);
                     end if;
                  when DC.Push_Clip =>
                     Push_Clip (Item);
                  when DC.Pop_Clip =>
                     for N in 1 .. Item.Count loop
                        exit when Natural (Clips.Length) <= Clip_Depth;   --  never below the program's entry
                        Drop_Mask;
                     end loop;
                  when DC.Draw_Image =>
                     Draw_Image (Item, Override, Override_Colour);
                  when DC.Paint_Shading =>
                     declare
                        Mask : Float_Access;
                     begin
                        Mask_For (Item.Soft_Mask, Mask);
                        if Result = Success then
                           Paint_Shaded (Data.Shadings (Item.Shading), Geometry.Multiply (Item.Transform, Current),
                                         Float (Item.Fill_Alpha), Mask, Item.Blend, Item.Alpha_Is_Shape,
                                         Use_Background => False, Whole_Clip => True);
                        end if;
                     end;
                  when DC.Begin_Group =>
                     declare
                        Mask : Float_Access;
                     begin
                        Mask_For (Item.Soft_Mask, Mask);
                        if Result = Success then
                           Push_Layer (Item.Isolated, Item.Knockout, Float (Item.Fill_Alpha), Item.Blend, Mask);
                        end if;
                     end;
                  when DC.End_Group =>
                     Pop_Layer;
                  when DC.Begin_Annotation =>
                     --  NoZoom (ISO 32000-2 12.5.3): the appearance keeps the size it has at
                     --  magnification 1 (72 dpi per canonical unit), about its /Rect's
                     --  upper-left corner. The magnification is the device transform's.
                     if Item.Fixed_Size and then From_Main and then not In_Fixed then
                        declare
                           Zoom : constant Long_Float :=
                             Ada.Numerics.Long_Elementary_Functions.Sqrt
                               (abs (Device.A * Device.D - Device.B * Device.C));
                        begin
                           if Zoom > 0.0 then
                              declare
                                 F : constant Long_Float := 1.0 / Zoom;
                                 S : constant Geometry.Matrix :=
                                   (A => F, B => 0.0, C => 0.0, D => F,
                                    E => Item.Anchor.X * (1.0 - F), F => Item.Anchor.Y * (1.0 - F));
                              begin
                                 Unzoomed := Current;
                                 Current := Geometry.Multiply (S, Current);
                                 In_Fixed := True;
                              end;
                           end if;
                        end;
                     end if;
                  when DC.End_Annotation =>
                     if In_Fixed and then From_Main then
                        Current := Unzoomed;
                        In_Fixed := False;
                     end if;
                  when DC.Begin_Form | DC.End_Form | DC.Text_Run
                     | DC.Begin_Marked_Content | DC.End_Marked_Content
                     | DC.Marked_Point =>
                     null;   --  structure only; a text run's glyphs follow it as path commands
               end case;
            end;
            exit when Result /= Success;
         end loop;
         while Result = Success and then Natural (Clips.Length) > Clip_Depth loop
            Drop_Mask;
         end loop;
      end Run;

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

end Pdflib.Internal.Render_Engine;
