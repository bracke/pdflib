with Pdflib.Cancellation;
with Pdflib.Colour_Profiles;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Geometry;
with Pdflib.Optional_Content;
with Pdflib.Pages;
private with Ada.Finalization;
private with Pdflib.Internal.Budgets;

package Pdflib.Rendering is

   --  @summary
   --  CPU software rendering of display lists into pixel surfaces.
   --
   --  @description
   --  Rendering maps the canonical page space of a display list to a device
   --  pixel grid through a device matrix (Page_Transform for a resolution, or
   --  any caller matrix). Pixel (X, Y) covers device coordinates [X, X + 1) x
   --  [Y, Y + 1); Y grows downward for Page_Transform. Coverage is sampled on a
   --  fixed Grid x Grid lattice of global sample positions, so a region or tile
   --  rendered with the same matrix is bit-identical to the same pixels of a
   --  whole render.
   --
   --  Formats: RGBA8_Premultiplied stores R, G, B, A bytes per pixel with
   --  colour premultiplied by alpha; RGB8 stores R, G, B and requires an opaque
   --  background. Rows are Stride bytes apart; padding bytes are never written.
   --  Floating-point results are quantized once, as Round (V * 255).
   --
   --  Pixels are composed in 32-bit float RGBA working memory of at most
   --  1,048,576 pixels: a larger region is rendered in bands of whole rows,
   --  each exactly the tile of those rows, so the result does not depend on
   --  the band height (memory: SECURITY.md).
   --
   --  Rendering is transactional: pixels are composed in accounted scratch
   --  memory and copied to the output only on success, so a failed, cancelled
   --  or limit-exceeded render leaves a caller buffer unmodified and an owned
   --  surface empty. A list built in Best_Effort mode renders with result
   --  Incomplete_Rendering. Rendering works after the document was closed.

   --  Byte layout of output pixels.
   --  @enum RGBA8_Premultiplied Four bytes R, G, B, A; colour premultiplied by alpha.
   --  @enum RGB8 Three bytes R, G, B; requires an opaque background.
   type Pixel_Format is (RGBA8_Premultiplied, RGB8);

   --  Size of one pixel of a format.
   --  @param Format A pixel format.
   --  @return Bytes per pixel (4 or 3).
   function Bytes_Per_Pixel (Format : Pixel_Format) return Positive is
     (case Format is when RGBA8_Premultiplied => 4, when RGB8 => 3);

   --  What the page is painted onto before its content.
   --  @enum Opaque_White The default page background.
   --  @enum Transparent Fully transparent (RGBA8_Premultiplied only).
   --  @enum Opaque_Colour Background_Red/Green/Blue of the options.
   type Background_Kind is (Opaque_White, Transparent, Opaque_Colour);

   --  Samples per pixel axis: 1, 2, 4 or 8 (1, 4, 16 or 64 samples).
   --  @enum Aliased_1x1 One sample per pixel (no antialiasing).
   --  @enum Grid_2x2 2 x 2 samples per pixel.
   --  @enum Grid_4x4 4 x 4 samples per pixel (the default).
   --  @enum Grid_8x8 8 x 8 samples per pixel.
   type Antialiasing is (Aliased_1x1, Grid_2x2, Grid_4x4, Grid_8x8);

   --  A colour component in [0, 1].
   subtype Unit_Interval is Long_Float range 0.0 .. 1.0;

   --  Output format, background and antialiasing of a render.
   --  @field Format Output pixel format.
   --  @field Background Background kind.
   --  @field Background_Red Red of an Opaque_Colour background.
   --  @field Background_Green Green of an Opaque_Colour background.
   --  @field Background_Blue Blue of an Opaque_Colour background.
   --  @field Samples Antialiasing grid.
   --  @field Output The device RGB the pixels are converted to; No_Profile
   --  (the default) leaves them in sRGB. The background is given in sRGB.
   --  @field Simulate_Overprint Whether a page that overprints (graphics
   --  state OP or op true, ISO 32000-2 8.6.7) is composited on simulated ink
   --  plates, CMYK and up to 32 spot colorants, then shown in RGB
   --  (SPECIFICATION D33; flags Approximate_Colour). False paints every
   --  object as if overprint were off (knockout). Pages that do not
   --  overprint render alike either way.
   --  @field Optional_Content How usage application sets the state of the
   --  optional content groups it manages (ISO 32000-2 8.11.4.4; SPECIFICATION
   --  D34): the event (by default that of the list's build intent), the zoom
   --  (by default the device matrix's pixels per canonical unit, DPI / 72 for
   --  Render), the user and the language. A negative or non-finite zoom is
   --  Invalid_Argument.
   type Render_Options is record
      Format           : Pixel_Format := RGBA8_Premultiplied;
      Background       : Background_Kind := Opaque_White;
      Background_Red   : Unit_Interval := 1.0;
      Background_Green : Unit_Interval := 1.0;
      Background_Blue  : Unit_Interval := 1.0;
      Samples          : Antialiasing := Grid_4x4;
      Output           : Colour_Profiles.Output_Profile := Colour_Profiles.No_Profile;
      Simulate_Overprint : Boolean := True;
      Optional_Content : Pdflib.Optional_Content.Usage_Settings := Pdflib.Optional_Content.Default_Settings;
   end record;

   --  RGBA8_Premultiplied sRGB on opaque white with Grid_4x4 antialiasing.
   Default_Options : constant Render_Options := (others => <>);

   --  An integer pixel rectangle of the device grid.
   --  @field X Left pixel column.
   --  @field Y Top pixel row.
   --  @field Width Columns.
   --  @field Height Rows.
   type Pixel_Rectangle is record
      X, Y          : Integer := 0;
      Width, Height : Natural := 0;
   end record;

   --  An owned pixel surface.
   type Surface is tagged limited private;

   --  Whether the surface holds no pixels.
   --  @param Item A surface.
   --  @return True when it holds no pixels.
   function Is_Empty (Item : Surface) return Boolean;

   --  Width of the surface.
   --  @param Item A surface.
   --  @return Width in pixels (0 when empty).
   function Width (Item : Surface) return Natural;

   --  Height of the surface.
   --  @param Item A surface.
   --  @return Height in pixels (0 when empty).
   function Height (Item : Surface) return Natural;

   --  Distance between rows of the surface; owned surfaces have no row padding.
   --  @param Item A surface.
   --  @return Bytes per row (Width * Bytes_Per_Pixel; 0 when empty).
   function Stride (Item : Surface) return Natural;

   --  Pixel format of the surface.
   --  @param Item A non-empty surface.
   --  @return Its pixel format.
   function Format (Item : Surface) return Pixel_Format
   with Pre => not Item.Is_Empty;

   --  Device pixel rectangle the surface was rendered for.
   --  @param Item A non-empty surface.
   --  @return The device rectangle the surface covers.
   function Area (Item : Surface) return Pixel_Rectangle
   with Pre => not Item.Is_Empty;

   --  One pixel's bytes; A is 255 for RGB8.
   --  @field R Red byte (premultiplied by alpha in RGBA8_Premultiplied).
   --  @field G Green byte (premultiplied by alpha in RGBA8_Premultiplied).
   --  @field B Blue byte (premultiplied by alpha in RGBA8_Premultiplied).
   --  @field A Alpha byte (255 is opaque).
   type Pixel_Value is record
      R, G, B, A : Byte := 0;
   end record;

   --  Reads one pixel of the surface.
   --  @param Item A non-empty surface.
   --  @param X Column, 0-based within the surface.
   --  @param Y Row, 0-based within the surface.
   --  @return The pixel.
   function Pixel (Item : Surface; X, Y : Natural) return Pixel_Value
   with Pre => not Item.Is_Empty and then X < Item.Width and then Y < Item.Height;

   --  Copies the pixel bytes of the surface, rows in order of increasing device Y.
   --  @param Item A surface.
   --  @return A copy of all bytes, Height * Stride (empty when the surface is empty).
   function Bytes (Item : Surface) return Byte_Array;

   --  Releases the pixels. Idempotent.
   --  @param Item The surface.
   procedure Clear (Item : in out Surface);

   --  Canonical-to-device transform at a resolution: [s 0 0 -s 0 H*s] with
   --  s = DPI / 72, so the page's top-left corner is pixel (0, 0).
   --  @param List A built list.
   --  @param DPI Resolution, dots per inch.
   --  @return The device matrix.
   function Page_Transform (List : Display_Lists.Display_List; DPI : Long_Float) return Geometry.Matrix
   with Pre => List.Is_Built;

   --  Whole-page pixel size at a resolution, rounded outward (1e-9 relative
   --  tolerance), as Pages.Pixel_Size.
   --  @param List A built list.
   --  @param DPI Resolution.
   --  @param Region Receives (0, 0, Width, Height).
   --  @param Result Success or Invalid_Argument when not representable.
   procedure Page_Region
     (List   : Display_Lists.Display_List;
      DPI    : Long_Float;
      Region : out Pixel_Rectangle;
      Result : out Status)
   with Pre => List.Is_Built;

   --  Renders the whole page at DPI into an owned surface.
   --  @param List A built list.
   --  @param DPI Resolution, greater than zero.
   --  @param Target Receives the surface; empty on failure.
   --  @param Messages Diagnostics.
   --  @param Result Success; Incomplete_Rendering for an incomplete list;
   --  Invalid_Argument; Resource_Limit_Exceeded; Cancelled.
   --  @param Options Format, background and antialiasing.
   --  @param Cancel Optional cancellation token.
   procedure Render
     (List     : Display_Lists.Display_List;
      DPI      : Long_Float;
      Target   : in out Surface;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Options  : Render_Options := Default_Options;
      Cancel   : Cancellation.Token_Access := null)
   with Pre => List.Is_Built;

   --  Renders a device region (a tile) under an explicit device matrix.
   --  @param List A built list.
   --  @param Device Canonical-to-device matrix shared by all tiles.
   --  @param Region The pixel rectangle; nonempty and within the output limits.
   --  @param Target Receives the surface; empty on failure.
   --  @param Messages Diagnostics.
   --  @param Result As Render.
   --  @param Options Format, background and antialiasing.
   --  @param Cancel Optional cancellation token.
   procedure Render_Tile
     (List     : Display_Lists.Display_List;
      Device   : Geometry.Matrix;
      Region   : Pixel_Rectangle;
      Target   : in out Surface;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Options  : Render_Options := Default_Options;
      Cancel   : Cancellation.Token_Access := null)
   with Pre => List.Is_Built;

   --  Renders a device region into a caller buffer. Format, stride, size and
   --  buffer bounds are validated before anything is written; row padding
   --  is never written; on any failure the buffer is unmodified.
   --  @param List A built list.
   --  @param Device Canonical-to-device matrix.
   --  @param Region The pixel rectangle.
   --  @param Buffer Receives Region.Height rows starting at Buffer'First.
   --  @param Stride Bytes between rows, at least Width * Bytes_Per_Pixel.
   --  @param Messages Diagnostics.
   --  @param Result As Render; Invalid_Argument for a short buffer, small
   --  stride or overflowing size.
   --  @param Options Format, background and antialiasing.
   --  @param Cancel Optional cancellation token.
   procedure Render_Into
     (List     : Display_Lists.Display_List;
      Device   : Geometry.Matrix;
      Region   : Pixel_Rectangle;
      Buffer   : in out Byte_Array;
      Stride   : Positive;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Options  : Render_Options := Default_Options;
      Cancel   : Cancellation.Token_Access := null)
   with Pre => List.Is_Built;

   --  The scale Thumbnail uses for a page: device pixels per canonical unit,
   --  to pass as Display_Lists.Build's Image_Resolution so that its JPEG
   --  2000 images are decoded no larger than the thumbnail needs.
   --  @param Page The page's descriptor (Pages.Get).
   --  @param Max_Width Largest thumbnail width.
   --  @param Max_Height Largest thumbnail height.
   --  @return The fitted scale; 0.0 for a page without area.
   function Thumbnail_Resolution
     (Page : Pages.Page_Descriptor; Max_Width : Positive; Max_Height : Positive) return Long_Float is
     (if Page.Width > 0.0 and then Page.Height > 0.0
      then Long_Float'Min (Long_Float (Max_Width) / Page.Width, Long_Float (Max_Height) / Page.Height)
      else 0.0);

   --  Renders the whole page fitted into Max_Width x Max_Height pixels with
   --  its aspect ratio preserved (ordinary rendering at the fitted scale).
   --  @param List A built list.
   --  @param Max_Width Largest width.
   --  @param Max_Height Largest height.
   --  @param Target Receives the surface; empty on failure.
   --  @param Messages Diagnostics.
   --  @param Result As Render.
   --  @param Options Format, background and antialiasing.
   --  @param Cancel Optional cancellation token.
   procedure Thumbnail
     (List       : Display_Lists.Display_List;
      Max_Width  : Positive;
      Max_Height : Positive;
      Target     : in out Surface;
      Messages   : out Diagnostics.Diagnostic_List;
      Result     : out Status;
      Options    : Render_Options := Default_Options;
      Cancel     : Cancellation.Token_Access := null)
   with Pre => List.Is_Built;

private

   type Byte_Array_Access is access Byte_Array;

   type Surface is new Ada.Finalization.Limited_Controlled with record
      Data     : Byte_Array_Access;
      Pool     : Internal.Budgets.Pool;
      Region   : Pixel_Rectangle;
      Format   : Pixel_Format := RGBA8_Premultiplied;
   end record;

   --  Releases the pixels, as Clear.
   --  @param Item The surface.
   overriding procedure Finalize (Item : in out Surface);

end Pdflib.Rendering;
