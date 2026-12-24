with Ada.Numerics.Long_Elementary_Functions;
with Interfaces;
with Ada.Containers.Ordered_Maps;
with Ada.Containers.Ordered_Sets;
with Ada.Containers.Vectors;
with Ada.Finalization;
with Ada.Strings.Unbounded;
with Ada.Strings.Wide_Wide_Unbounded;
with Ada.Unchecked_Deallocation;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Internal.Appearances;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Colour_Spaces;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Fonts;
with Pdflib.Internal.Functions;
with Pdflib.Internal.ICC;
with Pdflib.Internal.Images;
with Pdflib.Internal.Shadings;
with Pdflib.Internal.Lexer;
with Pdflib.Internal.Name_Trees;
with Pdflib.Internal.Parser;
with Pdflib.Internal.Sources;
with Pdflib.Metadata;

package body Pdflib.Internal.Content is

   use type Objects.Object_Kind;
   use type Interfaces.Unsigned_8;
   use type Lexer.Token_Kind;
   use type Optional_Content.Intent_Kind;
   use type Display_Commands.Colour_Space_Kind;
   use type Ada.Containers.Count_Type;
   use type Interfaces.Unsigned_32;
   use type Objects.Object_Number;
   use type Pdflib.Diagnostics.Severity;
   use type Pdflib.Internal.Fonts.Outline_Result;

   package DC renames Pdflib.Display_Commands;
   package Diag renames Pdflib.Diagnostics;
   package DD renames Display_Data;
   package CS renames Pdflib.Internal.Colour_Spaces;

   ---------------------------------------------------------------------
   --  Operator table

   function Spelling (Item : Operator) return String is
     (case Item is
         when Op_q => "q", when Op_Q_Restore => "Q", when Op_cm => "cm", when Op_w => "w",
         when Op_J_Cap => "J", when Op_j_Join => "j", when Op_M_Miter => "M", when Op_d => "d",
         when Op_ri => "ri", when Op_i => "i", when Op_gs => "gs", when Op_m => "m", when Op_l => "l",
         when Op_c => "c", when Op_v => "v", when Op_y => "y", when Op_h => "h", when Op_re => "re",
         when Op_S_Stroke => "S", when Op_s_Close_Stroke => "s", when Op_f => "f", when Op_F_Fill => "F",
         when Op_f_Star => "f*", when Op_B_Fill_Stroke => "B", when Op_B_Star => "B*", when Op_b_Close => "b",
         when Op_b_Star_Close => "b*", when Op_n => "n", when Op_W_Clip => "W", when Op_W_Star => "W*",
         when Op_BT => "BT", when Op_ET => "ET", when Op_Tc => "Tc", when Op_Tw => "Tw", when Op_Tz => "Tz",
         when Op_TL => "TL", when Op_Tf => "Tf", when Op_Tr => "Tr", when Op_Ts => "Ts", when Op_Td => "Td",
         when Op_TD_Lead => "TD", when Op_Tm => "Tm", when Op_T_Star => "T*", when Op_Tj => "Tj",
         when Op_TJ_Array => "TJ", when Op_Quote => "'", when Op_Double_Quote => """",
         when Op_CS_Stroke => "CS", when Op_cs => "cs", when Op_SC_Stroke => "SC", when Op_sc => "sc",
         when Op_SCN_Stroke => "SCN", when Op_scn => "scn", when Op_G_Stroke => "G", when Op_g => "g",
         when Op_RG_Stroke => "RG", when Op_rg => "rg", when Op_K_Stroke => "K", when Op_k => "k",
         when Op_sh => "sh", when Op_Do => "Do", when Op_BI => "BI", when Op_ID => "ID", when Op_EI => "EI",
         when Op_BMC => "BMC", when Op_BDC => "BDC", when Op_EMC => "EMC", when Op_MP => "MP", when Op_DP => "DP",
         when Op_BX => "BX", when Op_EX => "EX", when Op_d0 => "d0", when Op_d1 => "d1");

   procedure Lookup (Word : String; Item : out Operator; Found : out Boolean) is
   begin
      for Candidate in Operator loop
         if Spelling (Candidate) = Word then
            Item := Candidate;
            Found := True;
            return;
         end if;
      end loop;
      Item := Op_q;
      Found := False;
   end Lookup;

   ---------------------------------------------------------------------
   --  Compiler state

   type Text_State is record
      Character_Spacing : Long_Float := 0.0;
      Word_Spacing      : Long_Float := 0.0;
      Horizontal_Scale  : Long_Float := 100.0;
      Leading           : Long_Float := 0.0;
      Font              : DC.Name_Id := DC.No_Name;
      Size              : Long_Float := 0.0;
      Render_Mode       : Natural range 0 .. 7 := 0;
      Rise              : Long_Float := 0.0;
      Font_Entry        : Natural := 0;   --  entry of the compiler's font cache, 0: no Tf yet
   end record;

   --  How a current colour was set, so that a change of rendering intent can
   --  convert it again: the intent applies when the colour paints.
   type Source_Kind is (From_Initial, From_Values, From_Index, From_Pattern);
   type Colour_Source is record
      Kind   : Source_Kind := From_Initial;
      Values : CS.Value_Array := [others => 0.0];
      Index  : Natural := 0;
   end record;

   type Graphics_State is record
      CTM           : Geometry.Matrix := Geometry.Identity;
      Stroke        : DC.Stroke_Style;
      Fill_Colour   : DC.Colour := DC.Black;
      Stroke_Colour : DC.Colour := DC.Black;
      Fill_Space    : CS.Space;
      Stroke_Space  : CS.Space;
      Fill_Alpha    : Long_Float := 1.0;
      Stroke_Alpha  : Long_Float := 1.0;
      Fill_Pattern  : Natural := 0;
      Stroke_Pattern : Natural := 0;
      Blend         : DC.Blend_Mode := DC.Normal;
      Soft_Mask     : Natural := 0;
      Alpha_Shape   : Boolean := False;
      Text          : Text_State;
      Clips         : Natural := 0;   --  Push_Clip commands since this level began
      Intent        : ICC.Intent := ICC.Relative_Colorimetric;   --  ri, /RI
      Fill_Source   : Colour_Source;
      Stroke_Source : Colour_Source;
   end record;

   package State_Vectors is new Ada.Containers.Vectors (Positive, Graphics_State);
   package Object_Vectors is new Ada.Containers.Vectors (Positive, Objects.Object, Objects."=");
   package Segment_Vectors renames DD.Segment_Vectors;
   package Number_Sets is new Ada.Containers.Ordered_Sets (Objects.Object_Number, Objects."<", Objects."=");
   package Image_Maps is new Ada.Containers.Ordered_Maps (Image_Cache.Key, Positive, Image_Cache."<");

   --  A bitmap glyph of a build: its font's slot times 2**32 plus its glyph.
   package Glyph_Image_Maps is new Ada.Containers.Ordered_Maps (Long_Long_Integer, Positive);
   package Program_Maps is new Ada.Containers.Ordered_Maps
     (Objects.Object_Number, DC.Item_Range, Objects."<", DC."=");
   package Program_Stacks is new Ada.Containers.Vectors
     (Positive, DD.Command_Vectors.Vector, DD.Command_Vectors."=");

   --  Fonts used by one build, loaded on their first shown string.
   type Font_Access is access Fonts.Font;

   procedure Free is new Ada.Unchecked_Deallocation (Fonts.Font, Font_Access);

   --  @field Number Object number of an indirect font dictionary (0: direct).
   --  @field Dictionary The font dictionary.
   --  @field Font The loaded font, null until loaded or when loading failed.
   --  @field Outcome Success, or why loading failed.
   --  @field Reason The failure's diagnostic code.
   --  @field Reported Whether the failure was reported (Best_Effort).
   --  @field Language The language in effect where it was loaded.
   --  @field Variant_Of 0, or the entry of the same dictionary that Tf
   --  selects, of which this is the font loaded under another language
   --  (SPECIFICATION D31); Tf never selects a variant itself.
   type Font_Entry is record
      Number     : Objects.Object_Number := 0;
      Dictionary : Objects.Object;
      Font       : Font_Access;
      Tried      : Boolean := False;
      Outcome    : Status := Success;
      Reason     : Diag.Code := Diag.Font_Invalid;
      Reported   : Boolean := False;
      Language   : Font_Substitutes.Language_Choice;
      Variant_Of : Natural := 0;
   end record;

   package Font_Vectors is new Ada.Containers.Vectors (Positive, Font_Entry);

   --  One content stream of the data being run: where it starts in that data
   --  and which object it is, so diagnostics name the stream and an offset in it.
   type Stream_Part is record
      Start      : Byte_Count := 0;
      Number     : Long_Long_Integer := Diagnostics.No_Value;
      Generation : Long_Long_Integer := Diagnostics.No_Value;
   end record;
   package Part_Vectors is new Ada.Containers.Vectors (Positive, Stream_Part);

   type Font_Cache is new Ada.Finalization.Limited_Controlled with record
      Items : Font_Vectors.Vector;
   end record;

   overriding procedure Finalize (Item : in out Font_Cache);

   overriding procedure Finalize (Item : in out Font_Cache) is
   begin
      for E of Item.Items loop
         Free (E.Font);
      end loop;
      Item.Items.Clear;
   end Finalize;

   --  One open marked-content sequence: its MCID (-1: none), the ActualText
   --  span it begins (0: none) and the language in effect inside it (its
   --  /Lang, else the enclosing one; SPECIFICATION D31).
   type Mark is record
      Marked_Id : Integer := -1;
      Span      : Natural := 0;
      Language  : Font_Substitutes.Language_Choice;
   end record;

   package Mark_Vectors is new Ada.Containers.Vectors (Positive, Mark);

   type Context_Kind is (Page_Level, Path_Object, Text_Object);
   type Clip_Kind is (No_Clip, Clip_Nonzero, Clip_Even_Odd);

   type Compiler is limited record
      Mode         : Build_Mode := Strict;
      Complete     : Boolean := True;
      Truncated    : Boolean := False;   --  a page content stream was cut after truncated data (D28)
      GS           : Graphics_State;
      Stack        : State_Vectors.Vector;
      Operands     : Object_Vectors.Vector;
      Context      : Context_Kind := Page_Level;
      Path         : Segment_Vectors.Vector;
      Has_Current  : Boolean := False;
      Current      : Geometry.Point;
      Start        : Geometry.Point;
      Pending      : Clip_Kind := No_Clip;
      Text_Matrix  : Geometry.Matrix := Geometry.Identity;
      Line_Matrix  : Geometry.Matrix := Geometry.Identity;
      Matrix_Known : Boolean := True;
      Base         : Natural := 0;   --  stack depth at the start of the current content
      Marked       : Natural := 0;
      Marks        : Mark_Vectors.Vector;   --  one per open marked-content sequence (BMC/BDC)
      Hidden_At    : Natural := 0;     --  marked-content level that hid content, 0: visible
      Visibility   : Optional_Content.Configuration;
      Compat       : Natural := 0;
      Form         : Natural := 0;
      Active_Forms : Number_Sets.Set;
      Image_Index  : Image_Maps.Map;   --  Image XObjects decoded in this build
      Glyph_Images : Glyph_Image_Maps.Map;   --  bitmap glyphs listed in this build
      Programs     : Program_Maps.Map; --  compiled pattern cells and mask groups, by object
      Sub          : Program_Stacks.Vector;   --  programs being compiled (innermost last)
      Uncoloured   : Natural := 0;     --  > 0 inside an uncoloured pattern cell
      Uncoloured_Glyph : Natural := 0; --  > 0 inside a Type3 glyph procedure begun with d1
      In_Glyph     : Natural := 0;     --  > 0 inside a Type3 glyph procedure
      Expect_Setter : Boolean := False; --  the next operator must be d0 or d1
      Glyph_Box    : Geometry.Rectangle := ((0.0, 0.0), (0.0, 0.0));   --  the last d1 box, glyph space
      Has_Glyph_Box : Boolean := False;
      Default_Space : Geometry.Matrix := Geometry.Identity;   --  default space of the current stream
      Empty_Pattern : Natural := 0;    --  the pattern that paints nothing (Pattern space, no scn)
      Operations   : Natural := 0;
      Segments     : Natural := 0;
      Glyphs       : Natural := 0;     --  glyph placements of the page
      Font_Set     : Font_Cache;
      Text_Clip    : Segment_Vectors.Vector;   --  glyph outlines of clipping text modes
      Clip_Text    : Boolean := False;          --  a clipping mode was used in this text object
      Resources    : Objects.Object;
      Offset       : Byte_Count := 0;
      Parts        : Part_Vectors.Vector;   --  content streams of the data being run, by Start
      Part         : Natural := 0;          --  the part holding Offset (0: none known)
   end record;

   procedure Compile_Page
     (Walk            : in out Resolver.Traversal;
      Page_Dictionary : Objects.Object;
      Resources       : Objects.Object;
      To_Canonical    : Geometry.Matrix;
      Mode            : Build_Mode;
      Catalog         : Objects.Object;
      Intent          : Optional_Content.Intent_Kind;
      Annotations     : Boolean;
      Rotated         : Boolean;
      Cache           : access Image_Cache.Cache;
      Substitutes     : Font_Substitutes.Settings;
      Target          : in out Display_Data.Snapshot;
      Complete        : out Boolean;
      Result          : out Status;
      Image_Resolution : Long_Float := 0.0;
      Output_Intent   : access Output_Intents.Cache := null)
   is separate;

end Pdflib.Internal.Content;
