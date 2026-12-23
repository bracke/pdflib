--  @summary
--  Output colour profiles: rendering to a display or press RGB space.
--
--  @description
--  pdflib composes pages in sRGB. An Output_Profile converts the finished
--  pixels to the device RGB of an ICC display or output profile that the
--  caller supplies (never one a document names). Pass it as the Output field
--  of Pdflib.Rendering.Render_Options; the default, No_Profile, leaves the
--  pixels in sRGB, unchanged.
--
--  Load reads an RGB profile (ICC.1 versions 2 and 4, XYZ or Lab connection
--  space): its B2A0/B2A1/B2A2 lookup tag for the intent (lut8, lut16 or
--  lutBtoA), with the ICC.1 fallbacks between them, else the inverse of its
--  rXYZ/gXYZ/bXYZ colorants and TRCs. Absolute colorimetric scales by the
--  profile's media white point. A profile is only read: nothing in it runs.
--
--  The conversion is precomputed: Load evaluates the profile on a 33 x 33 x
--  33 lattice over sRGB, and Convert interpolates it trilinearly, so each
--  pixel costs the same whatever the profile. Colour is converted after
--  compositing, unpremultiplied, and premultiplied again, so alpha and the
--  page geometry are unchanged; the background of Render_Options is given in
--  sRGB and converted with the page. A loaded profile holds about 430 KiB of
--  caller memory outside every context's accounting.
--
--  An Output_Profile can be copied; copies share one read-only lattice
--  through a task-safe reference count, so a profile may be used by many
--  renders at once.

private with Ada.Finalization;

package Pdflib.Colour_Profiles is

   --  The ICC rendering intents.
   --  @enum Perceptual The profile's perceptual table (B2A0).
   --  @enum Relative_Colorimetric The colorimetric table (B2A1), relative to the media white.
   --  @enum Saturation The saturation table (B2A2).
   --  @enum Absolute_Colorimetric The colorimetric table, keeping the media white point.
   type Rendering_Intent is (Perceptual, Relative_Colorimetric, Saturation, Absolute_Colorimetric);

   --  A colour component in [0, 1].
   subtype Component is Long_Float range 0.0 .. 1.0;

   --  A loaded output profile, or No_Profile (sRGB output).
   type Output_Profile is private;

   --  No conversion: pixels stay in sRGB.
   No_Profile : constant Output_Profile;

   --  Whether a profile is loaded.
   --  @param Item A profile handle.
   --  @return False for No_Profile.
   function Is_Set (Item : Output_Profile) return Boolean;

   --  The rendering intent a profile was loaded for.
   --  @param Item A loaded profile.
   --  @return Its intent.
   function Intent (Item : Output_Profile) return Rendering_Intent
   with Pre => Is_Set (Item);

   --  Reads an RGB display or output profile for one rendering intent.
   --  @param Data The profile's bytes (at most 16 MiB).
   --  @param Intent The rendering intent its conversion uses.
   --  @param Item The profile; No_Profile unless Result is Success.
   --  @param Result Success; Invalid_Argument when Data is not a well-formed
   --  ICC profile or its tables do not fit it; Unsupported_Feature for a
   --  well-formed profile that is not RGB or whose transform is not read (a
   --  device link, a multiProcessElement tag, no B2A tag and no colorants);
   --  Resource_Limit_Exceeded above 16 MiB or 4,000,000 table entries.
   procedure Load
     (Data   : Byte_Array;
      Intent : Rendering_Intent;
      Item   : out Output_Profile;
      Result : out Status);

   --  Converts one sRGB colour to the profile's device RGB (unchanged for No_Profile).
   --  @param Item The profile.
   --  @param Red Red, sRGB in, device out.
   --  @param Green Green, sRGB in, device out.
   --  @param Blue Blue, sRGB in, device out.
   procedure Convert (Item : Output_Profile; Red, Green, Blue : in out Component);

private

   Grid_Points : constant := 33;

   --  Device R, G, B at each lattice point, red slowest.
   type Lattice is array (0 .. Grid_Points ** 3 * 3 - 1) of Float;

   --  Handles sharing one lattice, changed by atomic read-modify-write.
   type Use_Count is range 0 .. 2 ** 31 - 1 with Atomic;

   --  @field Uses Handles sharing the lattice.
   --  @field Intent The intent the lattice was built for.
   --  @field Table The lattice.
   type Shared is limited record
      Uses   : aliased Use_Count := 1;
      Intent : Rendering_Intent := Relative_Colorimetric;
      Table  : Lattice := [others => 0.0];
   end record;

   type Shared_Access is access Shared;

   type Output_Profile is new Ada.Finalization.Controlled with record
      Data : Shared_Access := null;
   end record;

   --  Counts a new copy of a handle.
   --  @param Item The copy.
   overriding procedure Adjust (Item : in out Output_Profile);

   --  Releases a handle; the last one frees the lattice.
   --  @param Item The handle.
   overriding procedure Finalize (Item : in out Output_Profile);

   No_Profile : constant Output_Profile := (Ada.Finalization.Controlled with Data => null);

end Pdflib.Colour_Profiles;
