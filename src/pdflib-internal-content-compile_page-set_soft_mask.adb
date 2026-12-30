separate (Pdflib.Internal.Content.Compile_Page)
procedure Set_Soft_Mask (Value : Objects.Object) is
   Kind     : Objects.Object;
   Group    : Objects.Object;
   Raw      : constant Objects.Object := Objects.Get (Value, "G");
   Form     : Objects.Object;
   Item     : DD.Soft_Mask;
   Matrix   : Geometry.Matrix;
   Space    : CS.Space := (Family => CS.Device, Device => DC.Device_RGB, others => <>);

   --  /BC: the backdrop colour in the group's colour space.
   procedure Read_Backdrop is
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
   end Read_Backdrop;

   --  /TR: the transfer function, unless the identity.
   procedure Read_Transfer is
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
   end Read_Transfer;

   --  /S: the mask kind.
   procedure Read_Kind is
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
   end Read_Kind;

   --  The mask group and its colour space (for BC).
   procedure Read_Mask_Group is
   begin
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
   end Read_Mask_Group;
begin
   if not Pictures then
      return;
   end if;
   Read_Kind;
   if Result /= Success then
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
   Read_Mask_Group;
   if Result /= Success then
      return;
   end if;
   if Objects.Has_Key (Value, "BC") then
      Read_Backdrop;
      if Result /= Success then
         return;
      end if;
   end if;
   if Objects.Has_Key (Value, "TR") then
      Read_Transfer;
      if Result /= Success then
         return;
      end if;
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
