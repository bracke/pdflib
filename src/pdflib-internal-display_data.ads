with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Pdflib.Display_Commands;
with Pdflib.Geometry;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Colour_Spaces.Plates;
with Pdflib.Internal.Functions;
with Pdflib.Internal.Image_Cache;
with Pdflib.Internal.Optional_Content_States;
with Pdflib.Internal.Shadings;
with Pdflib.Limits;

--  @summary
--  Storage of one immutable display-list snapshot.
--
--  @description
--  A Snapshot is filled by the content compiler and never modified after
--  Build publishes it. It holds no reference to the document: everything a
--  visitor needs is copied in, and its memory is reserved in its own pool
--  bound to the document's session, so it outlives Document.Close and is
--  released when the owning Display_List is finalized.
package Pdflib.Internal.Display_Data is

   package DC renames Pdflib.Display_Commands;

   package Command_Vectors is new Ada.Containers.Vectors (Positive, DC.Command, DC."=");
   package Segment_Vectors is new Ada.Containers.Vectors (Positive, DC.Segment, DC."=");
   package Float_Vectors is new Ada.Containers.Vectors (Positive, Long_Float);
   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte, Interfaces."=");
   package Image_Vectors is new Ada.Containers.Vectors (Positive, Image_Cache.Handle, Image_Cache."=");

   type Box_Values is array (1 .. 4) of Long_Float;

   type Pattern_Kind is (Tiling, Shaded);

   --  One use of a pattern: Matrix maps pattern space to the space of the
   --  program that uses it. Tiling patterns run Program (a range of
   --  Programs) in each cell, clipped to BBox; uncoloured ones in the colour
   --  of the painting command.
   type Pattern is record
      Kind       : Pattern_Kind := Tiling;
      Program    : DC.Item_Range;
      Matrix     : Geometry.Matrix := Geometry.Identity;
      BBox       : Box_Values := [others => 0.0];
      X_Step     : Long_Float := 1.0;
      Y_Step     : Long_Float := 1.0;
      Uncoloured : Boolean := False;
      Shading    : Natural := 0;
      Opaque     : Boolean := True;   --  every object of the tiling cell is fully opaque (ISO 32000-2 11.7.5.2)
   end record;

   type Mask_Kind is (Alpha_Mask, Luminosity_Mask);

   --  A soft mask: Program (the mask group, with its BBox clip) runs in the
   --  space given by Matrix relative to the program that set the mask.
   type Soft_Mask is record
      Kind     : Mask_Kind := Luminosity_Mask;
      Program  : DC.Item_Range;
      Matrix   : Geometry.Matrix := Geometry.Identity;
      Backdrop : DC.Colour := DC.Black;   --  BC, converted
      Transfer : Functions.Function_Id := Functions.No_Function;
   end record;

   --  Plates of the overprint simulation (SPECIFICATION D33): 1 .. 4 the
   --  process colorants cyan, magenta, yellow and black, then the spot
   --  plates of the snapshot's function store.
   Plate_Count : constant := 4 + Functions.Max_Spots;

   subtype Plate is Positive range 1 .. Plate_Count;

   --  Subtractive tints, by plate.
   type Plate_Tints is array (Plate) of Float;

   type Plate_Flags is array (Plate) of Boolean;

   --  How one paint marks the plates.
   --  @field Process Whether Tints (1 .. 4) are the process tints; otherwise
   --  they follow from the command's colour (DeviceGray as black, DeviceRGB
   --  as its complements, DeviceCMYK as given).
   --  @field Tints The tints, spot tints included (0 where not specified).
   --  @field Keep The plates the paint leaves as the backdrop (overprint:
   --  the compatible overprint blend mode, ISO 32000-2 11.7.4.3).
   --  @field Sampled Whether an image or shading gives the tints per pixel:
   --  its colour values, component K on plate Channels (K), every other
   --  plate tint 0 where not kept (Colour_Spaces.Plates).
   --  @field Channels The plate of each colour component when Sampled.
   type Ink is record
      Process  : Boolean := False;
      Tints    : Plate_Tints := [others => 0.0];
      Keep     : Plate_Flags := [others => False];
      Sampled  : Boolean := False;
      Channels : Colour_Spaces.Plates.Channel_Plates := [others => 0];
   end record;

   --  The ink of the fill and of the stroke of a command.
   type Ink_Pair is record
      Fill   : Ink;
      Stroke : Ink;
   end record;

   --  The ink of a command without an Ink identifier.
   Default_Ink : constant Ink := (others => <>);

   package Ink_Vectors is new Ada.Containers.Vectors (Positive, Ink_Pair);

   --  A transfer function set of the graphics state (TR, TR2; ISO 32000-2
   --  10.5) for the RGB output device: one curve per output component (red,
   --  green, blue), each the function sampled at Transfer_Steps + 1 evenly
   --  spaced inputs from 0 to 1 and interpolated linearly between them.
   --  Functions holds the parsed functions it was sampled from (No_Function:
   --  the identity), so that a set used again is stored once.
   Transfer_Steps : constant := 1024;

   type Transfer_Curve is array (0 .. Transfer_Steps) of Float;
   type Transfer_Curves is array (1 .. 3) of Transfer_Curve;
   type Transfer_Functions is array (1 .. 3) of Functions.Function_Id;

   type Transfer_Set is record
      Functions : Transfer_Functions := [others => Pdflib.Internal.Functions.No_Function];
      Curves    : Transfer_Curves := [others => [others => 0.0]];
   end record;

   --  The value of Curve at Input (clipped to [0, 1]).
   function Apply (Curve : Transfer_Curve; Input : Float) return Float;

   --  A black-generation and undercolour-removal pair of the graphics state
   --  (BG, BG2, UCR, UCR2; ISO 32000-2 10.4.2.4), each sampled like a transfer
   --  curve. A function No_Function is pdflib's device default: no black
   --  generation (0) and no undercolour removal (0). Removal is in [-1, 1].
   type Black_Functions is array (1 .. 2) of Functions.Function_Id;   --  BG, UCR

   type Black_Set is record
      Functions : Black_Functions := [others => Pdflib.Internal.Functions.No_Function];
      Black     : Transfer_Curve := [others => 0.0];
      Removal   : Transfer_Curve := [others => 0.0];
   end record;

   package Pattern_Vectors is new Ada.Containers.Vectors (Positive, Pattern);
   package Transfer_Vectors is new Ada.Containers.Vectors (Positive, Transfer_Set);
   package Black_Vectors is new Ada.Containers.Vectors (Positive, Black_Set);
   package Mask_Vectors is new Ada.Containers.Vectors (Positive, Soft_Mask);
   package Shading_Vectors is new Ada.Containers.Vectors (Positive, Shadings.Shading, Shadings."=");

   package Name_Vectors is new Ada.Containers.Vectors
     (Positive, Ada.Strings.Unbounded.Unbounded_String, Ada.Strings.Unbounded."=");

   --  How a font of the build looks, as its dictionary describes it
   --  (Display_Lists.Style, SPECIFICATION D68).
   --  @field Name Its /BaseFont without a subset prefix ("" when it has none).
   --  @field Bold Weight 600 or more, the ForceBold flag, or a bold name.
   --  @field Italic The Italic flag, a nonzero /ItalicAngle, or an italic name.
   --  @field Serif The Serif flag, or a serif name.
   --  @field Fixed_Pitch The FixedPitch flag, or a monospaced name.
   type Font_Style is record
      Name        : Ada.Strings.Unbounded.Unbounded_String;
      Bold        : Boolean := False;
      Italic      : Boolean := False;
      Serif       : Boolean := False;
      Fixed_Pitch : Boolean := False;
   end record;

   package Font_Style_Vectors is new Ada.Containers.Vectors (Positive, Font_Style);

   --  Where a glyph's text comes from (Fonts.Text_Source).
   type Text_Source is
     (From_To_Unicode, From_Unicode_Encoding, From_Collection, From_Glyph_Name, From_Font_Cmap, No_Text,
      Invalid_Text);

   --  One shown glyph, kept for text extraction (ISO 32000-2 §9.4.4).
   --  @field Run The Text_Run command of its string (0: inside a pattern
   --  cell or mask group, or hidden).
   --  @field Code_First Index in Bytes of its code's first byte.
   --  @field Code_Length Bytes of the code.
   --  @field Code The code's value.
   --  @field Font The build's font entry.
   --  @field Glyph The glyph index (0 when unmapped).
   --  @field Text_First Index in Scalars of its text.
   --  @field Text_Count Scalars of its text.
   --  @field Source Where the text comes from.
   --  @field Placement Text space (an em) to canonical space at the glyph's
   --  origin (the vertical writing position vector already applied).
   --  @field Advance Canonical displacement to the next glyph.
   --  @field Width The glyph's horizontal width w0 in text space (ems).
   --  @field Ascent The font's ascent in text space (ems).
   --  @field Descent The font's descent in text space (ems, negative).
   --  @field Ink Canonical bounds of the drawn outline.
   --  @field Has_Ink Whether the outline was drawn (Ink is valid).
   --  @field Visible Whether the glyph paints (render mode 3 and 7 do not).
   --  @field Hidden Whether it lies in hidden optional content.
   --  @field Condition The optional-content condition that shows it
   --  (Layers.Nodes; 0: always), when it is not Hidden.
   --  @field In_Program Whether it lies in a pattern cell or soft-mask group.
   --  @field Vertical Whether the font writes vertically.
   --  @field Marked_Id The MCID of the innermost marked content with one, or -1.
   --  @field Span The ActualText span holding it (Spans), or 0.
   type Cluster is record
      Run         : Natural := 0;
      Code_First  : Positive := 1;
      Code_Length : Natural := 0;
      Code        : Interfaces.Unsigned_32 := 0;
      Font        : Natural := 0;
      Glyph       : Natural := 0;
      Text_First  : Positive := 1;
      Text_Count  : Natural := 0;
      Source      : Text_Source := No_Text;
      Placement   : Geometry.Matrix := Geometry.Identity;
      Advance     : Geometry.Point := (0.0, 0.0);
      Width       : Long_Float := 0.0;
      Ascent      : Long_Float := 0.8;
      Descent     : Long_Float := -0.2;
      Ink         : Geometry.Rectangle := ((0.0, 0.0), (0.0, 0.0));
      Has_Ink     : Boolean := False;
      Visible     : Boolean := True;
      Hidden      : Boolean := False;
      Condition   : Natural := 0;
      In_Program  : Boolean := False;
      Vertical    : Boolean := False;
      Marked_Id   : Integer := -1;
      Span        : Natural := 0;
   end record;

   --  An ActualText span (ISO 32000-2 §14.9.4): its replacement text
   --  Scalars (Text_First .. Text_First + Text_Count - 1), which replaces the
   --  text of every glyph in it once.
   --  @field Text_First Index in Scalars.
   --  @field Text_Count Scalars of the text.
   --  @field Valid Whether the string decoded without replacement.
   --  @field Before Clusters shown before the span began.
   --  @field Hidden Whether it began in hidden optional content.
   --  @field Condition The optional-content condition it began in (0: none).
   --  @field In_Program Whether it began in a pattern cell or soft-mask group.
   type Span is record
      Text_First : Positive := 1;
      Text_Count : Natural := 0;
      Valid      : Boolean := True;
      Before     : Natural := 0;
      Hidden     : Boolean := False;
      Condition  : Natural := 0;
      In_Program : Boolean := False;
   end record;

   package Span_Vectors is new Ada.Containers.Vectors (Positive, Span);
   package Scalar_Vectors is new Ada.Containers.Vectors (Positive, Natural);

   package Cluster_Vectors is new Ada.Containers.Vectors (Positive, Cluster);

   --  Accounted sizes per stored element.
   Command_Bytes : constant := 512;
   Segment_Bytes : constant := 64;
   Float_Bytes   : constant := 8;
   Name_Bytes    : constant := 64;
   Cluster_Bytes : constant := 256;
   Scalar_Bytes  : constant := 4;
   Span_Bytes    : constant := 64;
   Ink_Bytes     : constant := 512;   --  two inks of Plate_Count tints and flags
   Transfer_Bytes : constant := 3 * (Transfer_Steps + 1) * 4 + 64;
   Black_Bytes    : constant := 2 * (Transfer_Steps + 1) * 4 + 64;

   type Snapshot is new Pdflib.Snapshot_Core with record
      Pool        : Budgets.Pool;
      Commands    : Command_Vectors.Vector;
      Segments    : Segment_Vectors.Vector;
      Dashes      : Float_Vectors.Vector;
      Bytes       : Byte_Vectors.Vector;
      Names       : Name_Vectors.Vector;
      Images      : Image_Vectors.Vector;   --  shared decoded images, released with the snapshot
      Programs    : Command_Vectors.Vector; --  pattern cells and soft-mask groups (ranges)
      Patterns    : Pattern_Vectors.Vector;
      Masks       : Mask_Vectors.Vector;
      Shadings    : Shading_Vectors.Vector;
      Transfers   : Transfer_Vectors.Vector;  --  transfer function sets (DC.Command.Transfer)
      Blacks      : Black_Vectors.Vector;     --  BG and UCR pairs (DC.Command.Black_Generation)
      Clusters    : Cluster_Vectors.Vector; --  shown glyphs in order
      Fonts       : Font_Style_Vectors.Vector;   --  styles of the font entries (Cluster.Font, D68)
      Scalars     : Scalar_Vectors.Vector;  --  their text, and ActualText
      Spans       : Span_Vectors.Vector;
      Text_Complete : Boolean := True;      --  no shown text was lost (font, annotation)
      Inks        : Ink_Vectors.Vector;     --  plate colours of painting commands (Command.Ink)
      Overprint   : Boolean := False;       --  an ink keeps a plate: the page uses overprint (D33)
      Wants_Tints : Boolean := False;       --  an image marking plates was drawn without its tint plane (D33)
      CMYK_Group  : Boolean := False;       --  the page group blends in DeviceCMYK (D37)
      Gray_Group  : Boolean := False;       --  the page group blends in DeviceGray (D39)
      CMYK_Groups : Boolean := False;       --  an isolated group blends in DeviceCMYK (D39)
      Transparent : Boolean := False;       --  a paint uses transparency: an alpha, blend mode, mask (D37)
      Functions   : Pdflib.Internal.Functions.Store;
      Layers      : Optional_Content_States.Table;   --  usage-dependent optional content (D34)
      Built_Event : Optional_Content_States.Event_Kind := Optional_Content_States.View;   --  the build intent's
      Complete    : Boolean := False;
      Page_Index  : Positive := 1;
      Page_Width  : Long_Float := 0.0;
      Page_Height : Long_Float := 0.0;
      Session     : Session_Handle;                              --  for operations after Close
      Profile     : Limits.Limit_Profile := Limits.Default_Profile;
   end record;

   type Snapshot_Access is access all Snapshot;

   --  Whether S is composited on ink plates when rendered: it overprints and
   --  Simulate is set, or its page group blends in DeviceCMYK and it uses
   --  transparency (SPECIFICATION D33, D37); otherwise blending happens in
   --  RGB, with the same result for opaque painting.
   function Uses_Plates (S : Snapshot; Simulate : Boolean) return Boolean is
     ((Simulate and then S.Overprint) or else (S.CMYK_Group and then S.Transparent));

   --  Allocates an empty snapshot.
   function Create return Snapshot_Access;

   --  Finalizes and deallocates a snapshot made by Create; sets Item null.
   procedure Free (Item : in out Snapshot_Access);

   --  The snapshot of a list, or null when it is not built.
   function Get (List : Pdflib.Display_List_Base'Class) return Snapshot_Access;

   --  Installs Item as the list's snapshot (the list must not hold one).
   procedure Set (List : in out Pdflib.Display_List_Base'Class; Item : Snapshot_Access);

   --  Frees the list's snapshot, if any.
   procedure Clear (List : in out Pdflib.Display_List_Base'Class);

end Pdflib.Internal.Display_Data;
