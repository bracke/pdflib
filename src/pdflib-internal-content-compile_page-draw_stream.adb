separate (Pdflib.Internal.Content.Compile_Page)
procedure Draw_Stream (Raw : Objects.Object; Stream : Objects.Object; Appearance : Boolean := False) is
   Dict : constant Objects.Object := Objects.Stream_Dictionary (Stream);

   --  The blending colour space of the form's group, from its /CS (SPECIFICATION D39).
   Group_Blending : DC.Blending_Space := DC.Inherited;

   type Corner_Array is array (1 .. 4) of Long_Float;

   Saved_Condition : constant Natural := C.Condition;

   --  Proceed is False when the stream's optional content hides it (Result
   --  tells whether that is a failure); content that usage application
   --  decides is drawn under its condition (SPECIFICATION D34).
   procedure Stream_Visible (Proceed : out Boolean) is
      Outcome : Optional_Content.Decision;
   begin
      Proceed := True;
      if Objects.Has_Key (Dict, "OC") then
         Decide_Visibility (Objects.Get (Dict, "OC"), Outcome);
         Proceed := Result = Success and then Outcome.Kind /= Optional_Content.Hidden;
         if Proceed and then Outcome.Kind = Optional_Content.Depends then
            Enter_Condition (Outcome.Condition);
            Proceed := Result = Success;
         end if;
      end if;
   end Stream_Visible;

   --  Whether Filter is the image's last.
   function Ends_With (Filter : String) return Boolean is
      Last_Filter : constant Objects.Object :=
        (if Objects.Kind (Objects.Get (Dict, "Filter")) = Objects.Array_Object
           and then Objects.Length (Objects.Get (Dict, "Filter")) > 0
         then Objects.Element (Objects.Get (Dict, "Filter"), Objects.Length (Objects.Get (Dict, "Filter")))
         else Objects.Get (Dict, "Filter"));
   begin
      return Objects.Is_Name (Last_Filter, Filter);
   end Ends_With;

   --  With Image_Resolution, a JPXDecode or DCTDecode image is decoded for the samples it is drawn with.
   Is_JPEG      : constant Boolean := Image_Resolution > 0.0 and then Ends_With ("DCTDecode");
   Is_Reducible : constant Boolean := Is_JPEG or else (Image_Resolution > 0.0 and then Ends_With ("JPXDecode"));

   --  The image cache key of the image XObject Ref decoded with the
   --  colour-space resources Spaces for Want_W by Want_H samples.
   function Image_Key (Ref : Objects.Reference; Spaces : Objects.Object; Want_W, Want_H : Natural)
     return Image_Cache.Key
   is
     ((Number     => Ref.Number,
       Generation => Natural (Ref.Generation),
       --  The intent selects the profile's tables, and DeviceCMYK depends on which
       --  OutputIntent profile (the page's or the document's) converts it, so both are part of the key.
       Context    => 8 * (if Objects.Kind (Spaces) = Objects.Reference_Object
                          then Natural (Objects.Reference_Value (Spaces).Number) else 0)
                     + 4 * Boolean'Pos (OI.Found) + ICC.Intent'Pos (C.GS.Intent),
       Want_Width  => Want_W,
       Want_Height => Want_H,
       Intent_Profile => (if OI.Found then OI.Reference else (0, 0)),
       Tints       => Keep_Tints));

   --  Finds the image Name in the cache or decodes it. Obtained is False
   --  when decoding failed (Result tells whether the build goes on).
   procedure Obtain_Image
     (Name      : Image_Cache.Key;
      Shareable : Boolean;
      Want_W    : Natural;
      Want_H    : Natural;
      Image     : in out Image_Cache.Handle;
      Obtained  : out Boolean)
   is
      Inserted : Boolean;
      Partial  : Boolean := False;
   begin
      Obtained := True;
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
               Obtained := False;
               return;
            end if;
         end;
         if Shareable and then Cache /= null and then not Partial then
            Image_Cache.Insert (Cache.all, Name, Image, Inserted);
         end if;
      else
         Op.Messages.Append (Image_Cache.Decode_Messages (Image));   --  same diagnostics as a decode
      end if;
   end Obtain_Image;

   --  The image's Width or Height (Key), 1 when it is none.
   function Size_Entry (Key : String) return Positive is
      Value : Objects.Object;
      Read  : Status;
   begin
      Walk.Direct (Objects.Get (Dict, Key), Value, Read);
      return (if Read = Success and then Objects.Kind (Value) = Objects.Integer_Object
                and then Objects.Integer_Value (Value) in 1 .. 2 ** 30
              then Positive (Objects.Integer_Value (Value)) else 1);
   end Size_Entry;

   --  How far a JPEG image drawn with Drawn_W by Drawn_H samples is reduced.
   function JPEG_Reduction (Drawn_W, Drawn_H : Natural) return DCT.Reduction is
     (if Is_JPEG then DCT.Largest_Reduction (Size_Entry ("Width"), Size_Entry ("Height"), Drawn_W, Drawn_H) else 1);

   --  Draws an image XObject.
   procedure Draw_Image_XObject is
      --  The decoded image depends on the image stream and on the
      --  colour-space resources it is decoded with; images whose
      --  resources have a direct /ColorSpace dictionary are not shared.
      Ref       : constant Objects.Reference := Objects.Reference_Value (Raw);
      Spaces    : constant Objects.Object :=
        (if Objects.Kind (C.Resources) = Objects.Dictionary_Object then Objects.Get (C.Resources, "ColorSpace")
         else Objects.Null_Value);
      --  An OutputIntent profile without an object number cannot be told apart in the key.
      Shareable : constant Boolean :=
        (Objects.Is_Null (Spaces) or else Objects.Kind (Spaces) = Objects.Reference_Object)
        and then not (OI.Found and then OI.Reference.Number = 0);
      --  Device pixels along an image axis of canonical length |(X, Y)|.
      function Samples_For (X, Y : Long_Float) return Natural is
        (if not Is_Reducible then 0
         else Natural (Long_Float'Ceiling
           (Long_Float'Min
              (Image_Resolution * Ada.Numerics.Long_Elementary_Functions.Sqrt (X * X + Y * Y), 2.0 ** 30))));
      Drawn_W   : constant Natural := Samples_For (C.GS.CTM.A, C.GS.CTM.B);
      Drawn_H   : constant Natural := Samples_For (C.GS.CTM.C, C.GS.CTM.D);
      --  A JPEG image has four sizes, so the sizes it is drawn at that take the same one share a decode: the
      --  samples wanted are those of that size, and none in particular (0) where it is the image's own.
      By        : constant DCT.Reduction := JPEG_Reduction (Drawn_W, Drawn_H);
      Want_W    : constant Natural :=
        (if not Is_JPEG then Drawn_W elsif By = 1 then 0 else DCT.Reduced (Size_Entry ("Width"), By));
      Want_H    : constant Natural :=
        (if not Is_JPEG then Drawn_H elsif By = 1 then 0 else DCT.Reduced (Size_Entry ("Height"), By));
      Name      : constant Image_Cache.Key := Image_Key (Ref, Spaces, Want_W, Want_H);
      Image     : Image_Cache.Handle;
      Id        : Natural;
      Obtained  : Boolean;
   begin
      if Shareable and then C.Image_Index.Contains (Name) then
         Paint_Image (C.Image_Index (Name));   --  decoded once per build
         return;
      end if;
      Obtain_Image (Name, Shareable, Want_W, Want_H, Image, Obtained);
      if not Obtained then
         return;
      end if;
      Store_Image (Image, Id);
      if Result /= Success then
         return;
      end if;
      if Shareable then
         C.Image_Index.Insert (Name, Id);
      end if;
      Paint_Image (Id);
   end Draw_Image_XObject;

   --  Reads the /I and /K entries of the transparency group G.
   procedure Read_Group_Flags (G : Objects.Object; Isolated, Knockout : in out Boolean) is
      Flag : Objects.Object;
   begin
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
               Isolated := Objects.Boolean_Value (Flag);
            else
               Knockout := Objects.Boolean_Value (Flag);
            end if;
         end if;
      end loop;
   end Read_Group_Flags;

   --  The /CS entry of the transparency group G (ISO 32000-2 11.6.6): an
   --  isolated group blends in it, a non-isolated one in its parent's space
   --  (the entry is then ignored). Device spaces are exact; a calibrated or
   --  ICC-based space blends in the device space of as many components
   --  (Approximate_Colour); Lab, which 11.3.4 excludes, is a warning and the
   --  group inherits (SPECIFICATION D39).
   procedure Check_Group_Space (G : Objects.Object; Isolated : Boolean) is
      use type Functions.Profile_Id;
      use type DC.Blending_Space;
      Space : CS.Space;
   begin
      if not Objects.Has_Key (G, "CS") then
         return;
      end if;
      Resolve_Space (Objects.Get (G, "CS"), Space);
      if Result /= Success then
         return;
      end if;
      if CS.Is_Special (Space) then
         Fail (Diag.Resource_Invalid);
         return;
      end if;
      if CS."=" (Space.Family, CS.Lab) then
         Op.Note (Diag.Resource_Invalid, Diag.Warning, 0);
         return;
      end if;
      if not Isolated then
         return;
      end if;
      if CS."/=" (Space.Family, CS.Device) or else Space.Profile /= Functions.No_Profile then
         Op.Messages.Flag (Diag.Approximate_Colour);
      end if;
      Group_Blending := (case CS.Base_Components (Space) is
                            when 1 => DC.Blend_Gray, when 3 => DC.Blend_RGB, when others => DC.Blend_CMYK);
      if Group_Blending = DC.Blend_CMYK then
         Target.CMYK_Groups := True;
      end if;
   end Check_Group_Space;

   --  Transparency group attributes of the form.
   procedure Read_Group (Is_Group, Isolated, Knockout : in out Boolean) is
      G : Objects.Object;
   begin
      if Objects.Has_Key (Dict, "Group") then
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
            Read_Group_Flags (G, Isolated, Knockout);
            if Result /= Success then
               return;
            end if;
            Check_Group_Space (G, Isolated);
         elsif not Objects.Has_Key (G, "S") then
            Fail (Diag.Resource_Invalid);
         end if;
      end if;
   end Read_Group;

   --  /Matrix (optional).
   procedure Read_Form_Matrix (Matrix : in out Geometry.Matrix) is
      M : Objects.Object;
   begin
      if Objects.Has_Key (Dict, "Matrix") then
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
      end if;
   end Read_Form_Matrix;

   --  /BBox (required).
   procedure Read_Box (Corners : in out Corner_Array) is
      Box : Objects.Object;
   begin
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
   end Read_Box;

   --  Whether the form matrix and box are within the coordinate magnitude.
   function Form_Fits (Matrix : Geometry.Matrix; Corners : Corner_Array) return Boolean is
     (Small (Matrix.A) and then Small (Matrix.B) and then Small (Matrix.C) and then Small (Matrix.D)
      and then Small (Matrix.E) and then Small (Matrix.F) and then Small (Corners (1))
      and then Small (Corners (2)) and then Small (Corners (3)) and then Small (Corners (4)));

   --  Enter: save state, concatenate the form matrix, clip to BBox.
   procedure Enter_Form
     (Number   : Objects.Object_Number;
      Matrix   : Geometry.Matrix;
      Corners  : Corner_Array;
      Is_Group : Boolean;
      Isolated : Boolean;
      Knockout : Boolean)
   is
   begin
      Push_State;
      if Result /= Success then
         return;
      end if;
      if not Form_Fits (Matrix, Corners) then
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
               Group.Isolated := Isolated;
               Group.Knockout := Knockout;
               Group.Group_Space := Group_Blending;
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
      end;
   end Enter_Form;

   --  Runs the form's content Local with the resources Inner.
   procedure Run_Form (Number : Objects.Object_Number; Local : in out Sources.Source; Inner : Objects.Object) is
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
   end Run_Form;

   --  Leave: restore the state and close the group and the form.
   procedure Leave_Form (Number : Objects.Object_Number; Is_Group : Boolean; Saved_Context : Context_Kind) is
   begin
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
   end Leave_Form;

   --  Draws a form XObject (or an appearance stream).
   procedure Draw_Form is
      Number  : constant Objects.Object_Number := Objects.Reference_Value (Raw).Number;
      Matrix  : Geometry.Matrix := Geometry.Identity;
      Corners : Corner_Array := [others => 0.0];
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
      Read_Group (Is_Group, Group_Isolated, Group_Knockout);
      if Result /= Success then
         return;
      end if;
      Read_Form_Matrix (Matrix);
      if Result /= Success then
         return;
      end if;
      Read_Box (Corners);
      if Result /= Success then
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
      Enter_Form (Number, Matrix, Corners, Is_Group, Group_Isolated, Group_Knockout);
      if Result /= Success then
         return;
      end if;
      C.Active_Forms.Insert (Number);
      C.Operands.Clear;   --  the Do operand is consumed; the form starts with an empty stack
      Byte_Buffers.Give_To_Source (Data, Local);
      C.Default_Space := C.GS.CTM;
      Run_Form (Number, Local, Inner);
      C.Default_Space := Saved_Space;
      C.Active_Forms.Delete (Number);
      if Result /= Success then
         return;
      end if;
      Leave_Form (Number, Is_Group, Saved_Context);
   end Draw_Form;

   --  Draws the stream once it is known to be visible.
   procedure Draw_Visible is
   begin
      if not Appearance and then Objects.Is_Name (Objects.Get (Dict, "Subtype"), "Image") then
         if Pictures then
            Draw_Image_XObject;
         end if;
      elsif Objects.Is_Name (Objects.Get (Dict, "Subtype"), "PS") then
         --  PostScript XObjects are never executed (§5).
         Op.Note (Diag.Active_Content_Present, Diag.Warning, Local_Offset);
         Op.Messages.Flag (Diag.Active_Content_Ignored);
         Result := Success;
      elsif not Appearance and then not Objects.Is_Name (Objects.Get (Dict, "Subtype"), "Form") then
         Fail (Diag.Resource_Invalid);
      else
         Draw_Form;
      end if;
   end Draw_Visible;

   Proceed : Boolean;
begin
   Stream_Visible (Proceed);
   if Proceed then
      Draw_Visible;
   elsif Result = Success and then not Appearance then
      Log_Hidden;
   end if;
   C.Condition := Saved_Condition;
end Draw_Stream;
