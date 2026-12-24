with Ada.Numerics.Long_Elementary_Functions;
with Pdflib.Diagnostics;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Filters;

package body Pdflib.Internal.Colour_Spaces is

   use type Objects.Object_Kind;

   package Math renames Ada.Numerics.Long_Elementary_Functions;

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

   function Default_Name (Kind : DC.Colour_Space_Kind) return String is
     (case Kind is
         when DC.Device_Gray => "DefaultGray", when DC.Device_RGB => "DefaultRGB",
         when DC.Device_CMYK => "DefaultCMYK");

   procedure Resolve_Internal
     (Walk          : in out Resolver.Traversal;
      Value         : Objects.Object;
      Resources     : Objects.Object;
      Inline        : Boolean;
      Tints         : in out Functions.Store;
      Item          : out Space;
      Result        : out Status;
      Allow_Pattern : Boolean;
      Use_Defaults  : Boolean);

   --  Applies a Default<Kind> override from Resources to Item (a device space).
   procedure Apply_Default
     (Walk      : in out Resolver.Traversal;
      Kind      : DC.Colour_Space_Kind;
      Resources : Objects.Object;
      Tints     : in out Functions.Store;
      Item      : in out Space;
      Result    : out Status)
   is
      Op    : constant not null access Budgets.Operation := Walk.Op;
      Group : Objects.Object;
      Over  : Space;
   begin
      Result := Success;
      if Objects.Kind (Resources) /= Objects.Dictionary_Object then
         return;
      end if;
      Walk.Direct (Objects.Get (Resources, "ColorSpace"), Group, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Group) /= Objects.Dictionary_Object or else not Objects.Has_Key (Group, Default_Name (Kind))
      then
         return;
      end if;
      --  The override is resolved without defaults: no cycles through them.
      Resolve_Internal (Walk, Objects.Get (Group, Default_Name (Kind)), Resources, False, Tints, Over, Result,
                        Allow_Pattern => False, Use_Defaults => False);
      if Result /= Success then
         return;
      end if;
      if Over.Indexed or else Over.Pattern or else Value_Components (Over) /= Base_Components (Item) then
         Op.Fail (Diagnostics.Resource_Invalid, Invalid_Document, Result);
         return;
      end if;
      Item := Over;
   end Apply_Default;

   procedure Resolve_Internal
     (Walk          : in out Resolver.Traversal;
      Value         : Objects.Object;
      Resources     : Objects.Object;
      Inline        : Boolean;
      Tints         : in out Functions.Store;
      Item          : out Space;
      Result        : out Status;
      Allow_Pattern : Boolean;
      Use_Defaults  : Boolean)
   is
      Op : constant not null access Budgets.Operation := Walk.Op;

      procedure Fail (Value : Status := Invalid_Document) is
      begin
         Op.Fail ((if Value = Unsupported_Feature then Diagnostics.Colour_Space_Unsupported
                   else Diagnostics.Resource_Invalid), Value, Result);
      end Fail;

      --  Reads N numbers of an array entry of Dict into Values.
      function Numbers (Dict : Objects.Object; Key : String; N : Positive; Values : out Matrix_Values;
                        Required : Boolean) return Boolean
      is
         V : Objects.Object;
      begin
         Values := [others => 0.0];
         Walk.Direct (Objects.Get (Dict, Key), V, Result);
         if Result /= Success then
            return False;
         end if;
         if Objects.Is_Null (V) then
            if Required then
               Fail;
               return False;
            end if;
            return True;
         end if;
         if Objects.Kind (V) /= Objects.Array_Object or else Objects.Length (V) /= N then
            Fail;
            return False;
         end if;
         for K in 1 .. N loop
            if not Objects.Is_Number (Objects.Element (V, K))
              or else abs Objects.Number_Value (Objects.Element (V, K)) > 1.0E6
            then
               Fail;
               return False;
            end if;
            Values (K) := Objects.Number_Value (Objects.Element (V, K));
         end loop;
         return True;
      end Numbers;

      --  CalGray, CalRGB or Lab parameters.
      procedure Calibrated (Family : Family_Kind; Raw : Objects.Object) is
         Dict   : Objects.Object;
         Values : Matrix_Values;
         V      : Objects.Object;
      begin
         Walk.Direct (Raw, Dict, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Dict) /= Objects.Dictionary_Object then
            Fail;
            return;
         end if;
         Item.Family := Family;
         Item.Device := (if Family = Cal_Gray then DC.Device_Gray else DC.Device_RGB);
         if not Numbers (Dict, "WhitePoint", 3, Values, True) then
            return;
         end if;
         if Values (1) <= 0.0 or else Values (2) /= 1.0 or else Values (3) <= 0.0 then
            Fail;
            return;
         end if;
         Item.White := [Values (1), Values (2), Values (3)];
         if not Numbers (Dict, "BlackPoint", 3, Values, False) then
            return;
         end if;
         for K in 1 .. 3 loop
            if Values (K) < 0.0 or else Values (K) >= Item.White (K) then
               Fail;
               return;
            end if;
         end loop;
         Item.Black := [Values (1), Values (2), Values (3)];
         case Family is
            when Cal_Gray =>
               Walk.Direct (Objects.Get (Dict, "Gamma"), V, Result);
               if Result /= Success then
                  return;
               end if;
               if not Objects.Is_Null (V) then
                  if not Objects.Is_Number (V) or else Objects.Number_Value (V) <= 0.0
                    or else Objects.Number_Value (V) > 100.0
                  then
                     Fail;
                     return;
                  end if;
                  Item.Gamma := [others => Objects.Number_Value (V)];
               end if;
            when Cal_RGB =>
               if not Numbers (Dict, "Gamma", 3, Values, False) then
                  return;
               end if;
               if Objects.Has_Key (Dict, "Gamma") then
                  for K in 1 .. 3 loop
                     if Values (K) <= 0.0 or else Values (K) > 100.0 then
                        Fail;
                        return;
                     end if;
                     Item.Gamma (K) := Values (K);
                  end loop;
               end if;
               if Objects.Has_Key (Dict, "Matrix") then
                  if not Numbers (Dict, "Matrix", 9, Values, True) then
                     return;
                  end if;
                  Item.Matrix := Values;
               end if;
            when Lab =>
               if Objects.Has_Key (Dict, "Range") then
                  if not Numbers (Dict, "Range", 4, Values, True) then
                     return;
                  end if;
                  if Values (1) > Values (2) or else Values (3) > Values (4) then
                     Fail;
                     return;
                  end if;
                  Item.Lab_Range := [Values (1), Values (2), Values (3), Values (4)];
               end if;
            when Device =>
               null;
         end case;
         Result := Success;
      end Calibrated;

      --  Resolves a non-Indexed, non-Pattern space into Item.
      procedure Base (Raw : Objects.Object; Depth : Natural; Allow_Indexed : Boolean; Allow_Pat : Boolean) is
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
                  Item.Family := Device;
                  Item.Device := Kind;
                  if Use_Defaults then
                     Apply_Default (Walk, Kind, Resources, Tints, Item, Result);
                  else
                     Result := Success;
                  end if;
                  return;
               end if;
               if Inline and then Objects.Name_Text (Direct) = "I" then
                  Fail;   --  /I alone is not a space
                  return;
               end if;
               if Objects.Is_Name (Direct, "Pattern") then
                  if not Allow_Pat then
                     Fail;
                     return;
                  end if;
                  Item.Pattern := True;
                  Result := Success;
                  return;
               end if;
               if Objects.Is_Name (Direct, "CalGray") or else Objects.Is_Name (Direct, "CalRGB")
                 or else Objects.Is_Name (Direct, "Lab") or else Objects.Is_Name (Direct, "Indexed")
                 or else Objects.Is_Name (Direct, "ICCBased") or else Objects.Is_Name (Direct, "Separation")
                 or else Objects.Is_Name (Direct, "DeviceN")
               then
                  Fail;   --  these families need parameters
                  return;
               end if;
               --  A resource name.
               declare
                  Group : Objects.Object;
               begin
                  if Objects.Kind (Resources) not in Objects.Dictionary_Object | Objects.Stream_Object then
                     Fail;   --  a named colour space without resources
                     return;
                  end if;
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
                  Base (Objects.Get (Group, Objects.Name_Text (Direct)), Depth + 1, Allow_Indexed, Allow_Pat);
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
                     Item.Family := Device;
                     Item.Device := Kind;
                     if Use_Defaults then
                        Apply_Default (Walk, Kind, Resources, Tints, Item, Result);
                     else
                        Result := Success;
                     end if;
                  elsif Objects.Is_Name (Family, "Pattern") and then Allow_Pat then
                     Item.Pattern := True;
                     Result := Success;
                  else
                     Fail;
                  end if;
               end;
            elsif Objects.Length (Direct) = 2
              and then (Objects.Is_Name (Family, "CalGray") or else Objects.Is_Name (Family, "CalRGB")
                        or else Objects.Is_Name (Family, "Lab"))
            then
               Calibrated ((if Objects.Is_Name (Family, "CalGray") then Cal_Gray
                            elsif Objects.Is_Name (Family, "CalRGB") then Cal_RGB else Lab),
                           Objects.Element (Direct, 2));
            elsif Objects.Is_Name (Family, "Pattern") and then Objects.Length (Direct) = 2 then
               if not Allow_Pat then
                  Fail;
                  return;
               end if;
               --  Uncoloured patterns: the underlying space (not Pattern, not Indexed).
               Base (Objects.Element (Direct, 2), Depth + 1, False, False);
               if Result /= Success then
                  return;
               end if;
               if Item.Indexed then
                  Fail;
                  return;
               end if;
               Item.Pattern := True;
               Item.Has_Base := True;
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
                  Item.Family := Device;
                  Item.Device := (case Objects.Integer_Value (N) is
                                     when 1 => DC.Device_Gray, when 3 => DC.Device_RGB, when others => DC.Device_CMYK);
                  if Objects.Has_Key (Dict, "Alternate") then
                     declare
                        Saved : constant Positive := Base_Components (Item);
                     begin
                        Base (Objects.Get (Dict, "Alternate"), Depth + 1, False, False);
                        if Result /= Success then
                           return;
                        end if;
                        if Base_Components (Item) /= Saved or else Is_Special (Item) then
                           Fail;   --  alternate with a different component count
                           return;
                        end if;
                     end;
                  end if;
                  --  The profile itself, read once per store.
                  declare
                     Channels  : constant Positive := Natural (Objects.Integer_Value (N));
                     Raw       : constant Objects.Object := Objects.Element (Direct, 2);
                     Reference : constant Objects.Reference :=
                       (if Objects.Kind (Raw) = Objects.Reference_Object then Objects.Reference_Value (Raw)
                        else (0, 0));
                     Id        : Functions.Profile_Id := Functions.Find_Profile (Tints, Reference, Channels);
                  begin
                     if Id = Functions.No_Profile then
                        declare
                           Data    : Byte_Buffers.Owned;
                           Profile : ICC.Profile;
                           Outcome : ICC.Outcome := ICC.Malformed;
                        begin
                           Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Stream, Data, Result);
                           if Result /= Success then
                              return;
                           end if;
                           if not Data.Is_Empty then
                              ICC.Parse (Byte_Buffers.Data (Data) (1 .. Byte_Buffers.Length (Data)), Channels,
                                         Natural (Op.Profile.Function_Samples), Profile, Outcome);
                           end if;
                           case Outcome is
                              when ICC.Usable =>
                                 Functions.Add_Profile (Tints, Profile, Reference, Id);
                              when ICC.Too_Large =>
                                 Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
                                 return;
                              when ICC.Unsupported =>
                                 Op.Note (Diagnostics.Colour_Space_Unsupported, Diagnostics.Warning);
                              when ICC.Malformed | ICC.Mismatch =>
                                 Op.Note (Diagnostics.Resource_Invalid, Diagnostics.Warning);
                           end case;
                        end;
                     end if;
                     if Id /= Functions.No_Profile then
                        --  Applied: the alternate is not used.
                        Item := (others => <>);
                        Item.Device := (case Channels is
                                           when 1 => DC.Device_Gray, when 3 => DC.Device_RGB,
                                           when others => DC.Device_CMYK);
                        Item.Profile := Id;
                     else
                        Item.ICC := True;
                     end if;
                  end;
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
                  Base (Objects.Element (Direct, 2), Depth + 1, False, False);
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
                  Needed := (Item.Hival + 1) * Value_Components (Item);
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
            elsif (Objects.Is_Name (Family, "Separation") and then Objects.Length (Direct) = 4)
              or else (Objects.Is_Name (Family, "DeviceN") and then Objects.Length (Direct) in 4 | 5)
            then
               --  [/Separation name alternate tint] or [/DeviceN [names] alternate tint attributes?]
               declare
                  Names   : Objects.Object;
                  Count   : Natural := 1;
                  Marking : Natural := 0;   --  colorants other than /None
                  Extra   : Objects.Object;
               begin
                  Walk.Direct (Objects.Element (Direct, 2), Names, Result);
                  if Result /= Success then
                     return;
                  end if;
                  if Objects.Is_Name (Family, "Separation") then
                     if Objects.Kind (Names) /= Objects.Name_Object then
                        Fail;
                        return;
                     end if;
                     Marking := (if Objects.Is_Name (Names, "None") then 0 else 1);
                  else
                     if Objects.Kind (Names) /= Objects.Array_Object or else Objects.Length (Names) = 0 then
                        Fail;
                        return;
                     end if;
                     Count := Objects.Length (Names);
                     for K in 1 .. Count loop
                        declare
                           Name : Objects.Object;
                        begin
                           Walk.Direct (Objects.Element (Names, K), Name, Result);
                           if Result /= Success then
                              return;
                           end if;
                           if Objects.Kind (Name) /= Objects.Name_Object then
                              Fail;
                              return;
                           end if;
                           if not Objects.Is_Name (Name, "None") then
                              Marking := Marking + 1;
                           end if;
                        end;
                     end loop;
                     if Count > Max_Components then
                        Fail (Unsupported_Feature);   --  more colorants than a value holds
                        return;
                     end if;
                     if Objects.Length (Direct) = 5 then
                        Walk.Direct (Objects.Element (Direct, 5), Extra, Result);
                        if Result /= Success then
                           return;
                        end if;
                        if Objects.Kind (Extra) /= Objects.Dictionary_Object then
                           Fail;   --  the attributes are a dictionary
                           return;
                        end if;
                     end if;
                  end if;
                  --  The alternate: not a special family.
                  Base (Objects.Element (Direct, 3), Depth + 1, False, False);
                  if Result /= Success then
                     return;
                  end if;
                  if Is_Special (Item) then
                     Fail;
                     return;
                  end if;
                  Functions.Parse (Walk, Objects.Element (Direct, 4), Tints, Count, Base_Components (Item),
                                   Item.Tint, Result);
                  if Result /= Success then
                     return;
                  end if;
                  Item.Tinted := Count;
                  Item.No_Marks := Marking = 0;
               end;
            else
               Fail;   --  malformed, nested Indexed, or an unknown family
            end if;
         end;
      end Base;
   begin
      Item := (others => <>);
      Base (Value, 0, True, Allow_Pattern);
   end Resolve_Internal;

   procedure Use_Output_Intent (Tints : Functions.Store; Item : in out Space) is
   begin
      if Takes_Output_Intent (Item) then
         Item.Profile := Functions.Device_CMYK (Tints);
      end if;
   end Use_Output_Intent;

   procedure Resolve
     (Walk          : in out Resolver.Traversal;
      Value         : Objects.Object;
      Resources     : Objects.Object;
      Inline        : Boolean;
      Tints         : in out Functions.Store;
      Item          : out Space;
      Result        : out Status;
      Allow_Pattern : Boolean := False)
   is
   begin
      Resolve_Internal (Walk, Value, Resources, Inline, Tints, Item, Result, Allow_Pattern, Use_Defaults => True);
      if Result = Success then
         Use_Output_Intent (Tints, Item);
      end if;
   end Resolve;

   procedure Device_Space
     (Walk      : in out Resolver.Traversal;
      Kind      : DC.Colour_Space_Kind;
      Resources : Objects.Object;
      Tints     : in out Functions.Store;
      Item      : out Space;
      Result    : out Status)
   is
   begin
      Item := (Family => Device, Device => Kind, others => <>);
      Apply_Default (Walk, Kind, Resources, Tints, Item, Result);
      if Result = Success then
         Use_Output_Intent (Tints, Item);
      end if;
   end Device_Space;

   function Clip (Value, Low, High : Long_Float) return Long_Float is
     (Long_Float'Max (Low, Long_Float'Min (High, Value)));

   --  The default range of component K of the space the fields describe, a
   --  tinted space's alternate included.
   procedure Base_Decode (Item : Space; K : Positive; Low, High : out Long_Float) is
   begin
      if Item.Family = Lab then
         case K is
            when 1 =>
               Low := 0.0;
               High := 100.0;
            when 2 =>
               Low := Item.Lab_Range (1);
               High := Item.Lab_Range (2);
            when others =>
               Low := Item.Lab_Range (3);
               High := Item.Lab_Range (4);
         end case;
      else
         Low := 0.0;
         High := 1.0;
      end if;
   end Base_Decode;

   procedure Default_Decode (Item : Space; K : Positive; Low, High : out Long_Float) is
   begin
      if Item.Tinted > 0 then
         Low := 0.0;   --  tints
         High := 1.0;
      else
         Base_Decode (Item, K, Low, High);
      end if;
   end Default_Decode;

   function Clamp_Component (Item : Space; K : Positive; Value : Long_Float) return Long_Float is
      Low, High : Long_Float;
   begin
      Default_Decode (Item, K, Low, High);
      return Clip (Value, Low, High);
   end Clamp_Component;

   --  CIE XYZ relative to White (black point Black) to sRGB components.
   function XYZ_To_RGB (White, Black, XYZ : Triple) return DC.Colour is
      --  Bradford cone response and its inverse.
      MB  : constant Matrix_Values := [0.8951, 0.2664, -0.1614, -0.7502, 1.7135, 0.0367, 0.0389, -0.0685, 1.0296];
      MBI : constant Matrix_Values :=
        [0.9869929, -0.1470543, 0.1599627, 0.4323053, 0.5183603, 0.0492912, -0.0085287, 0.0400428, 0.9684867];
      SRGB : constant Matrix_Values :=
        [3.2404542, -1.5371385, -0.4985314, -0.9692660, 1.8760108, 0.0415560, 0.0556434, -0.2040259, 1.0572252];
      D65 : constant Triple := [0.95047, 1.0, 1.08883];

      function Apply (M : Matrix_Values; V : Triple) return Triple is
        ([M (1) * V (1) + M (2) * V (2) + M (3) * V (3),
          M (4) * V (1) + M (5) * V (2) + M (6) * V (3),
          M (7) * V (1) + M (8) * V (2) + M (9) * V (3)]);

      function Encode (V : Long_Float) return Long_Float is
        (if V <= 0.0031308 then 12.92 * V else 1.055 * Math."**" (V, 1.0 / 2.4) - 0.055);

      Compensated : Triple;
      Source_Cone : constant Triple := Apply (MB, White);
      Target_Cone : constant Triple := Apply (MB, D65);
      Cone        : Triple;
      Linear      : Triple;
      Output      : DC.Colour := (Space => DC.Device_RGB, Components => [others => 0.0], Count => 3);
   begin
      for K in 1 .. 3 loop
         Compensated (K) := (XYZ (K) - Black (K)) * White (K) / (White (K) - Black (K));
      end loop;
      Cone := Apply (MB, Compensated);
      for K in 1 .. 3 loop
         Cone (K) := Cone (K) * Target_Cone (K) / Source_Cone (K);
      end loop;
      Linear := Apply (SRGB, Apply (MBI, Cone));
      for K in 1 .. 3 loop
         Output.Components (K) := Encode (Clip (Linear (K), 0.0, 1.0));
      end loop;
      return Output;
   end XYZ_To_RGB;

   --  CIE XYZ relative to Item.White to sRGB components.
   function XYZ_To_RGB (Item : Space; XYZ : Triple) return DC.Colour is (XYZ_To_RGB (Item.White, Item.Black, XYZ));

   --  The colour of components of the space the fields describe (a tinted
   --  space's alternate).
   function Base_Colour (Item : Space; Tints : Functions.Store; Values : Value_Array) return DC.Colour is
      N : constant Positive := Base_Components (Item);
      V : DC.Component_Array := [others => 0.0];
   begin
      if Item.Profile /= Functions.No_Profile then
         declare
            Device : ICC.Channel_Values := [others => 0.0];
            Mapped : ICC.XYZ;
         begin
            for K in 1 .. N loop
               Device (K) := Clip (Values (K), 0.0, 1.0);
            end loop;
            Mapped := Functions.Profile_XYZ (Tints, Item.Profile, Device, Item.Intent);
            return XYZ_To_RGB ([ICC.D50 (1), ICC.D50 (2), ICC.D50 (3)], [0.0, 0.0, 0.0],
                               [Mapped (1), Mapped (2), Mapped (3)]);
         end;
      end if;
      for K in 1 .. N loop
         declare
            Low, High : Long_Float;
         begin
            Base_Decode (Item, K, Low, High);
            V (K) := Clip (Values (K), Low, High);
         end;
      end loop;
      case Item.Family is
         when Device =>
            return (Space => Item.Device, Components => V, Count => N);
         when Cal_Gray =>
            declare
               G : constant Long_Float := (if V (1) = 0.0 then 0.0 else Math."**" (V (1), Item.Gamma (1)));
            begin
               return XYZ_To_RGB (Item, [Item.White (1) * G, Item.White (2) * G, Item.White (3) * G]);
            end;
         when Cal_RGB =>
            declare
               P : Triple;
               M : Matrix_Values renames Item.Matrix;
            begin
               for K in 1 .. 3 loop
                  P (K) := (if V (K) = 0.0 then 0.0 else Math."**" (V (K), Item.Gamma (K)));
               end loop;
               return XYZ_To_RGB (Item, [M (1) * P (1) + M (4) * P (2) + M (7) * P (3),
                                         M (2) * P (1) + M (5) * P (2) + M (8) * P (3),
                                         M (3) * P (1) + M (6) * P (2) + M (9) * P (3)]);
            end;
         when Lab =>
            declare
               function G (T : Long_Float) return Long_Float is
                 (if T >= 6.0 / 29.0 then T * T * T else 108.0 / 841.0 * (T - 4.0 / 29.0));
               Fy : constant Long_Float := (V (1) + 16.0) / 116.0;
               Fx : constant Long_Float := Fy + V (2) / 500.0;
               Fz : constant Long_Float := Fy - V (3) / 200.0;
            begin
               return XYZ_To_RGB (Item, [Item.White (1) * G (Fx), Item.White (2) * G (Fy), Item.White (3) * G (Fz)]);
            end;
      end case;
   end Base_Colour;

   function To_Colour (Item : Space; Tints : Functions.Store; Values : Value_Array) return DC.Colour is
   begin
      if Item.Tinted = 0 then
         return Base_Colour (Item, Tints, Values);
      end if;
      declare
         Input  : Functions.Value_Array (1 .. Item.Tinted);
         Output : Functions.Value_Array (1 .. Base_Components (Item));
         Mapped : Value_Array := [others => 0.0];
      begin
         for K in Input'Range loop
            Input (K) := Clip (Values (K), 0.0, 1.0);
         end loop;
         Functions.Evaluate (Tints, Item.Tint, Input, Output);
         for K in Output'Range loop
            Mapped (K) := Output (K);
         end loop;
         return Base_Colour (Item, Tints, Mapped);
      end;
   end To_Colour;

   function Lookup_Colour (Item : Space; Tints : Functions.Store; Index : Natural) return DC.Colour is
      N      : constant Positive := Value_Components (Item);
      I      : constant Natural := Natural'Min (Index, Item.Hival);
      Values : Value_Array := [others => 0.0];
   begin
      for K in 1 .. N loop
         declare
            Low, High : Long_Float;
         begin
            Default_Decode (Item, K, Low, High);
            Values (K) := Low + Long_Float (Item.Lookup (I * N + K)) * (High - Low) / 255.0;
         end;
      end loop;
      return To_Colour (Item, Tints, Values);
   end Lookup_Colour;

   function Initial_Colour (Item : Space; Tints : Functions.Store) return DC.Colour is
   begin
      if Item.Indexed then
         return Lookup_Colour (Item, Tints, 0);
      elsif Item.Pattern and then not Item.Has_Base then
         return DC.Black;
      elsif Item.Tinted > 0 then
         return To_Colour (Item, Tints, [others => 1.0]);   --  every tint 1
      elsif Item.Profile /= Functions.No_Profile then
         --  Black: no colorant in Gray and RGB, K alone in CMYK.
         return Base_Colour (Item, Tints, (if Item.Device = DC.Device_CMYK then [4 => 1.0, others => 0.0]
                                          else [others => 0.0]));
      end if;
      return (case Item.Family is
                 when Device =>
                   (case Item.Device is
                       when DC.Device_Gray => (DC.Device_Gray, [others => 0.0], 1),
                       when DC.Device_RGB  => (DC.Device_RGB, [others => 0.0], 3),
                       when DC.Device_CMYK => (DC.Device_CMYK, [0.0, 0.0, 0.0, 1.0], 4)),
                 when others => Base_Colour (Item, Tints, [others => 0.0]));
   end Initial_Colour;

end Pdflib.Internal.Colour_Spaces;
