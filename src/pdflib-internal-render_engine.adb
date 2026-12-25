with Ada.Numerics.Long_Elementary_Functions;
with Ada.Containers.Vectors;
with Ada.Numerics.Elementary_Functions;
with Ada.Unchecked_Deallocation;
with Interfaces;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Internal.Colour_Spaces.Plates;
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
   use type Pdflib.Display_Commands.Blending_Space;
   use type Pdflib.Internal.Display_Data.Pattern_Kind;
   use type Pdflib.Internal.Display_Data.Mask_Kind;
   use type Pdflib.Internal.Functions.Function_Id;
   use type Pdflib.Geometry.Matrix;

   package DC renames Pdflib.Display_Commands;
   package DD renames Pdflib.Internal.Display_Data;
   package CP renames Pdflib.Internal.Colour_Spaces.Plates;
   package Math renames Ada.Numerics.Elementary_Functions;

   procedure Free_Floats is new Ada.Unchecked_Deallocation (Float_Array, Float_Access);

   procedure Free (Item : in out Float_Access) is
   begin
      Free_Floats (Item);
   end Free;

   procedure Free_Map is new Ada.Unchecked_Deallocation (Transfer_Map, Transfer_Map_Access);

   procedure Free (Item : in out Transfer_Map_Access) is
   begin
      Free_Map (Item);
   end Free;

   procedure Apply_Transfers (Data : Display_Data.Snapshot; Transfers : Transfer_Map; Pixels : in out Float_Array) is
   begin
      for K in 0 .. Pixels'Length / 4 - 1 loop
         declare
            Id   : constant Natural := Transfers (Transfers'First + K);
            Base : constant Natural := Pixels'First + 4 * K;
            A    : constant Float := Pixels (Base + 3);
         begin
            if Id /= 0 and then A > 0.0 then
               for C in 0 .. 2 loop
                  Pixels (Base + C) :=
                    A * Display_Data.Apply (Data.Transfers (Id).Curves (C + 1), Pixels (Base + C) / A);
               end loop;
            end if;
         end;
      end loop;
   end Apply_Transfers;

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

   --  sRGB component to linear light and back (IEC 61966-2-1).
   function Linear (V : Float) return Float is
     (if V <= 0.04045 then V / 12.92 else Math."**" ((V + 0.055) / 1.055, 2.4));

   function Encoded (V : Float) return Float is
     (if V <= 0.0031308 then V * 12.92 else 1.055 * Math."**" (V, 1.0 / 2.4) - 0.055);

   --  Cyan, magenta, yellow and black tints.
   type Process_Values is array (1 .. 4) of Float;

   --  The sRGB colour of process tints: through Data's DeviceCMYK profile,
   --  else naively, (1 - c) (1 - k) for red and likewise.
   function Shown_Process (Data : Display_Data.Snapshot; Tints : Process_Values) return RGB is
      use type Functions.Profile_Id;
   begin
      if Functions.Device_CMYK (Data.Functions) = Functions.No_Profile then
         return ((1.0 - Tints (1)) * (1.0 - Tints (4)), (1.0 - Tints (2)) * (1.0 - Tints (4)),
                 (1.0 - Tints (3)) * (1.0 - Tints (4)));
      end if;
      declare
         CMYK : constant Colour_Spaces.Space :=
           (Family => Colour_Spaces.Device, Device => DC.Device_CMYK,
            Profile => Functions.Device_CMYK (Data.Functions), others => <>);
         C    : constant DC.Colour :=
           Colour_Spaces.To_Colour (CMYK, Data.Functions,
                                    [Long_Float (Tints (1)), Long_Float (Tints (2)), Long_Float (Tints (3)),
                                     Long_Float (Tints (4)), others => 0.0]);
      begin
         return (Float (C.Components (1)), Float (C.Components (2)), Float (C.Components (3)));
      end;
   end Shown_Process;

   --  C multiplied in linear light by spot colour (R, G, B).
   function Times (C : RGB; R, G, B : Float) return RGB is
     ((Encoded (Linear (C.R) * Linear (R)), Encoded (Linear (C.G) * Linear (G)), Encoded (Linear (C.B) * Linear (B))));

   --  Red, green and blue of a straight colour.
   type Channels is array (0 .. 2) of Float;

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

   subtype Separable_Mode is DC.Blend_Mode range DC.Normal .. DC.Exclusion;

   function Blend (Mode : Separable_Mode; Cb, Cs : Float) return Float is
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
   --  Non-separable blend functions (ISO 32000-2 11.3.5.3), on RGB

   function Lum (C : Channels) return Float is (0.3 * C (0) + 0.59 * C (1) + 0.11 * C (2));

   function Smallest (C : Channels) return Float is (Float'Min (C (0), Float'Min (C (1), C (2))));
   function Largest (C : Channels) return Float is (Float'Max (C (0), Float'Max (C (1), C (2))));

   function Sat (C : Channels) return Float is (Largest (C) - Smallest (C));

   --  ClipColor: brings the components into [0, 1] keeping the luminosity.
   --  N and X are taken on entry, as in the standard's definition.
   function Clip_Colour (C : Channels) return Channels is
      L : constant Float := Lum (C);
      N : constant Float := Smallest (C);
      X : constant Float := Largest (C);
      R : Channels := C;
   begin
      if N < 0.0 and then L - N > 0.0 then
         for K in R'Range loop
            R (K) := L + (R (K) - L) * L / (L - N);
         end loop;
      end if;
      if X > 1.0 and then X - L > 0.0 then
         for K in R'Range loop
            R (K) := L + (R (K) - L) * (1.0 - L) / (X - L);
         end loop;
      end if;
      return [for K in R'Range => Clip_Unit (R (K))];   --  rounding residue only
   end Clip_Colour;

   function Set_Lum (C : Channels; L : Float) return Channels is
      D : constant Float := L - Lum (C);
   begin
      return Clip_Colour ([C (0) + D, C (1) + D, C (2) + D]);
   end Set_Lum;

   --  Indices of the smallest, middle and largest components (ties keep index order).
   type Order is record
      Lo, Mid, Hi : Natural range 0 .. 2 := 0;
   end record;

   function Order_Of (C : Channels) return Order is
   begin
      if C (0) <= C (1) then
         if C (1) <= C (2) then
            return (0, 1, 2);
         elsif C (0) <= C (2) then
            return (0, 2, 1);
         else
            return (2, 0, 1);
         end if;
      elsif C (0) <= C (2) then
         return (1, 0, 2);
      elsif C (1) <= C (2) then
         return (1, 2, 0);
      else
         return (2, 1, 0);
      end if;
   end Order_Of;

   function Set_Sat (C : Channels; S : Float) return Channels is
      O : constant Order := Order_Of (C);
      R : Channels := [others => 0.0];
   begin
      if C (O.Hi) > C (O.Lo) then
         R (O.Mid) := (C (O.Mid) - C (O.Lo)) * S / (C (O.Hi) - C (O.Lo));
         R (O.Hi) := S;
      end if;
      return R;
   end Set_Sat;

   function Blend (Mode : DC.Blend_Mode; Cb, Cs : Channels) return Channels is
   begin
      case Mode is
         when Separable_Mode =>
            return [for K in Channels'Range => Blend (Mode, Cb (K), Cs (K))];
         when DC.Hue =>
            return Set_Lum (Set_Sat (Cs, Sat (Cb)), Lum (Cb));
         when DC.Saturation =>
            return Set_Lum (Set_Sat (Cb, Sat (Cs)), Lum (Cb));
         when DC.Color =>
            return Set_Lum (Cs, Lum (Cb));
         when DC.Luminosity =>
            return Set_Lum (Cb, Lum (Cs));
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
      Space       : DC.Blending_Space := DC.Inherited;   --  the space composited in (SPECIFICATION D39)
      Converted   : Float_Access;   --  on the plates: the group composited in RGB, for its process plates
      Black       : Natural := 0;   --  the BG and UCR set converting Converted to CMYK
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
      Transfers  : Transfer_Map_Access;
      Conditions : Optional_Content_States.Flags_Access;
      Op         : in out Budgets.Operation;
      Result     : out Status;
      Pass       : Natural := 0;
      Overprint  : Boolean := True) is separate;

   procedure Execute_Plates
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
      Overprint  : Boolean := True) is separate;

end Pdflib.Internal.Render_Engine;
