with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Geometry;

package Pdflib.Pages is

   --  @summary
   --  Page descriptors: boxes, rotation, UserUnit and the canonical transform.
   --
   --  @description
   --  Pages are numbered from 1 in page-tree order. Get validates the page's
   --  geometry each time it is called (it is cheap and parses nothing but the
   --  page's own entries).
   --
   --  Boxes are normalized rectangles in default user space. MediaBox is
   --  required (inherited); CropBox defaults to MediaBox and is intersected with
   --  it; BleedBox, TrimBox and ArtBox default to the effective CropBox and are
   --  intersected with MediaBox (an invalid optional box is a warning and takes
   --  the default). Coordinates must be finite with magnitude at most
   --  Page_Coordinate_Magnitude. Rotate must be an integer multiple of 90 and is
   --  normalized to 0, 90, 180 or 270 (clockwise when displayed). UserUnit is
   --  read from the page itself, must be in (0, 75000] and defaults to 1.
   --
   --  Canonical page space is the displayed page: the crop box after rotation,
   --  origin at its lower-left corner, x right, y up, in points of 1/72 inch
   --  multiplied by UserUnit. To_Canonical maps default user space to it.
   --  Device space for a resolution of DPI has its origin at the top-left, y
   --  down, and scale DPI / 72 (Device_Transform).

   --  Number of pages of an open document.
   --  @param Doc An open document.
   --  @return The page count.
   function Count (Doc : Documents.Document) return Natural
   with Pre => Doc.Is_Open;

   --  The page boundary boxes.
   --  @enum Media_Box MediaBox.
   --  @enum Crop_Box Effective CropBox.
   --  @enum Bleed_Box Effective BleedBox.
   --  @enum Trim_Box Effective TrimBox.
   --  @enum Art_Box Effective ArtBox.
   type Box_Kind is (Media_Box, Crop_Box, Bleed_Box, Trim_Box, Art_Box);

   --  One normalized rectangle per box kind, in default user space.
   type Box_Set is array (Box_Kind) of Geometry.Rectangle;

   --  Clockwise display rotation in degrees.
   subtype Page_Rotation is Natural
   with Static_Predicate => Page_Rotation in 0 | 90 | 180 | 270;

   --  The validated geometry of one page.
   --  @field Index 1-based page number.
   --  @field Boxes Effective boxes in default user space.
   --  @field Rotation Normalized /Rotate.
   --  @field User_Unit Size of a default user-space unit in points.
   --  @field Width Canonical width in points (after rotation and UserUnit).
   --  @field Height Canonical height in points.
   --  @field To_Canonical Default user space to canonical page space.
   --  @field From_Canonical Its inverse.
   type Page_Descriptor is record
      Index          : Positive := 1;
      Boxes          : Box_Set := [others => (others => (0.0, 0.0))];
      Rotation       : Page_Rotation := 0;
      User_Unit      : Long_Float := 1.0;
      Width          : Long_Float := 0.0;
      Height         : Long_Float := 0.0;
      To_Canonical   : Geometry.Matrix := Geometry.Identity;
      From_Canonical : Geometry.Matrix := Geometry.Identity;
   end record;

   --  Returns the descriptor of a page.
   --  @param Doc An open document.
   --  @param Index 1-based page number.
   --  @param Page The descriptor on Success.
   --  @param Messages Receives the diagnostics of this call (replaced).
   --  @param Result Success; Invalid_Argument when Index is outside
   --  1 .. Count; Invalid_Document for an invalid MediaBox, CropBox, Rotate or
   --  UserUnit; Resource_Limit_Exceeded; Invalid_State when the context
   --  admits no more operations.
   procedure Get
     (Doc      : Documents.Document;
      Index    : Positive;
      Page     : out Page_Descriptor;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status)
   with Pre => Doc.Is_Open;

   --  As Get, discarding diagnostics.
   --  @param Doc An open document.
   --  @param Index 1-based page number.
   --  @param Page The descriptor on Success.
   --  @param Result As for Get.
   procedure Get
     (Doc    : Documents.Document;
      Index  : Positive;
      Page   : out Page_Descriptor;
      Result : out Status)
   with Pre => Doc.Is_Open;

   --  Canonical page space to device pixels at DPI.
   --  @param Page A descriptor.
   --  @param DPI Resolution, positive and finite.
   --  @return The matrix [s 0 0 -s 0 Height*s] with s = DPI / 72.
   function Device_Transform (Page : Page_Descriptor; DPI : Long_Float) return Geometry.Matrix
   with Pre => DPI > 0.0 and then Geometry.Is_Finite (DPI);

   --  Full-page pixel dimensions at DPI, rounded outward (a dimension that
   --  is integral within 1.0E-9 relative tolerance is not rounded up).
   --  @param Page A descriptor.
   --  @param DPI Resolution.
   --  @param Width Pixels across.
   --  @param Height Pixels down.
   --  @param Result Success, or Invalid_Argument when DPI is not positive and
   --  finite or a dimension exceeds Natural'Last.
   procedure Pixel_Size
     (Page   : Page_Descriptor;
      DPI    : Long_Float;
      Width  : out Natural;
      Height : out Natural;
      Result : out Status);

end Pdflib.Pages;
