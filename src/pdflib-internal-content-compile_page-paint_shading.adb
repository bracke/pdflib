separate (Pdflib.Internal.Content.Compile_Page)
procedure Paint_Shading is
   Value : Objects.Object;
   Raw   : Objects.Object;
   Item  : DC.Command;
begin
   if not Pictures then
      return;
   end if;
   if C.Uncoloured > 0 then
      Fail (Diag.Pattern_Invalid);
      return;
   elsif C.Uncoloured_Glyph > 0 then
      Fail (Diag.Font_Invalid);
      return;
   end if;
   Resource ("Shading", Arg (1), Value, Raw);
   if Result /= Success then
      return;
   end if;
   Item := Base_Command (DC.Paint_Shading);
   Store_Shading (Value, Item.Shading);
   if Result /= Success then
      if Result = Unsupported_Feature and then C.Mode = Best_Effort then
         Later_Phase;
      end if;
      return;
   end if;
   Emit (Item);
end Paint_Shading;
