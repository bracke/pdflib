with Pdflib.Geometry;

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
package Pdflib.Display_Commands
  with Preelaborate
is

   type Fill_Rule is (Nonzero, Even_Odd);

   type Line_Cap is (Butt_Cap, Round_Cap, Projecting_Square_Cap);

   type Line_Join is (Miter_Join, Round_Join, Bevel_Join);

   --  Output colour spaces of display colours (calibrated colours arrive as DeviceRGB).
   type Colour_Space_Kind is (Device_Gray, Device_RGB, Device_CMYK);

   type Component_Array is array (1 .. 4) of Long_Float;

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

   type Segment_Kind is (Move_To, Line_To, Curve_To, Close_Path);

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

   No_Name : constant Name_Id := 0;

   --  @value Fill_Path Fill Path with Rule and Fill_Colour.
   --  @value Stroke_Path Stroke Path with Stroke and Stroke_Colour.
   --  @value Fill_And_Stroke_Path Fill, then stroke, the same path.
   --  @value Push_Clip Intersect the clip with Path under Rule.
   --  @value Pop_Clip Restore the clip saved before the matching Push_Clip
   --  commands (Count of them).
   --  @value Begin_Form Start of a Form XObject (Form is its object number).
   --  @value End_Form End of that form.
   --  @value Text_Run A text-showing string (glyph placement in phase 8).
   --  @value Begin_Marked_Content BMC/BDC with Tag.
   --  @value End_Marked_Content EMC.
   --  @value Marked_Point MP/DP with Tag.
   --  @value Draw_Image Paint image Image over the unit square of user
   --  space (stencil masks in Fill_Colour), with Fill_Alpha.
   --  @value Paint_Shading Paint shading Shading (in user space) over the
   --  current clip (operator sh), with Fill_Alpha.
   --  @value Begin_Group Start of a transparency group (Isolated, Knockout);
   --  the group is composited at End_Group with Fill_Alpha, Blend and
   --  Soft_Mask of this command.
   --  @value End_Group End of the innermost open group.
   --  @value Begin_Annotation Start of the appearance of annotation
   --  Annotation (its position in the page's /Annots, from 1); the
   --  appearance follows as a form.
   --  @value End_Annotation End of that appearance.
   type Command_Kind is
     (Fill_Path, Stroke_Path, Fill_And_Stroke_Path, Push_Clip, Pop_Clip, Begin_Form, End_Form, Text_Run,
      Begin_Marked_Content, End_Marked_Content, Marked_Point, Draw_Image, Paint_Shading, Begin_Group, End_Group,
      Begin_Annotation, End_Annotation);

   --  Separable blend modes (ISO 32000-2 11.3.5.2); Compatible is Normal.
   --  The nonseparable modes are not supported in V1.
   type Blend_Mode is
     (Normal, Multiply, Screen, Overlay, Darken, Lighten, Color_Dodge, Color_Burn, Hard_Light, Soft_Light,
      Difference, Exclusion);

   --  Text-showing parameters of a Text_Run (raw; glyphs in phase 8).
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
   --  @field Annotation Annotation position in /Annots (Begin/End_Annotation).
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
      Annotation    : Natural := 0;
   end record;

end Pdflib.Display_Commands;
