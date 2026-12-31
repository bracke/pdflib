separate (Pdflib.Internal.Content)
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
   Output_Intent   : access Output_Intents.Cache := null;
   Keep_Tints      : Boolean := False;
   Log             : Redaction_Log.Log_Access := null;
   Pictures        : Boolean := True;
   Layers          : Pdflib.Optional_Content.Layer_Choices := Pdflib.Optional_Content.No_Layer_Choices)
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

   --  Sets the Ink of a painting command from the graphics state (SPECIFICATION D33).
   procedure Assign_Ink (Item : in out DC.Command) is separate;

   --  The visibility of content with the optional-content entry Item
   --  (SPECIFICATION D34); the table's new nodes are reserved.
   procedure Decide_Visibility (Item : Objects.Object; Outcome : out Optional_Content.Decision) is
      Nodes    : constant Natural := Natural (Target.Layers.Nodes.Length);
      Children : constant Natural := Natural (Target.Layers.Children.Length);
   begin
      Optional_Content.Decide (Walk, C.Visibility, Target.Layers, Item, Outcome, Result);
      if Result = Success then
         Reserve (Optional_Content_States.Node_Bytes * Byte_Count (Natural (Target.Layers.Nodes.Length) - Nodes)
                  + Optional_Content_States.Index_Bytes
                    * Byte_Count (Natural (Target.Layers.Children.Length) - Children));
      end if;
   end Decide_Visibility;

   --  Content from here on is shown under Inner as well as the current condition.
   procedure Enter_Condition (Inner : Positive) is
      Combined : Positive;
   begin
      Optional_Content.Conjoin (Target.Layers, C.Condition, Inner, Combined);
      if Combined /= Inner then
         Reserve (Optional_Content_States.Node_Bytes + 2 * Optional_Content_States.Index_Bytes);
      end if;
      C.Condition := Combined;
   end Enter_Condition;

   --  Records in Target whether Item composites with transparency: a constant
   --  alpha below 1, a blend mode, a soft mask, a knockout group, or an image
   --  with an alpha (SPECIFICATION D37: where a CMYK page group matters).
   procedure Note_Transparency (Item : DC.Command) is separate;

   procedure Emit (Item : DC.Command) is
      Inked : DC.Command := Item;
   begin
      if Item.Kind in DC.Fill_Path | DC.Stroke_Path | DC.Fill_And_Stroke_Path | DC.Draw_Image | DC.Paint_Shading
        | DC.Text_Run
      then
         if C.Hidden_At > 0 then
            Result := Success;   --  hidden optional content paints nothing
            return;
         end if;
         Inked.Visibility := C.Condition;
      end if;
      Assign_Ink (Inked);
      if Result /= Success then
         return;
      end if;
      Note_Transparency (Inked);
      Reserve (DD.Command_Bytes);
      if Result = Success then
         if C.Sub.Is_Empty then
            Target.Commands.Append (Inked);
         else
            C.Sub.Reference (C.Sub.Last_Index).Append (Inked);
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
       Transfer      => C.GS.Transfer,
       Black_Generation => C.GS.Black_Generation,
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
   is separate;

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

   procedure Enter_Pattern_State (Fills, Strokes : Boolean; Saved : out Graphics_State);
   procedure Leave_Pattern_State (Saved : Graphics_State);

   procedure Finish_Path (Requested : Paint_Kind; Rule : DC.Fill_Rule; Close : Boolean) is separate;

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

   procedure Set_Colour_Space (Stroking : Boolean) is separate;

   --  SC, sc, SCN, scn: components of the current colour space (and a
   --  pattern name for SCN/scn in a Pattern space).
   procedure Set_Space_Colour (Stroking : Boolean; Named : Boolean) is separate;

   --  G, g, RG, rg, K, k: select the device space (or its Default
   --  override) and set the colour.
   procedure Set_Device_Colour (Kind : DC.Colour_Space_Kind; Stroking : Boolean) is separate;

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
                          Output_Intent => (if OI.Found then OI.Profile'Access else null),
                          Keep_Tints => Keep_Tints);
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

   procedure Paint_Image (Id : Positive) is separate;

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
   procedure Set_Dash (Lengths : Objects.Object; Phase : Objects.Object) is separate;

   --  BM: a name or an array whose first supported name is used.
   procedure Set_Blend_Mode (Value : Objects.Object) is separate;

   --  TR and TR2: Raw (the entry's value, possibly a reference) becomes the
   --  current transfer function set.
   procedure Set_Transfer (Raw : Objects.Object) is separate;

   --  Reads the page's transparency group: a DeviceCMYK blending space sets
   --  Target.CMYK_Group (SPECIFICATION D37); Page_Resources resolve its /CS.
   procedure Read_Page_Group (Page_Resources : Objects.Object) is separate;

   --  Makes the page's output intent profile, if any, the list's DeviceCMYK
   --  profile (SPECIFICATION D30).
   procedure Use_Output_Intent is separate;

   --  Sets the black-generation (Removal False: BG, BG2) or undercolour-removal
   --  (UCR, UCR2) function of the graphics state to Raw (SPECIFICATION D37).
   procedure Set_Black_Generation (Removal : Boolean; Raw : Objects.Object) is separate;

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

   --  Which entries of an ExtGState dictionary apply: all of them (gs), or those
   --  that affect how a shading pattern paints a fill or a stroke.
   type State_Entries is (All_Entries, Fill_Paint, Stroke_Paint);

   --  Applies the entries of the graphics state parameter dictionary Dict.
   procedure Apply_State_Dictionary (Dict : Objects.Object; Entries : State_Entries := All_Entries) is separate;

   procedure Apply_Graphics_State is separate;

   --  Puts the ExtGState of the current shading patterns into effect for one
   --  painting operation (ISO 32000-2 8.7.4.2 Table 76): the fill pattern's when
   --  Fills, then the stroke pattern's when Strokes. Saved holds the graphics
   --  state to restore with Leave_Pattern_State.
   procedure Enter_Pattern_State (Fills, Strokes : Boolean; Saved : out Graphics_State) is separate;

   --  Restores the graphics state saved by Enter_Pattern_State, keeping what
   --  painting itself changed: the clip count.
   procedure Leave_Pattern_State (Saved : Graphics_State) is separate;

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
   --  How the font of Dictionary looks (DD.Font_Style, SPECIFICATION D68):
   --  from its /BaseFont (a Type0 font's descendant's) and its descriptor's
   --  /Flags, /FontWeight and /ItalicAngle, and from words of the name. A
   --  reference that cannot be resolved leaves that part out.
   --  @param Dictionary A font dictionary.
   --  @return Its style.
   function Style_Of (Dictionary : Objects.Object) return DD.Font_Style is separate;

   procedure Load_Entry (K : Positive; Index : out Natural) is separate;

   --  The loaded font of the current text state, loading it on first use.
   --  Index is 0 when there is none usable (Best_Effort, reported). A
   --  font that another language would choose differently (a CJK
   --  substitute, Fonts.Language_Key) is loaded once per such language
   --  in effect where it is shown: a variant entry of the same dictionary.
   procedure Current_Font (Index : out Natural) is separate;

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
   function Structure_Entry (Key : Objects.Object) return Objects.Object is separate;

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
   is separate;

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
   procedure Open_Mark (Properties : Objects.Object) is separate;

   --  Runs Type3 glyph procedure Code of F with Glyph_Space (glyph space to
   --  user space) and records its d1 box as the ink of the last cluster.
   procedure Run_Glyph (F : Fonts.Font; Code : Natural; Glyph_Space : Geometry.Matrix);

   --  Shows a string (ISO 32000-2 §9.4.3, §9.4.4): each glyph's outline
   --  through the text rendering matrix, painted by the rendering mode;
   --  clipping modes add the outlines to the text clip applied at ET.
   procedure Show (Bytes : Byte_Array; Adjustment : Long_Float) is separate;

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
   procedure Run_Glyph (F : Fonts.Font; Code : Natural; Glyph_Space : Geometry.Matrix) is separate;

   --  Reads an optional 6-number /Matrix of Dict (bounded); False after reporting.
   function Matrix_Entry (Dict : Objects.Object; Key : String; Value : out Geometry.Matrix) return Boolean is separate;

   --  Reads a required 4-number rectangle; False after reporting.
   function Box_Entry (Dict : Objects.Object; Key : String; Value : out DD.Box_Values) return Boolean is separate;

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
   is separate;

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

   procedure Use_Pattern (Name : Objects.Object; Stroking : Boolean; Values : CS.Value_Array) is separate;

   procedure Set_Soft_Mask (Value : Objects.Object) is separate;

   procedure Paint_Shading is separate;

   --  With a log, records that the current operator draws something hidden, which could lie anywhere.
   procedure Log_Hidden is
   begin
      if C.Log /= null and then C.Sub.Is_Empty and then C.In_Glyph = 0 then
         C.Log.Hits.Append
           (Redaction_Log.Hit'(Kind     => Redaction_Log.Hidden_Object,
             Stream   => C.Form,
             Op_First => C.Op_First,
             Op_Last  => C.Op_Last,
             Name     => C.Do_Name,
             Box      => ((Long_Float'First / 2.0, Long_Float'First / 2.0),
                          (Long_Float'Last / 2.0, Long_Float'Last / 2.0)),
             others   => <>));
      end if;
   end Log_Hidden;

   --  Paints XObject Stream (reference Raw) in the current state. An
   --  annotation appearance (Appearance) is a form whatever its Subtype.
   procedure Draw_Stream (Raw : Objects.Object; Stream : Objects.Object; Appearance : Boolean := False) is separate;

   procedure Draw_XObject is
      Raw    : Objects.Object;
      Stream : Objects.Object;
   begin
      if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.Name_Object then
         Bad_Operands;
         return;
      end if;
      C.Do_Name := Ada.Strings.Unbounded.To_Unbounded_String (Objects.Name_Text (Arg (1)));
      if C.Hidden_At > 0 then
         Result := Success;   --  hidden optional content: nothing is drawn
         Log_Hidden;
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
      if C.Log /= null and then C.Sub.Is_Empty and then C.In_Glyph = 0 then
         if Objects.Is_Name (Objects.Get (Objects.Stream_Dictionary (Stream), "Subtype"), "Image") then
            C.Log.Hits.Append
              (Redaction_Log.Hit'(Kind      => Redaction_Log.Image,
                Stream    => C.Form,
                Op_First  => C.Op_First,
                Op_Last   => C.Op_Last,
                Placement => C.GS.CTM,
                Box       => Redaction_Log.Placed_Box (C.GS.CTM),
                Name      => C.Do_Name,
                Ref       => Objects.Reference_Value (Raw),
                others    => <>));
         else
            C.Log.Forms.Include (Natural (Objects.Reference_Value (Raw).Number), Objects.Reference_Value (Raw));
            C.Log.Hits.Append
              (Redaction_Log.Hit'
                 (Kind      => Redaction_Log.Form,
                  Stream    => C.Form,
                  Op_First  => C.Op_First,
                  Op_Last   => C.Op_Last,
                  Placement => C.GS.CTM,
                  Name      => C.Do_Name,
                  Ref       => Objects.Reference_Value (Raw),
                  others    => <>));
         end if;
      end if;
      Draw_Stream (Raw, Stream);
   end Draw_XObject;

   procedure Execute (Code : Operator) is separate;

   --  BI <key value pairs> ID <data> EI. The data extent is exact for
   --  unfiltered images; for filtered ones every candidate "EI" (white
   --  space, E, I, then white space, a delimiter or the end) is tried in
   --  order, at most Max_Candidates, and the first whose data decodes to
   --  exactly the image's samples is taken. An image that no candidate
   --  explains is an error: its bytes are never read as operators.
   procedure Inline_Image (Lex : in out Lexer.Lexer) is separate;

   procedure Run_Stream (Source : in out Sources.Source; Content_Resources : Objects.Object; Form_Number : Natural)
   is separate;

   --  Runs one content stream (a form, pattern or glyph procedure: Form_Stream) or the page's concatenated
   --  streams (C.Parts, set by Page_Content), with its diagnostics located in it; the caller's location
   --  and parts are restored afterwards.
   procedure Run
     (Source            : in out Sources.Source;
      Content_Resources : Objects.Object;
      Form_Number       : Natural;
      Form_Stream       : Objects.Object := Objects.Null_Value)
   is separate;

   --  Truncated content (Best_Effort, SPECIFICATION D28): keeps Data up to
   --  the end of its last complete operator, or before an inline image,
   --  whose binary data cannot be told apart from what follows it.
   procedure Cut_To_Operators (Data : in out Byte_Buffers.Owned) is separate;

   --  Decodes and concatenates the page's Contents.
   procedure Page_Content (Data : in out Byte_Buffers.Owned) is separate;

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
   procedure Annotation (Position : Positive; Value : Objects.Object) is separate;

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
   procedure Read_Structure is separate;

   Data   : Byte_Buffers.Owned;
   Source : Sources.Source;
   Page_Resources : Objects.Object;
begin
   Complete := False;
   C.Mode := Mode;
   C.Log := Log;
   Target.Built_Event :=
     (if Intent = Optional_Content.View then Optional_Content_States.View else Optional_Content_States.Print);
   Optional_Content.Load (Walk, Catalog, C.Visibility, Target.Layers, Result, Layers);
   if Result = Success then
      Reserve (Optional_Content_States.Footprint (Target.Layers));
   end if;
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
   Use_Output_Intent;
   if Result /= Success then
      return;
   end if;
   C.GS.CTM := To_Canonical;
   C.Default_Space := To_Canonical;
   Walk.Direct (Resources, Page_Resources, Result);
   if Result /= Success then
      return;
   end if;
   Read_Page_Group (Page_Resources);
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
