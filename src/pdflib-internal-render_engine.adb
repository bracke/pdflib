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

   --  ColorDodge.
   function Dodge (Cb, Cs : Float) return Float is
   begin
      if Cb <= 0.0 then
         return 0.0;
      elsif Cs >= 1.0 then
         return 1.0;
      else
         return Float'Min (1.0, Cb / (1.0 - Cs));
      end if;
   end Dodge;

   --  ColorBurn.
   function Burn (Cb, Cs : Float) return Float is
   begin
      if Cb >= 1.0 then
         return 1.0;
      elsif Cs <= 0.0 then
         return 0.0;
      else
         return 1.0 - Float'Min (1.0, (1.0 - Cb) / Cs);
      end if;
   end Burn;

   --  SoftLight.
   function Soft_Light (Cb, Cs : Float) return Float is
   begin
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
   end Soft_Light;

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
            return Dodge (Cb, Cs);
         when DC.Color_Burn =>
            return Burn (Cb, Cs);
         when DC.Hard_Light =>
            return Hard_Light (Cb, Cs);
         when DC.Soft_Light =>
            return Soft_Light (Cb, Cs);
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
      Result     : out Status;
      Pass       : Natural := 0) is separate;

   procedure Execute_Plates
     (Data       : Display_Data.Snapshot;
      Device     : Geometry.Matrix;
      Area       : Scan.Region;
      Grid       : Scan.Grid_Size;
      Background : Colour;
      Pixels     : in out Float_Array;
      Op         : in out Budgets.Operation;
      Result     : out Status) is separate;

end Pdflib.Internal.Render_Engine;
