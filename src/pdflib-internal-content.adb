with Interfaces;
with Ada.Containers.Ordered_Maps;
with Ada.Containers.Ordered_Sets;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Colour_Spaces;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Images;
with Pdflib.Internal.Lexer;
with Pdflib.Internal.Parser;
with Pdflib.Internal.Sources;

package body Pdflib.Internal.Content is

   use type Objects.Object_Kind;
   use type Interfaces.Unsigned_8;
   use type Lexer.Token_Kind;
   use type Display_Commands.Colour_Space_Kind;
   use type Ada.Containers.Count_Type;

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
      Text          : Text_State;
      Clips         : Natural := 0;   --  Push_Clip commands since this level began
   end record;

   package State_Vectors is new Ada.Containers.Vectors (Positive, Graphics_State);
   package Object_Vectors is new Ada.Containers.Vectors (Positive, Objects.Object, Objects."=");
   package Segment_Vectors renames DD.Segment_Vectors;
   package Number_Sets is new Ada.Containers.Ordered_Sets (Objects.Object_Number, Objects."<", Objects."=");
   package Image_Maps is new Ada.Containers.Ordered_Maps (Objects.Object_Number, Positive, Objects."<");

   type Context_Kind is (Page_Level, Path_Object, Text_Object);
   type Clip_Kind is (No_Clip, Clip_Nonzero, Clip_Even_Odd);

   type Compiler is limited record
      Mode         : Build_Mode := Strict;
      Complete     : Boolean := True;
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
      Compat       : Natural := 0;
      Form         : Natural := 0;
      Active_Forms : Number_Sets.Set;
      Image_Index  : Image_Maps.Map;   --  Image XObjects decoded in this build
      Operations   : Natural := 0;
      Segments     : Natural := 0;
      Resources    : Objects.Object;
      Offset       : Byte_Count := 0;
   end record;

   procedure Compile_Page
     (Walk            : in out Resolver.Traversal;
      Page_Dictionary : Objects.Object;
      Resources       : Objects.Object;
      To_Canonical    : Geometry.Matrix;
      Mode            : Build_Mode;
      Target          : in out Display_Data.Snapshot;
      Complete        : out Boolean;
      Result          : out Status)
   is
      Op : constant not null access Budgets.Operation := Walk.Op;
      C  : Compiler;

      ------------------------------------------------------------------
      --  Failures and accounting

      procedure Fail (Id : Diag.Code; Value : Status := Invalid_Document) is
      begin
         Op.Fail (Id, Value, Result, Long_Long_Integer (C.Offset));
      end Fail;

      --  An operator of a later phase. Strict: fail. Best_Effort: warn,
      --  mark incomplete and let the caller continue (Result = Success).
      procedure Later_Phase is
      begin
         if C.Mode = Strict then
            Fail (Diag.Feature_Unsupported, Unsupported_Feature);
         else
            Op.Messages.Add (Diag.Feature_Unsupported, Diag.Warning, Long_Long_Integer (C.Offset));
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
         Reserve (DD.Command_Bytes);
         if Result = Success then
            Target.Commands.Append (Item);
         end if;
      end Emit;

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

      procedure Finish_Path (Paint : Paint_Kind; Rule : DC.Fill_Rule; Close : Boolean) is
         Stored : DC.Item_Range;
         Item   : DC.Command;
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

      procedure Set_Colour_Space (Stroking : Boolean) is
         Space : CS.Space;
      begin
         if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.Name_Object then
            Bad_Operands;
            return;
         end if;
         CS.Resolve (Walk, Arg (1), C.Resources, False, Space, Result);
         if Result /= Success then
            return;
         end if;
         if Space.ICC then
            Op.Messages.Flag (Diag.ICC_Profile_Not_Applied);
            Op.Messages.Flag (Diag.Approximate_Colour);
         end if;
         if Stroking then
            C.GS.Stroke_Space := Space;
            C.GS.Stroke_Colour := CS.Initial_Colour (Space);
         else
            C.GS.Fill_Space := Space;
            C.GS.Fill_Colour := CS.Initial_Colour (Space);
         end if;
         Result := Success;
      end Set_Colour_Space;

      --  SC, sc, SCN, scn: components of the current colour space.
      procedure Set_Space_Colour (Stroking : Boolean) is
         Space : constant CS.Space := (if Stroking then C.GS.Stroke_Space else C.GS.Fill_Space);
         N     : constant Positive := CS.Components (Space);
         Value : DC.Colour;
      begin
         if not Numbers (N) then
            Bad_Operands;
            return;
         end if;
         if Space.Indexed then
            Value := CS.Lookup_Colour
              (Space, Natural (Long_Float'Max (0.0, Long_Float'Min (255.0, Long_Float'Rounding (Num (1))))));
         else
            Value := (Space => Space.Device, Components => [others => 0.0], Count => N);
            for K in 1 .. N loop
               Value.Components (K) := Clamp (Num (K));
            end loop;
         end if;
         if Stroking then
            C.GS.Stroke_Colour := Value;
         else
            C.GS.Fill_Colour := Value;
         end if;
         Result := Success;
      end Set_Space_Colour;

      --  G, g, RG, rg, K, k: select the device space and set the colour.
      procedure Set_Device_Colour (Kind : DC.Colour_Space_Kind; Stroking : Boolean) is
         Space : constant CS.Space := (Device => Kind, others => <>);
         N     : constant Positive := CS.Components (Space);
         Value : DC.Colour := (Space => Kind, Components => [others => 0.0], Count => N);
      begin
         if not Numbers (N) then
            Bad_Operands;
            return;
         end if;
         for K in 1 .. N loop
            Value.Components (K) := Clamp (Num (K));
         end loop;
         if Stroking then
            C.GS.Stroke_Space := Space;
            C.GS.Stroke_Colour := Value;
         else
            C.GS.Fill_Space := Space;
            C.GS.Fill_Colour := Value;
         end if;
         Result := Success;
      end Set_Device_Colour;

      --  Stores a decoded image in the snapshot and returns its identifier.
      procedure Store_Image (Image : in out Images.Image_Access; Id : out Natural) is
      begin
         Id := 0;
         Reserve (Images.Footprint (Image.all));
         if Result /= Success then
            Images.Free (Image);
            return;
         end if;
         if Image.Approximate then
            Op.Messages.Flag (Diag.Approximate_Colour);
         end if;
         if Image.ICC then
            Op.Messages.Flag (Diag.ICC_Profile_Not_Applied);
            Op.Messages.Flag (Diag.Approximate_Colour);
         end if;
         Target.Images.Append (Image);
         Image := null;
         Id := Natural (Target.Images.Length);
      end Store_Image;

      procedure Paint_Image (Id : Positive) is
         Item : DC.Command := Base_Command (DC.Draw_Image);
      begin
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
            Op.Messages.Add (Cause, Diag.Warning, Long_Long_Integer (C.Offset));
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
               elsif Key = "RI" or else Key = "FL" or else Key = "SA" or else Key = "OP" or else Key = "op"
                 or else Key = "OPM" or else Key = "HT" or else Key = "BG" or else Key = "BG2" or else Key = "UCR"
                 or else Key = "UCR2" or else Key = "SM" or else Key = "AIS" or else Key = "TK"
               then
                  --  No effect on the opaque, continuous-tone RGB model used
                  --  so far (AIS/TK only matter inside groups, phase 11).
                  if (Key = "AIS" or else Key = "TK") and then Objects.Kind (Value) = Objects.Boolean_Object
                    and then Objects.Boolean_Value (Value) and then Key = "AIS"
                  then
                     Later_Phase;
                     if Result /= Success then
                        return;
                     end if;
                  end if;
               elsif Key = "BM" then
                  if not (Objects.Is_Name (Value, "Normal") or else Objects.Is_Name (Value, "Compatible")) then
                     Later_Phase;
                     if Result /= Success then
                        return;
                     end if;
                  end if;
               elsif Key = "SMask" then
                  if not Objects.Is_Name (Value, "None") then
                     Later_Phase;
                     if Result /= Success then
                        return;
                     end if;
                  end if;
               elsif Key = "TR" or else Key = "TR2" then
                  --  Transfer functions are never evaluated before phase 11
                  --  (and Type 4 functions never).
                  if not (Objects.Is_Name (Value, "Identity") or else Objects.Is_Name (Value, "Default")) then
                     Fail (Diag.Function_Invalid, Unsupported_Feature);
                     return;
                  end if;
               elsif Key = "Font" then
                  Later_Phase;
                  if Result /= Success then
                     return;
                  end if;
               else
                  Op.Messages.Add (Diag.Resource_Invalid, Diag.Warning, Long_Long_Integer (C.Offset));
               end if;
            end;
         end loop;
         Result := Success;
      end Apply_Graphics_State;

      ------------------------------------------------------------------
      --  Text

      procedure Show (Bytes : Byte_Array; Adjustment : Long_Float) is
         Item : DC.Command;
      begin
         if C.GS.Text.Render_Mode >= 4 then
            --  Clipping text modes: the clip after ET depends on glyph
            --  outlines, so the graphics state would become unknown.
            Fail (Diag.Feature_Unsupported, Unsupported_Feature);
            return;
         end if;
         Later_Phase;   --  glyph placement arrives with fonts (phase 8)
         if Result /= Success then
            return;
         end if;
         Reserve (Byte_Count (Bytes'Length));
         if Result /= Success then
            return;
         end if;
         Item := Base_Command (DC.Text_Run);
         Item.Text :=
           (Font              => C.GS.Text.Font,
            Size              => C.GS.Text.Size,
            Text_Matrix       => C.Text_Matrix,
            Matrix_Known      => C.Matrix_Known,
            Adjustment        => Adjustment,
            Character_Spacing => C.GS.Text.Character_Spacing,
            Word_Spacing      => C.GS.Text.Word_Spacing,
            Horizontal_Scale  => C.GS.Text.Horizontal_Scale,
            Leading           => C.GS.Text.Leading,
            Rise              => C.GS.Text.Rise,
            Render_Mode       => C.GS.Text.Render_Mode,
            Bytes             => (First => Natural (Target.Bytes.Length) + 1, Count => Bytes'Length));
         for B of Bytes loop
            Target.Bytes.Append (B);
         end loop;
         Emit (Item);
         C.Matrix_Known := False;   --  advances depend on glyph widths
      end Show;

      procedure Next_Line (Tx, Ty : Long_Float) is
      begin
         C.Line_Matrix := Geometry.Multiply ((1.0, 0.0, 0.0, 1.0, Tx, Ty), C.Line_Matrix);
         C.Text_Matrix := C.Line_Matrix;
         C.Matrix_Known := True;
      end Next_Line;

      ------------------------------------------------------------------
      --  Streams and forms

      procedure Run (Source : in out Sources.Source; Content_Resources : Objects.Object; Form_Number : Natural);

      procedure Draw_XObject is
         Raw    : Objects.Object;
         Stream : Objects.Object;
         Dict   : Objects.Object;
      begin
         if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.Name_Object then
            Bad_Operands;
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
         Dict := Objects.Stream_Dictionary (Stream);
         if Objects.Is_Name (Objects.Get (Dict, "Subtype"), "Image") then
            declare
               Number : constant Objects.Object_Number := Objects.Reference_Value (Raw).Number;
               Image  : Images.Image_Access;
               Id     : Natural;
            begin
               if C.Image_Index.Contains (Number) then
                  Paint_Image (C.Image_Index (Number));   --  decoded once per build
                  return;
               end if;
               declare
                  Before : constant Diagnostics.Diagnostic_List := Op.Messages.all;
               begin
                  Images.Load_Stream (Walk, Stream, C.Resources, Image, Result);
                  if Result /= Success then
                     Image_Failed (Before);
                     return;
                  end if;
               end;
               Store_Image (Image, Id);
               if Result /= Success then
                  return;
               end if;
               C.Image_Index.Insert (Number, Id);
               Paint_Image (Id);
            end;
            return;
         elsif Objects.Is_Name (Objects.Get (Dict, "Subtype"), "PS") then
            --  PostScript XObjects are never executed (§5).
            Op.Messages.Add (Diag.Active_Content_Present, Diag.Warning, Long_Long_Integer (C.Offset));
            Op.Messages.Flag (Diag.Active_Content_Ignored);
            Result := Success;
            return;
         elsif not Objects.Is_Name (Objects.Get (Dict, "Subtype"), "Form") then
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
         begin
            if C.Active_Forms.Contains (Number) then
               Fail (Diag.Object_Cycle);
               return;
            end if;
            if Natural (C.Active_Forms.Length) >= Natural (Op.Profile.Nested_Forms) then
               Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
               return;
            end if;
            if Objects.Has_Key (Dict, "Group") or else Objects.Has_Key (Dict, "OC") then
               Later_Phase;   --  transparency groups (11), optional content (12)
               if Result /= Success then
                  return;
               end if;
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
            Run (Local, Inner, Natural (Number));
            C.Active_Forms.Delete (Number);
            if Result /= Success then
               return;
            end if;
            Pop_State;
            if Result /= Success then
               return;
            end if;
            declare
               Item : DC.Command := Base_Command (DC.End_Form);
            begin
               Item.Form := Natural (Number);
               Emit (Item);
            end;
            C.Context := Saved_Context;
         end;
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
               if C.Context /= Path_Object then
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
            when Op_ET =>
               if Count /= 0 then
                  Bad_Operands;
                  return;
               end if;
               C.Context := Page_Level;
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
                  Set_Space_Colour (Stroking);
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
               Later_Phase;   --  shadings: phase 11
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
               if Objects.Kind (Arg (2)) = Objects.Name_Object then
                  declare
                     Properties, Raw : Objects.Object;
                  begin
                     Resource ("Properties", Arg (2), Properties, Raw);
                     if Result /= Success then
                        return;
                     end if;
                  end;
               end if;
               if Objects.Is_Name (Arg (1), "OC") then
                  Later_Phase;   --  optional content visibility: phase 12
                  if Result /= Success then
                     return;
                  end if;
               end if;
               if Code = Op_BDC then
                  if C.Marked >= Natural (Op.Profile.Marked_Content_Depth) then
                     Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
                     return;
                  end if;
                  C.Marked := C.Marked + 1;
               end if;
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
               C.Marked := C.Marked - 1;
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
               --  Type 3 glyph operators: not valid in page or form content.
               Bad_Context;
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
            Id : Natural;
         begin
            Store_Image (Image, Id);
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
               Images.Load (Walk, Dict, Data, C.Resources, True, Image, Result);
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
                     Images.Load (Walk, Dict, Data, C.Resources, True, Image, Result);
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

      procedure Run (Source : in out Sources.Source; Content_Resources : Objects.Object; Form_Number : Natural) is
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
                  if not Found then
                     if C.Compat = 0 then
                        Fail (Diag.Operator_Unknown, Unsupported_Feature);
                        return;
                     end if;
                     --  Inside BX/EX: discard the operator and its operands.
                     Op.Messages.Add (Diag.Operator_Unknown, Diag.Information, Long_Long_Integer (C.Offset));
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
                     Fail (Diag.Operator_Operands_Invalid);   --  no indirect references in content
                     return;
                  end if;
                  C.Operands.Append (Item);
               end;
            end if;
         end loop;
         --  End of this content: everything opened in it must be closed.
         if not C.Operands.Is_Empty or else C.Context /= Page_Level
           or else Natural (C.Stack.Length) /= Saved_Depth or else C.Marked /= Saved_Marked
           or else C.Compat /= Saved_Compat
         then
            C.Offset := Source.Length;
            Fail (Diag.Graphics_State_Unbalanced);
            return;
         end if;
         C.Resources := Saved_Res;
         C.Form := Saved_Form;
         C.Base := Saved_Base;
         Result := Success;
      end Run;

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
               Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Item, Decoded, Result);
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

      Data   : Byte_Buffers.Owned;
      Source : Sources.Source;
      Page_Resources : Objects.Object;
   begin
      Complete := False;
      C.Mode := Mode;
      C.GS.CTM := To_Canonical;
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
      if Result = Success then
         Complete := C.Complete;
      end if;
   end Compile_Page;

end Pdflib.Internal.Content;
