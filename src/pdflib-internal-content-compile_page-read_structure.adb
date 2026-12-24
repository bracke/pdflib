separate (Pdflib.Internal.Content.Compile_Page)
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
