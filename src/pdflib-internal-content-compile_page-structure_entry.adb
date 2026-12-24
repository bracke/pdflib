separate (Pdflib.Internal.Content.Compile_Page)
function Structure_Entry (Key : Objects.Object) return Objects.Object is
   Value : Objects.Object;
   Low   : Positive := 1;
   High  : Natural := Natural (Parent_Tree.Length);
begin
   if Objects.Kind (Key) /= Objects.Integer_Object then
      return Objects.Null_Value;
   end if;
   while Low <= High loop
      declare
         Middle : constant Positive := Low + (High - Low) / 2;
         Found  : constant Long_Long_Integer := Parent_Tree (Middle).Key;
      begin
         if Found = Objects.Integer_Value (Key) then
            Walk.Direct (Parent_Tree (Middle).Value, Value, Result);
            if Result /= Success then
               return Objects.Null_Value;
            end if;
            return Value;
         elsif Found < Objects.Integer_Value (Key) then
            Low := Middle + 1;
         else
            High := Middle - 1;
         end if;
      end;
   end loop;
   return Objects.Null_Value;
end Structure_Entry;
