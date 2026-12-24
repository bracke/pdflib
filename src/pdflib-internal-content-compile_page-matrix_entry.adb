separate (Pdflib.Internal.Content.Compile_Page)
function Matrix_Entry (Dict : Objects.Object; Key : String; Value : out Geometry.Matrix) return Boolean is
   M : Objects.Object;
   N : array (1 .. 6) of Long_Float;
begin
   Value := Geometry.Identity;
   Walk.Direct (Objects.Get (Dict, Key), M, Result);
   if Result /= Success then
      return False;
   end if;
   if Objects.Is_Null (M) then
      return True;
   end if;
   if Objects.Kind (M) /= Objects.Array_Object or else Objects.Length (M) /= 6 then
      Fail (Diag.Resource_Invalid);
      return False;
   end if;
   for K in 1 .. 6 loop
      if not Objects.Is_Number (Objects.Element (M, K)) then
         Fail (Diag.Resource_Invalid);
         return False;
      end if;
      N (K) := Objects.Number_Value (Objects.Element (M, K));
      if not Small (N (K)) then
         Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
         return False;
      end if;
   end loop;
   Value := (A => N (1), B => N (2), C => N (3), D => N (4), E => N (5), F => N (6));
   return True;
end Matrix_Entry;
