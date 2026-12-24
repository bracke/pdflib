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
   is
      Op : constant not null access Budgets.Operation := Walk.Op;
      C  : Compiler;
      OI : aliased Output_Intents.Selection;   --  DeviceCMYK's profile, when Found (SPECIFICATION D30)
      Catalog_Language : Font_Substitutes.Language_Choice;   --  the catalog's /Lang, when a CJK font is set (D31)
      --  The structure tree's /ParentTree, by key, when a CJK font is set
      --  (D31), and the array of structure elements by MCID of the content
      --  being compiled (its /StructParents entry; null: none).
      Parent_Tree    : Name_Trees.Number_Vectors.Vector;
      Struct_Parents : Objects.Object;

      ------------------------------------------------------------------
      --  Failures and accounting

      --  The current offset within the content stream that holds it.
      function Local_Offset return Long_Long_Integer is
        (Long_Long_Integer (C.Offset)
         - (if C.Part = 0 then 0 else Long_Long_Integer (C.Parts (C.Part).Start)));

      --  Moves the location to the content stream holding C.Offset. Offsets only grow within one run,
      --  so the part index only advances.
      procedure Locate is
      begin
         if C.Parts.Is_Empty then
            return;
         end if;
         if C.Part = 0 then
            C.Part := 1;
         end if;
         while C.Part < Natural (C.Parts.Length) and then C.Parts (C.Part + 1).Start <= C.Offset loop
            C.Part := C.Part + 1;
         end loop;
         Op.Set_Object (C.Parts (C.Part).Number, C.Parts (C.Part).Generation);
      end Locate;

      procedure Fail (Id : Diag.Code; Value : Status := Invalid_Document) is
      begin
         Op.Fail (Id, Value, Result, Local_Offset);
      end Fail;

      --  An operator of a later phase. Strict: fail. Best_Effort: warn,
      --  mark incomplete and let the caller continue (Result = Success).
      procedure Later_Phase (Id : Diag.Code := Diag.Feature_Unsupported) is
      begin
         if C.Mode = Strict then
            Fail (Id, Unsupported_Feature);
         else
            Op.Note (Id, Diag.Warning, Local_Offset);
            Op.Messages.Flag (Diag.Unsupported_Visible_Content);
            C.Complete := False;
            Result := Success;
         end if;
      end Later_Phase;

      procedure Reserve (Bytes : Byte_Count) is
      begin
         Target.Pool.Reserve (Bytes, Result);
         if Result /= Success then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
         end if;
      end Reserve;

      function Add_Name (Text : String) return DC.Name_Id is
      begin
         for K in 1 .. Natural (Target.Names.Length) loop
            if Ada.Strings.Unbounded.To_String (Target.Names (K)) = Text then
               return DC.Name_Id (K);
            end if;
         end loop;
         Reserve (DD.Name_Bytes + Byte_Count (Text'Length));
         if Result /= Success then
            return DC.No_Name;
         end if;
         Target.Names.Append (Ada.Strings.Unbounded.To_Unbounded_String (Text));
         return DC.Name_Id (Target.Names.Length);
      end Add_Name;

      procedure Emit (Item : DC.Command) is
      begin
         if C.Hidden_At > 0 and then Item.Kind in DC.Fill_Path | DC.Stroke_Path | DC.Fill_And_Stroke_Path
           | DC.Draw_Image | DC.Paint_Shading | DC.Text_Run
         then
            Result := Success;   --  hidden optional content paints nothing
            return;
         end if;
         Reserve (DD.Command_Bytes);
         if Result = Success then
            if C.Sub.Is_Empty then
               Target.Commands.Append (Item);
            else
               C.Sub.Reference (C.Sub.Last_Index).Append (Item);
            end if;
         end if;
      end Emit;

      --  Sub-programs are collected apart and stored contiguously when done.
      procedure Begin_Program is
      begin
         C.Sub.Append (DD.Command_Vectors.Empty_Vector);
      end Begin_Program;

      procedure End_Program (Program : out DC.Item_Range) is
      begin
         Program := (First => Natural (Target.Programs.Length) + 1, Count => Natural (C.Sub.Last_Element.Length));
         Target.Programs.Append (C.Sub.Last_Element);
         C.Sub.Delete_Last;
      end End_Program;

      function Base_Command (Kind : DC.Command_Kind) return DC.Command is
        ((Kind          => Kind,
          Offset        => C.Offset,
          Form          => C.Form,
          Transform     => C.GS.CTM,
          Fill_Colour   => C.GS.Fill_Colour,
          Stroke_Colour => C.GS.Stroke_Colour,
          Fill_Alpha    => C.GS.Fill_Alpha,
          Stroke_Alpha  => C.GS.Stroke_Alpha,
          Stroke        => C.GS.Stroke,
          Blend         => C.GS.Blend,
          Soft_Mask     => C.GS.Soft_Mask,
          Alpha_Is_Shape => C.GS.Alpha_Shape,
          Fill_Pattern  => C.GS.Fill_Pattern,
          Stroke_Pattern => C.GS.Stroke_Pattern,
          others        => <>));

      ------------------------------------------------------------------
      --  Operands

      function Count return Natural is (Natural (C.Operands.Length));

      function Arg (K : Positive) return Objects.Object is (C.Operands (K));

      function Num (K : Positive) return Long_Float is (Objects.Number_Value (Arg (K)));

      --  Exactly N operands, all numbers.
      function Numbers (N : Natural) return Boolean is
      begin
         if Count /= N then
            return False;
         end if;
         for K in 1 .. N loop
            if not Objects.Is_Number (Arg (K)) then
               return False;
            end if;
         end loop;
         return True;
      end Numbers;

      function Is_Integral (K : Positive) return Boolean is (Objects.Kind (Arg (K)) = Objects.Integer_Object);

      procedure Bad_Operands is
      begin
         Fail (Diag.Operator_Operands_Invalid);
      end Bad_Operands;

      procedure Bad_Context is
      begin
         Fail (Diag.Operator_Context_Invalid);
      end Bad_Context;

      function Clamp (Value : Long_Float) return Long_Float is (Long_Float'Max (0.0, Long_Float'Min (1.0, Value)));

      --  Coordinates and matrix operands are bounded by the profile, and
      --  composed matrices by Matrix_Ceiling, so no product can overflow.
      Matrix_Ceiling : constant := 1.0E30;

      function Magnitude return Long_Float is (Long_Float (Op.Profile.Page_Coordinate_Magnitude));

      function Small (Value : Long_Float) return Boolean is (abs Value <= Magnitude);

      function Bounded (Item : Geometry.Matrix) return Boolean is
        (abs Item.A <= Matrix_Ceiling and then abs Item.B <= Matrix_Ceiling and then abs Item.C <= Matrix_Ceiling
         and then abs Item.D <= Matrix_Ceiling and then abs Item.E <= Matrix_Ceiling
         and then abs Item.F <= Matrix_Ceiling);

      --  Exactly N numeric operands, all within the coordinate magnitude;
      --  reports Bad_Operands or Resource_Limit_Exceeded otherwise.
      function Coordinates (N : Natural) return Boolean is
      begin
         if not Numbers (N) then
            Bad_Operands;
            return False;
         end if;
         for K in 1 .. N loop
            if not Small (Num (K)) then
               Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
               return False;
            end if;
         end loop;
         return True;
      end Coordinates;

      function Matrix_Operands return Geometry.Matrix is
        ((A => Num (1), B => Num (2), C => Num (3), D => Num (4), E => Num (5), F => Num (6)));

      ------------------------------------------------------------------
      --  Resources

      --  Looks up Category/Name in the current resources (Direct-resolved).
      procedure Resource (Category : String; Name : Objects.Object; Value : out Objects.Object;
                          Raw : out Objects.Object)
      is
         Group : Objects.Object;
      begin
         Value := Objects.Null_Value;
         Raw := Objects.Null_Value;
         --  No resource dictionary at all (absent or not a dictionary).
         if Objects.Kind (C.Resources) /= Objects.Dictionary_Object then
            Fail (Diag.Resource_Missing);
            return;
         end if;
         Walk.Direct (Objects.Get (C.Resources, Category), Group, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Group) /= Objects.Dictionary_Object
           or else not Objects.Has_Key (Group, Objects.Name_Text (Name))
         then
            Fail (Diag.Resource_Missing);
            return;
         end if;
         Raw := Objects.Get (Group, Objects.Name_Text (Name));
         Walk.Direct (Raw, Value, Result);
      end Resource;

      ------------------------------------------------------------------
      --  Paths

      procedure Add_Segment (Item : DC.Segment) is
      begin
         C.Segments := C.Segments + 1;
         if C.Segments > Natural (Op.Profile.Path_Segments) then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
         end if;
         C.Path.Append (Item);
         Result := Success;
      end Add_Segment;

      --  Stores the current path in the snapshot.
      procedure Store_Path (Stored : out DC.Item_Range) is
      begin
         Stored := (First => Natural (Target.Segments.Length) + 1, Count => Natural (C.Path.Length));
         Reserve (DD.Segment_Bytes * Byte_Count (C.Path.Length));
         if Result = Success then
            Target.Segments.Append (C.Path);
         end if;
      end Store_Path;

      --  Ends the path object: paints (unless Paint is None), then applies a
      --  pending clip, then clears the path.
      type Paint_Kind is (None, Fill, Stroke, Fill_Stroke);

      procedure Finish_Path (Requested : Paint_Kind; Rule : DC.Fill_Rule; Close : Boolean) is
         Stored : DC.Item_Range;
         Item   : DC.Command;
         --  A side whose space is a /None colorant makes no marks.
         Fills   : constant Boolean := Requested in Fill | Fill_Stroke and then not C.GS.Fill_Space.No_Marks;
         Strokes : constant Boolean := Requested in Stroke | Fill_Stroke and then not C.GS.Stroke_Space.No_Marks;
         Paint   : constant Paint_Kind :=
           (if Fills and then Strokes then Fill_Stroke elsif Fills then Fill elsif Strokes then Stroke else None);
      begin
         if C.Context /= Path_Object then
            Bad_Context;
            return;
         end if;
         if Close and then C.Has_Current then
            Add_Segment ((Kind => DC.Close_Path, others => <>));
            if Result /= Success then
               return;
            end if;
            C.Current := C.Start;
         end if;
         Store_Path (Stored);
         if Result /= Success then
            return;
         end if;
         if Paint /= None then
            Item := Base_Command ((case Paint is
                                     when Fill => DC.Fill_Path,
                                     when Stroke => DC.Stroke_Path,
                                     when others => DC.Fill_And_Stroke_Path));
            Item.Path := Stored;
            Item.Rule := Rule;
            Emit (Item);
            if Result /= Success then
               return;
            end if;
         end if;
         if C.Pending /= No_Clip then
            Item := Base_Command (DC.Push_Clip);
            Item.Path := Stored;
            Item.Rule := (if C.Pending = Clip_Even_Odd then DC.Even_Odd else DC.Nonzero);
            Emit (Item);
            if Result /= Success then
               return;
            end if;
            C.GS.Clips := C.GS.Clips + 1;
         end if;
         C.Path.Clear;
         C.Pending := No_Clip;
         C.Has_Current := False;
         C.Context := Page_Level;
         Result := Success;
      end Finish_Path;

      ------------------------------------------------------------------
      --  Graphics state

      procedure Push_State is
      begin
         if Natural (C.Stack.Length) >= Natural (Op.Profile.Graphics_State_Depth) then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
         end if;
         C.Stack.Append (C.GS);
         C.GS.Clips := 0;
         Result := Success;
      end Push_State;

      procedure Pop_State is
         Item : DC.Command;
      begin
         if C.GS.Clips > 0 then
            Item := Base_Command (DC.Pop_Clip);
            Item.Count := C.GS.Clips;
            Emit (Item);
            if Result /= Success then
               return;
            end if;
         end if;
         C.GS := C.Stack.Last_Element;
         C.Stack.Delete_Last;
         Result := Success;
      end Pop_State;

      --  Colour operators are illegal in uncoloured pattern cells and in
      --  Type3 glyph procedures begun with d1 (ISO 32000-2 §9.6.4).
      function Colour_Allowed return Boolean is
      begin
         if C.Uncoloured > 0 then
            Fail (Diag.Pattern_Invalid);
            return False;
         elsif C.Uncoloured_Glyph > 0 then
            Fail (Diag.Font_Invalid);
            return False;
         end if;
         return True;
      end Colour_Allowed;

      procedure Flag_Space (Space : CS.Space) is
      begin
         if Space.ICC then
            Op.Messages.Flag (Diag.ICC_Profile_Not_Applied);
            Op.Messages.Flag (Diag.Approximate_Colour);
         end if;
         if Space.Tinted > 0 and then not Space.No_Marks then
            --  Spot colorants are shown through their alternate space, never silently.
            Op.Messages.Flag (Diag.Approximate_Colour);
         end if;
      end Flag_Space;

      --  Resolves a colour space, reserving what its tint transform adds to
      --  the list's function store.
      procedure Resolve_Space (Value : Objects.Object; Space : out CS.Space; Allow_Pattern : Boolean := False) is
         Before : constant Byte_Count := Functions.Footprint (Target.Functions);
      begin
         CS.Resolve (Walk, Value, C.Resources, False, Target.Functions, Space, Result, Allow_Pattern);
         if Result = Success then
            Reserve (Functions.Footprint (Target.Functions) - Before);
         end if;
      end Resolve_Space;

      --  Selects pattern Name (scn) for filling or stroking; Values are the
      --  colour components for an uncoloured pattern.
      procedure Use_Pattern (Name : Objects.Object; Stroking : Boolean; Values : CS.Value_Array);

      --  The pattern that paints nothing (the initial Pattern colour).
      function Empty_Pattern return Natural is
      begin
         if C.Empty_Pattern = 0 then
            Reserve (256);
            if Result /= Success then
               return 0;
            end if;
            Target.Patterns.Append (DD.Pattern'(Kind => DD.Tiling, Program => (First => 1, Count => 0), others => <>));
            C.Empty_Pattern := Natural (Target.Patterns.Length);
         end if;
         return C.Empty_Pattern;
      end Empty_Pattern;

      --  Space as the graphics state's rendering intent converts it.
      function Under_Intent (Space : CS.Space) return CS.Space is
         Copy : CS.Space := Space;
      begin
         Copy.Intent := C.GS.Intent;
         return Copy;
      end Under_Intent;

      --  ri and /RI: the new intent, and the current colours converted again
      --  under it when a profile converts them.
      procedure Set_Intent (Which : ICC.Intent) is
         use type ICC.Intent;
         use type Functions.Profile_Id;

         function Again (Space : CS.Space; Source : Colour_Source; Old : DC.Colour) return DC.Colour is
            Now : constant CS.Space := Under_Intent (Space);
         begin
            if Space.Profile = Functions.No_Profile then
               return Old;   --  only colour through a profile depends on the intent
            end if;
            return
              (case Source.Kind is
                  when From_Initial => CS.Initial_Colour (Now, Target.Functions),
                  when From_Values  => CS.To_Colour (Now, Target.Functions, Source.Values),
                  when From_Index   => CS.Lookup_Colour (Now, Target.Functions, Source.Index),
                  when From_Pattern =>
                    (if Now.Has_Base then CS.To_Colour (Now, Target.Functions, Source.Values) else Old));
         end Again;
      begin
         if Which = C.GS.Intent then
            return;
         end if;
         C.GS.Intent := Which;
         C.GS.Fill_Colour := Again (C.GS.Fill_Space, C.GS.Fill_Source, C.GS.Fill_Colour);
         C.GS.Stroke_Colour := Again (C.GS.Stroke_Space, C.GS.Stroke_Source, C.GS.Stroke_Colour);
      end Set_Intent;

      procedure Set_Colour_Space (Stroking : Boolean) is
         Space   : CS.Space;
         Pattern : Natural := 0;
      begin
         if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.Name_Object then
            Bad_Operands;
            return;
         end if;
         if not Colour_Allowed then
            return;
         end if;
         Resolve_Space (Arg (1), Space, Allow_Pattern => True);
         if Result /= Success then
            return;
         end if;
         Flag_Space (Space);
         if Space.Pattern then
            Pattern := Empty_Pattern;
            if Result /= Success then
               return;
            end if;
         end if;
         if Stroking then
            C.GS.Stroke_Space := Space;
            C.GS.Stroke_Colour := CS.Initial_Colour (Under_Intent (Space), Target.Functions);
            C.GS.Stroke_Source := (others => <>);
            C.GS.Stroke_Pattern := Pattern;
         else
            C.GS.Fill_Space := Space;
            C.GS.Fill_Colour := CS.Initial_Colour (Under_Intent (Space), Target.Functions);
            C.GS.Fill_Source := (others => <>);
            C.GS.Fill_Pattern := Pattern;
         end if;
         Result := Success;
      end Set_Colour_Space;

      --  SC, sc, SCN, scn: components of the current colour space (and a
      --  pattern name for SCN/scn in a Pattern space).
      procedure Set_Space_Colour (Stroking : Boolean; Named : Boolean) is
         Space  : constant CS.Space := Under_Intent (if Stroking then C.GS.Stroke_Space else C.GS.Fill_Space);
         N      : constant Natural := CS.Components (Space);
         Value  : DC.Colour;
         Values : CS.Value_Array := [others => 0.0];
         Source : Colour_Source;
      begin
         if not Colour_Allowed then
            return;
         end if;
         if Space.Pattern then
            if not Named or else Count /= N + 1 or else Objects.Kind (Arg (Count)) /= Objects.Name_Object then
               Bad_Operands;
               return;
            end if;
            for K in 1 .. N loop
               if not Objects.Is_Number (Arg (K)) then
                  Bad_Operands;
                  return;
               end if;
               Values (K) := Num (K);
            end loop;
            Use_Pattern (Arg (Count), Stroking, Values);
            return;
         end if;
         if not Numbers (N) then
            Bad_Operands;
            return;
         end if;
         if Space.Indexed then
            Source := (Kind  => From_Index, Values => <>,
                       Index => Natural (Long_Float'Max (0.0, Long_Float'Min (255.0, Long_Float'Rounding (Num (1))))));
            Value := CS.Lookup_Colour (Space, Target.Functions, Source.Index);
         else
            for K in 1 .. N loop
               Values (K) := Num (K);
            end loop;
            Source := (Kind => From_Values, Values => Values, Index => 0);
            Value := CS.To_Colour (Space, Target.Functions, Values);
         end if;
         if Stroking then
            C.GS.Stroke_Colour := Value;
            C.GS.Stroke_Source := Source;
         else
            C.GS.Fill_Colour := Value;
            C.GS.Fill_Source := Source;
         end if;
         Result := Success;
      end Set_Space_Colour;

      --  G, g, RG, rg, K, k: select the device space (or its Default
      --  override) and set the colour.
      procedure Set_Device_Colour (Kind : DC.Colour_Space_Kind; Stroking : Boolean) is
         Space  : CS.Space;
         N      : constant Positive := (case Kind is
                                          when DC.Device_Gray => 1, when DC.Device_RGB => 3, when DC.Device_CMYK => 4);
         Values : CS.Value_Array := [others => 0.0];
         Value  : DC.Colour;
         Before : constant Byte_Count := Functions.Footprint (Target.Functions);
      begin
         if not Numbers (N) then
            Bad_Operands;
            return;
         end if;
         if not Colour_Allowed then
            return;
         end if;
         CS.Device_Space (Walk, Kind, C.Resources, Target.Functions, Space, Result);
         if Result /= Success then
            return;
         end if;
         Reserve (Functions.Footprint (Target.Functions) - Before);   --  a Default override's tint transform
         if Result /= Success then
            return;
         end if;
         Flag_Space (Space);
         for K in 1 .. N loop
            Values (K) := Num (K);
         end loop;
         Value := CS.To_Colour (Under_Intent (Space), Target.Functions, Values);
         if Stroking then
            C.GS.Stroke_Space := Space;
            C.GS.Stroke_Colour := Value;
            C.GS.Stroke_Source := (Kind => From_Values, Values => Values, Index => 0);
            C.GS.Stroke_Pattern := 0;
         else
            C.GS.Fill_Space := Space;
            C.GS.Fill_Colour := Value;
            C.GS.Fill_Source := (Kind => From_Values, Values => Values, Index => 0);
            C.GS.Fill_Pattern := 0;
         end if;
         Result := Success;
      end Set_Device_Colour;

      --  Stores a decoded image in the snapshot and returns its identifier.
      --  Adds a shared decoded image to the snapshot, charging its pool.
      procedure Store_Image (Image : Image_Cache.Handle; Id : out Natural) is
         Item : constant Images.Image_Access := Image_Cache.Get (Image);
      begin
         Id := 0;
         Reserve (Images.Footprint (Item.all));
         if Result /= Success then
            return;
         end if;
         if Item.Approximate then
            Op.Messages.Flag (Diag.Approximate_Colour);
         end if;
         if Item.ICC then
            Op.Messages.Flag (Diag.ICC_Profile_Not_Applied);
            Op.Messages.Flag (Diag.Approximate_Colour);
         end if;
         Target.Images.Append (Image);
         Id := Natural (Target.Images.Length);
      end Store_Image;

      --  Decodes an image with its diagnostics recorded for reuse.
      --  Partial: Best_Effort kept truncated sample data (SPECIFICATION D28); such an image is not shared.
      procedure Decode_Image (Stream : Objects.Object; Image : out Image_Cache.Handle; Partial : out Boolean;
                              Want_Width, Want_Height : Natural := 0) is
         Before  : constant Diagnostics.Diagnostic_List := Op.Messages.all;
         Decoded : Images.Image_Access;
         Delta_Messages : Diagnostics.Diagnostic_List;
      begin
         Image := Image_Cache.Null_Handle;
         Op.Messages.Clear;
         Images.Load_Stream (Walk, Stream, C.Resources, Decoded, Result, C.GS.Intent, Want_Width, Want_Height,
                             Keep_Partial => C.Mode = Best_Effort,
                             Output_Intent => (if OI.Found then OI.Profile'Access else null));
         Delta_Messages := Op.Messages.all;
         Op.Messages.all := Before;
         Op.Messages.Append (Delta_Messages);
         Partial := Result = Success and then Delta_Messages.Contains (Diag.Stream_Truncated_Kept);
         if Partial then
            C.Complete := False;
         end if;
         if Result = Success then
            Image := Image_Cache.Create (Decoded, Delta_Messages);
         end if;
      end Decode_Image;

      procedure Paint_Image (Id : Positive) is
         Item    : DC.Command := Base_Command (DC.Draw_Image);
         Stencil : constant Boolean := Image_Cache.Get (Target.Images (Id)).Stencil;
      begin
         if C.Hidden_At > 0 then
            Result := Success;
            return;
         end if;
         if not Stencil and then C.Uncoloured > 0 then
            Fail (Diag.Pattern_Invalid);   --  only stencil masks in uncoloured cells
            return;
         elsif not Stencil and then C.Uncoloured_Glyph > 0 then
            Fail (Diag.Font_Invalid);   --  only stencil masks in d1 glyphs
            return;
         end if;
         if (if Stencil then C.GS.Fill_Space.No_Marks else Image_Cache.Get (Target.Images (Id)).No_Marks) then
            Result := Success;   --  a /None colorant makes no marks
            return;
         end if;
         if Stencil and then C.GS.Fill_Pattern /= 0 then
            Later_Phase;   --  stencil masks painted with a pattern are not supported in V1
            return;
         end if;
         Item.Image := Id;
         Emit (Item);
      end Paint_Image;

      --  An image that could not be decoded because it needs a later
      --  feature: in Best_Effort it is omitted, its error replaced by a
      --  warning of the same code (Before: the diagnostics before decoding).
      procedure Image_Failed (Before : Diagnostics.Diagnostic_List) is
         Cause : constant Diag.Code := Op.Messages.Primary_Failure.Id;
      begin
         if Result = Unsupported_Feature and then C.Mode = Best_Effort then
            Op.Messages.all := Before;
            Op.Note (Cause, Diag.Warning, Local_Offset);
            Op.Messages.Flag (Diag.Unsupported_Visible_Content);
            C.Complete := False;
            Result := Success;
         end if;
      end Image_Failed;

      --  Dash array and phase from a d operator or an ExtGState /D entry.
      procedure Set_Dash (Lengths : Objects.Object; Phase : Objects.Object) is
         Total : Long_Float := 0.0;
         First : constant Positive := Natural (Target.Dashes.Length) + 1;
      begin
         if Objects.Kind (Lengths) /= Objects.Array_Object or else not Objects.Is_Number (Phase)
           or else Objects.Number_Value (Phase) < 0.0
         then
            Bad_Operands;
            return;
         end if;
         for K in 1 .. Objects.Length (Lengths) loop
            if not Objects.Is_Number (Objects.Element (Lengths, K))
              or else Objects.Number_Value (Objects.Element (Lengths, K)) < 0.0
            then
               Bad_Operands;
               return;
            end if;
            Total := Total + Objects.Number_Value (Objects.Element (Lengths, K));
         end loop;
         if Objects.Length (Lengths) > 0 and then Total <= 0.0 then
            Bad_Operands;   --  all-zero pattern
            return;
         end if;
         Reserve (DD.Float_Bytes * Byte_Count (Objects.Length (Lengths)));
         if Result /= Success then
            return;
         end if;
         for K in 1 .. Objects.Length (Lengths) loop
            Target.Dashes.Append (Objects.Number_Value (Objects.Element (Lengths, K)));
         end loop;
         C.GS.Stroke.Dash := (First => First, Count => Objects.Length (Lengths));
         C.GS.Stroke.Dash_Phase := Objects.Number_Value (Phase);
         Result := Success;
      end Set_Dash;

      --  BM: a name or an array whose first supported name is used.
      procedure Set_Blend_Mode (Value : Objects.Object) is
         function Mode_Of (Name : Objects.Object; Mode : out DC.Blend_Mode) return Boolean is
         begin
            Mode := DC.Normal;
            if Objects.Kind (Name) /= Objects.Name_Object then
               return False;
            end if;
            declare
               Text : constant String := Objects.Name_Text (Name);
            begin
               if Text = "Normal" or else Text = "Compatible" then
                  Mode := DC.Normal;
               elsif Text = "Multiply" then
                  Mode := DC.Multiply;
               elsif Text = "Screen" then
                  Mode := DC.Screen;
               elsif Text = "Overlay" then
                  Mode := DC.Overlay;
               elsif Text = "Darken" then
                  Mode := DC.Darken;
               elsif Text = "Lighten" then
                  Mode := DC.Lighten;
               elsif Text = "ColorDodge" then
                  Mode := DC.Color_Dodge;
               elsif Text = "ColorBurn" then
                  Mode := DC.Color_Burn;
               elsif Text = "HardLight" then
                  Mode := DC.Hard_Light;
               elsif Text = "SoftLight" then
                  Mode := DC.Soft_Light;
               elsif Text = "Difference" then
                  Mode := DC.Difference;
               elsif Text = "Exclusion" then
                  Mode := DC.Exclusion;
               else
                  return False;   --  Hue, Saturation, Color, Luminosity (deferred) or unknown
               end if;
            end;
            return True;
         end Mode_Of;

         Mode : DC.Blend_Mode;
      begin
         if Objects.Kind (Value) = Objects.Array_Object then
            for K in 1 .. Objects.Length (Value) loop
               declare
                  Element : Objects.Object;
               begin
                  Walk.Direct (Objects.Element (Value, K), Element, Result);
                  if Result /= Success then
                     return;
                  end if;
                  if Mode_Of (Element, Mode) then
                     C.GS.Blend := Mode;
                     Result := Success;
                     return;
                  end if;
               end;
            end loop;
         elsif Mode_Of (Value, Mode) then
            C.GS.Blend := Mode;
            Result := Success;
            return;
         elsif Objects.Kind (Value) /= Objects.Name_Object then
            Fail (Diag.Resource_Invalid);
            return;
         end if;
         Later_Phase;   --  no supported mode: painting would differ visibly
         C.GS.Blend := DC.Normal;
      end Set_Blend_Mode;

      --  SMask dictionary of an ExtGState (body after Run).
      procedure Set_Soft_Mask (Value : Objects.Object);

      --  Makes the font dictionary Font (Raw: its reference or itself) the
      --  current font; it is loaded when a string is first shown.
      procedure Select_Font (Font, Raw : Objects.Object) is
         Number : constant Objects.Object_Number :=
           (if Objects.Kind (Raw) = Objects.Reference_Object then Objects.Reference_Value (Raw).Number else 0);
         Found  : Natural := 0;
      begin
         if Number /= 0 then
            for K in 1 .. Natural (C.Font_Set.Items.Length) loop
               if C.Font_Set.Items (K).Number = Number then
                  Found := K;
                  exit;
               end if;
            end loop;
         end if;
         if Found = 0 then
            if Natural (C.Font_Set.Items.Length) >= Natural (Op.Profile.Font_Count) then
               Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
               return;
            end if;
            C.Font_Set.Items.Append (Font_Entry'(Number => Number, Dictionary => Font, others => <>));
            Found := Natural (C.Font_Set.Items.Length);
         end if;
         C.GS.Text.Font_Entry := Found;
         Result := Success;
      end Select_Font;

      procedure Apply_Graphics_State is
         Dict : Objects.Object;
         Raw  : Objects.Object;
      begin
         if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.Name_Object then
            Bad_Operands;
            return;
         end if;
         Resource ("ExtGState", Arg (1), Dict, Raw);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Dict) /= Objects.Dictionary_Object then
            Fail (Diag.Resource_Invalid);
            return;
         end if;
         for K in 1 .. Objects.Length (Dict) loop
            declare
               Key   : constant String := Objects.Key_At (Dict, K);
               Value : Objects.Object;
            begin
               Walk.Direct (Objects.Value_At (Dict, K), Value, Result);
               if Result /= Success then
                  return;
               end if;
               if Key = "Type" then
                  null;
               elsif Key = "LW" then
                  if not Objects.Is_Number (Value) or else Objects.Number_Value (Value) < 0.0 then
                     Fail (Diag.Resource_Invalid);
                     return;
                  end if;
                  C.GS.Stroke.Width := Objects.Number_Value (Value);
               elsif Key = "LC" or else Key = "LJ" then
                  if Objects.Kind (Value) /= Objects.Integer_Object or else Objects.Integer_Value (Value) not in 0 .. 2
                  then
                     Fail (Diag.Resource_Invalid);
                     return;
                  end if;
                  if Key = "LC" then
                     C.GS.Stroke.Cap := DC.Line_Cap'Val (Objects.Integer_Value (Value));
                  else
                     C.GS.Stroke.Join := DC.Line_Join'Val (Objects.Integer_Value (Value));
                  end if;
               elsif Key = "ML" then
                  if not Objects.Is_Number (Value) or else Objects.Number_Value (Value) < 1.0 then
                     Fail (Diag.Resource_Invalid);
                     return;
                  end if;
                  C.GS.Stroke.Miter_Limit := Objects.Number_Value (Value);
               elsif Key = "D" then
                  if Objects.Kind (Value) /= Objects.Array_Object or else Objects.Length (Value) /= 2 then
                     Fail (Diag.Resource_Invalid);
                     return;
                  end if;
                  Set_Dash (Objects.Element (Value, 1), Objects.Element (Value, 2));
                  if Result /= Success then
                     return;
                  end if;
               elsif Key = "CA" or else Key = "ca" then
                  if not Objects.Is_Number (Value) then
                     Fail (Diag.Resource_Invalid);
                     return;
                  end if;
                  if Key = "CA" then
                     C.GS.Stroke_Alpha := Clamp (Objects.Number_Value (Value));
                  else
                     C.GS.Fill_Alpha := Clamp (Objects.Number_Value (Value));
                  end if;
               elsif Key = "RI" then
                  --  The rendering intent of ICC-based colour (SPECIFICATION D22).
                  if Objects.Kind (Value) /= Objects.Name_Object then
                     Fail (Diag.Resource_Invalid);
                     return;
                  end if;
                  Set_Intent (ICC.Intent_Of (Objects.Name_Text (Value)));
               elsif Key = "FL" or else Key = "SM" then
                  --  Flatness and smoothness are device tolerances; the
                  --  renderer uses its own fixed tolerance.
                  if not Objects.Is_Number (Value) or else Objects.Number_Value (Value) < 0.0 then
                     Fail (Diag.Resource_Invalid);
                     return;
                  end if;
               elsif Key = "SA" or else Key = "TK" then
                  --  Stroke adjustment is a device hint; text knockout only
                  --  affects text, which is not painted before phase 8.
                  if Objects.Kind (Value) /= Objects.Boolean_Object then
                     Fail (Diag.Resource_Invalid);
                     return;
                  end if;
               elsif Key = "AIS" then
                  if Objects.Kind (Value) /= Objects.Boolean_Object then
                     Fail (Diag.Resource_Invalid);
                     return;
                  end if;
                  C.GS.Alpha_Shape := Objects.Boolean_Value (Value);
               elsif Key = "OP" or else Key = "op" then
                  if Objects.Kind (Value) /= Objects.Boolean_Object then
                     Fail (Diag.Resource_Invalid);
                     return;
                  end if;
                  if Objects.Boolean_Value (Value) then
                     Later_Phase;   --  overprint changes visible output; not simulated
                     if Result /= Success then
                        return;
                     end if;
                  end if;
               elsif Key = "OPM" then
                  if Objects.Kind (Value) /= Objects.Integer_Object or else Objects.Integer_Value (Value) not in 0 .. 1
                  then
                     Fail (Diag.Resource_Invalid);
                     return;
                  end if;
               elsif Key = "HT" or else Key = "BG" or else Key = "BG2" or else Key = "UCR" or else Key = "UCR2" then
                  --  Halftones, black generation and undercolour removal:
                  --  only their defaults are neutral here.
                  if not Objects.Is_Name (Value, "Default") then
                     Later_Phase;
                     if Result /= Success then
                        return;
                     end if;
                  end if;
               elsif Key = "BM" then
                  Set_Blend_Mode (Value);
                  if Result /= Success then
                     return;
                  end if;
               elsif Key = "SMask" then
                  if Objects.Is_Name (Value, "None") then
                     C.GS.Soft_Mask := 0;
                  elsif Objects.Kind (Value) = Objects.Dictionary_Object then
                     Set_Soft_Mask (Value);
                     if Result /= Success then
                        return;
                     end if;
                  else
                     Fail (Diag.Resource_Invalid);
                     return;
                  end if;
               elsif Key = "TR" or else Key = "TR2" then
                  --  Transfer functions other than the identity change
                  --  visible output and are not applied (Type 4 never).
                  if not (Objects.Is_Name (Value, "Identity") or else Objects.Is_Name (Value, "Default")) then
                     Later_Phase (Diag.Function_Invalid);
                     if Result /= Success then
                        return;
                     end if;
                  end if;
               elsif Key = "Font" then
                  --  [font size]: as Tf, with the font by reference.
                  if Objects.Kind (Value) /= Objects.Array_Object or else Objects.Length (Value) /= 2
                    or else not Objects.Is_Number (Objects.Element (Value, 2))
                  then
                     Fail (Diag.Resource_Invalid);
                     return;
                  end if;
                  declare
                     Font : Objects.Object;
                  begin
                     Walk.Direct (Objects.Element (Value, 1), Font, Result);
                     if Result /= Success then
                        return;
                     end if;
                     if Objects.Kind (Font) /= Objects.Dictionary_Object then
                        Fail (Diag.Resource_Invalid);
                        return;
                     end if;
                     Select_Font (Font, Objects.Element (Value, 1));
                     if Result /= Success then
                        return;
                     end if;
                     C.GS.Text.Font := DC.No_Name;
                     C.GS.Text.Size := Objects.Number_Value (Objects.Element (Value, 2));
                  end;
               else
                  Op.Note (Diag.Resource_Invalid, Diag.Warning, Local_Offset);
               end if;
            end;
         end loop;
         Result := Success;
      end Apply_Graphics_State;

      ------------------------------------------------------------------
      --  Text

      --  Moves the text matrix along the writing direction by Distance
      --  (text space units).
      procedure Advance (Distance : Long_Float; Vertical : Boolean) is
      begin
         C.Text_Matrix := Geometry.Multiply
           ((1.0, 0.0, 0.0, 1.0, (if Vertical then 0.0 else Distance), (if Vertical then Distance else 0.0)),
            C.Text_Matrix);
      end Advance;

      --  The language in effect (SPECIFICATION D31): that of the innermost
      --  open marked-content sequence, else the catalog's.
      function Current_Language return Font_Substitutes.Language_Choice is
        (if C.Marks.Is_Empty then Catalog_Language else C.Marks.Last_Element.Language);

      --  Loads font entry K on its first use, with the language in effect;
      --  Index is K, or 0 when it is not usable (Best_Effort, reported).
      procedure Load_Entry (K : Positive; Index : out Natural) is
         E : Font_Entry renames C.Font_Set.Items.Reference (K);
      begin
         Index := 0;
         Result := Success;
         if not E.Tried then
            E.Tried := True;
            E.Language := Current_Language;
            declare
               Saved    : constant Diag.Diagnostic_List := Op.Messages.all;
               Outcome  : Status;
               Settings : Font_Substitutes.Settings := Substitutes;
            begin
               Settings.Language := E.Language;
               E.Font := new Fonts.Font;
               Fonts.Load (Walk, E.Dictionary, Settings, E.Font.all, Outcome);
               if Outcome /= Success then
                  Free (E.Font);
                  E.Outcome := Outcome;
                  for J in reverse 1 .. Op.Messages.Length loop
                     if Op.Messages.Element (J).Level = Diag.Error then
                        E.Reason := Op.Messages.Element (J).Id;
                        exit;
                     end if;
                  end loop;
                  if C.Mode = Strict or else Outcome not in Unsupported_Feature | Invalid_Document then
                     Result := Outcome;
                     return;
                  end if;
                  Op.Messages.all := Saved;   --  reported below as a warning
               end if;
            end;
         end if;
         if E.Outcome /= Success then
            if C.Mode = Strict then
               Fail (E.Reason, E.Outcome);
               return;
            end if;
            if not E.Reported then
               E.Reported := True;
               Op.Note (E.Reason, Diag.Warning, Local_Offset);
               Op.Messages.Flag (Diag.Unsupported_Visible_Content);
            end if;
            C.Complete := False;
            return;
         end if;
         Index := K;
      end Load_Entry;

      --  The loaded font of the current text state, loading it on first use.
      --  Index is 0 when there is none usable (Best_Effort, reported). A
      --  font that another language would choose differently (a CJK
      --  substitute, Fonts.Language_Key) is loaded once per such language
      --  in effect where it is shown: a variant entry of the same dictionary.
      procedure Current_Font (Index : out Natural) is
         Entry_Index : constant Natural := C.GS.Text.Font_Entry;
         Variant     : Natural := 0;
      begin
         Index := 0;
         Result := Success;
         if Entry_Index = 0 then
            --  A string shown before any Tf.
            if C.Mode = Strict then
               Fail (Diag.Font_Invalid);
            else
               Op.Note (Diag.Font_Invalid, Diag.Warning, Local_Offset);
               C.Complete := False;
            end if;
            return;
         end if;
         Load_Entry (Entry_Index, Index);
         if Index = 0 then
            return;
         end if;
         declare
            use type Font_Substitutes.Language_Choice;
            Language : constant Font_Substitutes.Language_Choice := Current_Language;
            F        : Fonts.Font renames C.Font_Set.Items (Entry_Index).Font.all;
            Key      : constant Font_Substitutes.Language_Choice := Fonts.Language_Key (F, Language);
         begin
            if Key = Fonts.Language_Key (F, C.Font_Set.Items (Entry_Index).Language) then
               return;
            end if;
            for K in Entry_Index + 1 .. Natural (C.Font_Set.Items.Length) loop
               if C.Font_Set.Items (K).Variant_Of = Entry_Index
                 and then Fonts.Language_Key (F, C.Font_Set.Items (K).Language) = Key
               then
                  Variant := K;
                  exit;
               end if;
            end loop;
         end;
         if Variant = 0 then
            if Natural (C.Font_Set.Items.Length) >= Natural (Op.Profile.Font_Count) then
               Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
               Index := 0;
               return;
            end if;
            declare
               --  Copied first: the vector must not be referenced while it grows.
               Added : constant Font_Entry :=
                 (Dictionary => C.Font_Set.Items (Entry_Index).Dictionary, Variant_Of => Entry_Index, others => <>);
            begin
               C.Font_Set.Items.Append (Added);
            end;
            Variant := Natural (C.Font_Set.Items.Length);
         end if;
         Load_Entry (Variant, Index);
      end Current_Font;

      --  Stores Path in the snapshot.
      procedure Store_Segments (Path : Segment_Vectors.Vector; Stored : out DC.Item_Range) is
      begin
         Stored := (First => Natural (Target.Segments.Length) + 1, Count => Natural (Path.Length));
         Reserve (DD.Segment_Bytes * Byte_Count (Path.Length));
         if Result = Success then
            Target.Segments.Append (Path);
         end if;
      end Store_Segments;

      --  The value that /StructParents or /StructParent Key names in the
      --  parent tree, resolved; null when there is none.
      function Structure_Entry (Key : Objects.Object) return Objects.Object is
         Value : Objects.Object;
         Low   : Positive := 1;
         High  : Natural := Natural (Parent_Tree.Length);
      begin
         if Objects.Kind (Key) /= Objects.Integer_Object then
            return Objects.Null_Value;
         end if;
         while Low <= High loop
            declare
               Middle : constant Positive := Low + (High - Low) / 2;
               Found  : constant Long_Long_Integer := Parent_Tree (Middle).Key;
            begin
               if Found = Objects.Integer_Value (Key) then
                  Walk.Direct (Parent_Tree (Middle).Value, Value, Result);
                  if Result /= Success then
                     return Objects.Null_Value;
                  end if;
                  return Value;
               elsif Found < Objects.Integer_Value (Key) then
                  Low := Middle + 1;
               else
                  High := Middle - 1;
               end if;
            end;
         end loop;
         return Objects.Null_Value;
      end Structure_Entry;

      --  The array of structure elements by MCID that /StructParents Key
      --  names in the parent tree; null when there is none.
      function Structure_Array (Key : Objects.Object) return Objects.Object is
         Value : constant Objects.Object := Structure_Entry (Key);
      begin
         return (if Objects.Kind (Value) = Objects.Array_Object then Value else Objects.Null_Value);
      end Structure_Array;

      --  The language of structure element First: its /Lang, else the
      --  nearest ancestor's (a /Lang that is no valid text string is
      --  skipped). The walk up /P stops at the structure tree root, at a
      --  node that is no dictionary and after Max_Ancestors elements, so a
      --  cycle ends.
      procedure Element_Language
        (First    : Objects.Object;
         Found    : out Boolean;
         Language : out Font_Substitutes.Language_Choice)
      is
         Max_Ancestors : constant := 256;
         Element       : Objects.Object;
         Lang          : Objects.Object;
         Valid         : Boolean;
      begin
         Found := False;
         Language := Font_Substitutes.No_Language;
         Result := Success;
         Walk.Direct (First, Element, Result);
         for Step in 1 .. Max_Ancestors loop
            exit when Result /= Success or else Objects.Kind (Element) /= Objects.Dictionary_Object;
            declare
               Kind : Objects.Object;
            begin
               Walk.Direct (Objects.Get (Element, "Type"), Kind, Result);
               exit when Result /= Success
                 or else (Objects.Kind (Kind) = Objects.Name_Object
                          and then Objects.Name_Text (Kind) = "StructTreeRoot");
            end;
            if Objects.Has_Key (Element, "Lang") then
               Walk.Direct (Objects.Get (Element, "Lang"), Lang, Result);
               exit when Result /= Success;
               if Objects.Kind (Lang) = Objects.String_Object then
                  Font_Substitutes.Decode_Language (Objects.Bytes (Lang), Valid, Language);
                  if Valid then
                     Found := True;
                     return;
                  end if;
               end if;
            end if;
            Walk.Direct (Objects.Get (Element, "P"), Element, Result);
         end loop;
         Language := Font_Substitutes.No_Language;
      end Element_Language;

      --  The language of the structure element that MCID Marked_Id of the
      --  content being compiled belongs to (Element_Language).
      procedure Structure_Language
        (Marked_Id : Natural;
         Found     : out Boolean;
         Language  : out Font_Substitutes.Language_Choice) is
      begin
         Found := False;
         Language := Font_Substitutes.No_Language;
         Result := Success;
         if Marked_Id < Objects.Length (Struct_Parents) then
            Element_Language (Objects.Element (Struct_Parents, Marked_Id + 1), Found, Language);
         end if;
      end Structure_Language;

      --  A form XObject or an annotation that is itself one content item
      --  (its /StructParent Key names its structure element): that
      --  element's language, when it has one, is pushed as an open mark
      --  around the item's content (ISO 32000-2 14.9.2.3: over the
      --  enclosing language). Index is the mark's position, 0 when none.
      procedure Push_Item_Language (Key : Objects.Object; Index : out Natural) is
         Found    : Boolean;
         Language : Font_Substitutes.Language_Choice;
      begin
         Index := 0;
         Result := Success;
         if Parent_Tree.Is_Empty or else Objects.Kind (Key) /= Objects.Integer_Object then
            return;
         end if;
         Element_Language (Structure_Entry (Key), Found, Language);
         if Result = Success and then Found then
            C.Marks.Append (Mark'(Language => Language, others => <>));
            Index := Natural (C.Marks.Length);
         end if;
      end Push_Item_Language;

      --  Removes the mark Push_Item_Language added at Index (content that
      --  closed more sequences than it opened may already have).
      procedure Pop_Item_Language (Index : Natural) is
      begin
         if Index > 0 and then Natural (C.Marks.Length) >= Index then
            C.Marks.Delete (Index);
         end if;
      end Pop_Item_Language;

      --  Opens the marked-content sequence of a BDC with Properties: its
      --  /MCID, its /Lang (a text string: the language inside it; another
      --  value is ignored) and, outside any other, its /ActualText span.
      procedure Open_Mark (Properties : Objects.Object) is
         M     : Mark := (Language => Current_Language, others => <>);
         Value : Objects.Object;
      begin
         Result := Success;
         if Objects.Kind (Properties) = Objects.Dictionary_Object then
            Walk.Direct (Objects.Get (Properties, "MCID"), Value, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Value) = Objects.Integer_Object and then Objects.Integer_Value (Value) in 0 .. 2 ** 31 - 1
            then
               M.Marked_Id := Integer (Objects.Integer_Value (Value));
            end if;
            --  A sequence in the structure hierarchy takes its structure
            --  element's language, over the enclosing one (ISO 32000-2
            --  14.9.2.3); its own /Lang, below, is more specific still.
            if M.Marked_Id >= 0 and then Objects.Kind (Struct_Parents) = Objects.Array_Object then
               declare
                  Found    : Boolean;
                  Language : Font_Substitutes.Language_Choice;
               begin
                  Structure_Language (M.Marked_Id, Found, Language);
                  if Result /= Success then
                     return;
                  end if;
                  if Found then
                     M.Language := Language;
                  end if;
               end;
            end if;
            --  /Lang matters only to the choice of a CJK substitute.
            if Font_Substitutes.Has_CJK (Substitutes) and then Objects.Has_Key (Properties, "Lang") then
               Walk.Direct (Objects.Get (Properties, "Lang"), Value, Result);
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (Value) = Objects.String_Object then
                  declare
                     Valid    : Boolean;
                     Language : Font_Substitutes.Language_Choice;
                  begin
                     Font_Substitutes.Decode_Language (Objects.Bytes (Value), Valid, Language);
                     if Valid then
                        M.Language := Language;
                     end if;
                  end;
               end if;
            end if;
            Walk.Direct (Objects.Get (Properties, "ActualText"), Value, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Value) = Objects.String_Object
              and then not (for some Open of C.Marks => Open.Span /= 0)
            then
               declare
                  Text : constant Metadata.Text_Value := Metadata.Decode_Text (Objects.Bytes (Value));
                  Wide : constant Wide_Wide_String :=
                    Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String (Text.Text);
               begin
                  Reserve (DD.Span_Bytes + DD.Scalar_Bytes * Byte_Count (Wide'Length));
                  if Result /= Success then
                     return;
                  end if;
                  Target.Spans.Append
                    (DD.Span'(Text_First => Natural (Target.Scalars.Length) + 1,
                              Text_Count => Wide'Length,
                              Valid      => Text.Valid,
                              Before     => Natural (Target.Clusters.Length),
                              Hidden     => C.Hidden_At > 0,
                              In_Program => not C.Sub.Is_Empty or else C.In_Glyph > 0));
                  for Ch of Wide loop
                     Target.Scalars.Append (Wide_Wide_Character'Pos (Ch));
                  end loop;
                  M.Span := Natural (Target.Spans.Length);
               end;
            elsif Objects.Kind (Value) not in Objects.String_Object | Objects.Null_Object then
               Op.Note (Diag.Object_Malformed, Diag.Warning, Local_Offset);
            end if;
         end if;
         C.Marks.Append (M);
      end Open_Mark;

      --  Runs Type3 glyph procedure Code of F with Glyph_Space (glyph space to
      --  user space) and records its d1 box as the ink of the last cluster.
      procedure Run_Glyph (F : Fonts.Font; Code : Natural; Glyph_Space : Geometry.Matrix);

      --  Shows a string (ISO 32000-2 §9.4.3, §9.4.4): each glyph's outline
      --  through the text rendering matrix, painted by the rendering mode;
      --  clipping modes add the outlines to the text clip applied at ET.
      procedure Show (Bytes : Byte_Array; Adjustment : Long_Float) is
         T          : Text_State renames C.GS.Text;
         Paint      : constant Boolean := T.Render_Mode not in 3 | 7;
         Clip       : constant Boolean := T.Render_Mode >= 4;
         Scale      : constant Long_Float := T.Horizontal_Scale / 100.0;
         Glyph_Path : Segment_Vectors.Vector;
         Overflow   : Boolean := False;
         Index      : Natural;
         Item       : DC.Command;
         Run        : Natural := 0;
         Bytes_At   : constant Positive := Natural (Target.Bytes.Length) + 1;   --  where the run's bytes go

         procedure Add_Glyph_Segment (Segment : DC.Segment) is
         begin
            if Overflow then
               return;
            end if;
            C.Segments := C.Segments + 1;
            if C.Segments > Natural (Op.Profile.Path_Segments) then
               Overflow := True;
               return;
            end if;
            Glyph_Path.Append (Segment);
         end Add_Glyph_Segment;
      begin
         --  The raw run, kept for text extraction.
         Reserve (Byte_Count (Bytes'Length));
         if Result /= Success then
            return;
         end if;
         Item := Base_Command (DC.Text_Run);
         Item.Text :=
           (Font              => T.Font,
            Size              => T.Size,
            Text_Matrix       => C.Text_Matrix,
            Matrix_Known      => C.Matrix_Known,
            Adjustment        => Adjustment,
            Character_Spacing => T.Character_Spacing,
            Word_Spacing      => T.Word_Spacing,
            Horizontal_Scale  => T.Horizontal_Scale,
            Leading           => T.Leading,
            Rise              => T.Rise,
            Render_Mode       => T.Render_Mode,
            Bytes             => (First => Natural (Target.Bytes.Length) + 1, Count => Bytes'Length));
         for B of Bytes loop
            Target.Bytes.Append (B);
         end loop;
         Emit (Item);
         if Result /= Success then
            return;
         end if;
         Run := (if C.Sub.Is_Empty and then C.Hidden_At = 0 and then C.In_Glyph = 0
                 then Natural (Target.Commands.Length) else 0);
         Current_Font (Index);
         if Result /= Success then
            return;
         elsif Index = 0 then
            if Clip then
               --  The clip after ET would depend on the missing outlines.
               Fail (Diag.Feature_Unsupported, Unsupported_Feature);
               return;
            end if;
            C.Matrix_Known := False;   --  advances depend on the unavailable widths
            if C.Hidden_At = 0 and then C.Sub.Is_Empty and then C.In_Glyph = 0 then
               Target.Text_Complete := False;   --  its codes cannot be read
            end if;
            return;
         end if;
         declare
            F        : Fonts.Font renames C.Font_Set.Items (Index).Font.all;
            Vertical : constant Boolean := Fonts.Vertical (F);
            Position : Natural := Bytes'First;
            G        : Fonts.Glyph_Code;
            --  The rendering mode has no effect on a Type3 font's glyph procedures
            --  (SPECIFICATION D12): modes 4 .. 6 paint as 0 .. 2 and clip nothing.
            Type3    : constant Boolean := Fonts.Is_Type3 (F);
            Bitmaps  : constant Boolean := Fonts.Is_Bitmap (F);
            Draw     : Boolean := (Clip and then not Type3) or else (Paint and then C.Hidden_At = 0);
            Ascent   : constant Long_Float := Fonts.Ascent (F) / 1000.0;
            Descent  : constant Long_Float := Fonts.Descent (F) / 1000.0;
            Marked_Id : Integer := -1;
            Span      : Natural := 0;

            --  Text space (one unit an em) of glyph G to user space.
            --  A CJK substitute's glyph is first stretched to the PDF's width (D31).
            function Placement_Of (G : Fonts.Glyph_Code) return Geometry.Matrix is
              (Geometry.Multiply
                 ((G.Stretch, 0.0, 0.0, 1.0, 0.0, 0.0),
                  Geometry.Multiply
                 ((if Vertical
                   then (T.Size * Scale, 0.0, 0.0, T.Size, -G.Origin_X / 1000.0 * T.Size * Scale,
                         -G.Origin_Y / 1000.0 * T.Size + T.Rise)
                   else (T.Size * Scale, 0.0, 0.0, T.Size, 0.0, T.Rise)),
                  C.Text_Matrix)));

            --  Paints a bitmap glyph: its image over its box, a stencil in the
            --  fill colour (the stroke colour in mode 1); the box is its ink.
            procedure Paint_Bitmap (Picture : Fonts.Bitmap_Glyph; Glyph : Natural; Placement : Geometry.Matrix) is
               Saved : constant Graphics_State := C.GS;
               Key   : constant Long_Long_Integer := Long_Long_Integer (Index) * 2 ** 32 + Long_Long_Integer (Glyph);
               Id    : Natural;
               Low   : Geometry.Point := (Long_Float'Last, Long_Float'Last);
               High  : Geometry.Point := (Long_Float'First, Long_Float'First);
            begin
               if (if T.Render_Mode = 1 then Saved.Stroke_Space.No_Marks else Saved.Fill_Space.No_Marks) then
                  return;   --  a /None colorant makes no marks
               end if;
               if C.Glyph_Images.Contains (Key) then
                  Id := C.Glyph_Images.Element (Key);   --  listed once per build
               else
                  Store_Image (Picture.Image, Id);
                  if Result /= Success then
                     return;
                  end if;
                  C.Glyph_Images.Insert (Key, Id);
               end if;
               C.GS.CTM := Geometry.Multiply
                 (Geometry.Multiply ((Picture.Width, 0.0, 0.0, Picture.Height, Picture.Left, Picture.Bottom),
                                     Placement), Saved.CTM);
               if T.Render_Mode = 1 then
                  C.GS.Fill_Space := Saved.Stroke_Space;
                  C.GS.Fill_Colour := Saved.Stroke_Colour;
                  C.GS.Fill_Source := Saved.Stroke_Source;
                  C.GS.Fill_Alpha := Saved.Stroke_Alpha;
                  C.GS.Fill_Pattern := Saved.Stroke_Pattern;
               end if;
               Paint_Image (Id);
               for K in 0 .. 3 loop
                  declare
                     P : constant Geometry.Point :=
                       Geometry.Apply (C.GS.CTM, (Long_Float (K mod 2), Long_Float (K / 2)));
                  begin
                     Low := (Long_Float'Min (Low.X, P.X), Long_Float'Min (Low.Y, P.Y));
                     High := (Long_Float'Max (High.X, P.X), Long_Float'Max (High.Y, P.Y));
                  end;
               end loop;
               C.GS := Saved;
               if Result = Success then
                  declare
                     Last : DD.Cluster renames Target.Clusters.Reference (Target.Clusters.Last_Index);
                  begin
                     Last.Ink := (Low, High);
                     Last.Has_Ink := True;
                  end;
               end if;
            end Paint_Bitmap;
         begin
            --  The innermost MCID and the outermost ActualText span.
            for M of C.Marks loop
               if M.Marked_Id >= 0 then
                  Marked_Id := M.Marked_Id;
               end if;
               if Span = 0 then
                  Span := M.Span;
               end if;
            end loop;
            if Clip and then Bitmaps then
               --  A bitmap cannot join a clipping path.
               Fail (Diag.Feature_Unsupported, Unsupported_Feature);
               return;
            elsif Clip and then not Type3 then
               C.Clip_Text := True;
            end if;
            if Draw and then not Fonts.Has_Program (F) then
               --  Placed and extracted, but its glyphs cannot be drawn.
               if Clip then
                  Fail (Fonts.Missing_Program (F), Unsupported_Feature);
                  return;
               elsif C.Mode = Strict then
                  Fail (Fonts.Missing_Program (F), Unsupported_Feature);
                  return;
               end if;
               declare
                  E : Font_Entry renames C.Font_Set.Items.Reference (Index);
               begin
                  if not E.Reported then
                     E.Reported := True;
                     Op.Note (Fonts.Missing_Program (F), Diag.Warning, Local_Offset);
                     Op.Messages.Flag (Diag.Unsupported_Visible_Content);
                  end if;
               end;
               C.Complete := False;
               Draw := False;
            end if;
            if Adjustment /= 0.0 then
               Advance (-Adjustment / 1000.0 * T.Size * (if Vertical then 1.0 else Scale), Vertical);
            end if;
            while Position <= Bytes'Last loop
               declare
                  Code_At : constant Positive := Position;
                  Mapping : Fonts.Text_Mapping;
               begin
                  Fonts.Next (F, Bytes, Position, G);
                  Fonts.Map_Text (F, G, Mapping);
                  Reserve (DD.Cluster_Bytes + DD.Scalar_Bytes * Byte_Count (Mapping.Count));
                  if Result /= Success then
                     return;
                  end if;
                  for K in 1 .. Mapping.Count loop
                     Target.Scalars.Append (Mapping.Scalars (K));
                  end loop;
                  Target.Clusters.Append
                    (DD.Cluster'(Run         => Run,
                      Code_First  => Bytes_At + (Code_At - Bytes'First),
                      Code_Length => G.Length,
                      Code        => G.Code,
                      Font        => Index,
                      Glyph       => (if G.Found then G.Glyph else 0),
                      Text_First  => Natural (Target.Scalars.Length) - Mapping.Count + 1,
                      Text_Count  => Mapping.Count,
                      Source      => DD.Text_Source'Val (Fonts.Text_Source'Pos (Mapping.Source)),
                      Placement   => Geometry.Multiply
                        (Geometry.Multiply
                           ((if Vertical
                             then (T.Size * Scale, 0.0, 0.0, T.Size, -G.Origin_X / 1000.0 * T.Size * Scale,
                                   -G.Origin_Y / 1000.0 * T.Size + T.Rise)
                             else (T.Size * Scale, 0.0, 0.0, T.Size, 0.0, T.Rise)),
                            C.Text_Matrix),
                         C.GS.CTM),
                      Advance     => (0.0, 0.0),
                      Width       => G.Width / 1000.0,
                      Ascent      => Ascent,
                      Descent     => Descent,
                      Ink         => ((0.0, 0.0), (0.0, 0.0)),
                      Has_Ink     => False,
                      Visible     => Paint,
                      Hidden      => C.Hidden_At > 0,
                      In_Program  => not C.Sub.Is_Empty or else C.In_Glyph > 0,
                      Vertical    => Vertical,
                      Marked_Id   => Marked_Id,
                      Span        => Span));
               end;
               C.Glyphs := C.Glyphs + 1;
               if C.Glyphs > Natural (Op.Profile.Glyphs_Per_Page) then
                  Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
                  return;
               end if;
               Op.Charge (1, Result);
               if Result /= Success then
                  return;
               end if;
               if Draw and then G.Found and then Type3 then
                  Run_Glyph
                    (F, Natural (G.Code),
                     Geometry.Multiply
                       (Geometry.Multiply
                          (Fonts.Font_Matrix (F), Geometry.Multiply
                             ((T.Size * Scale, 0.0, 0.0, T.Size, 0.0, T.Rise), C.Text_Matrix)),
                        C.GS.CTM));
                  if Result /= Success then
                     return;
                  end if;
               elsif Draw and then G.Found and then Bitmaps then
                  declare
                     Picture : Fonts.Bitmap_Glyph;
                     Outcome : Fonts.Outline_Result;
                  begin
                     Fonts.Bitmap (F, G.Glyph, Picture, Outcome, Result);
                     if Result /= Success then
                        return;
                     end if;
                     case Outcome is
                        when Fonts.Complete =>
                           Paint_Bitmap (Picture, G.Glyph, Placement_Of (G));
                           if Result /= Success then
                              return;
                           end if;
                        when Fonts.Malformed =>
                           if C.Mode = Strict then
                              Fail (Diag.Font_Invalid);
                              return;
                           end if;
                           Later_Phase (Diag.Font_Invalid);
                           if Result /= Success then
                              return;
                           end if;
                        when others =>
                           Later_Phase (Diag.Glyph_Missing);
                           if Result /= Success then
                              return;
                           end if;
                     end case;
                  end;
               elsif Draw and then G.Found then
                  declare
                     Placement : constant Geometry.Matrix := Placement_Of (G);
                     Mark    : constant Ada.Containers.Count_Type := Glyph_Path.Length;
                     Budget  : Natural := Natural (Op.Profile.Glyph_Outline_Points);
                     Outcome : Fonts.Outline_Result;
                  begin
                     Fonts.Outline (F, G.Glyph, Placement, Budget, Add_Glyph_Segment'Access, Outcome);
                     if Overflow then
                        Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
                        return;
                     end if;
                     case Outcome is
                        when Fonts.Complete =>
                           --  The ink: the outline's points, control points included.
                           if Glyph_Path.Length > Mark then
                              declare
                                 Low  : Geometry.Point := (Long_Float'Last, Long_Float'Last);
                                 High : Geometry.Point := (Long_Float'First, Long_Float'First);

                                 --  In canonical space.
                                 procedure Cover (User : Geometry.Point) is
                                    P : constant Geometry.Point := Geometry.Apply (C.GS.CTM, User);
                                 begin
                                    Low := (Long_Float'Min (Low.X, P.X), Long_Float'Min (Low.Y, P.Y));
                                    High := (Long_Float'Max (High.X, P.X), Long_Float'Max (High.Y, P.Y));
                                 end Cover;
                              begin
                                 for K in Natural (Mark) + 1 .. Natural (Glyph_Path.Length) loop
                                    declare
                                       S : constant DC.Segment := Glyph_Path (K);
                                    begin
                                       case S.Kind is
                                          when DC.Move_To | DC.Line_To =>
                                             Cover (S.P1);
                                          when DC.Curve_To =>
                                             Cover (S.P1);
                                             Cover (S.P2);
                                             Cover (S.P3);
                                          when DC.Close_Path =>
                                             null;
                                       end case;
                                    end;
                                 end loop;
                                 if Low.X <= High.X then
                                    declare
                                       Last : DD.Cluster renames Target.Clusters.Reference (Target.Clusters.Last_Index);
                                    begin
                                       Last.Ink := (Low, High);
                                       Last.Has_Ink := True;
                                    end;
                                 end if;
                              end;
                           end if;
                        when Fonts.Budget_Exhausted | Fonts.Limit_Exceeded =>
                           Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
                           return;
                        when Fonts.Missing | Fonts.Malformed =>
                           --  Never show part of a glyph as if it were whole.
                           Glyph_Path.Set_Length (Mark);
                           if Outcome = Fonts.Malformed and then C.Mode = Strict then
                              --  Malformed data, not an unsupported feature.
                              Fail (Diag.Font_Invalid);
                              return;
                           end if;
                           Later_Phase (if Outcome = Fonts.Missing then Diag.Glyph_Missing else Diag.Font_Invalid);
                           if Result /= Success then
                              return;
                           end if;
                     end case;
                  end;
               elsif Draw then
                  Later_Phase (Diag.Glyph_Missing);
                  if Result /= Success then
                     return;
                  end if;
               end if;
               declare
                  Space : constant Long_Float :=
                    (if G.Length = 1 and then G.Code = 32 then T.Word_Spacing else 0.0);
                  Before : constant Geometry.Matrix := C.Text_Matrix;
               begin
                  if Vertical then
                     Advance (G.Vertical_Advance / 1000.0 * T.Size + T.Character_Spacing + Space, True);
                  else
                     Advance ((G.Width / 1000.0 * T.Size + T.Character_Spacing + Space) * Scale, False);
                  end if;
                  declare
                     From : constant Geometry.Point := Geometry.Apply (C.GS.CTM, (Before.E, Before.F));
                     To   : constant Geometry.Point := Geometry.Apply (C.GS.CTM, (C.Text_Matrix.E, C.Text_Matrix.F));
                  begin
                     Target.Clusters.Reference (Target.Clusters.Last_Index).Advance := (To.X - From.X, To.Y - From.Y);
                  end;
               end;
            end loop;
         end;
         if Paint and then not Glyph_Path.Is_Empty then
            declare
               Stored : DC.Item_Range;
            begin
               Store_Segments (Glyph_Path, Stored);
               if Result /= Success then
                  return;
               end if;
               declare
                  --  A side whose space is a /None colorant makes no marks.
                  Fills   : constant Boolean := T.Render_Mode in 0 | 2 | 4 | 6 and then not C.GS.Fill_Space.No_Marks;
                  Strokes : constant Boolean :=
                    T.Render_Mode in 1 | 2 | 5 | 6 and then not C.GS.Stroke_Space.No_Marks;
               begin
                  if Fills or else Strokes then
                     Item := Base_Command ((if Fills and then Strokes then DC.Fill_And_Stroke_Path
                                            elsif Fills then DC.Fill_Path else DC.Stroke_Path));
                     Item.Path := Stored;
                     Item.Rule := DC.Nonzero;
                     Emit (Item);
                     if Result /= Success then
                        return;
                     end if;
                  end if;
               end;
            end;
         end if;
         if Clip then
            C.Text_Clip.Append (Glyph_Path);
         end if;
         C.Matrix_Known := True;
         Result := Success;
      end Show;

      procedure Next_Line (Tx, Ty : Long_Float) is
      begin
         C.Line_Matrix := Geometry.Multiply ((1.0, 0.0, 0.0, 1.0, Tx, Ty), C.Line_Matrix);
         C.Text_Matrix := C.Line_Matrix;
         C.Matrix_Known := True;
      end Next_Line;

      ------------------------------------------------------------------
      --  Streams and forms

      procedure Run
        (Source            : in out Sources.Source;
         Content_Resources : Objects.Object;
         Form_Number       : Natural;
         Form_Stream       : Objects.Object := Objects.Null_Value);

      --  A Type3 glyph procedure is content run in the graphics state of the
      --  shown string with the CTM set to Glyph_Space; it starts outside any
      --  text object and is balanced on its own (ISO 32000-2 §9.6.4). Its
      --  first operator is d0 (the procedure sets colours) or d1 (it does
      --  not: colour operators, shadings and images other than stencil masks
      --  are Font_Invalid, and it paints with the colours of the text).
      --  Cycles and nesting are bounded with forms (Nested_Forms).
      procedure Run_Glyph (F : Fonts.Font; Code : Natural; Glyph_Space : Geometry.Matrix) is
         Raw         : constant Objects.Object := Fonts.Procedure_Of (F, Code);
         Number      : constant Objects.Object_Number := Objects.Reference_Value (Raw).Number;
         Stream      : Objects.Object;
         Inner       : Objects.Object := Fonts.Type3_Resources (F);
         Data        : Byte_Buffers.Owned;
         Local       : Sources.Source;
         Saved_Ops   : constant Object_Vectors.Vector := C.Operands;
         Saved_Ctx   : constant Context_Kind := C.Context;
         Saved_Path  : constant Segment_Vectors.Vector := C.Path;
         Saved_Pend  : constant Clip_Kind := C.Pending;
         Saved_Cur   : constant Boolean := C.Has_Current;
         Saved_TM    : constant Geometry.Matrix := C.Text_Matrix;
         Saved_LM    : constant Geometry.Matrix := C.Line_Matrix;
         Saved_Known : constant Boolean := C.Matrix_Known;
         Saved_Space : constant Geometry.Matrix := C.Default_Space;
         Saved_Clip  : constant Segment_Vectors.Vector := C.Text_Clip;
         Saved_CText : constant Boolean := C.Clip_Text;
         Saved_Off   : constant Byte_Count := C.Offset;
         Saved_Uncol : constant Natural := C.Uncoloured_Glyph;
      begin
         if not Bounded (Glyph_Space) then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
         end if;
         if C.Active_Forms.Contains (Number) then
            Fail (Diag.Object_Cycle);
            return;
         end if;
         if Natural (C.Active_Forms.Length) >= Natural (Op.Profile.Nested_Forms) then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
         end if;
         Walk.Direct (Raw, Stream, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Stream) /= Objects.Stream_Object then
            Fail (Diag.Font_Invalid);
            return;
         end if;
         if Objects.Is_Null (Inner) then
            Inner := C.Resources;
         end if;
         Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Stream, Data, Result);
         if Result /= Success then
            return;
         end if;
         Push_State;
         if Result /= Success then
            return;
         end if;
         C.GS.CTM := Glyph_Space;
         C.Operands.Clear;
         C.Context := Page_Level;
         C.Path.Clear;
         C.Pending := No_Clip;
         C.Has_Current := False;
         C.Default_Space := Glyph_Space;
         C.Has_Glyph_Box := False;
         C.Expect_Setter := True;
         C.In_Glyph := C.In_Glyph + 1;
         C.Active_Forms.Insert (Number);
         Byte_Buffers.Give_To_Source (Data, Local);
         Run (Local, Inner, Natural (Number), Stream);
         C.Active_Forms.Delete (Number);
         C.In_Glyph := C.In_Glyph - 1;
         C.Uncoloured_Glyph := Saved_Uncol;
         if Result = Success and then C.Expect_Setter then
            C.Expect_Setter := False;
            Fail (Diag.Font_Invalid);   --  an empty procedure: no d0 or d1
         end if;
         C.Expect_Setter := False;
         if Result /= Success then
            return;
         end if;
         Pop_State;
         if Result /= Success then
            return;
         end if;
         C.Operands := Saved_Ops;
         C.Context := Saved_Ctx;
         C.Path := Saved_Path;
         C.Pending := Saved_Pend;
         C.Has_Current := Saved_Cur;
         C.Text_Matrix := Saved_TM;
         C.Line_Matrix := Saved_LM;
         C.Matrix_Known := Saved_Known;
         C.Default_Space := Saved_Space;
         C.Text_Clip := Saved_Clip;
         C.Clip_Text := Saved_CText;
         C.Offset := Saved_Off;
         --  The ink of a d1 glyph: its box in canonical space.
         if C.Has_Glyph_Box and then not Target.Clusters.Is_Empty then
            declare
               B    : constant Geometry.Rectangle := C.Glyph_Box;
               Low  : Geometry.Point := (Long_Float'Last, Long_Float'Last);
               High : Geometry.Point := (Long_Float'First, Long_Float'First);
               Last : DD.Cluster renames Target.Clusters.Reference (Target.Clusters.Last_Index);
               type Corners is array (1 .. 4) of Geometry.Point;
            begin
               for Corner of Corners'
                 [B.Lower_Left, (B.Upper_Right.X, B.Lower_Left.Y), B.Upper_Right, (B.Lower_Left.X, B.Upper_Right.Y)]
               loop
                  declare
                     P : constant Geometry.Point := Geometry.Apply (Glyph_Space, Corner);
                  begin
                     Low := (Long_Float'Min (Low.X, P.X), Long_Float'Min (Low.Y, P.Y));
                     High := (Long_Float'Max (High.X, P.X), Long_Float'Max (High.Y, P.Y));
                  end;
               end loop;
               Last.Ink := (Low, High);
               Last.Has_Ink := True;
            end;
         end if;
         C.Has_Glyph_Box := False;
         Result := Success;
      end Run_Glyph;

      --  Reads an optional 6-number /Matrix of Dict (bounded); False after reporting.
      function Matrix_Entry (Dict : Objects.Object; Key : String; Value : out Geometry.Matrix) return Boolean is
         M : Objects.Object;
         N : array (1 .. 6) of Long_Float;
      begin
         Value := Geometry.Identity;
         Walk.Direct (Objects.Get (Dict, Key), M, Result);
         if Result /= Success then
            return False;
         end if;
         if Objects.Is_Null (M) then
            return True;
         end if;
         if Objects.Kind (M) /= Objects.Array_Object or else Objects.Length (M) /= 6 then
            Fail (Diag.Resource_Invalid);
            return False;
         end if;
         for K in 1 .. 6 loop
            if not Objects.Is_Number (Objects.Element (M, K)) then
               Fail (Diag.Resource_Invalid);
               return False;
            end if;
            N (K) := Objects.Number_Value (Objects.Element (M, K));
            if not Small (N (K)) then
               Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
               return False;
            end if;
         end loop;
         Value := (A => N (1), B => N (2), C => N (3), D => N (4), E => N (5), F => N (6));
         return True;
      end Matrix_Entry;

      --  Reads a required 4-number rectangle; False after reporting.
      function Box_Entry (Dict : Objects.Object; Key : String; Value : out DD.Box_Values) return Boolean is
         Box : Objects.Object;
      begin
         Value := [others => 0.0];
         Walk.Direct (Objects.Get (Dict, Key), Box, Result);
         if Result /= Success then
            return False;
         end if;
         if Objects.Kind (Box) /= Objects.Array_Object or else Objects.Length (Box) /= 4 then
            Fail (Diag.Resource_Invalid);
            return False;
         end if;
         for K in 1 .. 4 loop
            if not Objects.Is_Number (Objects.Element (Box, K)) then
               Fail (Diag.Resource_Invalid);
               return False;
            end if;
            Value (K) := Objects.Number_Value (Objects.Element (Box, K));
            if not Small (Value (K)) then
               Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
               return False;
            end if;
         end loop;
         return True;
      end Box_Entry;

      --  Emits a clip to the rectangle Box (current user space).
      procedure Clip_To (Box : DD.Box_Values) is
         R : constant Geometry.Rectangle := Geometry.Normalize (Box (1), Box (2), Box (3), Box (4));
      begin
         C.Path.Clear;
         Add_Segment ((DC.Move_To, R.Lower_Left, others => <>));
         Add_Segment ((DC.Line_To, (R.Upper_Right.X, R.Lower_Left.Y), others => <>));
         Add_Segment ((DC.Line_To, R.Upper_Right, others => <>));
         Add_Segment ((DC.Line_To, (R.Lower_Left.X, R.Upper_Right.Y), others => <>));
         Add_Segment ((Kind => DC.Close_Path, others => <>));
         if Result /= Success then
            return;
         end if;
         C.Context := Path_Object;
         C.Pending := Clip_Nonzero;
         Finish_Path (None, DC.Nonzero, False);
      end Clip_To;

      --  Compiles the content of Stream (object Number) as a sub-program: a
      --  fresh graphics state with CTM Initial (relative to the program's
      --  space), an optional clip to /BBox, and the stream's /Resources.
      --  Compiled programs are cached by object number.
      procedure Compile_Program
        (Number     : Objects.Object_Number;
         Stream     : Objects.Object;
         Initial    : Geometry.Matrix;
         BBox_Clip  : Boolean;
         Uncoloured : Boolean;
         Program    : out DC.Item_Range)
      is
         Dict        : constant Objects.Object := Objects.Stream_Dictionary (Stream);
         Inner       : Objects.Object := Objects.Null_Value;
         Data        : Byte_Buffers.Owned;
         Local       : Sources.Source;
         Saved_GS    : constant Graphics_State := C.GS;
         Saved_Ops   : constant Object_Vectors.Vector := C.Operands;
         Saved_Ctx   : constant Context_Kind := C.Context;
         Saved_Path  : constant Segment_Vectors.Vector := C.Path;
         Saved_Pend  : constant Clip_Kind := C.Pending;
         Saved_Cur   : constant Boolean := C.Has_Current;
         Saved_TM    : constant Geometry.Matrix := C.Text_Matrix;
         Saved_LM    : constant Geometry.Matrix := C.Line_Matrix;
         Saved_Known : constant Boolean := C.Matrix_Known;
         Saved_Space : constant Geometry.Matrix := C.Default_Space;
         Saved_Off   : constant Byte_Count := C.Offset;
         Saved_Hidden : constant Natural := C.Hidden_At;
         Saved_Marked : constant Natural := C.Marked;
         Saved_Marks  : constant Mark_Vectors.Vector := C.Marks;
         Saved_Struct : constant Objects.Object := Struct_Parents;
      begin
         Program := (First => 1, Count => 0);
         if C.Programs.Contains (Number) then
            Program := C.Programs (Number);
            Result := Success;
            return;
         end if;
         if C.Active_Forms.Contains (Number) then
            Fail (Diag.Object_Cycle);
            return;
         end if;
         if Natural (C.Active_Forms.Length) >= Natural (Op.Profile.Nested_Forms) then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
         end if;
         if Objects.Has_Key (Dict, "Resources") then
            Walk.Direct (Objects.Get (Dict, "Resources"), Inner, Result);
            if Result /= Success then
               return;
            end if;
         end if;
         Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Stream, Data, Result);
         if Result /= Success then
            return;
         end if;
         C.GS := (others => <>);
         C.GS.CTM := Initial;
         C.Operands.Clear;
         C.Context := Page_Level;
         C.Path.Clear;
         C.Pending := No_Clip;
         C.Has_Current := False;
         C.Text_Matrix := Geometry.Identity;
         C.Line_Matrix := Geometry.Identity;
         C.Matrix_Known := True;
         C.Default_Space := Initial;
         C.Hidden_At := 0;   --  a program is drawn wherever it is used
         C.Marked := 0;
         C.Marks.Clear;
         --  A form's MCIDs belong to its own /StructParents entry.
         Struct_Parents := Objects.Null_Value;
         if not Parent_Tree.Is_Empty then
            declare
               Key : Objects.Object;
            begin
               Walk.Direct (Objects.Get (Dict, "StructParents"), Key, Result);
               if Result /= Success then
                  return;
               end if;
               Struct_Parents := Structure_Array (Key);
               if Result /= Success then
                  return;
               end if;
            end;
         end if;
         Begin_Program;
         if BBox_Clip then
            declare
               Box : DD.Box_Values;
            begin
               if not Box_Entry (Dict, "BBox", Box) then
                  return;
               end if;
               Clip_To (Box);
               if Result /= Success then
                  return;
               end if;
            end;
         end if;
         if Uncoloured then
            C.Uncoloured := C.Uncoloured + 1;
         end if;
         C.Active_Forms.Insert (Number);
         Byte_Buffers.Give_To_Source (Data, Local);
         Run (Local, Inner, Natural (Number), Stream);
         C.Active_Forms.Delete (Number);
         if Uncoloured then
            C.Uncoloured := C.Uncoloured - 1;
         end if;
         if Result /= Success then
            return;
         end if;
         End_Program (Program);
         C.Programs.Insert (Number, Program);
         C.GS := Saved_GS;
         C.Operands := Saved_Ops;
         C.Context := Saved_Ctx;
         C.Path := Saved_Path;
         C.Pending := Saved_Pend;
         C.Has_Current := Saved_Cur;
         C.Text_Matrix := Saved_TM;
         C.Line_Matrix := Saved_LM;
         C.Matrix_Known := Saved_Known;
         C.Default_Space := Saved_Space;
         C.Offset := Saved_Off;
         C.Hidden_At := Saved_Hidden;
         C.Marked := Saved_Marked;
         C.Marks := Saved_Marks;
         Struct_Parents := Saved_Struct;
         Result := Success;
      end Compile_Program;

      procedure Store_Shading (Value : Objects.Object; Id : out Natural) is
         Item    : Shadings.Shading;
         Before  : constant Byte_Count := Functions.Footprint (Target.Functions);
         Partial : Boolean;
      begin
         Id := 0;
         Shadings.Parse (Walk, Value, C.Resources, Target.Functions, Item, Partial, Result, C.GS.Intent,
                         Keep_Partial => C.Mode = Best_Effort);
         if Result /= Success then
            return;
         end if;
         if Partial then
            C.Complete := False;   --  damaged mesh data: the complete pieces are drawn (SPECIFICATION D29)
         end if;
         Flag_Space (Item.Space);
         Reserve (1_024 + Functions.Footprint (Target.Functions) - Before + Shadings.Mesh_Bytes (Item));
         if Result /= Success then
            return;
         end if;
         Target.Shadings.Append (Item);
         Id := Natural (Target.Shadings.Length);
      end Store_Shading;

      procedure Use_Pattern (Name : Objects.Object; Stroking : Boolean; Values : CS.Value_Array) is
         Value   : Objects.Object;
         Raw     : Objects.Object;
         Dict    : Objects.Object;
         Kind    : Objects.Object;
         Item    : DD.Pattern;
         Matrix  : Geometry.Matrix;
         Space   : constant CS.Space := (if Stroking then C.GS.Stroke_Space else C.GS.Fill_Space);
      begin
         Resource ("Pattern", Name, Value, Raw);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Value) = Objects.Stream_Object then
            Dict := Objects.Stream_Dictionary (Value);
         elsif Objects.Kind (Value) = Objects.Dictionary_Object then
            Dict := Value;
         else
            Fail (Diag.Pattern_Invalid);
            return;
         end if;
         Walk.Direct (Objects.Get (Dict, "PatternType"), Kind, Result);
         if Result /= Success then
            return;
         end if;
         if not Matrix_Entry (Dict, "Matrix", Matrix) then
            return;
         end if;
         Item.Matrix := Geometry.Multiply (Matrix, C.Default_Space);
         if not Bounded (Item.Matrix) then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
         end if;
         if Objects.Kind (Kind) = Objects.Integer_Object and then Objects.Integer_Value (Kind) = 1 then
            declare
               Paint  : Objects.Object;
               Tiling : Objects.Object;
               Step   : Objects.Object;
            begin
               if Objects.Kind (Value) /= Objects.Stream_Object or else Objects.Kind (Raw) /= Objects.Reference_Object
               then
                  Fail (Diag.Pattern_Invalid);
                  return;
               end if;
               Walk.Direct (Objects.Get (Dict, "PaintType"), Paint, Result);
               if Result = Success then
                  Walk.Direct (Objects.Get (Dict, "TilingType"), Tiling, Result);
               end if;
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (Paint) /= Objects.Integer_Object or else Objects.Integer_Value (Paint) not in 1 .. 2
                 or else Objects.Kind (Tiling) /= Objects.Integer_Object
                 or else Objects.Integer_Value (Tiling) not in 1 .. 3
               then
                  Fail (Diag.Pattern_Invalid);
                  return;
               end if;
               Item.Kind := DD.Tiling;
               Item.Uncoloured := Objects.Integer_Value (Paint) = 2;
               if not Box_Entry (Dict, "BBox", Item.BBox) then
                  return;
               end if;
               if Item.BBox (1) = Item.BBox (3) or else Item.BBox (2) = Item.BBox (4) then
                  Fail (Diag.Pattern_Invalid);
                  return;
               end if;
               for Key in 1 .. 2 loop
                  Walk.Direct (Objects.Get (Dict, (if Key = 1 then "XStep" else "YStep")), Step, Result);
                  if Result /= Success then
                     return;
                  end if;
                  if not Objects.Is_Number (Step) or else Objects.Number_Value (Step) = 0.0
                    or else not Small (Objects.Number_Value (Step))
                  then
                     Fail (Diag.Pattern_Invalid);
                     return;
                  end if;
                  if Key = 1 then
                     Item.X_Step := Objects.Number_Value (Step);
                  else
                     Item.Y_Step := Objects.Number_Value (Step);
                  end if;
               end loop;
               if Item.Uncoloured and then not Space.Has_Base then
                  Fail (Diag.Pattern_Invalid);   --  an uncoloured pattern needs [/Pattern base]
                  return;
               end if;
               --  TilingType 1 .. 3 differ only in device-pixel spacing
               --  adjustments; cells are placed exactly at the steps.
               Compile_Program (Objects.Reference_Value (Raw).Number, Value, Geometry.Identity, False,
                                Item.Uncoloured, Item.Program);
               if Result /= Success then
                  return;
               end if;
            end;
         elsif Objects.Kind (Kind) = Objects.Integer_Object and then Objects.Integer_Value (Kind) = 2 then
            declare
               State : Objects.Object;
            begin
               Item.Kind := DD.Shaded;
               Walk.Direct (Objects.Get (Dict, "ExtGState"), State, Result);
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (State) = Objects.Dictionary_Object and then Objects.Length (State) > 0 then
                  Later_Phase;   --  graphics state of shading patterns: not supported in V1
                  if Result /= Success then
                     return;
                  end if;
               end if;
               if not Objects.Has_Key (Dict, "Shading") then
                  Fail (Diag.Pattern_Invalid);
                  return;
               end if;
               Store_Shading (Objects.Get (Dict, "Shading"), Item.Shading);
               if Result /= Success then
                  return;
               end if;
            end;
         else
            Fail (Diag.Pattern_Invalid);
            return;
         end if;
         Reserve (256);
         if Result /= Success then
            return;
         end if;
         Target.Patterns.Append (Item);
         declare
            Colour : constant DC.Colour :=
              (if Space.Has_Base then CS.To_Colour (Under_Intent (Space), Target.Functions, Values) else DC.Black);
         begin
            if Stroking then
               C.GS.Stroke_Pattern := Natural (Target.Patterns.Length);
               C.GS.Stroke_Colour := Colour;
               C.GS.Stroke_Source := (Kind => From_Pattern, Values => Values, Index => 0);
            else
               C.GS.Fill_Pattern := Natural (Target.Patterns.Length);
               C.GS.Fill_Colour := Colour;
               C.GS.Fill_Source := (Kind => From_Pattern, Values => Values, Index => 0);
            end if;
         end;
         Result := Success;
      end Use_Pattern;

      procedure Set_Soft_Mask (Value : Objects.Object) is
         Kind     : Objects.Object;
         Group    : Objects.Object;
         Raw      : constant Objects.Object := Objects.Get (Value, "G");
         Form     : Objects.Object;
         Item     : DD.Soft_Mask;
         Matrix   : Geometry.Matrix;
         Space    : CS.Space := (Family => CS.Device, Device => DC.Device_RGB, others => <>);
      begin
         Walk.Direct (Objects.Get (Value, "S"), Kind, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Is_Name (Kind, "Alpha") then
            Item.Kind := DD.Alpha_Mask;
         elsif Objects.Is_Name (Kind, "Luminosity") then
            Item.Kind := DD.Luminosity_Mask;
         else
            Fail (Diag.Resource_Invalid);
            return;
         end if;
         Walk.Direct (Raw, Form, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Raw) /= Objects.Reference_Object or else Objects.Kind (Form) /= Objects.Stream_Object then
            Fail (Diag.Resource_Invalid);
            return;
         end if;
         --  The mask group's colour space (for BC).
         Walk.Direct (Objects.Get (Objects.Stream_Dictionary (Form), "Group"), Group, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Group) /= Objects.Dictionary_Object
           or else not Objects.Is_Name (Objects.Get (Group, "S"), "Transparency")
         then
            Fail (Diag.Resource_Invalid);   --  the mask must be a transparency group
            return;
         end if;
         if Objects.Has_Key (Group, "CS") then
            Resolve_Space (Objects.Get (Group, "CS"), Space);
            if Result /= Success then
               return;
            end if;
            if CS.Is_Special (Space) then
               Fail (Diag.Resource_Invalid);
               return;
            end if;
         end if;
         if Objects.Has_Key (Value, "BC") then
            declare
               BC     : Objects.Object;
               Values : CS.Value_Array := [others => 0.0];
               N      : constant Positive := CS.Base_Components (Space);
            begin
               Walk.Direct (Objects.Get (Value, "BC"), BC, Result);
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (BC) /= Objects.Array_Object or else Objects.Length (BC) /= N then
                  Fail (Diag.Resource_Invalid);
                  return;
               end if;
               for K in 1 .. N loop
                  if not Objects.Is_Number (Objects.Element (BC, K)) then
                     Fail (Diag.Resource_Invalid);
                     return;
                  end if;
                  Values (K) := Objects.Number_Value (Objects.Element (BC, K));
               end loop;
               Item.Backdrop := CS.To_Colour (Under_Intent (Space), Target.Functions, Values);
            end;
         end if;
         if Objects.Has_Key (Value, "TR") then
            declare
               TR : Objects.Object;
            begin
               Walk.Direct (Objects.Get (Value, "TR"), TR, Result);
               if Result /= Success then
                  return;
               end if;
               if not (Objects.Is_Name (TR, "Identity") or else Objects.Is_Name (TR, "Default")) then
                  declare
                     Before : constant Byte_Count := Functions.Footprint (Target.Functions);
                  begin
                     Functions.Parse (Walk, Objects.Get (Value, "TR"), Target.Functions, 1, 1, Item.Transfer, Result);
                     if Result /= Success then
                        return;
                     end if;
                     Reserve (Functions.Footprint (Target.Functions) - Before);
                     if Result /= Success then
                        return;
                     end if;
                  end;
               end if;
            end;
         end if;
         if not Matrix_Entry (Objects.Stream_Dictionary (Form), "Matrix", Matrix) then
            return;
         end if;
         --  The mask program runs in the user space current at gs; its own
         --  commands carry the form matrix.
         Compile_Program (Objects.Reference_Value (Raw).Number, Form, Matrix, True, False, Item.Program);
         if Result /= Success then
            return;
         end if;
         Item.Matrix := C.GS.CTM;
         Reserve (256);
         if Result /= Success then
            return;
         end if;
         Target.Masks.Append (Item);
         C.GS.Soft_Mask := Natural (Target.Masks.Length);
      end Set_Soft_Mask;

      procedure Paint_Shading is
         Value : Objects.Object;
         Raw   : Objects.Object;
         Item  : DC.Command;
      begin
         if C.Uncoloured > 0 then
            Fail (Diag.Pattern_Invalid);
            return;
         elsif C.Uncoloured_Glyph > 0 then
            Fail (Diag.Font_Invalid);
            return;
         end if;
         Resource ("Shading", Arg (1), Value, Raw);
         if Result /= Success then
            return;
         end if;
         Item := Base_Command (DC.Paint_Shading);
         Store_Shading (Value, Item.Shading);
         if Result /= Success then
            if Result = Unsupported_Feature and then C.Mode = Best_Effort then
               Later_Phase;
            end if;
            return;
         end if;
         Emit (Item);
      end Paint_Shading;

      --  Paints XObject Stream (reference Raw) in the current state. An
      --  annotation appearance (Appearance) is a form whatever its Subtype.
      procedure Draw_Stream (Raw : Objects.Object; Stream : Objects.Object; Appearance : Boolean := False) is
         Dict : constant Objects.Object := Objects.Stream_Dictionary (Stream);
      begin
         if Objects.Has_Key (Dict, "OC") then
            declare
               Visible : Boolean;
            begin
               Optional_Content.Is_Visible (Walk, C.Visibility, Objects.Get (Dict, "OC"), Visible, Result);
               if Result /= Success then
                  if Result = Unsupported_Feature and then C.Mode = Best_Effort then
                     Later_Phase (Diag.Optional_Content_Unsupported);
                  end if;
                  return;
               end if;
               if not Visible then
                  return;
               end if;
            end;
         end if;
         if not Appearance and then Objects.Is_Name (Objects.Get (Dict, "Subtype"), "Image") then
            --  The decoded image depends on the image stream and on the
            --  colour-space resources it is decoded with; images whose
            --  resources have a direct /ColorSpace dictionary are not shared.
            declare
               Ref       : constant Objects.Reference := Objects.Reference_Value (Raw);
               Spaces    : constant Objects.Object :=
                 (if Objects.Kind (C.Resources) = Objects.Dictionary_Object then Objects.Get (C.Resources, "ColorSpace")
                  else Objects.Null_Value);
               --  An OutputIntent profile without an object number cannot be told apart in the key.
               Shareable : constant Boolean :=
                 (Objects.Is_Null (Spaces) or else Objects.Kind (Spaces) = Objects.Reference_Object)
                 and then not (OI.Found and then OI.Reference.Number = 0);
               --  With Image_Resolution, a JPXDecode image is decoded for the samples it is drawn with.
               Last_Filter : constant Objects.Object :=
                 (if Objects.Kind (Objects.Get (Dict, "Filter")) = Objects.Array_Object
                    and then Objects.Length (Objects.Get (Dict, "Filter")) > 0
                  then Objects.Element (Objects.Get (Dict, "Filter"), Objects.Length (Objects.Get (Dict, "Filter")))
                  else Objects.Get (Dict, "Filter"));
               Reducible : constant Boolean :=
                 Image_Resolution > 0.0 and then Objects.Is_Name (Last_Filter, "JPXDecode");
               --  Device pixels along an image axis of canonical length |(X, Y)|.
               function Samples_For (X, Y : Long_Float) return Natural is
                 (if not Reducible then 0
                  else Natural (Long_Float'Ceiling
                    (Long_Float'Min
                       (Image_Resolution * Ada.Numerics.Long_Elementary_Functions.Sqrt (X * X + Y * Y), 2.0 ** 30))));
               Want_W    : constant Natural := Samples_For (C.GS.CTM.A, C.GS.CTM.B);
               Want_H    : constant Natural := Samples_For (C.GS.CTM.C, C.GS.CTM.D);
               Name      : constant Image_Cache.Key :=
                 (Number     => Ref.Number,
                  Generation => Natural (Ref.Generation),
                  --  The intent selects the profile's tables, and DeviceCMYK depends on which
                  --  OutputIntent profile (the page's or the document's) converts it, so both are part of the key.
                  Context    => 8 * (if Objects.Kind (Spaces) = Objects.Reference_Object
                                     then Natural (Objects.Reference_Value (Spaces).Number) else 0)
                                + 4 * Boolean'Pos (OI.Found) + ICC.Intent'Pos (C.GS.Intent),
                  Want_Width  => Want_W,
                  Want_Height => Want_H,
                  Intent_Profile => (if OI.Found then OI.Reference else (0, 0)));
               Image     : Image_Cache.Handle;
               Id        : Natural;
               Inserted  : Boolean;
               Partial   : Boolean := False;
            begin
               if Shareable and then C.Image_Index.Contains (Name) then
                  Paint_Image (C.Image_Index (Name));   --  decoded once per build
                  return;
               end if;
               if Shareable and then Cache /= null then
                  Image_Cache.Find (Cache.all, Name, Image);
               end if;
               if Image_Cache.Is_Null (Image) then
                  declare
                     Before : constant Diagnostics.Diagnostic_List := Op.Messages.all;
                  begin
                     Decode_Image (Stream, Image, Partial, Want_W, Want_H);
                     if Result /= Success then
                        Image_Failed (Before);
                        return;
                     end if;
                  end;
                  if Shareable and then Cache /= null and then not Partial then
                     Image_Cache.Insert (Cache.all, Name, Image, Inserted);
                  end if;
               else
                  Op.Messages.Append (Image_Cache.Decode_Messages (Image));   --  same diagnostics as a decode
               end if;
               Store_Image (Image, Id);
               if Result /= Success then
                  return;
               end if;
               if Shareable then
                  C.Image_Index.Insert (Name, Id);
               end if;
               Paint_Image (Id);
            end;
            return;
         elsif Objects.Is_Name (Objects.Get (Dict, "Subtype"), "PS") then
            --  PostScript XObjects are never executed (§5).
            Op.Note (Diag.Active_Content_Present, Diag.Warning, Local_Offset);
            Op.Messages.Flag (Diag.Active_Content_Ignored);
            Result := Success;
            return;
         elsif not Appearance and then not Objects.Is_Name (Objects.Get (Dict, "Subtype"), "Form") then
            Fail (Diag.Resource_Invalid);
            return;
         end if;
         declare
            Number  : constant Objects.Object_Number := Objects.Reference_Value (Raw).Number;
            Matrix  : Geometry.Matrix := Geometry.Identity;
            Box     : Objects.Object;
            Corners : array (1 .. 4) of Long_Float := [others => 0.0];
            Inner   : Objects.Object := C.Resources;
            Data    : Byte_Buffers.Owned;
            Local   : Sources.Source;
            Saved_Context : constant Context_Kind := C.Context;
            Saved_Space   : constant Geometry.Matrix := C.Default_Space;
            Is_Group       : Boolean := False;
            Group_Isolated : Boolean := False;
            Group_Knockout : Boolean := False;
         begin
            if C.Active_Forms.Contains (Number) then
               Fail (Diag.Object_Cycle);
               return;
            end if;
            if Natural (C.Active_Forms.Length) >= Natural (Op.Profile.Nested_Forms) then
               Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
               return;
            end if;
            --  Transparency group attributes.
            if Objects.Has_Key (Dict, "Group") then
               declare
                  G     : Objects.Object;
                  Flag  : Objects.Object;
                  Space : CS.Space;
               begin
                  Walk.Direct (Objects.Get (Dict, "Group"), G, Result);
                  if Result /= Success then
                     return;
                  end if;
                  if Objects.Kind (G) /= Objects.Dictionary_Object then
                     Fail (Diag.Resource_Invalid);
                     return;
                  end if;
                  if Objects.Is_Name (Objects.Get (G, "S"), "Transparency") then
                     Is_Group := True;
                     for Key in 1 .. 2 loop
                        Walk.Direct (Objects.Get (G, (if Key = 1 then "I" else "K")), Flag, Result);
                        if Result /= Success then
                           return;
                        end if;
                        if not Objects.Is_Null (Flag) then
                           if Objects.Kind (Flag) /= Objects.Boolean_Object then
                              Fail (Diag.Resource_Invalid);
                              return;
                           end if;
                           if Key = 1 then
                              Group_Isolated := Objects.Boolean_Value (Flag);
                           else
                              Group_Knockout := Objects.Boolean_Value (Flag);
                           end if;
                        end if;
                     end loop;
                     if Objects.Has_Key (G, "CS") then
                        --  Blending happens in RGB; other group spaces are approximated.
                        Resolve_Space (Objects.Get (G, "CS"), Space);
                        if Result /= Success then
                           return;
                        end if;
                        if CS.Is_Special (Space) then
                           Fail (Diag.Resource_Invalid);
                           return;
                        end if;
                        if CS."/=" (Space.Family, CS.Device) then
                           --  Calibrated blending spaces are not supported in V1.
                           Later_Phase (Diag.Colour_Space_Unsupported);
                           if Result /= Success then
                              return;
                           end if;
                        elsif Space.Device /= DC.Device_RGB then
                           Op.Messages.Flag (Diag.Approximate_Colour);
                        end if;
                     end if;
                  elsif not Objects.Has_Key (G, "S") then
                     Fail (Diag.Resource_Invalid);
                     return;
                  end if;
               end;
            end if;
            --  /Matrix (optional) and /BBox (required).
            if Objects.Has_Key (Dict, "Matrix") then
               declare
                  M : Objects.Object;
               begin
                  Walk.Direct (Objects.Get (Dict, "Matrix"), M, Result);
                  if Result /= Success then
                     return;
                  end if;
                  if Objects.Kind (M) /= Objects.Array_Object or else Objects.Length (M) /= 6 then
                     Fail (Diag.Resource_Invalid);
                     return;
                  end if;
                  for K in 1 .. 6 loop
                     if not Objects.Is_Number (Objects.Element (M, K)) then
                        Fail (Diag.Resource_Invalid);
                        return;
                     end if;
                  end loop;
                  Matrix := (A => Objects.Number_Value (Objects.Element (M, 1)),
                             B => Objects.Number_Value (Objects.Element (M, 2)),
                             C => Objects.Number_Value (Objects.Element (M, 3)),
                             D => Objects.Number_Value (Objects.Element (M, 4)),
                             E => Objects.Number_Value (Objects.Element (M, 5)),
                             F => Objects.Number_Value (Objects.Element (M, 6)));
               end;
            end if;
            Walk.Direct (Objects.Get (Dict, "BBox"), Box, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Box) /= Objects.Array_Object or else Objects.Length (Box) /= 4 then
               Fail (Diag.Resource_Invalid);
               return;
            end if;
            for K in 1 .. 4 loop
               if not Objects.Is_Number (Objects.Element (Box, K)) then
                  Fail (Diag.Resource_Invalid);
                  return;
               end if;
               Corners (K) := Objects.Number_Value (Objects.Element (Box, K));
            end loop;
            if Objects.Has_Key (Dict, "Resources") then
               Walk.Direct (Objects.Get (Dict, "Resources"), Inner, Result);
               if Result /= Success then
                  return;
               end if;
            end if;
            Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Stream, Data, Result);
            if Result /= Success then
               return;
            end if;
            --  Enter: save state, concatenate the form matrix, clip to BBox.
            Push_State;
            if Result /= Success then
               return;
            end if;
            if not (Small (Matrix.A) and then Small (Matrix.B) and then Small (Matrix.C) and then Small (Matrix.D)
                    and then Small (Matrix.E) and then Small (Matrix.F) and then Small (Corners (1))
                    and then Small (Corners (2)) and then Small (Corners (3)) and then Small (Corners (4)))
            then
               Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
               return;
            end if;
            C.GS.CTM := Geometry.Multiply (Matrix, C.GS.CTM);
            if not Bounded (C.GS.CTM) then
               Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
               return;
            end if;
            declare
               Item : DC.Command := Base_Command (DC.Begin_Form);
               R    : constant Geometry.Rectangle :=
                 Geometry.Normalize (Corners (1), Corners (2), Corners (3), Corners (4));
            begin
               Item.Form := Natural (Number);
               Emit (Item);
               if Result /= Success then
                  return;
               end if;
               if Is_Group then
                  --  The group is composited with the current alpha, blend
                  --  mode and soft mask, which restart from their initial
                  --  values inside it.
                  declare
                     Group : DC.Command := Base_Command (DC.Begin_Group);
                  begin
                     Group.Isolated := Group_Isolated;
                     Group.Knockout := Group_Knockout;
                     Emit (Group);
                     if Result /= Success then
                        return;
                     end if;
                     C.GS.Fill_Alpha := 1.0;
                     C.GS.Stroke_Alpha := 1.0;
                     C.GS.Blend := DC.Normal;
                     C.GS.Soft_Mask := 0;
                  end;
               end if;
               C.Path.Clear;
               Add_Segment ((DC.Move_To, R.Lower_Left, others => <>));
               Add_Segment ((DC.Line_To, (R.Upper_Right.X, R.Lower_Left.Y), others => <>));
               Add_Segment ((DC.Line_To, R.Upper_Right, others => <>));
               Add_Segment ((DC.Line_To, (R.Lower_Left.X, R.Upper_Right.Y), others => <>));
               Add_Segment ((Kind => DC.Close_Path, others => <>));
               if Result /= Success then
                  return;
               end if;
               C.Context := Path_Object;
               C.Pending := Clip_Nonzero;
               Finish_Path (None, DC.Nonzero, False);
               if Result /= Success then
                  return;
               end if;
            end;
            C.Active_Forms.Insert (Number);
            C.Operands.Clear;   --  the Do operand is consumed; the form starts with an empty stack
            Byte_Buffers.Give_To_Source (Data, Local);
            C.Default_Space := C.GS.CTM;
            declare
               Saved_Struct : constant Objects.Object := Struct_Parents;
               Key          : Objects.Object;
               Item_Mark    : Natural := 0;
            begin
               --  The form's MCIDs belong to its own /StructParents entry; a
               --  form that is one content item takes its /StructParent's
               --  element's language.
               Struct_Parents := Objects.Null_Value;
               if not Parent_Tree.Is_Empty then
                  Walk.Direct (Objects.Get (Dict, "StructParents"), Key, Result);
                  if Result = Success then
                     Struct_Parents := Structure_Array (Key);
                  end if;
                  if Result = Success then
                     Walk.Direct (Objects.Get (Dict, "StructParent"), Key, Result);
                  end if;
                  if Result = Success then
                     Push_Item_Language (Key, Item_Mark);
                  end if;
               end if;
               if Result = Success then
                  Run (Local, Inner, Natural (Number), Stream);
               end if;
               Pop_Item_Language (Item_Mark);
               Struct_Parents := Saved_Struct;
            end;
            C.Default_Space := Saved_Space;
            C.Active_Forms.Delete (Number);
            if Result /= Success then
               return;
            end if;
            Pop_State;
            if Result /= Success then
               return;
            end if;
            if Is_Group then
               Emit (Base_Command (DC.End_Group));
               if Result /= Success then
                  return;
               end if;
            end if;
            declare
               Item : DC.Command := Base_Command (DC.End_Form);
            begin
               Item.Form := Natural (Number);
               Emit (Item);
            end;
            C.Context := Saved_Context;
         end;
      end Draw_Stream;

      procedure Draw_XObject is
         Raw    : Objects.Object;
         Stream : Objects.Object;
      begin
         if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.Name_Object then
            Bad_Operands;
            return;
         end if;
         if C.Hidden_At > 0 then
            Result := Success;   --  hidden optional content: nothing is drawn
            return;
         end if;
         Resource ("XObject", Arg (1), Stream, Raw);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Raw) /= Objects.Reference_Object or else Objects.Kind (Stream) /= Objects.Stream_Object then
            Fail (Diag.Resource_Invalid);
            return;
         end if;
         Draw_Stream (Raw, Stream);
      end Draw_XObject;

      procedure Execute (Code : Operator) is
         Tx, Ty : Long_Float;
      begin
         Result := Success;
         --  Context rules (ISO 32000-1 Figure 9).
         case Code is
            when Op_m | Op_re =>
               if C.Context = Text_Object then
                  Bad_Context;
                  return;
               end if;
            when Op_l | Op_c | Op_v | Op_y | Op_h | Op_W_Clip | Op_W_Star =>
               if C.Context /= Path_Object then
                  Bad_Context;
                  return;
               end if;
            when Op_S_Stroke .. Op_n =>
               if Code = Op_n and then C.Context = Page_Level and then Count = 0 then
                  --  'n' with no path object (PGF/TikZ ends pictures so) is
                  --  outside ISO 32000's grammar but paints nothing and changes
                  --  no state: accepted as a no-op with a warning (ROADMAP B6).
                  --  Every other painting operator stays an error here.
                  Op.Note (Diag.Operator_Context_Invalid, Diag.Warning, Local_Offset);
                  Result := Success;
                  return;
               elsif C.Context /= Path_Object then
                  Bad_Context;
                  return;
               end if;
            when Op_q | Op_Q_Restore | Op_cm | Op_BT | Op_sh | Op_Do | Op_BI | Op_d0 | Op_d1 =>
               if C.Context /= Page_Level then
                  Bad_Context;
                  return;
               end if;
            when Op_ET | Op_Td | Op_TD_Lead | Op_Tm | Op_T_Star | Op_Tj | Op_TJ_Array | Op_Quote
               | Op_Double_Quote =>
               if C.Context /= Text_Object then
                  Bad_Context;
                  return;
               end if;
            when others =>
               if C.Context = Path_Object then
                  Bad_Context;   --  only path construction/painting inside a path object
                  return;
               end if;
         end case;

         case Code is
            when Op_q =>
               if Count /= 0 then
                  Bad_Operands;
                  return;
               end if;
               Push_State;
            when Op_Q_Restore =>
               if Count /= 0 then
                  Bad_Operands;
                  return;
               end if;
               if Natural (C.Stack.Length) <= C.Base then   --  underflow, also below a form's entry
                  Fail (Diag.Graphics_State_Unbalanced);
                  return;
               end if;
               Pop_State;
            when Op_cm =>
               if not Coordinates (6) then
                  return;
               end if;
               C.GS.CTM := Geometry.Multiply (Matrix_Operands, C.GS.CTM);
               if not Bounded (C.GS.CTM) then
                  Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
               end if;
            when Op_w =>
               if not Numbers (1) or else Num (1) < 0.0 then
                  Bad_Operands;
                  return;
               end if;
               C.GS.Stroke.Width := Num (1);
            when Op_J_Cap | Op_j_Join =>
               if not Numbers (1) or else not Is_Integral (1) or else Objects.Integer_Value (Arg (1)) not in 0 .. 2 then
                  Bad_Operands;
                  return;
               end if;
               if Code = Op_J_Cap then
                  C.GS.Stroke.Cap := DC.Line_Cap'Val (Objects.Integer_Value (Arg (1)));
               else
                  C.GS.Stroke.Join := DC.Line_Join'Val (Objects.Integer_Value (Arg (1)));
               end if;
            when Op_M_Miter =>
               if not Numbers (1) or else Num (1) < 1.0 then
                  Bad_Operands;
                  return;
               end if;
               C.GS.Stroke.Miter_Limit := Num (1);
            when Op_d =>
               if Count /= 2 then
                  Bad_Operands;
                  return;
               end if;
               Set_Dash (Arg (1), Arg (2));
            when Op_ri =>
               if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.Name_Object then
                  Bad_Operands;
               else
                  Set_Intent (ICC.Intent_Of (Objects.Name_Text (Arg (1))));
               end if;
            when Op_i =>
               if not Numbers (1) or else Num (1) < 0.0 or else Num (1) > 100.0 then
                  Bad_Operands;
               end if;
            when Op_gs =>
               Apply_Graphics_State;
            when Op_m =>
               if not Coordinates (2) then
                  return;
               end if;
               C.Context := Path_Object;
               C.Current := (Num (1), Num (2));
               C.Start := C.Current;
               C.Has_Current := True;
               Add_Segment ((DC.Move_To, C.Current, others => <>));
            when Op_l =>
               if not C.Has_Current then
                  Bad_Operands;
                  return;
               elsif not Coordinates (2) then
                  return;
               end if;
               C.Current := (Num (1), Num (2));
               Add_Segment ((DC.Line_To, C.Current, others => <>));
            when Op_c | Op_v | Op_y =>
               if not C.Has_Current then
                  Bad_Operands;
                  return;
               elsif not Coordinates (if Code = Op_c then 6 else 4) then
                  return;
               end if;
               declare
                  P1, P2, P3 : Geometry.Point;
               begin
                  case Code is
                     when Op_c =>
                        P1 := (Num (1), Num (2));
                        P2 := (Num (3), Num (4));
                        P3 := (Num (5), Num (6));
                     when Op_v =>   --  first control point is the current point
                        P1 := C.Current;
                        P2 := (Num (1), Num (2));
                        P3 := (Num (3), Num (4));
                     when others => --  y: second control point is the end point
                        P1 := (Num (1), Num (2));
                        P2 := (Num (3), Num (4));
                        P3 := P2;
                  end case;
                  C.Current := P3;
                  Add_Segment ((DC.Curve_To, P1, P2, P3));
               end;
            when Op_h =>
               if Count /= 0 then
                  Bad_Operands;
                  return;
               end if;
               if C.Has_Current then
                  Add_Segment ((Kind => DC.Close_Path, others => <>));
                  C.Current := C.Start;
               end if;
            when Op_re =>
               if not Coordinates (4) then
                  return;
               end if;
               declare
                  X : constant Long_Float := Num (1);
                  Y : constant Long_Float := Num (2);
                  W : constant Long_Float := Num (3);
                  H : constant Long_Float := Num (4);
               begin
                  --  m, l, l, l, h with the orientation of the signed sizes.
                  C.Context := Path_Object;
                  Add_Segment ((DC.Move_To, (X, Y), others => <>));
                  Add_Segment ((DC.Line_To, (X + W, Y), others => <>));
                  Add_Segment ((DC.Line_To, (X + W, Y + H), others => <>));
                  Add_Segment ((DC.Line_To, (X, Y + H), others => <>));
                  Add_Segment ((Kind => DC.Close_Path, others => <>));
                  C.Current := (X, Y);
                  C.Start := C.Current;
                  C.Has_Current := True;
               end;
            when Op_S_Stroke .. Op_n =>
               if Count /= 0 then
                  Bad_Operands;
                  return;
               end if;
               case Code is
                  when Op_S_Stroke => Finish_Path (Stroke, DC.Nonzero, False);
                  when Op_s_Close_Stroke => Finish_Path (Stroke, DC.Nonzero, True);
                  when Op_f | Op_F_Fill => Finish_Path (Fill, DC.Nonzero, False);
                  when Op_f_Star => Finish_Path (Fill, DC.Even_Odd, False);
                  when Op_B_Fill_Stroke => Finish_Path (Fill_Stroke, DC.Nonzero, False);
                  when Op_B_Star => Finish_Path (Fill_Stroke, DC.Even_Odd, False);
                  when Op_b_Close => Finish_Path (Fill_Stroke, DC.Nonzero, True);
                  when Op_b_Star_Close => Finish_Path (Fill_Stroke, DC.Even_Odd, True);
                  when others => Finish_Path (None, DC.Nonzero, False);
               end case;
            when Op_W_Clip | Op_W_Star =>
               if Count /= 0 then
                  Bad_Operands;
                  return;
               end if;
               C.Pending := (if Code = Op_W_Star then Clip_Even_Odd else Clip_Nonzero);
            when Op_BT =>
               if Count /= 0 then
                  Bad_Operands;
                  return;
               end if;
               C.Context := Text_Object;
               C.Text_Matrix := Geometry.Identity;
               C.Line_Matrix := Geometry.Identity;
               C.Matrix_Known := True;
               C.Text_Clip.Clear;
               C.Clip_Text := False;
            when Op_ET =>
               if Count /= 0 then
                  Bad_Operands;
                  return;
               end if;
               C.Context := Page_Level;
               if C.Clip_Text then
                  --  The accumulated glyph outlines become the clip (§9.3.6).
                  declare
                     Stored : DC.Item_Range;
                     Item   : DC.Command;
                  begin
                     Store_Segments (C.Text_Clip, Stored);
                     if Result /= Success then
                        return;
                     end if;
                     Item := Base_Command (DC.Push_Clip);
                     Item.Path := Stored;
                     Item.Rule := DC.Nonzero;
                     Emit (Item);
                     if Result /= Success then
                        return;
                     end if;
                     C.GS.Clips := C.GS.Clips + 1;
                     C.Text_Clip.Clear;
                     C.Clip_Text := False;
                  end;
               end if;
            when Op_Tc | Op_Tw | Op_Tz | Op_TL | Op_Ts =>
               if not Numbers (1) then
                  Bad_Operands;
                  return;
               end if;
               case Code is
                  when Op_Tc => C.GS.Text.Character_Spacing := Num (1);
                  when Op_Tw => C.GS.Text.Word_Spacing := Num (1);
                  when Op_Tz => C.GS.Text.Horizontal_Scale := Num (1);
                  when Op_TL => C.GS.Text.Leading := Num (1);
                  when others => C.GS.Text.Rise := Num (1);
               end case;
            when Op_Tr =>
               if not Numbers (1) or else not Is_Integral (1) or else Objects.Integer_Value (Arg (1)) not in 0 .. 7 then
                  Bad_Operands;
                  return;
               end if;
               C.GS.Text.Render_Mode := Natural (Objects.Integer_Value (Arg (1)));
            when Op_Tf =>
               if Count /= 2 or else Objects.Kind (Arg (1)) /= Objects.Name_Object
                 or else not Objects.Is_Number (Arg (2))
               then
                  Bad_Operands;
                  return;
               end if;
               declare
                  Font, Raw : Objects.Object;
               begin
                  Resource ("Font", Arg (1), Font, Raw);
                  if Result /= Success then
                     return;
                  end if;
                  C.GS.Text.Font := Add_Name (Objects.Name_Text (Arg (1)));
                  C.GS.Text.Size := Num (2);
                  Select_Font (Font, Raw);
               end;
            when Op_Td | Op_TD_Lead =>
               if not Numbers (2) then
                  Bad_Operands;
                  return;
               end if;
               Tx := Num (1);
               Ty := Num (2);
               if Code = Op_TD_Lead then
                  C.GS.Text.Leading := -Ty;
               end if;
               Next_Line (Tx, Ty);
            when Op_Tm =>
               if not Numbers (6) then
                  Bad_Operands;
                  return;
               end if;
               C.Line_Matrix := Matrix_Operands;
               C.Text_Matrix := C.Line_Matrix;
               C.Matrix_Known := True;
            when Op_T_Star =>
               if Count /= 0 then
                  Bad_Operands;
                  return;
               end if;
               Next_Line (0.0, -C.GS.Text.Leading);
            when Op_Tj | Op_Quote =>
               if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.String_Object then
                  Bad_Operands;
                  return;
               end if;
               if Code = Op_Quote then
                  Next_Line (0.0, -C.GS.Text.Leading);
               end if;
               Show (Objects.Bytes (Arg (1)), 0.0);
            when Op_Double_Quote =>
               if Count /= 3 or else not Objects.Is_Number (Arg (1)) or else not Objects.Is_Number (Arg (2))
                 or else Objects.Kind (Arg (3)) /= Objects.String_Object
               then
                  Bad_Operands;
                  return;
               end if;
               C.GS.Text.Word_Spacing := Num (1);
               C.GS.Text.Character_Spacing := Num (2);
               Next_Line (0.0, -C.GS.Text.Leading);
               Show (Objects.Bytes (Arg (3)), 0.0);
            when Op_TJ_Array =>
               if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.Array_Object then
                  Bad_Operands;
                  return;
               end if;
               declare
                  Items  : constant Objects.Object := Arg (1);
                  Adjust : Long_Float := 0.0;
               begin
                  for K in 1 .. Objects.Length (Items) loop
                     declare
                        E : constant Objects.Object := Objects.Element (Items, K);
                     begin
                        if Objects.Is_Number (E) then
                           Adjust := Adjust + Objects.Number_Value (E);
                        elsif Objects.Kind (E) = Objects.String_Object then
                           Show (Objects.Bytes (E), Adjust);
                           if Result /= Success then
                              return;
                           end if;
                           Adjust := 0.0;
                        else
                           Bad_Operands;
                           return;
                        end if;
                     end;
                  end loop;
                  if Adjust /= 0.0 then
                     C.Matrix_Known := False;
                  end if;
               end;
            when Op_CS_Stroke | Op_cs =>
               Set_Colour_Space (Code = Op_CS_Stroke);
            when Op_SC_Stroke | Op_sc | Op_SCN_Stroke | Op_scn =>
               declare
                  Stroking : constant Boolean := Code in Op_SC_Stroke | Op_SCN_Stroke;
               begin
                  Set_Space_Colour (Stroking, Code in Op_SCN_Stroke | Op_scn);
               end;
            when Op_G_Stroke | Op_g =>
               Set_Device_Colour (DC.Device_Gray, Code = Op_G_Stroke);
            when Op_RG_Stroke | Op_rg =>
               Set_Device_Colour (DC.Device_RGB, Code = Op_RG_Stroke);
            when Op_K_Stroke | Op_k =>
               Set_Device_Colour (DC.Device_CMYK, Code = Op_K_Stroke);
            when Op_sh =>
               if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.Name_Object then
                  Bad_Operands;
                  return;
               end if;
               Paint_Shading;
            when Op_Do =>
               Draw_XObject;
            when Op_BI =>
               null;   --  handled by Inline_Image, which needs the lexer
            when Op_ID | Op_EI =>
               Fail (Diag.Image_Invalid);   --  only valid inside BI ... EI
            when Op_BMC | Op_MP =>
               if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.Name_Object then
                  Bad_Operands;
                  return;
               end if;
               if Code = Op_BMC then
                  if C.Marked >= Natural (Op.Profile.Marked_Content_Depth) then
                     Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
                     return;
                  end if;
                  C.Marked := C.Marked + 1;
                  C.Marks.Append (Mark'(Language => Current_Language, others => <>));
               end if;
               declare
                  Item : DC.Command :=
                    Base_Command (if Code = Op_BMC then DC.Begin_Marked_Content else DC.Marked_Point);
               begin
                  Item.Tag := Add_Name (Objects.Name_Text (Arg (1)));
                  Emit (Item);
               end;
            when Op_BDC | Op_DP =>
               if Count /= 2 or else Objects.Kind (Arg (1)) /= Objects.Name_Object
                 or else Objects.Kind (Arg (2)) not in Objects.Name_Object | Objects.Dictionary_Object
               then
                  Bad_Operands;
                  return;
               end if;
               declare
                  Properties : Objects.Object := Arg (2);
                  Raw        : Objects.Object := Arg (2);
                  Visible    : Boolean := True;
               begin
                  if Objects.Kind (Arg (2)) = Objects.Name_Object then
                     Resource ("Properties", Arg (2), Properties, Raw);
                     if Result /= Success then
                        return;
                     end if;
                  end if;
                  if Objects.Is_Name (Arg (1), "OC") and then Code = Op_BDC and then C.Hidden_At = 0 then
                     Optional_Content.Is_Visible (Walk, C.Visibility, Raw, Visible, Result);
                     if Result /= Success then
                        if Result = Unsupported_Feature and then C.Mode = Best_Effort then
                           --  Undecidable visibility: the content is omitted, never shown by default.
                           Later_Phase (Diag.Optional_Content_Unsupported);
                           Visible := False;
                        else
                           return;
                        end if;
                     end if;
                  end if;
                  if Code = Op_BDC then
                     if C.Marked >= Natural (Op.Profile.Marked_Content_Depth) then
                        Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
                        return;
                     end if;
                     C.Marked := C.Marked + 1;
                     if not Visible then
                        C.Hidden_At := C.Marked;
                     end if;
                     Open_Mark (Properties);
                     if Result /= Success then
                        return;
                     end if;
                  end if;
               end;
               declare
                  Item : DC.Command :=
                    Base_Command (if Code = Op_BDC then DC.Begin_Marked_Content else DC.Marked_Point);
               begin
                  Item.Tag := Add_Name (Objects.Name_Text (Arg (1)));
                  Emit (Item);
               end;
            when Op_EMC =>
               if Count /= 0 then
                  Bad_Operands;
                  return;
               end if;
               if C.Marked = 0 then
                  Fail (Diag.Graphics_State_Unbalanced);
                  return;
               end if;
               if C.Hidden_At = C.Marked then
                  C.Hidden_At := 0;
               end if;
               C.Marked := C.Marked - 1;
               if not C.Marks.Is_Empty then
                  C.Marks.Delete_Last;
               end if;
               Emit (Base_Command (DC.End_Marked_Content));
            when Op_BX =>
               if Count /= 0 then
                  Bad_Operands;
                  return;
               end if;
               C.Compat := C.Compat + 1;
            when Op_EX =>
               if Count /= 0 then
                  Bad_Operands;
                  return;
               end if;
               if C.Compat = 0 then
                  Fail (Diag.Graphics_State_Unbalanced);
                  return;
               end if;
               C.Compat := C.Compat - 1;
            when Op_d0 | Op_d1 =>
               --  Type3 glyph operators: only as the first operator of a glyph procedure.
               if not C.Expect_Setter then
                  Bad_Context;
                  return;
               end if;
               C.Expect_Setter := False;
               if not Numbers (if Code = Op_d0 then 2 else 6) then
                  Bad_Operands;
                  return;
               end if;
               if Code = Op_d1 then
                  if not (for all K in 3 .. 6 => Small (Num (K))) then
                     Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
                     return;
                  end if;
                  C.Uncoloured_Glyph := C.Uncoloured_Glyph + 1;
                  C.Glyph_Box := Geometry.Normalize (Num (3), Num (4), Num (5), Num (6));
                  C.Has_Glyph_Box := True;
               end if;
         end case;
      end Execute;

      --  BI <key value pairs> ID <data> EI. The data extent is exact for
      --  unfiltered images; for filtered ones every candidate "EI" (white
      --  space, E, I, then white space, a delimiter or the end) is tried in
      --  order, at most Max_Candidates, and the first whose data decodes to
      --  exactly the image's samples is taken. An image that no candidate
      --  explains is an error: its bytes are never read as operators.
      procedure Inline_Image (Lex : in out Lexer.Lexer) is
         Max_Candidates : constant := 32;
         Token   : Lexer.Token;
         Builder : Objects.Dictionary_Builder;
         Dict    : Objects.Object;
         Inserted : Boolean;
         Start   : Byte_Count;
         Limit   : constant Byte_Count := Lex.Limit;

         function At_Byte (Offset : Byte_Count) return Byte is
            Value : Byte;
            Status_Value : Status;
         begin
            Lex.Raw_Byte (Offset, Value, Status_Value);
            return (if Status_Value = Success then Value else 0);
         end At_Byte;

         --  Whether an EI operator starts at Offset (white space before it
         --  is the caller's business).
         function EI_At (Offset : Byte_Count) return Boolean is
           (Offset + 1 < Limit and then At_Byte (Offset) = Character'Pos ('E')
            and then At_Byte (Offset + 1) = Character'Pos ('I')
            and then (Offset + 2 = Limit or else Lexer.Is_Whitespace (At_Byte (Offset + 2))
                      or else Lexer.Is_Delimiter (At_Byte (Offset + 2))));

         procedure Copy (First, Last_Excluded : Byte_Count; Output : in out Byte_Buffers.Owned) is
            B : Byte_Buffers.Builder;
         begin
            B.Start (Op.all'Unchecked_Access, Op.Profile.Encoded_Stream_Bytes);
            for K in First .. Last_Excluded - 1 loop
               B.Append (At_Byte (K), Result);
               exit when Result /= Success;
            end loop;
            if Result = Success then
               B.Finish (Output, Result);
            end if;
            if Result /= Success then
               Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            end if;
         end Copy;

         procedure Finish_With (Image : in out Images.Image_Access; After : Byte_Count) is
            Id     : Natural;
            None   : Diagnostics.Diagnostic_List;
            Shared : constant Image_Cache.Handle := Image_Cache.Create (Image, None);
         begin
            Store_Image (Shared, Id);
            if Result /= Success then
               return;
            end if;
            Paint_Image (Id);
            Lex.Seek (After);
         end Finish_With;

         Length : Natural;
         Known  : Boolean;
      begin
         if Count /= 0 then
            Bad_Operands;
            return;
         end if;
         --  Dictionary.
         loop
            Lex.Next (Token, Result);
            if Result /= Success then
               return;
            end if;
            exit when Token.Kind = Lexer.Keyword_Token and then Lex.Is_Keyword (Token, "ID");
            if Token.Kind /= Lexer.Name_Token then
               Fail (Diag.Image_Invalid);
               return;
            end if;
            declare
               Key     : constant Byte_Array := Lex.Text;
               Key_Text : String (1 .. Key'Length);
               Value   : Objects.Object;
               Charged : Byte_Count;
            begin
               for K in Key'Range loop
                  Key_Text (K - Key'First + 1) := Character'Val (Key (K));
               end loop;
               Lex.Next (Token, Result);
               if Result /= Success then
                  return;
               end if;
               if Token.Kind = Lexer.End_Of_Input
                 or else (Token.Kind = Lexer.Keyword_Token and then not Lex.Is_Keyword (Token, "true")
                          and then not Lex.Is_Keyword (Token, "false") and then not Lex.Is_Keyword (Token, "null"))
               then
                  Fail (Diag.Image_Invalid);
                  return;
               end if;
               Parser.Parse_Object_From (Lex, Op.all, Token, Value, Charged, Result);
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (Value) = Objects.Reference_Object or else Objects.Kind (Value) = Objects.Stream_Object
               then
                  Fail (Diag.Image_Invalid);
                  return;
               end if;
               if Builder.Count >= 64 then
                  Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
                  return;
               end if;
               Builder.Insert (Key_Text, Value, Inserted);
               if not Inserted then
                  Fail (Diag.Image_Invalid);
                  return;
               end if;
            end;
         end loop;
         Builder.Finish (Dict);
         --  Exactly one white-space byte follows ID.
         Start := Lex.Position;
         if Start >= Limit or else not Lexer.Is_Whitespace (At_Byte (Start)) then
            Fail (Diag.Image_Invalid);
            return;
         end if;
         Start := Start + 1;
         --  A header that cannot be decoded leaves the data extent unknown:
         --  always an error, so the data is never read as operators.
         Images.Inline_Data_Length (Walk, Dict, C.Resources, Length, Known, Result);
         if Result /= Success then
            return;
         end if;
         if Known then
            declare
               Stop  : constant Byte_Count := Start + Byte_Count (Length);
               After : Byte_Count := Stop;
               Data  : Byte_Buffers.Owned;
               Image : Images.Image_Access;
               Before : constant Diagnostics.Diagnostic_List := Op.Messages.all;
            begin
               if Stop > Limit then
                  Fail (Diag.Image_Invalid);
                  return;
               end if;
               while After < Limit and then Lexer.Is_Whitespace (At_Byte (After)) loop
                  After := After + 1;
               end loop;
               --  EI must follow the data, separated by white space.
               if not EI_At (After) or else (After = Stop and then Length > 0) then
                  Fail (Diag.Image_Invalid);
                  return;
               end if;
               Copy (Start, Stop, Data);
               if Result /= Success then
                  return;
               end if;
               Images.Load (Walk, Dict, Data, C.Resources, True, Image, Result, C.GS.Intent,
                            Output_Intent => (if OI.Found then OI.Profile'Access else null));
               if Result /= Success then
                  Image_Failed (Before);
                  if Result = Success then
                     Lex.Seek (After + 2);
                  end if;
                  return;
               end if;
               Finish_With (Image, After + 2);
            end;
            return;
         end if;
         --  Filtered data: try EI candidates in order.
         declare
            Candidates : Natural := 0;
            Pos        : Byte_Count := Start;
         begin
            while Pos + 2 < Limit loop
               if Lexer.Is_Whitespace (At_Byte (Pos)) and then EI_At (Pos + 1) then
                  Candidates := Candidates + 1;
                  if Candidates > Max_Candidates then
                     exit;
                  end if;
                  declare
                     Data   : Byte_Buffers.Owned;
                     Image  : Images.Image_Access;
                     Saved  : constant Diagnostics.Diagnostic_List := Op.Messages.all;
                  begin
                     Copy (Start, Pos, Data);
                     if Result /= Success then
                        return;
                     end if;
                     Images.Load (Walk, Dict, Data, C.Resources, True, Image, Result, C.GS.Intent,
                                  Output_Intent => (if OI.Found then OI.Profile'Access else null));
                     if Result = Success then
                        Op.Messages.all := Saved;   --  failed candidates are not errors
                        Finish_With (Image, Pos + 3);
                        return;
                     elsif Result in Resource_Limit_Exceeded | Cancelled | Unsupported_Feature then
                        --  Not a candidate mismatch: the extent stays unproven.
                        return;
                     end if;
                     Op.Messages.all := Saved;
                  end;
               end if;
               Pos := Pos + 1;
               Op.Charge (1, Result);
               if Result /= Success then
                  return;
               end if;
            end loop;
            Fail (Diag.Image_Invalid);   --  no candidate decodes: ambiguous or truncated
         end;
      end Inline_Image;

      procedure Run_Stream (Source : in out Sources.Source; Content_Resources : Objects.Object; Form_Number : Natural)
      is
         Lex           : Lexer.Lexer;
         Token         : Lexer.Token;
         Saved_Res     : constant Objects.Object := C.Resources;
         Saved_Form    : constant Natural := C.Form;
         Saved_Depth   : constant Natural := Natural (C.Stack.Length);
         Saved_Marked  : constant Natural := C.Marked;
         Saved_Compat  : constant Natural := C.Compat;
         Saved_Base    : constant Natural := C.Base;
      begin
         C.Base := Saved_Depth;
         C.Resources := Content_Resources;
         C.Form := Form_Number;
         if Objects.Kind (C.Resources) /= Objects.Dictionary_Object then
            C.Resources := Objects.Null_Value;
         end if;
         Lex.Initialize (Source'Unchecked_Access, Op, 0, Source.Length);
         loop
            Lex.Next (Token, Result);
            if Result /= Success then
               return;
            end if;
            exit when Token.Kind = Lexer.End_Of_Input;
            if Token.Kind = Lexer.Keyword_Token and then not Lex.Is_Keyword (Token, "true")
              and then not Lex.Is_Keyword (Token, "false") and then not Lex.Is_Keyword (Token, "null")
            then
               C.Offset := Token.Start;
               Locate;
               C.Operations := C.Operations + 1;
               if C.Operations > Natural (Op.Profile.Content_Operations) then
                  Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
                  return;
               end if;
               Op.Charge (1 + Byte_Count (C.Operands.Length), Result);
               if Result /= Success then
                  return;
               end if;
               declare
                  Word  : constant Byte_Array := Lex.Text;
                  Text  : String (1 .. Word'Length);
                  Code  : Operator;
                  Found : Boolean;
               begin
                  for K in Word'Range loop
                     Text (K - Word'First + 1) := Character'Val (Word (K));
                  end loop;
                  Lookup (Text, Code, Found);
                  if Found then
                     Op.Set_Operator (Spelling (Code));
                  elsif Text'Length <= Diagnostics.Operator_Name'Length then
                     Op.Set_Operator (Text);
                  end if;
                  if not Found then
                     if C.Compat = 0 then
                        Fail (Diag.Operator_Unknown, Unsupported_Feature);
                        return;
                     end if;
                     --  Inside BX/EX: discard the operator and its operands.
                     Op.Note (Diag.Operator_Unknown, Diag.Information, Local_Offset);
                  elsif C.Expect_Setter and then Code not in Op_d0 | Op_d1 then
                     Fail (Diag.Font_Invalid);   --  a glyph procedure begins with d0 or d1
                     return;
                  else
                     Execute (Code);
                     if Result /= Success then
                        return;
                     end if;
                     if Code = Op_BI then
                        Inline_Image (Lex);
                        if Result /= Success then
                           return;
                        end if;
                     end if;
                  end if;
               end;
               C.Operands.Clear;
               Op.Set_Operator ("");
            else
               declare
                  Item    : Objects.Object;
                  Charged : Byte_Count;
               begin
                  if Natural (C.Operands.Length) >= Natural (Op.Profile.Content_Operands) then
                     Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
                     return;
                  end if;
                  Parser.Parse_Object_From (Lex, Op.all, Token, Item, Charged, Result);
                  if Result /= Success then
                     return;
                  end if;
                  if Objects.Kind (Item) = Objects.Reference_Object then
                     C.Offset := Token.Start;
                     Locate;
                     Fail (Diag.Operator_Operands_Invalid);   --  no indirect references in content
                     return;
                  end if;
                  C.Operands.Append (Item);
               end;
            end if;
         end loop;
         --  Page content cut after truncated data (Best_Effort, SPECIFICATION D28):
         --  what the kept part left open is closed here, as if it ended there.
         if C.Truncated and then Form_Number = 0 then
            C.Operands.Clear;
            if C.Context = Text_Object then
               Execute (Op_ET);
               if Result /= Success then
                  return;
               end if;
            elsif C.Context = Path_Object then
               C.Path.Clear;
               C.Pending := No_Clip;
               C.Has_Current := False;
               C.Context := Page_Level;
            end if;
            while C.Marked > Saved_Marked loop
               Execute (Op_EMC);
               if Result /= Success then
                  return;
               end if;
            end loop;
            C.Compat := Saved_Compat;
            while Natural (C.Stack.Length) > Saved_Depth loop
               Pop_State;
               if Result /= Success then
                  return;
               end if;
            end loop;
         end if;
         --  End of this content: everything opened in it must be closed.
         if not C.Operands.Is_Empty or else C.Context /= Page_Level
           or else Natural (C.Stack.Length) /= Saved_Depth or else C.Marked /= Saved_Marked
           or else C.Compat /= Saved_Compat
         then
            C.Offset := Source.Length;
            Locate;
            Fail (Diag.Graphics_State_Unbalanced);
            return;
         end if;
         C.Resources := Saved_Res;
         C.Form := Saved_Form;
         C.Base := Saved_Base;
         Result := Success;
      end Run_Stream;

      --  Runs one content stream (a form, pattern or glyph procedure: Form_Stream) or the page's concatenated
      --  streams (C.Parts, set by Page_Content), with its diagnostics located in it; the caller's location
      --  and parts are restored afterwards.
      procedure Run
        (Source            : in out Sources.Source;
         Content_Resources : Objects.Object;
         Form_Number       : Natural;
         Form_Stream       : Objects.Object := Objects.Null_Value)
      is
         Saved_Place : constant Budgets.Location := Op.Here;
         Saved_Parts : constant Part_Vectors.Vector := C.Parts;
         Saved_Part  : constant Natural := C.Part;
         Saved_Off   : constant Byte_Count := C.Offset;
      begin
         if Form_Number > 0 then
            C.Parts.Clear;
            C.Parts.Append
              (Stream_Part'(Start      => 0,
                Number     => Long_Long_Integer (Form_Number),
                Generation =>
                  (if Objects.Kind (Form_Stream) = Objects.Stream_Object
                   then Long_Long_Integer (Objects.Stream_Generation (Form_Stream))
                   else Diagnostics.No_Value)));
         end if;
         C.Part := 0;
         Run_Stream (Source, Content_Resources, Form_Number);
         Op.Set_Location (Saved_Place);
         C.Parts := Saved_Parts;
         C.Part := Saved_Part;
         C.Offset := Saved_Off;
      end Run;

      --  Truncated content (Best_Effort, SPECIFICATION D28): keeps Data up to
      --  the end of its last complete operator, or before an inline image,
      --  whose binary data cannot be told apart from what follows it.
      procedure Cut_To_Operators (Data : in out Byte_Buffers.Owned) is
         Local     : aliased Sources.Source;
         Lex       : Lexer.Lexer;
         Token     : Lexer.Token;
         Probe     : Status := Success;
         Keep_To   : Natural := 0;
         Was_Quiet : constant Boolean := Op.Is_Quiet;
      begin
         if Byte_Buffers.Is_Empty (Data) or else Byte_Buffers.Length (Data) = 0 then
            return;
         end if;
         Local.Borrow_Memory (Byte_Buffers.Data (Data));
         Lex.Initialize (Local'Unchecked_Access, Op, 0, Local.Length);
         Op.Set_Quiet (True);
         loop
            Lex.Next (Token, Probe);
            exit when Probe /= Success or else Token.Kind = Lexer.End_Of_Input;
            if Token.Kind = Lexer.Keyword_Token and then not Lex.Is_Keyword (Token, "true")
              and then not Lex.Is_Keyword (Token, "false") and then not Lex.Is_Keyword (Token, "null")
            then
               exit when Lex.Is_Keyword (Token, "BI");
               Keep_To := Natural (Lex.Position);
            end if;
         end loop;
         Op.Set_Quiet (Was_Quiet);
         Local.Close;
         if Probe in Resource_Limit_Exceeded | Cancelled | IO_Error then
            Result := Probe;
            return;
         end if;
         Data.Shorten (Keep_To, Result);
      end Cut_To_Operators;

      --  Decodes and concatenates the page's Contents.
      procedure Page_Content (Data : in out Byte_Buffers.Owned) is
         Contents : Objects.Object;
         Builder  : Byte_Buffers.Builder;
         Streams  : Objects.Object;
      begin
         Walk.Direct (Objects.Get (Page_Dictionary, "Contents"), Contents, Result);
         if Result /= Success then
            return;
         end if;
         Builder.Start (Op.all'Unchecked_Access, Op.Profile.Total_Decoded_Bytes);
         if Objects.Kind (Contents) = Objects.Stream_Object then
            declare
               B : Objects.Array_Builder;
            begin
               B.Append (Objects.Get (Page_Dictionary, "Contents"));
               B.Finish (Streams);
            end;
         elsif Objects.Kind (Contents) = Objects.Array_Object or else Objects.Is_Null (Contents) then
            Streams := Contents;
         else
            Fail (Diag.Page_Tree_Invalid);
            return;
         end if;
         for K in 1 .. (if Objects.Is_Null (Streams) then 0 else Objects.Length (Streams)) loop
            declare
               Item    : Objects.Object;
               Decoded : Byte_Buffers.Owned;
            begin
               Walk.Direct (Objects.Element (Streams, K), Item, Result);
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (Item) /= Objects.Stream_Object then
                  Fail (Diag.Page_Tree_Invalid);
                  return;
               end if;
               C.Parts.Append
                 (Stream_Part'(Start      => Byte_Count (Builder.Length),
                   Number     => Long_Long_Integer (Objects.Stream_Number (Item)),
                   Generation => Long_Long_Integer (Objects.Stream_Generation (Item))));
               if C.Mode = Best_Effort then
                  declare
                     Truncated : Boolean;
                  begin
                     Filters.Decode_Stream_Partial (Op.all, Walk.Owner.Source.all, Item, Decoded, Truncated, Result);
                     if Result = Success and then Truncated then
                        Cut_To_Operators (Decoded);
                        C.Truncated := True;
                        C.Complete := False;
                     end if;
                  end;
               else
                  Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Item, Decoded, Result);
               end if;
               if Result /= Success then
                  return;
               end if;
               Builder.Append (Decoded.Data.all, Result);
               if Result = Success then
                  Builder.Append (16#0A#, Result);   --  token separation between streams
               end if;
               if Result /= Success then
                  Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
                  return;
               end if;
            end;
         end loop;
         Builder.Finish (Data, Result);
      end Page_Content;

      --  Annotation flags (ISO 32000-2 12.5.3).
      Flag_Invisible : constant := 1;
      Flag_Hidden    : constant := 2;
      Flag_Print     : constant := 4;
      Flag_No_Zoom   : constant := 8;
      Flag_No_Rotate : constant := 16;
      Flag_No_View   : constant := 32;

      function Has_Flag (Flags : Long_Long_Integer; Bit : Long_Long_Integer) return Boolean is
        ((Flags / Bit) mod 2 = 1);

      --  The upper-left corner of an annotation's /Rect in default user space,
      --  the point NoZoom and NoRotate keep fixed (the origin without a /Rect).
      function Upper_Left (Dict : Objects.Object) return Geometry.Point is
         Rect : DD.Box_Values;
      begin
         if not Box_Entry (Dict, "Rect", Rect) then
            return (0.0, 0.0);
         end if;
         declare
            R : constant Geometry.Rectangle := Geometry.Normalize (Rect (1), Rect (2), Rect (3), Rect (4));
         begin
            return (R.Lower_Left.X, R.Upper_Right.Y);
         end;
      end Upper_Left;

      --  Default user space to canonical space for a NoRotate appearance on a
      --  rotated page: the page's UserUnit scale without its rotation, about
      --  Anchor, which keeps its canonical place.
      function Unrotated (Anchor : Geometry.Point) return Geometry.Matrix is
         Unit : constant Long_Float :=
           Ada.Numerics.Long_Elementary_Functions.Sqrt
             (abs (To_Canonical.A * To_Canonical.D - To_Canonical.B * To_Canonical.C));
         Fixed : constant Geometry.Point := Geometry.Apply (To_Canonical, Anchor);
      begin
         return (A => Unit, B => 0.0, C => 0.0, D => Unit,
                 E => Fixed.X - Unit * Anchor.X, F => Fixed.Y - Unit * Anchor.Y);
      end Unrotated;

      --  Standard annotation subtypes (Invisible applies to the others only).
      function Is_Standard (Name : String) return Boolean is
        (Name in "Text" | "Link" | "FreeText" | "Line" | "Square" | "Circle" | "Polygon" | "PolyLine"
           | "Highlight" | "Underline" | "Squiggly" | "StrikeOut" | "Caret" | "Stamp" | "Ink" | "Popup"
           | "FileAttachment" | "Sound" | "Movie" | "Screen" | "Widget" | "PrinterMark" | "TrapNet"
           | "Watermark" | "3D" | "Redact" | "Projection" | "RichMedia");

      --  An annotation whose visible appearance is unavailable.
      procedure Missing_Appearance is
      begin
         if C.Mode = Strict then
            Fail (Diag.Annotation_Appearance_Missing, Unsupported_Feature);
         else
            Op.Note (Diag.Annotation_Appearance_Missing, Diag.Warning, Local_Offset);
            Op.Messages.Flag (Diag.Unavailable_Static_Appearance);
            C.Complete := False;
            Result := Success;
         end if;
      end Missing_Appearance;

      --  Appends the normal appearance of annotation Position (Value).
      procedure Annotation (Position : Positive; Value : Objects.Object) is
         Dict    : Objects.Object;
         Kind_Name : Objects.Object;
         Flags   : Long_Long_Integer := 0;
         AP      : Objects.Object;
         Normal  : Objects.Object;
         Raw     : Objects.Object;
         Stream  : Objects.Object;
         --  An appearance drawn from the annotation's own entries (Appearances).
         Synthetic           : Boolean := False;
         Generated           : Ada.Strings.Unbounded.Unbounded_String;
         Generated_Resources : Objects.Object;

         --  Actions are recognized and never run.
         procedure Note_Actions is
            Action : Objects.Object;
            Kind   : Objects.Object;
         begin
            if Objects.Has_Key (Dict, "AA") then
               Op.Note (Diag.Active_Content_Present, Diag.Warning, Arguments => [1 => Long_Long_Integer (Position)]);
               Op.Messages.Flag (Diag.Active_Content_Ignored);
            end if;
            Walk.Direct (Objects.Get (Dict, "A"), Action, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Action) = Objects.Dictionary_Object then
               Walk.Direct (Objects.Get (Action, "S"), Kind, Result);
               if Result = Success and then not (Objects.Is_Name (Kind, "GoTo") or else Objects.Is_Name (Kind, "URI"))
               then
                  Op.Note (Diag.Active_Content_Present, Diag.Warning, Arguments => [1 => Long_Long_Integer (Position)]);
                  Op.Messages.Flag (Diag.Active_Content_Ignored);
               end if;
            end if;
         end Note_Actions;
      begin
         Walk.Direct (Value, Dict, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Dict) /= Objects.Dictionary_Object then
            Op.Note (Diag.Object_Malformed, Diag.Warning, Arguments => [1 => Long_Long_Integer (Position)]);
            return;
         end if;
         Walk.Direct (Objects.Get (Dict, "Subtype"), Kind_Name, Result);
         if Result /= Success then
            return;
         end if;
         declare
            F : Objects.Object;
         begin
            Walk.Direct (Objects.Get (Dict, "F"), F, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (F) = Objects.Integer_Object and then Objects.Integer_Value (F) >= 0 then
               Flags := Objects.Integer_Value (F) mod 2 ** 32;
            elsif not Objects.Is_Null (F) then
               Op.Note (Diag.Object_Malformed, Diag.Warning, Arguments => [1 => Long_Long_Integer (Position)]);
            end if;
         end;
         Note_Actions;
         if Result /= Success then
            return;
         end if;
         --  Visibility for the intent.
         if Objects.Is_Name (Kind_Name, "Popup") or else Has_Flag (Flags, Flag_Hidden)
           or else (Intent = Optional_Content.View and then Has_Flag (Flags, Flag_No_View))
           or else (Intent = Optional_Content.Print and then not Has_Flag (Flags, Flag_Print))
           or else (Has_Flag (Flags, Flag_Invisible)
                    and then not (Objects.Kind (Kind_Name) = Objects.Name_Object
                                  and then Is_Standard (Objects.Name_Text (Kind_Name))))
         then
            return;
         end if;
         if Objects.Has_Key (Dict, "OC") then
            declare
               Visible : Boolean;
            begin
               Optional_Content.Is_Visible (Walk, C.Visibility, Objects.Get (Dict, "OC"), Visible, Result);
               if Result /= Success then
                  if Result = Unsupported_Feature and then C.Mode = Best_Effort then
                     Later_Phase (Diag.Optional_Content_Unsupported);
                  end if;
                  return;
               end if;
               if not Visible then
                  return;
               end if;
            end;
         end if;
         --  The normal appearance, selected by /AS when it is a state dictionary.
         Walk.Direct (Objects.Get (Dict, "AP"), AP, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (AP) = Objects.Dictionary_Object then
            Raw := Objects.Get (AP, "N");
            Walk.Direct (Raw, Normal, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Normal) = Objects.Dictionary_Object then
               declare
                  State : Objects.Object;
               begin
                  Walk.Direct (Objects.Get (Dict, "AS"), State, Result);
                  if Result /= Success then
                     return;
                  end if;
                  if Objects.Kind (State) /= Objects.Name_Object then
                     Missing_Appearance;   --  a state dictionary needs /AS
                     return;
                  end if;
                  if not Objects.Has_Key (Normal, Objects.Name_Text (State)) then
                     return;   --  no appearance for this state: nothing is drawn
                  end if;
                  Raw := Objects.Get (Normal, Objects.Name_Text (State));
                  Walk.Direct (Raw, Stream, Result);
                  if Result /= Success then
                     return;
                  end if;
               end;
            else
               Stream := Normal;
            end if;
         end if;
         Synthetic :=
           Objects.Kind (Stream) /= Objects.Stream_Object or else Objects.Kind (Raw) /= Objects.Reference_Object;
         if Synthetic then
            declare
               Kind : Appearances.Outcome;
            begin
               Appearances.Synthesize
                 (Walk, Dict, (if Objects.Kind (Kind_Name) = Objects.Name_Object then Objects.Name_Text (Kind_Name)
                               else ""),
                  Catalog, Natural (Op.Profile.Path_Segments), Magnitude, Generated, Generated_Resources, Kind, Result);
               if Result /= Success then
                  return;
               end if;
               case Kind is
                  when Appearances.Drawn =>
                     null;
                  when Appearances.Nothing =>
                     return;   --  transparent colours or no width: nothing to draw
                  when Appearances.Unavailable =>
                     Missing_Appearance;   --  what Appearances does not draw
                     return;
                  when Appearances.Malformed =>
                     Op.Note (Diag.Object_Malformed, Diag.Warning, Arguments => [1 => Long_Long_Integer (Position)]);
                     return;
                  when Appearances.Too_Large =>
                     Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
                     return;
               end case;
            end;
         end if;
         declare
            Saved_Length   : constant Natural := Natural (Target.Commands.Length);
            Saved_Clusters : constant Ada.Containers.Count_Type := Target.Clusters.Length;
            Saved_Spans    : constant Ada.Containers.Count_Type := Target.Spans.Length;
            Saved_Messages : constant Diagnostics.Diagnostic_List := Op.Messages.all;
            --  NoZoom is applied when rendering, about Anchor; NoRotate here.
            Fixed_Size     : constant Boolean := Has_Flag (Flags, Flag_No_Zoom);
            Corner         : constant Geometry.Point := Upper_Left (Dict);
            Anchor         : constant Geometry.Point := Geometry.Apply (To_Canonical, Corner);
            Placement      : constant Geometry.Matrix :=
              (if Rotated and then Has_Flag (Flags, Flag_No_Rotate) then Unrotated (Corner) else To_Canonical);

            --  Runs the synthesized appearance, which is in default user space.
            procedure Paint_Generated is
               Item    : DC.Command;
               Builder : Byte_Buffers.Builder;
               Buffer  : Byte_Buffers.Owned;
               Bytes   : Sources.Source;
               Text    : constant String := Ada.Strings.Unbounded.To_String (Generated);
            begin
               Builder.Start (Op.all'Unchecked_Access, Op.Profile.Total_Decoded_Bytes);
               Builder.Append ([for Ch of Text => Byte (Character'Pos (Ch))], Result);
               if Result /= Success then
                  Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
                  return;
               end if;
               Builder.Finish (Buffer, Result);
               if Result /= Success then
                  return;
               end if;
               Byte_Buffers.Give_To_Source (Buffer, Bytes);
               C.GS := (others => <>);
               C.GS.CTM := Placement;
               C.Resources := Objects.Null_Value;
               C.Default_Space := Placement;
               Item := Base_Command (DC.Begin_Annotation);
               Item.Annotation := Position;
               Item.Fixed_Size := Fixed_Size;
               Item.Anchor := Anchor;
               Emit (Item);
               if Result = Success then
                  Run (Bytes, Generated_Resources,
                       (if Objects.Kind (Value) = Objects.Reference_Object
                        then Natural (Objects.Reference_Value (Value).Number) else 0));
               end if;
               if Result = Success then
                  Item := Base_Command (DC.End_Annotation);
                  Item.Annotation := Position;
                  Emit (Item);
               end if;
            end Paint_Generated;

            --  Maps the appearance's transformed bounding box onto /Rect.
            procedure Paint is
               Rect, Box : DD.Box_Values;
               Matrix    : Geometry.Matrix;
               Form_Dict : constant Objects.Object := Objects.Stream_Dictionary (Stream);
               Corners   : array (1 .. 4) of Geometry.Point;
               Low, High : Geometry.Point;
            begin
               if not Box_Entry (Dict, "Rect", Rect) or else not Box_Entry (Form_Dict, "BBox", Box)
                 or else not Matrix_Entry (Form_Dict, "Matrix", Matrix)
               then
                  return;
               end if;
               Corners := [Geometry.Apply (Matrix, (Box (1), Box (2))), Geometry.Apply (Matrix, (Box (3), Box (2))),
                           Geometry.Apply (Matrix, (Box (3), Box (4))), Geometry.Apply (Matrix, (Box (1), Box (4)))];
               Low := Corners (1);
               High := Corners (1);
               for P of Corners loop
                  Low := (Long_Float'Min (Low.X, P.X), Long_Float'Min (Low.Y, P.Y));
                  High := (Long_Float'Max (High.X, P.X), Long_Float'Max (High.Y, P.Y));
               end loop;
               declare
                  R  : constant Geometry.Rectangle := Geometry.Normalize (Rect (1), Rect (2), Rect (3), Rect (4));
                  BW : constant Long_Float := High.X - Low.X;
                  BH : constant Long_Float := High.Y - Low.Y;
               begin
                  if BW <= 0.0 or else BH <= 0.0 or else R.Upper_Right.X <= R.Lower_Left.X
                    or else R.Upper_Right.Y <= R.Lower_Left.Y
                  then
                     return;   --  empty appearance or rectangle: nothing to draw
                  end if;
                  declare
                     SX : constant Long_Float := (R.Upper_Right.X - R.Lower_Left.X) / BW;
                     SY : constant Long_Float := (R.Upper_Right.Y - R.Lower_Left.Y) / BH;
                     A  : constant Geometry.Matrix :=
                       (A => SX, B => 0.0, C => 0.0, D => SY,
                        E => R.Lower_Left.X - SX * Low.X, F => R.Lower_Left.Y - SY * Low.Y);
                     Item : DC.Command;
                  begin
                     C.GS := (others => <>);
                     C.GS.CTM := Geometry.Multiply (A, Placement);
                     if not Bounded (C.GS.CTM) then
                        Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
                        return;
                     end if;
                     C.Resources := Objects.Null_Value;
                     C.Default_Space := Placement;
                     Item := Base_Command (DC.Begin_Annotation);
                     Item.Annotation := Position;
                     Item.Fixed_Size := Fixed_Size;
                     Item.Anchor := Anchor;
                     Emit (Item);
                     if Result = Success then
                        Draw_Stream (Raw, Stream, Appearance => True);
                     end if;
                     if Result = Success then
                        Item.Kind := DC.End_Annotation;
                        Emit (Item);
                     end if;
                  end;
               end;
            end Paint;
            Item_Mark : Natural := 0;
         begin
            --  An annotation that is a content item: its element's language.
            if not Parent_Tree.Is_Empty then
               declare
                  Key : Objects.Object;
               begin
                  Walk.Direct (Objects.Get (Dict, "StructParent"), Key, Result);
                  if Result = Success then
                     Push_Item_Language (Key, Item_Mark);
                  end if;
               end;
            end if;
            if Result = Success then
               if Synthetic then
                  Paint_Generated;
               else
                  Paint;
               end if;
            end if;
            Pop_Item_Language (Item_Mark);
            if Result in Unsupported_Feature | Invalid_Document and then C.Mode = Best_Effort then
               --  Only this annotation is affected: drop its commands and report it.
               Target.Commands.Set_Length (Ada.Containers.Count_Type (Saved_Length));
               if Target.Clusters.Length /= Saved_Clusters then
                  Target.Text_Complete := False;   --  the text it showed is gone
               end if;
               Target.Clusters.Set_Length (Saved_Clusters);
               Target.Spans.Set_Length (Saved_Spans);
               declare
                  --  The failure becomes a warning that keeps where it happened inside the appearance
                  --  (object, operator, offset) and adds the annotation's position in /Annots (argument 1).
                  Failure : Diagnostics.Diagnostic := Op.Messages.Primary_Failure;
               begin
                  Op.Messages.all := Saved_Messages;
                  Failure.Level := Diag.Warning;
                  Failure.Argument_Count := 1;
                  Failure.Arguments := [Long_Long_Integer (Position), 0, 0, 0];
                  Op.Messages.Add (Failure);
               end;
               Op.Messages.Flag (Diag.Unsupported_Visible_Content);
               C.Complete := False;
               C.Stack.Clear;
               C.Operands.Clear;
               C.Context := Page_Level;
               C.Path.Clear;
               C.Has_Current := False;
               C.Pending := No_Clip;
               C.Base := 0;
               C.Marked := 0;
               C.Marks.Clear;
               C.Hidden_At := 0;
               C.Compat := 0;
               C.Form := 0;
               C.Active_Forms.Clear;
               C.Sub.Clear;
               C.Uncoloured := 0;
               C.Uncoloured_Glyph := 0;
               C.In_Glyph := 0;
               C.Expect_Setter := False;
               Result := Success;
            end if;
         end;
      end Annotation;

      procedure Compile_Annotations is
         Annots : Objects.Object;
      begin
         Walk.Direct (Objects.Get (Page_Dictionary, "Annots"), Annots, Result);
         if Result /= Success or else Objects.Is_Null (Annots) then
            return;
         end if;
         if Objects.Kind (Annots) /= Objects.Array_Object then
            Op.Note (Diag.Object_Malformed, Diag.Warning);
            return;
         end if;
         for K in 1 .. Objects.Length (Annots) loop
            Annotation (K, Objects.Element (Annots, K));
            exit when Result /= Success;
         end loop;
      end Compile_Annotations;

      --  The catalog's /Lang, when a CJK substitute is set: the language in
      --  effect outside marked content with its own (SPECIFICATION D31). A
      --  value that is no text string, or names no CJK language, is none.
      procedure Read_Language is
         Lang  : Objects.Object;
         Valid : Boolean;
      begin
         Catalog_Language := Font_Substitutes.No_Language;
         if not Font_Substitutes.Has_CJK (Substitutes) or else Objects.Kind (Catalog) /= Objects.Dictionary_Object
           or else not Objects.Has_Key (Catalog, "Lang")
         then
            return;
         end if;
         Walk.Direct (Objects.Get (Catalog, "Lang"), Lang, Result);
         if Result /= Success or else Objects.Kind (Lang) /= Objects.String_Object then
            return;
         end if;
         Font_Substitutes.Decode_Language (Objects.Bytes (Lang), Valid, Catalog_Language);
      end Read_Language;

      --  The structure tree's /ParentTree and the page's /StructParents
      --  array, when a CJK substitute is set (D31). A tree that cannot be
      --  read is ignored with a warning: it only refines the language.
      procedure Read_Structure is
         Root   : Objects.Object;
         Tree   : Objects.Object;
         Budget : Name_Trees.Entry_Budget;
         Key    : Objects.Object;
         Before : constant Diag.Diagnostic_List := Op.Messages.all;
      begin
         Parent_Tree.Clear;
         Struct_Parents := Objects.Null_Value;
         Result := Success;
         if not Font_Substitutes.Has_CJK (Substitutes) or else Objects.Kind (Catalog) /= Objects.Dictionary_Object
         then
            return;
         end if;
         Walk.Direct (Objects.Get (Catalog, "StructTreeRoot"), Root, Result);
         if Result = Success and then Objects.Kind (Root) = Objects.Dictionary_Object then
            Walk.Direct (Objects.Get (Root, "ParentTree"), Tree, Result);
            if Result = Success and then not Objects.Is_Null (Tree) then
               Name_Trees.Read_Numbers (Walk, Tree, Budget, Parent_Tree, Result);
            end if;
         end if;
         if Result = Success then
            Walk.Direct (Objects.Get (Page_Dictionary, "StructParents"), Key, Result);
         end if;
         if Result = Success then
            Struct_Parents := Structure_Array (Key);
         end if;
         if Result = Invalid_Document then
            Op.Messages.all := Before;
            Op.Note (Diag.Object_Malformed, Diag.Warning);
            Parent_Tree.Clear;
            Struct_Parents := Objects.Null_Value;
            Result := Success;
         end if;
      end Read_Structure;

      Data   : Byte_Buffers.Owned;
      Source : Sources.Source;
      Page_Resources : Objects.Object;
   begin
      Complete := False;
      C.Mode := Mode;
      Optional_Content.Load (Walk, Catalog, Intent, C.Visibility, Result);
      if Result /= Success then
         return;
      end if;
      Read_Language;
      if Result = Success then
         Read_Structure;
      end if;
      if Result /= Success then
         return;
      end if;
      if Output_Intent /= null then
         Output_Intents.Obtain_Page (Output_Intent, Walk, Page_Dictionary, Catalog, OI, Result);
         if Result /= Success then
            return;
         end if;
         if OI.Found then
            declare
               Before : constant Byte_Count := Functions.Footprint (Target.Functions);
               Id     : Functions.Profile_Id;
            begin
               Functions.Add_Profile (Target.Functions, OI.Profile, OI.Reference, Id);
               Functions.Set_Device_CMYK (Target.Functions, Id);
               Reserve (Functions.Footprint (Target.Functions) - Before);
               if Result /= Success then
                  return;
               end if;
            end;
         end if;
      end if;
      C.GS.CTM := To_Canonical;
      C.Default_Space := To_Canonical;
      Walk.Direct (Resources, Page_Resources, Result);
      if Result /= Success then
         return;
      end if;
      Page_Content (Data);
      if Result /= Success then
         return;
      end if;
      Byte_Buffers.Give_To_Source (Data, Source);
      Run (Source, Page_Resources, 0);
      if Result = Success and then Annotations then
         Compile_Annotations;
      end if;
      if Result = Success then
         Complete := C.Complete;
      end if;
   end Compile_Page;

end Pdflib.Internal.Content;
