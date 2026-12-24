--  @summary
--  Colour values as the ink plates of the overprint simulation.
--
--  @description
--  The overprint simulation (SPECIFICATION D33) composites on plates: 1 .. 4
--  the process colorants cyan, magenta, yellow and black, then the spot
--  plates of a display list's function store (Display_Data.Plate). Images
--  and shadings whose colour space is DeviceCMYK, or Separation or DeviceN
--  with a plate for every colorant, put the values of each pixel on those
--  plates directly instead of a converted colour.
package Pdflib.Internal.Colour_Spaces.Plates is

   --  The plate number standing for /All: every plate in use.
   Every_Plate : constant := 5 + Functions.Max_Spots;

   subtype Plate_Number is Natural range 0 .. Every_Plate;

   --  The plate each component of a colour value marks (0: none).
   type Channel_Plates is array (1 .. Max_Components) of Plate_Number;

   --  The plate of colorant Code: 0 for None (and Unplated, which has no plate), Every_Plate for All.
   --  @param Code A colorant code of a tinted space.
   --  @return Its plate.
   function Plate_Of (Code : Colorant_Code) return Plate_Number is
     (case Code is
         when No_Colorant | Unplated  => 0,
         when 1 .. 4                  => Natural (Code),
         when All_Colorants           => Every_Plate,
         when First_Spot .. Last_Spot => Natural (Code) - 1);

   --  The plates the components of a space mark, when every one is known:
   --  DeviceCMYK (directly, as the base of Indexed or with a profile) marks
   --  the process plates in order; Separation and DeviceN their colorants'
   --  plates, unless a colorant has none (Unplated). Other spaces, and a
   --  bare Pattern, are not known.
   --  @param Item The space.
   --  @param Plates Receives the plate of each component.
   --  @param Known Whether every component's plate is known.
   procedure Find_Plates (Item : Space; Plates : out Channel_Plates; Known : out Boolean);

   --  Colour values seen as three plates of a pass of the overprint simulation.
   --  @field First The first plate of the pass; 0 when colours, not plates, are wanted.
   --  @field Last The plates in use (those /All marks).
   --  @field Plates The plate of each component.
   type Plate_View is record
      First  : Natural := 0;
      Last   : Natural := 0;
      Plates : Channel_Plates := [others => 0];
   end record;

   --  Colours, not plates.
   No_Plates : constant Plate_View := (others => <>);

   --  The additive values (1 - tint) of plates First, First + 1 and First + 2
   --  for colour values Values, as a DeviceRGB colour: each tint is the value
   --  of the last component marking that plate, clamped to [0, 1], and 0 when
   --  no component marks it.
   --  @param View The plates (First > 0).
   --  @param Values The colour values.
   --  @param Count The components of Values used.
   --  @return The plate values.
   function Plate_Colour (View : Plate_View; Values : Value_Array; Count : Positive) return DC.Colour
   with Pre => View.First > 0 and then Count <= Max_Components;

end Pdflib.Internal.Colour_Spaces.Plates;
