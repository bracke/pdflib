separate (Pdflib.Internal.Content.Compile_Page)
function Box_Entry (Dict : Objects.Object; Key : String; Value : out DD.Box_Values) return Boolean is
   Box : Objects.Object;
begin
   Value := [others => 0.0];
   Walk.Direct (Objects.Get (Dict, Key), Box, Result);
   if Result /= Success then
      return False;
   end if;
   if Objects.Kind (Box) /= Objects.Array_Object or else Objects.Length (Box) /= 4 then
      Fail (Diag.Resource_Invalid);
      return False;
   end if;
   for K in 1 .. 4 loop
      if not Objects.Is_Number (Objects.Element (Box, K)) then
         Fail (Diag.Resource_Invalid);
         return False;
      end if;
      Value (K) := Objects.Number_Value (Objects.Element (Box, K));
      if not Small (Value (K)) then
         Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
         return False;
      end if;
   end loop;
   return True;
end Box_Entry;
