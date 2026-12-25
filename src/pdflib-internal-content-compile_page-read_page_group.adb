separate (Pdflib.Internal.Content.Compile_Page)
procedure Read_Page_Group (Page_Resources : Objects.Object) is
   use type CS.Family_Kind;

   Before : constant Diagnostics.Diagnostic_List := Op.Messages.all;
   Group  : Objects.Object;
   Space  : CS.Space;
begin
   Result := Success;
   if not Objects.Has_Key (Page_Dictionary, "Group") then
      return;
   end if;
   Walk.Direct (Objects.Get (Page_Dictionary, "Group"), Group, Result);
   if Result = Success and then Objects.Kind (Group) = Objects.Dictionary_Object
     and then Objects.Is_Name (Objects.Get (Group, "S"), "Transparency") and then Objects.Has_Key (Group, "CS")
   then
      C.Resources := Page_Resources;
      Resolve_Space (Objects.Get (Group, "CS"), Space);
      C.Resources := Objects.Null_Value;
      if Result = Success and then not CS.Is_Special (Space) and then Space.Family = CS.Device
        and then Space.Device = DC.Device_CMYK
      then
         --  ISO 32000-2 11.4.7, 11.6.6: the page group's colour space is the
         --  blending space of the page (DeviceCMYK, or an ICC space of four components).
         Target.CMYK_Group := True;
      elsif Result = Success and then not CS.Is_Special (Space) and then Space.Family /= CS.Lab
        and then CS.Base_Components (Space) = 1
      then
         Target.Gray_Group := True;   --  every colour of the page is converted to gray (SPECIFICATION D39)
      end if;
   end if;
   if Result in Invalid_Document | Unsupported_Feature then
      --  A malformed or unsupported page group: the page blends in RGB, as before.
      Op.Messages.all := Before;
      Op.Note (Diag.Resource_Invalid, Diag.Warning, 0);
      Result := Success;
   end if;
end Read_Page_Group;
