separate (Pdflib.Page_Copies.Write)
procedure Load_Stamp_Font is
   --  Takes the glyphs of Text, its placeholders left out: they become digits.
   function Take_All (Text : Wide_Wide_String) return Boolean is
      I : Positive := Text'First;
      Found : Boolean;
      function At_Here (Word : Wide_Wide_String) return Boolean is
        (I + Word'Length - 1 <= Text'Last and then Text (I .. I + Word'Length - 1) = Word);
   begin
      while I <= Text'Last loop
         if At_Here ("{pages}") or else At_Here ("{bates}") then
            I := I + 7;
         elsif At_Here ("{page}") then
            I := I + 6;
         else
            Face.Take (Text (I), Found);
            if not Found then
               return False;
            end if;
            I := I + 1;
         end if;
      end loop;
      return True;
   end Take_All;
begin
   Face.Load (Ada.Strings.Unbounded.To_String (Stamp.Font_File), Max_Stamp_Font, Result);
   if Result /= Success then
      return;
   end if;
   Result := Unsupported_Feature;
   if not Take_All ("0123456789") then
      return;
   end if;
   for S of Stamp.Stamps loop
      if not Take_All (Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String (S.Text)) then
         return;
      end if;
   end loop;
   Result := Success;
end Load_Stamp_Font;
