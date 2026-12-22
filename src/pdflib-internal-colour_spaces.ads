with Pdflib.Display_Commands;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;

--  @summary
--  Resolution of colour spaces and conversion of colour values.
--
--  @description
--  Supported families: DeviceGray, DeviceRGB and DeviceCMYK (also by
--  resource name and as one-element arrays, with DefaultGray, DefaultRGB and
--  DefaultCMYK resource overrides applied when present); CalGray, CalRGB and
--  Lab (WhitePoint, BlackPoint, Gamma, Matrix and Range validated);
--  ICCBased through /Alternate (a supported space with N components) or the
--  device space of /N (the profile is never applied: ICC flag); Indexed over
--  any of these (hival 0 .. 255, lookup string or stream of at least
--  (hival + 1) * N bytes); and Pattern, with or without an underlying space
--  for uncoloured patterns, where the caller allows it. Inline images accept
--  the abbreviations G, RGB, CMYK and I. Separation and DeviceN are
--  Unsupported_Feature (V1 does not map spot colours). Resource indirection
--  is bounded (cycle-safe) and resolved through the caller's traversal.
--
--  Calibrated values are converted to the output sRGB: CalGray and CalRGB by
--  their gamma and matrix to CIE XYZ, Lab by the CIE formulas relative to its
--  WhitePoint; then a linear black-point compensation (XYZ - BP) * W / (W -
--  BP), Bradford chromatic adaptation from the WhitePoint to D65, the IEC
--  61966-2-1 matrix, clipping to [0, 1] and the sRGB transfer curve. There is
--  no rendering-intent handling and no gamut mapping beyond clipping.
package Pdflib.Internal.Colour_Spaces is

   package DC renames Pdflib.Display_Commands;

   type Family_Kind is (Device, Cal_Gray, Cal_RGB, Lab);

   type Triple is array (1 .. 3) of Long_Float;
   type Matrix_Values is array (1 .. 9) of Long_Float;
   type Range_Values is array (1 .. 4) of Long_Float;

   type Space is record
      Family     : Family_Kind := Device;                    --  of the colour values (or of the base)
      Device     : DC.Colour_Space_Kind := DC.Device_Gray;   --  Device family: the space; others: 1 or 3 components
      Indexed    : Boolean := False;
      Hival      : Natural := 0;
      Lookup     : Byte_Array (1 .. 1024) := [others => 0];
      ICC        : Boolean := False;   --  an ICC profile was not applied
      Pattern    : Boolean := False;   --  the Pattern space
      Has_Base   : Boolean := False;   --  Pattern with an underlying space (described by the fields above)
      White      : Triple := [0.9505, 1.0, 1.089];
      Black      : Triple := [0.0, 0.0, 0.0];
      Gamma      : Triple := [1.0, 1.0, 1.0];
      Matrix     : Matrix_Values := [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0];
      Lab_Range  : Range_Values := [-100.0, 100.0, -100.0, 100.0];
   end record;

   --  Components of the base space (of Indexed or Pattern).
   function Base_Components (Item : Space) return Positive is
     (case Item.Device is when DC.Device_Gray => 1, when DC.Device_RGB => 3, when DC.Device_CMYK => 4);

   --  Retained name (phase 10 callers).
   function Device_Components (Item : Space) return Positive renames Base_Components;

   --  Numeric components of a colour value in Item: 1 for Indexed, those of
   --  the underlying space for Pattern (0 for a coloured-pattern space).
   function Components (Item : Space) return Natural is
     (if Item.Pattern then (if Item.Has_Base then Base_Components (Item) else 0)
      elsif Item.Indexed then 1 else Base_Components (Item));

   --  Resolves a colour-space value (name or array).
   --  @param Walk Traversal for references and stream data.
   --  @param Value The operand or /ColorSpace value.
   --  @param Resources The resource dictionary for named and default spaces.
   --  @param Inline Whether inline-image abbreviations are legal.
   --  @param Item The space.
   --  @param Result Success, Invalid_Document or Unsupported_Feature.
   --  @param Allow_Pattern Whether the Pattern family is legal (cs/CS only).
   procedure Resolve
     (Walk          : in out Resolver.Traversal;
      Value         : Objects.Object;
      Resources     : Objects.Object;
      Inline        : Boolean;
      Item          : out Space;
      Result        : out Status;
      Allow_Pattern : Boolean := False);

   --  The space selected by g/rg/k (the device space or its Default override).
   procedure Device_Space
     (Walk      : in out Resolver.Traversal;
      Kind      : DC.Colour_Space_Kind;
      Resources : Objects.Object;
      Item      : out Space;
      Result    : out Status);

   --  Clamps component K of a value in Item (not Indexed, not a bare Pattern) to its range.
   function Clamp_Component (Item : Space; K : Positive; Value : Long_Float) return Long_Float;

   --  The default image Decode range of component K (not Indexed).
   procedure Default_Decode (Item : Space; K : Positive; Low, High : out Long_Float);

   --  The output colour of numeric components (clamped) of a non-Indexed
   --  space: device colours unchanged, calibrated colours as DeviceRGB.
   function To_Colour (Item : Space; Values : DC.Component_Array) return DC.Colour;

   --  The output colour of an Indexed entry (Index clamped to 0 .. Hival).
   function Lookup_Colour (Item : Space; Index : Natural) return DC.Colour
   with Pre => Item.Indexed;

   --  The initial colour of a space (black, or index 0).
   function Initial_Colour (Item : Space) return DC.Colour;

end Pdflib.Internal.Colour_Spaces;
