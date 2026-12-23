with Ada.Containers.Vectors;

--  @summary
--  ICC profiles (ISO 15076-1, versions 2 and 4) read for colour conversion.
--
--  @description
--  Reads the device-to-PCS transforms of an input, display, output or
--  colour-space profile whose data colour space is GRAY, RGB or CMYK and
--  whose connection space is XYZ or Lab: the A2B0 (perceptual), A2B1
--  (colorimetric) and A2B2 (saturation) tags present, as lut8 (mft1), lut16
--  (mft2) or lutAtoB (mAB ), chosen by rendering intent with the ICC.1
--  fallbacks (an absent A2B1 or A2B2 uses A2B0; an absent A2B0 the tag
--  there is); else
--  for RGB the rXYZ/gXYZ/bXYZ matrix with rTRC/gTRC/bTRC, for GRAY the
--  kTRC. Curves are curv (identity, gamma or a table) or para (function
--  types 0 to 4). Every offset, size, count and table is checked against
--  the profile's bytes before use; grids and tables are bounded by the
--  caller's sample ceiling. Nothing in a profile is executed: the transform
--  is a fixed pipeline of curves, matrices and multilinear table lookup.
--
--  The result is CIE XYZ relative to the D50 connection-space white: a Lab
--  connection space is converted with that white. For absolute colorimetric
--  the colorimetric result is scaled by the media white point (wtpt) over
--  D50, as ICC.1 defines it; a profile without wtpt uses D50 (no change).
--
--  Output_Profile reads the other direction of an RGB display or output
--  profile, for converting rendered colour to a caller's device: the
--  B2A0/B2A1/B2A2 tags (lut8, lut16 or lutBtoA (mBA )) by the same intent
--  rules, else the inverse of its rXYZ/gXYZ/bXYZ matrix and TRCs.
package Pdflib.Internal.ICC is

   --  Largest data colour space read (CMYK).
   Max_Channels : constant := 4;

   type Channel_Values is array (1 .. Max_Channels) of Long_Float;

   type XYZ is array (1 .. 3) of Long_Float;

   --  The D50 connection-space white.
   D50 : constant XYZ := [0.9642, 1.0, 0.8249];

   type Profile is private;

   --  The four ICC rendering intents.
   --  @enum Perceptual A2B0.
   --  @enum Relative_Colorimetric A2B1, relative to the media white.
   --  @enum Saturation A2B2.
   --  @enum Absolute_Colorimetric A2B1 scaled by the media white point.
   type Intent is (Perceptual, Relative_Colorimetric, Saturation, Absolute_Colorimetric);

   --  The intent a PDF rendering intent name means; Relative_Colorimetric for
   --  an unknown name, as ISO 32000-2 §8.6.5.8 says.
   --  @param Name The name's text.
   --  @return The intent.
   function Intent_Of (Name : String) return Intent;

   --  Why a profile cannot be used.
   --  @enum Usable The transform was read.
   --  @enum Malformed The bytes break ISO 15076-1.
   --  @enum Unsupported A valid profile outside what is read (a device link,
   --  an abstract or named-colour profile, another data colour space, no
   --  usable transform).
   --  @enum Mismatch Its data colour space does not have Channels components.
   --  @enum Too_Large A grid or table exceeds the sample ceiling.
   type Outcome is (Usable, Malformed, Unsupported, Mismatch, Too_Large);

   --  Reads a profile.
   --  @param Data The profile's bytes.
   --  @param Channels The components the PDF space declares (/N: 1, 3 or 4).
   --  @param Max_Samples Ceiling on table entries (grid points times outputs,
   --  plus curve entries).
   --  @param Item The profile, when Result is Usable.
   --  @param Result What was read.
   procedure Parse
     (Data        : Byte_Array;
      Channels    : Positive;
      Max_Samples : Natural;
      Item        : out Profile;
      Result      : out Outcome)
   with Pre => Channels in 1 | 3 | 4;

   --  @param Item A usable profile.
   --  @return Its number of input channels.
   function Channels (Item : Profile) return Positive;

   --  @param Item A usable profile.
   --  @return Entries held (for accounting).
   function Size (Item : Profile) return Natural;

   --  Converts device values (clamped to [0, 1]) to XYZ relative to D50.
   --  @param Item A usable profile.
   --  @param Values Its Channels (Item) components.
   --  @param Which The rendering intent.
   --  @return The connection-space colour.
   function To_XYZ
     (Item : Profile; Values : Channel_Values; Which : Intent := Relative_Colorimetric) return XYZ;

   --  The device side of an RGB display or output profile.
   type Output_Profile is private;

   --  Reads an RGB profile for output (Outcome as for Parse; Mismatch when
   --  its data colour space is not RGB).
   --  @param Data The profile's bytes.
   --  @param Max_Samples Ceiling on table entries.
   --  @param Item The profile, when Result is Usable.
   --  @param Result What was read.
   procedure Parse_Output
     (Data        : Byte_Array;
      Max_Samples : Natural;
      Item        : out Output_Profile;
      Result      : out Outcome);

   type RGB is array (1 .. 3) of Long_Float;

   --  Converts XYZ relative to D50 to the profile's device RGB, each in
   --  [0, 1].
   --  @param Item A usable output profile.
   --  @param Colour The connection-space colour.
   --  @param Which The rendering intent.
   --  @return The device colour.
   function From_XYZ (Item : Output_Profile; Colour : XYZ; Which : Intent := Relative_Colorimetric) return RGB;

   --  @param Item A usable profile.
   --  @return The cost of one conversion, in table reads (for accounting).
   function Cost (Item : Profile) return Positive;

