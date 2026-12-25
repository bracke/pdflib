with Pdflib.Geometry;

package Pdflib.Display_Commands
  with Preelaborate
is

   --  @summary
   --  Value types of display-list commands.
   --
   --  @description
   --  A display list is a sequence of Command records in paint order. Paths,
   --  dash arrays, text bytes and names are stored in the list and referenced
   --  by ranges or identifiers; Pdflib.Display_Lists gives access to them.
   --  Every coordinate is in the user space of the command, and Transform maps
   --  that user space to canonical page space (Pdflib.Pages), so a command can
   --  be replayed without any other state.

   --  Rule that decides which points are inside a path (fill or clip).
   --  @enum Nonzero Nonzero winding number rule (f, W).
   --  @enum Even_Odd Even-odd rule (f*, W*).
   type Fill_Rule is (Nonzero, Even_Odd);

   --  Shape of the ends of open subpaths and dashes (PDF line cap style).
   --  @enum Butt_Cap Square end at the end point (style 0).
   --  @enum Round_Cap Semicircular end around the end point (style 1).
   --  @enum Projecting_Square_Cap Square end extending half the line width beyond the end point (style 2).
   type Line_Cap is (Butt_Cap, Round_Cap, Projecting_Square_Cap);

   --  Shape of the corners where stroked segments meet (PDF line join style).
   --  @enum Miter_Join Mitered corner, beveled beyond the miter limit (style 0).
   --  @enum Round_Join Rounded corner (style 1).
   --  @enum Bevel_Join Beveled corner (style 2).
   type Line_Join is (Miter_Join, Round_Join, Bevel_Join);

   --  Output colour spaces of display colours (calibrated colours arrive as DeviceRGB).
   --  @enum Device_Gray One component, gray level (0 black, 1 white).
   --  @enum Device_RGB Three components: red, green, blue.
   --  @enum Device_CMYK Four components: cyan, magenta, yellow, black; the renderer approximates them in RGB.
   --  A list built with a usable output intent holds none: that profile converts DeviceCMYK to DeviceRGB.
   type Colour_Space_Kind is (Device_Gray, Device_RGB, Device_CMYK);

   --  The blending colour space of a transparency group (ISO 32000-2 11.6.6).
   --  @enum Inherited The group composites in its parent's space: a non-isolated
   --  group, or an isolated one without /CS.
   --  @enum Blend_Gray An isolated group with a one-component /CS: colours painted
   --  into it are converted to gray.
   --  @enum Blend_RGB An isolated group with a three-component /CS.
   --  @enum Blend_CMYK An isolated group with a four-component /CS, composited on
   --  the process plates.
   type Blending_Space is (Inherited, Blend_Gray, Blend_RGB, Blend_CMYK);

   --  Colour components; Colour.Count says how many are used.
   type Component_Array is array (1 .. 4) of Long_Float;

   --  A colour in one of the device colour spaces.
   --  @field Space The colour space.
   --  @field Components Components in [0, 1]; only the first Count are used.
   --  @field Count 1, 3 or 4.
   type Colour is record
      Space      : Colour_Space_Kind := Device_Gray;
      Components : Component_Array := [others => 0.0];
      Count      : Positive range 1 .. 4 := 1;
   end record;

   --  Opaque black in DeviceGray: the initial colour.
   Black : constant Colour := (Space => Device_Gray, Components => [others => 0.0], Count => 1);

   --  Kind of a path segment.
   --  @enum Move_To Starts a new subpath at P1 (m).
   --  @enum Line_To Straight line from the current point to P1 (l).
   --  @enum Curve_To Cubic Bezier curve from the current point through controls P1, P2 to P3 (c, v, y).
   --  @enum Close_Path Closes the current subpath with a line to its start (h); no points are used.
   type Segment_Kind is (Move_To, Line_To, Curve_To, Close_Path);

   --  One path segment; points are in the user space of the command that holds the path.
   --  @field Kind Segment kind.
   --  @field P1 End point (Move_To, Line_To) or first control point.
   --  @field P2 Second control point (Curve_To).
   --  @field P3 End point (Curve_To).
   type Segment is record
      Kind : Segment_Kind := Move_To;
      P1   : Geometry.Point;
      P2   : Geometry.Point;
      P3   : Geometry.Point;
   end record;

   --  A range of stored segments, dash lengths or bytes.
   --  @field First Index of the first element (1-based).
   --  @field Count Number of elements.
   type Item_Range is record
      First : Positive := 1;
      Count : Natural := 0;
   end record;

   --  Stroke parameters of the graphics state, in the user space of the command.
   --  @field Width Line width in user space (0 is the thinnest line).
   --  @field Cap Line cap.
   --  @field Join Line join.
   --  @field Miter_Limit Miter limit (>= 1).
   --  @field Dash Dash lengths (empty for solid).
   --  @field Dash_Phase Dash phase.
   type Stroke_Style is record
      Width       : Long_Float := 1.0;
      Cap         : Line_Cap := Butt_Cap;
      Join        : Line_Join := Miter_Join;
      Miter_Limit : Long_Float := 10.0;
      Dash        : Item_Range;
      Dash_Phase  : Long_Float := 0.0;
   end record;

   --  Identifier of a stored name (resource or tag name); 0 is none.
   type Name_Id is new Natural;

   --  The absent name.
   No_Name : constant Name_Id := 0;

   --  What a command does. Structure-only kinds (forms, annotations, marked
   --  content and text runs) paint nothing; visible text is painted by the
   --  glyph-outline path commands emitted after its Text_Run.
   --  @enum Fill_Path Fill Path with Rule and Fill_Colour.
   --  @enum Stroke_Path Stroke Path with Stroke and Stroke_Colour.
   --  @enum Fill_And_Stroke_Path Fill, then stroke, the same path.
   --  @enum Push_Clip Intersect the clip with Path under Rule.
   --  @enum Pop_Clip Restore the clip saved before the matching Push_Clip
   --  commands (Count of them).
   --  @enum Begin_Form Start of a Form XObject (Form is its object number).
   --  @enum End_Form End of that form.
   --  @enum Text_Run A text-showing string, kept raw for text extraction (Text).
   --  @enum Begin_Marked_Content BMC/BDC with Tag.
   --  @enum End_Marked_Content EMC.
   --  @enum Marked_Point MP/DP with Tag.
   --  @enum Draw_Image Paint image Image over the unit square of user
   --  space (stencil masks in Fill_Colour), with Fill_Alpha.
   --  @enum Paint_Shading Paint shading Shading (in user space) over the
   --  current clip (operator sh), with Fill_Alpha.
   --  @enum Begin_Group Start of a transparency group (Isolated, Knockout);
   --  the group is composited at End_Group with Fill_Alpha, Blend and
   --  Soft_Mask of this command.
   --  @enum End_Group End of the innermost open group.
   --  @enum Begin_Annotation Start of the appearance of annotation
   --  Annotation (its position in the page's /Annots, from 1); the
   --  appearance follows as a form.
   --  @enum End_Annotation End of that appearance.
   type Command_Kind is
     (Fill_Path, Stroke_Path, Fill_And_Stroke_Path, Push_Clip, Pop_Clip, Begin_Form, End_Form, Text_Run,
      Begin_Marked_Content, End_Marked_Content, Marked_Point, Draw_Image, Paint_Shading, Begin_Group, End_Group,
      Begin_Annotation, End_Annotation);

   --  Blend modes: the separable modes (ISO 32000-2 11.3.5.2; Compatible
   --  is Normal) and the non-separable modes (11.3.5.3), which pdflib
   --  computes on straight RGB colour.
   --  @enum Normal Source colour (B = Cs).
   --  @enum Multiply Product of backdrop and source.
   --  @enum Screen Complement of the product of the complements.
   --  @enum Overlay Hard_Light with backdrop and source exchanged.
   --  @enum Darken Smaller of backdrop and source.
   --  @enum Lighten Larger of backdrop and source.
   --  @enum Color_Dodge Backdrop brightened to reflect the source.
   --  @enum Color_Burn Backdrop darkened to reflect the source.
   --  @enum Hard_Light Multiply or Screen, chosen by the source.
   --  @enum Soft_Light Darkens or lightens, chosen by the source.
   --  @enum Difference Absolute difference of backdrop and source.
   --  @enum Exclusion Like Difference with lower contrast (Cb + Cs - 2 Cb Cs).
   --  @enum Hue Hue of the source with saturation and luminosity of the backdrop.
   --  @enum Saturation Saturation of the source with hue and luminosity of the backdrop.
   --  @enum Color Hue and saturation of the source with luminosity of the backdrop.
   --  @enum Luminosity Luminosity of the source with hue and saturation of the backdrop.
   type Blend_Mode is
     (Normal, Multiply, Screen, Overlay, Darken, Lighten, Color_Dodge, Color_Burn, Hard_Light, Soft_Light,
      Difference, Exclusion, Hue, Saturation, Color, Luminosity);

   --  Text-showing parameters of a Text_Run (raw operands of the text state).
   --  @field Font Font resource name.
   --  @field Size Font size (Tf).
   --  @field Text_Matrix Text matrix at the start of the run when Matrix_Known.
   --  @field Matrix_Known False when the run follows another run without
   --  repositioning (its start depends on glyph advances).
   --  @field Adjustment TJ adjustment preceding the string, in thousandths
   --  of text space.
   --  @field Character_Spacing Tc.
   --  @field Word_Spacing Tw.
   --  @field Horizontal_Scale Tz, percent.
   --  @field Leading TL.
   --  @field Rise Ts.
   --  @field Render_Mode Tr (0 .. 7).
   --  @field Bytes The string's bytes.
   type Text_Parameters is record
      Font              : Name_Id := No_Name;
      Size              : Long_Float := 0.0;
      Text_Matrix       : Geometry.Matrix := Geometry.Identity;
      Matrix_Known      : Boolean := True;
      Adjustment        : Long_Float := 0.0;
      Character_Spacing : Long_Float := 0.0;
      Word_Spacing      : Long_Float := 0.0;
      Horizontal_Scale  : Long_Float := 100.0;
      Leading           : Long_Float := 0.0;
      Rise              : Long_Float := 0.0;
      Render_Mode       : Natural range 0 .. 7 := 0;
      Bytes             : Item_Range;
   end record;

   --  One drawing command.
   --  @field Kind What the command does.
   --  @field Offset Byte offset of the operator in its content (source location).
   --  @field Form Object number of the form whose content holds the
   --  operator, 0 for page content.
   --  @field Transform User space of the command to canonical page space.
   --  @field Path The path (Fill/Stroke/Push_Clip).
   --  @field Rule Fill or clip rule.
   --  @field Fill_Colour Non-stroking colour.
   --  @field Stroke_Colour Stroking colour.
   --  @field Fill_Alpha Non-stroking constant alpha (ca).
   --  @field Stroke_Alpha Stroking constant alpha (CA).
   --  @field Stroke Line style.
   --  @field Count Number of clips restored (Pop_Clip).
   --  @field Tag Marked-content tag.
   --  @field Text Text-run parameters.
   --  @field Image Image identifier of the list (Draw_Image), from 1.
   --  @field Blend Blend mode of the painting.
   --  @field Soft_Mask Soft-mask identifier in effect (0: none).
   --  @field Alpha_Is_Shape The AIS flag: constant alpha and soft mask are
   --  shape rather than opacity.
   --  @field Fill_Pattern Pattern identifier used for filling (0: Fill_Colour);
   --  with an uncoloured pattern, Fill_Colour is the colour it is painted in.
   --  @field Stroke_Pattern Pattern identifier used for stroking (0: Stroke_Colour).
   --  @field Shading Shading identifier (Paint_Shading).
   --  @field Isolated Whether the group is isolated (Begin_Group).
   --  @field Knockout Whether the group is a knockout group (Begin_Group).
   --  @field Group_Space The blending colour space of the group (Begin_Group,
   --  SPECIFICATION D39); a calibrated or ICC-based /CS blends in the device
   --  space of as many components.
   --  @field Annotation Annotation position in /Annots (Begin/End_Annotation).
   --  @field Fixed_Size Begin_Annotation of a NoZoom annotation: its
   --  appearance keeps its size at every magnification, scaled about Anchor
   --  when rendered (ISO 32000-2 12.5.3).
   --  @field Anchor Begin_Annotation: the upper-left corner of the
   --  annotation's /Rect in canonical page space, the point a NoZoom or
   --  NoRotate appearance keeps fixed.
   --  @field Ink Painting commands: the identifier of the plate colours of the
   --  fill and stroke for the overprint simulation (0: the process colours
   --  given by Fill_Colour and Stroke_Colour, every colorant painted).
   --  @field Transfer Transfer function set of the graphics state (TR or
   --  TR2, ISO 32000-2 10.5) in effect for a painting command, an identifier
   --  of the display list from 1; 0 is the identity (also for /Identity and
   --  /Default). The renderer applies it per pixel in the output device's
   --  RGB space, using the set of the topmost fully opaque object (11.7.5.2).
   --  @field Black_Generation Black-generation and undercolour-removal
   --  functions of the graphics state (BG/BG2, UCR/UCR2, ISO 32000-2
   --  10.4.2.4) in effect for a painting command, an identifier of the display
   --  list from 1; 0 is the device default, no black generation and no
   --  undercolour removal (also for /Default). They apply only where an RGB
   --  colour is converted to CMYK: on the plates of the overprint simulation.
   --  @field Visibility Painting commands (Fill_Path, Stroke_Path,
   --  Fill_And_Stroke_Path, Draw_Image, Paint_Shading, Text_Run) of optional
   --  content whose visibility depends on usage application: the condition
   --  that shows them, decided by Display_Lists.Is_Shown for a set of
   --  Optional_Content.Usage_Settings (SPECIFICATION D34); 0: always shown.
   type Command is record
      Kind          : Command_Kind := Fill_Path;
      Offset        : Byte_Count := 0;
      Form          : Natural := 0;
      Transform     : Geometry.Matrix := Geometry.Identity;
      Path          : Item_Range;
      Rule          : Fill_Rule := Nonzero;
      Fill_Colour   : Colour := Black;
      Stroke_Colour : Colour := Black;
      Fill_Alpha    : Long_Float := 1.0;
      Stroke_Alpha  : Long_Float := 1.0;
      Stroke        : Stroke_Style;
      Count         : Natural := 0;
      Tag           : Name_Id := No_Name;
      Text          : Text_Parameters;
      Image         : Natural := 0;
      Blend         : Blend_Mode := Normal;
      Soft_Mask     : Natural := 0;
      Alpha_Is_Shape : Boolean := False;
      Fill_Pattern  : Natural := 0;
      Stroke_Pattern : Natural := 0;
      Shading       : Natural := 0;
      Isolated      : Boolean := False;
      Knockout      : Boolean := False;
      Group_Space   : Blending_Space := Inherited;
      Annotation    : Natural := 0;
      Fixed_Size    : Boolean := False;
      Anchor        : Geometry.Point;
      Ink           : Natural := 0;
      Transfer      : Natural := 0;
      Black_Generation : Natural := 0;
      Visibility    : Natural := 0;
   end record;

end Pdflib.Display_Commands;
