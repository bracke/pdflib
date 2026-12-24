separate (Pdflib.Internal.Content.Compile_Page)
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
