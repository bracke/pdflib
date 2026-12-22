with Pdflib.Diagnostics;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Filters;

package body Pdflib.Internal.Colour_Spaces is

   use type Objects.Object_Kind;
   use type DC.Colour_Space_Kind;

   Max_Indirection : constant := 8;

   function Device_Of (Name : String; Inline : Boolean; Kind : out DC.Colour_Space_Kind) return Boolean is
   begin
      if Name = "DeviceGray" or else (Inline and then Name = "G") then
         Kind := DC.Device_Gray;
      elsif Name = "DeviceRGB" or else (Inline and then Name = "RGB") then
         Kind := DC.Device_RGB;
      elsif Name = "DeviceCMYK" or else (Inline and then Name = "CMYK") then
         Kind := DC.Device_CMYK;
      else
         Kind := DC.Device_Gray;
         return False;
      end if;
      return True;
   end Device_Of;

   procedure Resolve
     (Walk      : in out Resolver.Traversal;
      Value     : Objects.Object;
      Resources : Objects.Object;
      Inline    : Boolean;
      Item      : out Space;
      Result    : out Status)
   is
      Op : constant not null access Budgets.Operation := Walk.Op;

      procedure Fail (Value : Status := Invalid_Document) is
      begin
         Op.Fail ((if Value = Unsupported_Feature then Diagnostics.Colour_Space_Unsupported
                   else Diagnostics.Resource_Invalid), Value, Result);
      end Fail;

      --  Resolves a non-Indexed space into Item.Device / Item.ICC.
      procedure Base (Raw : Objects.Object; Depth : Natural; Allow_Indexed : Boolean) is
         Direct : Objects.Object;
      begin
         if Depth > Max_Indirection then
            Op.Fail (Diagnostics.Object_Cycle, Invalid_Document, Result);
            return;
         end if;
         Walk.Direct (Raw, Direct, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Direct) = Objects.Name_Object then
            declare
               Kind : DC.Colour_Space_Kind;
            begin
               if Device_Of (Objects.Name_Text (Direct), Inline, Kind) then
                  Item.Device := Kind;
                  Result := Success;
                  return;
               end if;
               if Inline and then Objects.Name_Text (Direct) = "I" then
                  Fail;   --  /I alone is not a space
                  return;
               end if;
               if Objects.Is_Name (Direct, "Pattern") or else Objects.Is_Name (Direct, "CalGray")
                 or else Objects.Is_Name (Direct, "CalRGB") or else Objects.Is_Name (Direct, "Lab")
               then
                  Fail (Unsupported_Feature);
                  return;
               end if;
               --  A resource name.
               declare
                  Group : Objects.Object;
               begin
                  Walk.Direct (Objects.Get (Resources, "ColorSpace"), Group, Result);
                  if Result /= Success then
                     return;
                  end if;
                  if Objects.Kind (Group) /= Objects.Dictionary_Object
                    or else not Objects.Has_Key (Group, Objects.Name_Text (Direct))
                  then
                     Op.Fail (Diagnostics.Resource_Missing, Invalid_Document, Result);
                     return;
                  end if;
                  Base (Objects.Get (Group, Objects.Name_Text (Direct)), Depth + 1, Allow_Indexed);
               end;
            end;
            return;
         end if;
         if Objects.Kind (Direct) /= Objects.Array_Object or else Objects.Length (Direct) = 0 then
            Fail;
            return;
         end if;
         declare
            Family : Objects.Object;
         begin
            Walk.Direct (Objects.Element (Direct, 1), Family, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Family) /= Objects.Name_Object then
               Fail;
               return;
            end if;
            if Objects.Length (Direct) = 1 then
               declare
                  Kind : DC.Colour_Space_Kind;
               begin
                  if Device_Of (Objects.Name_Text (Family), Inline, Kind) then
                     Item.Device := Kind;
                     Result := Success;
                  else
                     Fail (Unsupported_Feature);
                  end if;
               end;
            elsif Objects.Is_Name (Family, "ICCBased") and then Objects.Length (Direct) = 2 then
               declare
                  Stream : Objects.Object;
                  Dict   : Objects.Object;
                  N      : Objects.Object;
               begin
                  Walk.Direct (Objects.Element (Direct, 2), Stream, Result);
                  if Result /= Success then
                     return;
                  end if;
                  if Objects.Kind (Stream) /= Objects.Stream_Object then
                     Fail;
                     return;
                  end if;
                  Dict := Objects.Stream_Dictionary (Stream);
                  Walk.Direct (Objects.Get (Dict, "N"), N, Result);
                  if Result /= Success then
                     return;
                  end if;
                  if Objects.Kind (N) /= Objects.Integer_Object or else Objects.Integer_Value (N) not in 1 | 3 | 4
                  then
                     Fail;
                     return;
                  end if;
                  Item.Device := (case Objects.Integer_Value (N) is
                                     when 1 => DC.Device_Gray, when 3 => DC.Device_RGB, when others => DC.Device_CMYK);
                  if Objects.Has_Key (Dict, "Alternate") then
                     declare
                        Saved : constant DC.Colour_Space_Kind := Item.Device;
                     begin
                        Base (Objects.Get (Dict, "Alternate"), Depth + 1, False);
                        if Result /= Success then
                           return;
                        end if;
                        if Item.Device /= Saved or else Item.Indexed then
                           Fail;   --  alternate with a different component count
                           return;
                        end if;
                     end;
                  end if;
                  Item.ICC := True;
                  Result := Success;
               end;
            elsif Allow_Indexed
              and then (Objects.Is_Name (Family, "Indexed") or else (Inline and then Objects.Is_Name (Family, "I")))
              and then Objects.Length (Direct) = 4
            then
               declare
                  Hival  : Objects.Object;
                  Table  : Objects.Object;
                  Needed : Natural;
               begin
                  Base (Objects.Element (Direct, 2), Depth + 1, False);
                  if Result /= Success then
                     return;
                  end if;
                  Walk.Direct (Objects.Element (Direct, 3), Hival, Result);
                  if Result /= Success then
                     return;
                  end if;
                  if Objects.Kind (Hival) /= Objects.Integer_Object
                    or else Objects.Integer_Value (Hival) not in 0 .. 255
                  then
                     Fail;
                     return;
                  end if;
                  Item.Indexed := True;
                  Item.Hival := Natural (Objects.Integer_Value (Hival));
                  Needed := (Item.Hival + 1) * Device_Components (Item);
                  Walk.Direct (Objects.Element (Direct, 4), Table, Result);
                  if Result /= Success then
                     return;
                  end if;
                  if Objects.Kind (Table) = Objects.String_Object then
                     declare
                        Bytes : constant Byte_Array := Objects.Bytes (Table);
                     begin
                        if Bytes'Length < Needed then
                           Fail;
                           return;
                        end if;
                        Item.Lookup (1 .. Needed) := Bytes (Bytes'First .. Bytes'First + Needed - 1);
                     end;
                  elsif Objects.Kind (Table) = Objects.Stream_Object then
                     declare
                        Data : Byte_Buffers.Owned;
                     begin
                        Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Table, Data, Result);
                        if Result /= Success then
                           return;
                        end if;
                        if Byte_Buffers.Length (Data) < Needed then
                           Fail;
                           return;
                        end if;
                        Item.Lookup (1 .. Needed) := Byte_Buffers.Data (Data) (1 .. Needed);
                     end;
                  else
                     Fail;
                     return;
                  end if;
                  Result := Success;
               end;
            elsif Objects.Is_Name (Family, "Indexed") or else Objects.Is_Name (Family, "ICCBased") then
               Fail;   --  malformed or nested Indexed
            else
               Fail (Unsupported_Feature);   --  Cal*, Lab, Separation, DeviceN, Pattern: phase 11
            end if;
         end;
      end Base;
   begin
      Item := (others => <>);
      Base (Value, 0, True);
   end Resolve;

   function Lookup_Colour (Item : Space; Index : Natural) return DC.Colour is
      N     : constant Positive := Device_Components (Item);
      I     : constant Natural := Natural'Min (Index, Item.Hival);
      Value : DC.Colour := (Space => Item.Device, Components => [others => 0.0], Count => N);
   begin
      for K in 1 .. N loop
         Value.Components (K) := Long_Float (Item.Lookup (I * N + K)) / 255.0;
      end loop;
      return Value;
   end Lookup_Colour;

   function Initial_Colour (Item : Space) return DC.Colour is
   begin
      if Item.Indexed then
         return Lookup_Colour (Item, 0);
      end if;
      return (case Item.Device is
                 when DC.Device_Gray => (DC.Device_Gray, [others => 0.0], 1),
                 when DC.Device_RGB  => (DC.Device_RGB, [others => 0.0], 3),
                 when DC.Device_CMYK => (DC.Device_CMYK, [0.0, 0.0, 0.0, 1.0], 4));
   end Initial_Colour;

end Pdflib.Internal.Colour_Spaces;
