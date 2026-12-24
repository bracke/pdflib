with Pdflib.Display_Commands;
with Pdflib.Internal.Functions;
with Pdflib.Internal.ICC;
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
--  ICCBased through its profile (Pdflib.Internal.ICC: matrix/TRC and lookup
--  table profiles of GRAY, RGB and CMYK data, relative colorimetric to
--  sRGB), kept in the caller's store; a profile that cannot be used falls
--  back to /Alternate (a supported space with N components) or the device
--  space of /N, with a warning and the ICC flag; Indexed over
--  any of these (hival 0 .. 255, lookup string or stream of at least
--  (hival + 1) * N bytes); and Pattern, with or without an underlying space
--  for uncoloured patterns, where the caller allows it. Inline images accept
--  the abbreviations G, RGB, CMYK and I. Resource indirection is bounded
--  (cycle-safe) and resolved through the caller's traversal.
--
--  Separation and DeviceN (with or without an attributes dictionary; at most
--  Max_Components colorants) are drawn as a composite device without those
--  inks draws them: the tint transform, a function of types 0, 2 or 3 parsed
--  into the caller's store (Type 4 is never run: Unsupported_Feature), maps
--  the tints to the alternate space, which may be any space above except
--  Indexed and Pattern. The colorant names select nothing else, except that a
--  Separation /None, or a DeviceN of only None, never marks the page
--  (No_Marks); /All is drawn through its tint transform like any colorant.
--  An Indexed space may have one as its base, as may an uncoloured pattern.
--
--  Calibrated values are converted to the output sRGB: CalGray and CalRGB by
--  their gamma and matrix to CIE XYZ, Lab by the CIE formulas relative to its
--  WhitePoint; then a linear black-point compensation (XYZ - BP) * W / (W -
--  BP), Bradford chromatic adaptation from the WhitePoint to D65, the IEC
--  61966-2-1 matrix, clipping to [0, 1] and the sRGB transfer curve. There is
--  no rendering-intent handling and no gamut mapping beyond clipping.
--
--  DeviceCMYK that the fields describe (directly or as a base, alternate or
--  fallback) and that no DefaultCMYK replaced takes the store's OutputIntent
--  profile (Functions.Device_CMYK) when it has one, and is then converted like
--  an ICCBased CMYK space (SPECIFICATION D30).
package Pdflib.Internal.Colour_Spaces is

   package DC renames Pdflib.Display_Commands;
   use type DC.Colour_Space_Kind;
   use type Functions.Profile_Id;

   type Family_Kind is (Device, Cal_Gray, Cal_RGB, Lab);

   --  Most components of a colour value (the DeviceN colorants allowed).
   Max_Components : constant := 8;

   --  A colour value: the first Components (Item) entries are used.
   type Value_Array is array (1 .. Max_Components) of Long_Float;

   type Triple is array (1 .. 3) of Long_Float;
   type Matrix_Values is array (1 .. 9) of Long_Float;
   type Range_Values is array (1 .. 4) of Long_Float;

   --  What a component of a tinted space marks in the overprint simulation (SPECIFICATION D33):
   --  None (0), the process colorants Cyan, Magenta, Yellow and Black (1 .. 4), All (5), the spot
   --  plates of the caller's store (First_Spot .. Last_Spot) or no plate (Unplated: the store's plates
   --  were all taken).
   type Colorant_Code is range 0 .. 6 + Functions.Max_Spots;

   No_Colorant   : constant Colorant_Code := 0;
   All_Colorants : constant Colorant_Code := 5;
   First_Spot    : constant Colorant_Code := 6;
   Last_Spot     : constant Colorant_Code := 5 + Functions.Max_Spots;
   Unplated      : constant Colorant_Code := 6 + Functions.Max_Spots;

   type Colorant_Codes is array (1 .. Max_Components) of Colorant_Code;

   type Space is record
      Family     : Family_Kind := Device;                    --  of the colour values (or of the base)
      Device     : DC.Colour_Space_Kind := DC.Device_Gray;   --  Device family: the space; others: 1 or 3 components
      Indexed    : Boolean := False;
      Hival      : Natural := 0;
      Lookup     : Byte_Array (1 .. 256 * Max_Components) := [others => 0];
      Tinted     : Natural range 0 .. Max_Components := 0;   --  Separation (1) or DeviceN colorants; 0 otherwise
      Tint       : Functions.Function_Id := Functions.No_Function;   --  their tint transform, in the caller's store
      No_Marks   : Boolean := False;   --  Separation /None, or DeviceN of only /None: never marks the page
      Colorants  : Colorant_Codes := [others => No_Colorant];   --  of the Tinted components
      ICC        : Boolean := False;   --  an ICC profile was not applied
      Profile    : Functions.Profile_Id := Functions.No_Profile;   --  the applied profile, in the caller's store
      Intent     : Internal.ICC.Intent := Internal.ICC.Relative_Colorimetric;   --  the intent it is used under
      Pattern    : Boolean := False;   --  the Pattern space
      Has_Base   : Boolean := False;   --  Pattern with an underlying space (described by the fields above)
      White      : Triple := [0.9505, 1.0, 1.089];
      Black      : Triple := [0.0, 0.0, 0.0];
      Gamma      : Triple := [1.0, 1.0, 1.0];
      Matrix     : Matrix_Values := [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0];
      Lab_Range  : Range_Values := [-100.0, 100.0, -100.0, 100.0];
   end record;

   --  Components of the device, calibrated or alternate space the fields
   --  describe (the base of Indexed or Pattern, the alternate of a tinted space).
   function Base_Components (Item : Space) return Positive is
     (case Item.Device is when DC.Device_Gray => 1, when DC.Device_RGB => 3, when DC.Device_CMYK => 4);

   --  Components of a colour value of the space the fields describe: its
   --  colorants when tinted, else Base_Components.
   function Value_Components (Item : Space) return Positive is
     (if Item.Tinted > 0 then Item.Tinted else Base_Components (Item));

   --  Whether Item is one of the special families (Indexed, Pattern,
   --  Separation, DeviceN), which groups and soft masks may not use.
   function Is_Special (Item : Space) return Boolean is (Item.Indexed or else Item.Pattern or else Item.Tinted > 0);

   --  Retained name (phase 10 callers).
   function Device_Components (Item : Space) return Positive renames Base_Components;

   --  Numeric components of a colour value in Item: 1 for Indexed, those of
   --  the underlying space for Pattern (0 for a coloured-pattern space).
   function Components (Item : Space) return Natural is
     (if Item.Pattern then (if Item.Has_Base then Value_Components (Item) else 0)
      elsif Item.Indexed then 1 else Value_Components (Item));

   --  Resolves a colour-space value (name or array).
   --  @param Walk Traversal for references and stream data.
   --  @param Value The operand or /ColorSpace value.
   --  @param Resources The resource dictionary for named and default spaces.
   --  @param Inline Whether inline-image abbreviations are legal.
   --  @param Tints Store receiving tint transforms (Item.Tint refers to it).
   --  @param Item The space.
   --  @param Result Success, Invalid_Document or Unsupported_Feature.
   --  @param Allow_Pattern Whether the Pattern family is legal (cs/CS only).
   procedure Resolve
     (Walk          : in out Resolver.Traversal;
      Value         : Objects.Object;
      Resources     : Objects.Object;
      Inline        : Boolean;
      Tints         : in out Functions.Store;
      Item          : out Space;
      Result        : out Status;
      Allow_Pattern : Boolean := False);

   --  The space selected by g/rg/k (the device space or its Default override).
   procedure Device_Space
     (Walk      : in out Resolver.Traversal;
      Kind      : DC.Colour_Space_Kind;
      Resources : Objects.Object;
      Tints     : in out Functions.Store;
      Item      : out Space;
      Result    : out Status);

   --  Whether the fields describe DeviceCMYK that no profile converts yet (a
   --  device space, or the base, alternate or fallback of another space).
   function Takes_Output_Intent (Item : Space) return Boolean is
     (Item.Family = Device and then Item.Device = DC.Device_CMYK and then Item.Profile = Functions.No_Profile
      and then not (Item.Pattern and then not Item.Has_Base));

   --  Converts such DeviceCMYK through the store's OutputIntent profile
   --  (Functions.Device_CMYK), when it has one (SPECIFICATION D30). Resolve
   --  and Device_Space already apply it.
   --  @param Tints The store.
   --  @param Item The space.
   procedure Use_Output_Intent (Tints : Functions.Store; Item : in out Space);

   --  Clamps component K of a value in Item (not Indexed, not a bare Pattern) to its range.
   function Clamp_Component (Item : Space; K : Positive; Value : Long_Float) return Long_Float;

   --  The default image Decode range of component K (not Indexed).
   procedure Default_Decode (Item : Space; K : Positive; Low, High : out Long_Float);

   --  The output colour of numeric components (clamped) of a non-Indexed
   --  space: device colours unchanged, calibrated colours as DeviceRGB,
   --  tints through the tint transform to their alternate space.
   --  @param Item The space.
   --  @param Tints The store holding Item's tint transform.
   --  @param Values The components.
   --  @return The colour.
   function To_Colour (Item : Space; Tints : Functions.Store; Values : Value_Array) return DC.Colour;

   --  The output colour of an Indexed entry (Index clamped to 0 .. Hival).
   function Lookup_Colour (Item : Space; Tints : Functions.Store; Index : Natural) return DC.Colour
   with Pre => Item.Indexed;

   --  The component values of an Indexed entry (Index clamped to 0 .. Hival), in the base space.
   function Index_Values (Item : Space; Index : Natural) return Value_Array
   with Pre => Item.Indexed;

   --  The initial colour of a space (black, index 0, or every tint 1).
   function Initial_Colour (Item : Space; Tints : Functions.Store) return DC.Colour;

end Pdflib.Internal.Colour_Spaces;
