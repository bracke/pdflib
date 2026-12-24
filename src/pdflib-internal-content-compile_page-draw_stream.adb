separate (Pdflib.Internal.Content.Compile_Page)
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
