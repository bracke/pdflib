separate (Pdflib.Internal.Content.Compile_Page)
procedure Element_Language
  (First    : Objects.Object;
   Found    : out Boolean;
   Language : out Font_Substitutes.Language_Choice)
is
   Max_Ancestors : constant := 256;
   Element       : Objects.Object;
   Lang          : Objects.Object;
   Valid         : Boolean;
begin
   Found := False;
   Language := Font_Substitutes.No_Language;
   Result := Success;
   Walk.Direct (First, Element, Result);
   for Step in 1 .. Max_Ancestors loop
      exit when Result /= Success or else Objects.Kind (Element) /= Objects.Dictionary_Object;
      declare
         Kind : Objects.Object;
      begin
         Walk.Direct (Objects.Get (Element, "Type"), Kind, Result);
         exit when Result /= Success
           or else (Objects.Kind (Kind) = Objects.Name_Object
                    and then Objects.Name_Text (Kind) = "StructTreeRoot");
      end;
      if Objects.Has_Key (Element, "Lang") then
         Walk.Direct (Objects.Get (Element, "Lang"), Lang, Result);
         exit when Result /= Success;
         if Objects.Kind (Lang) = Objects.String_Object then
            Font_Substitutes.Decode_Language (Objects.Bytes (Lang), Valid, Language);
            if Valid then
               Found := True;
               return;
            end if;
         end if;
      end if;
      Walk.Direct (Objects.Get (Element, "P"), Element, Result);
   end loop;
   Language := Font_Substitutes.No_Language;
end Element_Language;
