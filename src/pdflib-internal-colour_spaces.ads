with Pdflib.Display_Commands;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;

--  @summary
--  Resolution of colour-space operands and image colour spaces.
--
--  @description
--  Supported now: DeviceGray, DeviceRGB and DeviceCMYK (also by resource
--  name and as one-element arrays), ICCBased through its device-equivalent
--  alternate (/Alternate when it is a device space with N components, else
--  the device space of /N; the profile is never applied: ICC flag), and
--  Indexed over such a base (hival 0..255, lookup string or stream with at
--  least (hival + 1) * N bytes). Inline images accept the abbreviations G,
--  RGB, CMYK and I. Other families are Unsupported_Feature (phase 11).
--  Resource indirection is bounded (cycle-safe) and resolved through the
--  caller's traversal, so reference cycles and depth limits apply.
package Pdflib.Internal.Colour_Spaces is

   package DC renames Pdflib.Display_Commands;

   type Space is record
      Device     : DC.Colour_Space_Kind := DC.Device_Gray;   --  the space, or the base of Indexed
      Indexed    : Boolean := False;
      Hival      : Natural := 0;
      Lookup     : Byte_Array (1 .. 1024) := [others => 0];
      ICC        : Boolean := False;   --  an ICC profile was not applied
   end record;

   --  Components of the device (base) space.
   function Device_Components (Item : Space) return Positive is
     (case Item.Device is when DC.Device_Gray => 1, when DC.Device_RGB => 3, when DC.Device_CMYK => 4);

   --  Components of a colour value in Item (1 for Indexed).
   function Components (Item : Space) return Positive is (if Item.Indexed then 1 else Device_Components (Item));

   --  Resolves a colour-space value (name or array).
   --  @param Walk Traversal for references and stream data.
   --  @param Value The operand or /ColorSpace value.
   --  @param Resources The resource dictionary for named spaces.
   --  @param Inline Whether inline-image abbreviations are legal.
   --  @param Item The space.
   --  @param Result Success, Invalid_Document or Unsupported_Feature.
   procedure Resolve
     (Walk      : in out Resolver.Traversal;
      Value     : Objects.Object;
      Resources : Objects.Object;
      Inline    : Boolean;
      Item      : out Space;
      Result    : out Status);

   --  The device colour of an Indexed entry (Index clamped to 0 .. Hival).
   function Lookup_Colour (Item : Space; Index : Natural) return DC.Colour
   with Pre => Item.Indexed;

   --  The initial colour of a space (black, or index 0).
   function Initial_Colour (Item : Space) return DC.Colour;

end Pdflib.Internal.Colour_Spaces;
