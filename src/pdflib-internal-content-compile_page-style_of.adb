separate (Pdflib.Internal.Content.Compile_Page)
function Style_Of (Dictionary : Objects.Object) return DD.Font_Style is
   Style : DD.Font_Style;

   --  Item, or what it references; null when that cannot be resolved.
   function Resolved (Item : Objects.Object) return Objects.Object is
      Value   : Objects.Object;
      Outcome : Status;
   begin
      Walk.Direct (Item, Value, Outcome);
      return (if Outcome = Success then Value else Objects.Null_Value);
   end Resolved;

   function Name_Of (Item : Objects.Object) return String is
     (if Objects.Kind (Item) = Objects.Name_Object then Objects.Name_Text (Item) else "");

   --  Name without a six-uppercase-letter subset prefix "ABCDEF+".
   function Without_Subset (Name : String) return String is
     (if Name'Length > 7 and then Name (Name'First + 6) = '+'
        and then (for all I in Name'First .. Name'First + 5 => Name (I) in 'A' .. 'Z')
      then Name (Name'First + 7 .. Name'Last) else Name);

   --  Whether Name, ignoring case, contains Word.
   function Has (Name, Word : String) return Boolean is
      Lower : String := Name;
   begin
      for Ch of Lower loop
         if Ch in 'A' .. 'Z' then
            Ch := Character'Val (Character'Pos (Ch) + 32);
         end if;
      end loop;
      for I in Lower'First .. Lower'Last - Word'Length + 1 loop
         if Lower (I .. I + Word'Length - 1) = Word then
            return True;
         end if;
      end loop;
      return False;
   end Has;

   Font       : Objects.Object := Resolved (Dictionary);
   Descriptor : Objects.Object;
begin
   if Objects.Kind (Font) /= Objects.Dictionary_Object then
      return Style;
   end if;
   if Name_Of (Objects.Get (Font, "Subtype")) = "Type0" then
      declare
         Descendants : constant Objects.Object := Resolved (Objects.Get (Font, "DescendantFonts"));
      begin
         if Objects.Kind (Descendants) = Objects.Array_Object and then Objects.Length (Descendants) >= 1 then
            declare
               First : constant Objects.Object := Resolved (Objects.Element (Descendants, 1));
            begin
               if Objects.Kind (First) = Objects.Dictionary_Object then
                  Font := First;
               end if;
            end;
         end if;
      end;
   end if;
   declare
      Name : constant String := Without_Subset (Name_Of (Resolved (Objects.Get (Font, "BaseFont"))));
   begin
      Style.Name := Ada.Strings.Unbounded.To_Unbounded_String (Name);
      Style.Bold := Has (Name, "bold") or else Has (Name, "black") or else Has (Name, "heavy")
        or else Has (Name, "semibold") or else Has (Name, "demi");
      Style.Italic := Has (Name, "italic") or else Has (Name, "oblique");
      Style.Fixed_Pitch := Has (Name, "courier") or else Has (Name, "mono");
      Style.Serif := not Has (Name, "sans")
        and then (Font_Substitutes.Name_Serif (Name) or else Has (Name, "times") or else Has (Name, "serif")
                  or else Has (Name, "georgia") or else Has (Name, "garamond") or else Has (Name, "roman")
                  or else Has (Name, "courier"));
   end;
   Descriptor := Resolved (Objects.Get (Font, "FontDescriptor"));
   if Objects.Kind (Descriptor) = Objects.Dictionary_Object then
      declare
         Flags  : constant Objects.Object := Resolved (Objects.Get (Descriptor, "Flags"));
         Weight : constant Objects.Object := Resolved (Objects.Get (Descriptor, "FontWeight"));
         Angle  : constant Objects.Object := Resolved (Objects.Get (Descriptor, "ItalicAngle"));
      begin
         if Objects.Kind (Flags) = Objects.Integer_Object then
            declare
               Bits : constant Long_Long_Integer := Objects.Integer_Value (Flags);
            begin
               Style.Fixed_Pitch := Style.Fixed_Pitch or else Bits mod 2 = 1;
               Style.Serif := Style.Serif or else (Bits / 2) mod 2 = 1;
               Style.Italic := Style.Italic or else (Bits / 64) mod 2 = 1;
               Style.Bold := Style.Bold or else (Bits / 262_144) mod 2 = 1;
            end;
         end if;
         if Objects.Kind (Weight) in Objects.Integer_Object | Objects.Real_Object then
            Style.Bold := Style.Bold or else Objects.Number_Value (Weight) >= 600.0;
         end if;
         if Objects.Kind (Angle) in Objects.Integer_Object | Objects.Real_Object then
            Style.Italic := Style.Italic or else abs Objects.Number_Value (Angle) > 0.5;
         end if;
      end;
   end if;
   return Style;
end Style_Of;