private

   package Float_Vectors is new Ada.Containers.Vectors (Positive, Long_Float);

   type Curve_Kind is (Identity, Gamma, Table, Parametric);

   --  A one-dimensional curve: gamma, parametric parameters or a table of
   --  Count entries at Floats (First ..), all on [0, 1].
   type Curve is record
      Kind   : Curve_Kind := Identity;
      Kind_P : Natural := 0;   --  parametric function type
      P      : Channel_Values := [others => 0.0];   --  g a b c (d e f in Q)
      Q      : XYZ := [others => 0.0];
      First  : Positive := 1;
      Count  : Natural := 0;
   end record;

   type Curve_Set is array (1 .. Max_Channels) of Curve;

   type Matrix is array (1 .. 12) of Long_Float;   --  3 x 3 then the offsets

   type Transform_Kind is (Gray_TRC, Matrix_TRC, Lut);
   type Size_Set is array (1 .. Max_Channels) of Positive;
   --  One direction of one tag: device to connection space (A2Bx, or the
   --  TRCs and matrix), or connection space to device (B2Ax).
   type Transform is record
      Kind      : Transform_Kind := Gray_TRC;
      Legacy    : Boolean := False;   --  lut16 Lab encoding (L* 100 at 0xFF00)
      Lut8      : Boolean := False;   --  lut8 encodings
      --  Gray and matrix: TRCs and the colorant matrix.
      TRC       : Curve_Set;
      Colorants : Matrix := [others => 0.0];
      --  Lut: A curves, grid, M curves, matrix, B curves (absent stages identity).
      A_Curves  : Curve_Set;
      Has_Grid  : Boolean := False;
      Grid      : Size_Set := [others => 1];
      Grid_At   : Positive := 1;    --  grid entries at Floats (Grid_At ..), 3 per point
      M_Curves  : Curve_Set;
      Has_Matrix : Boolean := False;
      Mix       : Matrix := [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0];
      B_Curves  : Curve_Set;
      Lut_Matrix : Boolean := False;  --  lut8/lut16 3 x 3 matrix applied (B2A with an XYZ connection space)
      B_To_A    : Boolean := False;   --  lutBtoA: B curves, matrix, M curves, grid, A curves
   end record;
   --  The three lookup tags of an intent.
   type Tag_Slot is (Slot_0, Slot_1, Slot_2);
   type Transform_Set is array (Tag_Slot) of Transform;
   type Presence is array (Tag_Slot) of Boolean;
   type Profile is record
      Inputs    : Positive := 1;
      Lab_PCS   : Boolean := False;
      Floats    : Float_Vectors.Vector;
      Forward   : Transform_Set;
      Present   : Presence := [others => False];
      White     : XYZ := D50;        --  the media white point
   end record;
   type Output_Profile is record
      Lab_PCS   : Boolean := False;
      Floats    : Float_Vectors.Vector;
      Backward  : Transform_Set;     --  B2Ax, or Matrix_TRC to invert
      Present   : Presence := [others => False];
      White     : XYZ := D50;
      Inverse   : Matrix := [others => 0.0];   --  the colorant matrix inverted (Matrix_TRC)
   end record;
end Pdflib.Internal.ICC;
