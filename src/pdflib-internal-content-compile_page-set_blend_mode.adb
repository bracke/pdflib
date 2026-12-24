separate (Pdflib.Internal.Content.Compile_Page)
procedure Set_Blend_Mode (Value : Objects.Object) is
   function Mode_Of (Name : Objects.Object; Mode : out DC.Blend_Mode) return Boolean is
   begin
      Mode := DC.Normal;
      if Objects.Kind (Name) /= Objects.Name_Object then
         return False;
      end if;
      declare
         Text : constant String := Objects.Name_Text (Name);
      begin
         if Text = "Normal" or else Text = "Compatible" then
            Mode := DC.Normal;
         elsif Text = "Multiply" then
            Mode := DC.Multiply;
         elsif Text = "Screen" then
            Mode := DC.Screen;
         elsif Text = "Overlay" then
            Mode := DC.Overlay;
         elsif Text = "Darken" then
            Mode := DC.Darken;
         elsif Text = "Lighten" then
            Mode := DC.Lighten;
         elsif Text = "ColorDodge" then
            Mode := DC.Color_Dodge;
         elsif Text = "ColorBurn" then
            Mode := DC.Color_Burn;
         elsif Text = "HardLight" then
            Mode := DC.Hard_Light;
         elsif Text = "SoftLight" then
            Mode := DC.Soft_Light;
         elsif Text = "Difference" then
            Mode := DC.Difference;
         elsif Text = "Exclusion" then
            Mode := DC.Exclusion;
         else
            return False;   --  Hue, Saturation, Color, Luminosity (deferred) or unknown
         end if;
      end;
      return True;
   end Mode_Of;

   Mode : DC.Blend_Mode;
begin
   if Objects.Kind (Value) = Objects.Array_Object then
      for K in 1 .. Objects.Length (Value) loop
         declare
            Element : Objects.Object;
         begin
            Walk.Direct (Objects.Element (Value, K), Element, Result);
            if Result /= Success then
               return;
            end if;
            if Mode_Of (Element, Mode) then
               C.GS.Blend := Mode;
               Result := Success;
               return;
            end if;
         end;
      end loop;
   elsif Mode_Of (Value, Mode) then
      C.GS.Blend := Mode;
      Result := Success;
      return;
   elsif Objects.Kind (Value) /= Objects.Name_Object then
      Fail (Diag.Resource_Invalid);
      return;
   end if;
   Later_Phase;   --  no supported mode: painting would differ visibly
   C.GS.Blend := DC.Normal;
end Set_Blend_Mode;
