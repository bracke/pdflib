separate (Pdflib.Internal.Content.Compile_Page)
procedure Use_Output_Intent is
begin
   Result := Success;
   if Output_Intent = null then
      return;
   end if;
   Output_Intents.Obtain_Page (Output_Intent, Walk, Page_Dictionary, Catalog, OI, Result);
   if Result /= Success or else not OI.Found then
      return;
   end if;
   declare
      Before : constant Byte_Count := Functions.Footprint (Target.Functions);
      Id     : Functions.Profile_Id;
   begin
      Functions.Add_Profile (Target.Functions, OI.Profile, OI.Reference, Id);
      Functions.Set_Device_CMYK (Target.Functions, Id);
      Reserve (Functions.Footprint (Target.Functions) - Before);
   end;
end Use_Output_Intent;
