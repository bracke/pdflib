with Ada.Containers.Vectors;

--  @summary
--  ICC profiles (ISO 15076-1, versions 2 and 4) read for colour conversion.
--
--  @description
--  Reads the device-to-PCS transform of an input, display, output or
--  colour-space profile whose data colour space is GRAY, RGB or CMYK and
--  whose connection space is XYZ or Lab: the A2B1 (relative colorimetric)
--  tag, else A2B0, as lut8 (mft1), lut16 (mft2) or lutAtoB (mAB ); else
--  for RGB the rXYZ/gXYZ/bXYZ matrix with rTRC/gTRC/bTRC, for GRAY the
--  kTRC. Curves are curv (identity, gamma or a table) or para (function
--  types 0 to 4). Every offset, size, count and table is checked against
--  the profile's bytes before use; grids and tables are bounded by the
--  caller's sample ceiling. Nothing in a profile is executed: the transform
--  is a fixed pipeline of curves, matrices and multilinear table lookup.
--
--  The result is CIE XYZ relative to the D50 connection-space white
--  (relative colorimetric): a Lab connection space is converted with that
--  white, and the media white point is not applied.
package Pdflib.Internal.ICC is

   --  Largest data colour space read (CMYK).
   Max_Channels : constant := 4;

   type Channel_Values is array (1 .. Max_Channels) of Long_Float;

   type XYZ is array (1 .. 3) of Long_Float;

   --  The D50 connection-space white.
   D50 : constant XYZ := [0.9642, 1.0, 0.8249];

   type Profile is private;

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
   --  @return The connection-space colour.
   function To_XYZ (Item : Profile; Values : Channel_Values) return XYZ;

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

   type Profile is record
      Kind      : Transform_Kind := Gray_TRC;
      Inputs    : Positive := 1;
      Lab_PCS   : Boolean := False;
      Legacy    : Boolean := False;   --  lut16 Lab encoding (L* 100 at 0xFF00)
      Lut8      : Boolean := False;   --  lut8 encodings
      Floats    : Float_Vectors.Vector;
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
   end record;

end Pdflib.Internal.ICC;
