separate (Pdflib.Internal.Content.Compile_Page)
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
