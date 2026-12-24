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

   type Name_Access is access constant String;

   Cyan_Name    : aliased constant String := "Cyan";
   Magenta_Name : aliased constant String := "Magenta";
   Yellow_Name  : aliased constant String := "Yellow";
   Black_Name   : aliased constant String := "Black";

   --  The process colorants, by plate.
   Process_Names : constant array (1 .. 4) of Name_Access :=
     [Cyan_Name'Access, Magenta_Name'Access, Yellow_Name'Access, Black_Name'Access];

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

      --  WhitePoint (required, Y = 1) and BlackPoint (optional, below the white point).
      procedure Read_White_Black (Dict : Objects.Object) is
         Values : Matrix_Values;
      begin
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
      end Read_White_Black;

      --  CalGray /Gamma: a number in (0, 100].
      procedure Read_Gray_Gamma (Dict : Objects.Object) is
         V : Objects.Object;
      begin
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
      end Read_Gray_Gamma;

      --  CalRGB /Gamma (three numbers in (0, 100]) and /Matrix.
      procedure Read_RGB_Parameters (Dict : Objects.Object) is
         Values : Matrix_Values;
      begin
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
      end Read_RGB_Parameters;

      --  Lab /Range: two ordered pairs.
      procedure Read_Lab_Range (Dict : Objects.Object) is
         Values : Matrix_Values;
      begin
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
      end Read_Lab_Range;

      --  CalGray, CalRGB or Lab parameters.
      procedure Calibrated (Family : Family_Kind; Raw : Objects.Object) is
         Dict   : Objects.Object;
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
         Read_White_Black (Dict);
         if Result /= Success then
            return;
         end if;
         case Family is
            when Cal_Gray =>
               Read_Gray_Gamma (Dict);
            when Cal_RGB =>
               Read_RGB_Parameters (Dict);
            when Lab =>
               Read_Lab_Range (Dict);
            when Device =>
               null;
         end case;
         --  Every step leaves Result as Success unless it failed.
      end Calibrated;

      --  Whether Direct names a family that needs parameters (it is then malformed alone).
      function Parameterised_Family (Direct : Objects.Object) return Boolean is
        (Objects.Is_Name (Direct, "CalGray") or else Objects.Is_Name (Direct, "CalRGB")
         or else Objects.Is_Name (Direct, "Lab") or else Objects.Is_Name (Direct, "Indexed")
         or else Objects.Is_Name (Direct, "ICCBased") or else Objects.Is_Name (Direct, "Separation")
         or else Objects.Is_Name (Direct, "DeviceN"));

      --  The device space for 1, 3 or 4 components.
      function Device_For (Channels : Long_Long_Integer) return DC.Colour_Space_Kind is
        (case Channels is
            when 1 => DC.Device_Gray, when 3 => DC.Device_RGB, when others => DC.Device_CMYK);

      --  Whether [Family ...] of Length entries is a CalGray, CalRGB or Lab space.
      function Is_Calibrated (Family : Objects.Object; Length : Natural) return Boolean is
        (Length = 2
         and then (Objects.Is_Name (Family, "CalGray") or else Objects.Is_Name (Family, "CalRGB")
                   or else Objects.Is_Name (Family, "Lab")));

      --  The calibrated family Family names.
      function Calibrated_Family (Family : Objects.Object) return Family_Kind is
        (if Objects.Is_Name (Family, "CalGray") then Cal_Gray
         elsif Objects.Is_Name (Family, "CalRGB") then Cal_RGB else Lab);

      --  Whether [Family ...] of Length entries is an Indexed space where one is allowed.
      function Is_Indexed (Family : Objects.Object; Length : Natural; Allow_Indexed : Boolean) return Boolean is
        (Allow_Indexed
         and then (Objects.Is_Name (Family, "Indexed") or else (Inline and then Objects.Is_Name (Family, "I")))
         and then Length = 4);

      --  Whether [Family ...] of Length entries is a Separation or DeviceN space.
      function Is_Tinted (Family : Objects.Object; Length : Natural) return Boolean is
        ((Objects.Is_Name (Family, "Separation") and then Length = 4)
         or else (Objects.Is_Name (Family, "DeviceN") and then Length in 4 | 5));

      --  Resolves a non-Indexed, non-Pattern space into Item.
      procedure Base (Raw : Objects.Object; Depth : Natural; Allow_Indexed : Boolean; Allow_Pat : Boolean) is
         Direct : Objects.Object;

         --  A device family, with its Default override when defaults apply.
         procedure Set_Device (Kind : DC.Colour_Space_Kind) is
         begin
            Item.Family := Device;
            Item.Device := Kind;
            if Use_Defaults then
               Apply_Default (Walk, Kind, Resources, Tints, Item, Result);
            else
               Result := Success;
            end if;
         end Set_Device;

         --  A name: a device family, Pattern, or a ColorSpace resource.
         procedure Named is
            Kind  : DC.Colour_Space_Kind;
            Group : Objects.Object;
         begin
            if Device_Of (Objects.Name_Text (Direct), Inline, Kind) then
               Set_Device (Kind);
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
            if Parameterised_Family (Direct) then
               Fail;   --  these families need parameters
               return;
            end if;
            --  A resource name.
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
         end Named;

         --  [Family] alone: a device family or Pattern.
         procedure Single (Family : Objects.Object) is
            Kind : DC.Colour_Space_Kind;
         begin
            if Device_Of (Objects.Name_Text (Family), Inline, Kind) then
               Set_Device (Kind);
            elsif Objects.Is_Name (Family, "Pattern") and then Allow_Pat then
               Item.Pattern := True;
               Result := Success;
            else
               Fail;
            end if;
         end Single;

         --  [/Pattern base]: uncoloured patterns, with the underlying space (not Pattern, not Indexed).
         procedure Pattern_Space is
         begin
            if not Allow_Pat then
               Fail;
               return;
            end if;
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
         end Pattern_Space;

         --  An ICCBased /Alternate: a space of the same component count, not a special family.
         procedure Read_Alternate (Dict : Objects.Object) is
            Saved : constant Positive := Base_Components (Item);
         begin
            Base (Objects.Get (Dict, "Alternate"), Depth + 1, False, False);
            if Result /= Success then
               return;
            end if;
            if Base_Components (Item) /= Saved or else Is_Special (Item) then
               Fail;   --  alternate with a different component count
            end if;
         end Read_Alternate;

         --  Decodes and parses the ICC profile Stream, adding it to the store when usable (Id).
         procedure Load_Profile
           (Stream    : Objects.Object;
            Channels  : Positive;
            Reference : Objects.Reference;
            Id        : in out Functions.Profile_Id)
         is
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
               when ICC.Unsupported =>
                  Op.Note (Diagnostics.Colour_Space_Unsupported, Diagnostics.Warning);
               when ICC.Malformed | ICC.Mismatch =>
                  Op.Note (Diagnostics.Resource_Invalid, Diagnostics.Warning);
            end case;
         end Load_Profile;

         --  The profile itself, read once per store; applied, the alternate is not used.
         procedure Use_Profile (Stream : Objects.Object; Channels : Positive) is
            Raw       : constant Objects.Object := Objects.Element (Direct, 2);
            Reference : constant Objects.Reference :=
              (if Objects.Kind (Raw) = Objects.Reference_Object then Objects.Reference_Value (Raw)
               else (0, 0));
            Id        : Functions.Profile_Id := Functions.Find_Profile (Tints, Reference, Channels);
         begin
            if Id = Functions.No_Profile then
               Load_Profile (Stream, Channels, Reference, Id);
               if Result /= Success then
                  return;
               end if;
            end if;
            if Id /= Functions.No_Profile then
               --  Applied: the alternate is not used.
               Item := (others => <>);
               Item.Device := Device_For (Long_Long_Integer (Channels));
               Item.Profile := Id;
            else
               Item.ICC := True;
            end if;
         end Use_Profile;

         --  [/ICCBased stream].
         procedure ICC_Based is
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
            Item.Device := Device_For (Objects.Integer_Value (N));
            if Objects.Has_Key (Dict, "Alternate") then
               Read_Alternate (Dict);
               if Result /= Success then
                  return;
               end if;
            end if;
            Use_Profile (Stream, Natural (Objects.Integer_Value (N)));
            if Result /= Success then
               return;
            end if;
            Result := Success;
         end ICC_Based;

         --  The Indexed lookup Table (a string or a stream) of at least Needed bytes.
         procedure Read_Lookup (Table : Objects.Object; Needed : Natural) is
         begin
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
         end Read_Lookup;

         --  [/Indexed base hival lookup].
         procedure Indexed_Space is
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
            Read_Lookup (Table, Needed);
         end Indexed_Space;

         --  The overprint plate of colorant Name (a name object; SPECIFICATION D33).
         function Code_Of (Name : Objects.Object) return Colorant_Code is
            Text  : constant String := Objects.Name_Text (Name);
            Plate : Natural;
         begin
            if Text = "None" then
               return No_Colorant;
            elsif Text = "All" then
               return All_Colorants;
            end if;
            for K in Process_Names'Range loop
               if Text = Process_Names (K).all then
                  return Colorant_Code (K);
               end if;
            end loop;
            Functions.Find_Spot (Tints, Text, Plate);
            return (if Plate = 0 then Unplated else First_Spot + Colorant_Code (Plate) - 1);
         end Code_Of;

         --  DeviceN colorant Names (an array of names, at most Max_Components) and the optional attributes.
         procedure Read_Colorants
           (Names : Objects.Object; Count, Marking : in out Natural; Codes : in out Colorant_Codes) is
            Extra : Objects.Object;
         begin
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
                  if K <= Max_Components then
                     Codes (K) := Code_Of (Name);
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
               end if;
            end if;
         end Read_Colorants;

         --  [/Separation name alternate tint] or [/DeviceN [names] alternate tint attributes?]
         procedure Tinted_Space (Family : Objects.Object) is
            Names   : Objects.Object;
            Count   : Natural := 1;
            Marking : Natural := 0;   --  colorants other than /None
            Codes   : Colorant_Codes := [others => No_Colorant];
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
               Codes (1) := Code_Of (Names);
            else
               Read_Colorants (Names, Count, Marking, Codes);
               if Result /= Success then
                  return;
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
            Item.Colorants := Codes;
         end Tinted_Space;

         --  [Family ...]: dispatches on the family name and the array length.
         procedure Family_Array is
            Family : Objects.Object;
            Length : constant Natural := Objects.Length (Direct);
         begin
            Walk.Direct (Objects.Element (Direct, 1), Family, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Family) /= Objects.Name_Object then
               Fail;
               return;
            end if;
            if Length = 1 then
               Single (Family);
            elsif Is_Calibrated (Family, Length) then
               Calibrated (Calibrated_Family (Family), Objects.Element (Direct, 2));
            elsif Objects.Is_Name (Family, "Pattern") and then Length = 2 then
               Pattern_Space;
            elsif Objects.Is_Name (Family, "ICCBased") and then Length = 2 then
               ICC_Based;
            elsif Is_Indexed (Family, Length, Allow_Indexed) then
               Indexed_Space;
            elsif Is_Tinted (Family, Length) then
               Tinted_Space (Family);
            else
               Fail;   --  malformed, nested Indexed, or an unknown family
            end if;
         end Family_Array;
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
            Named;
            return;
         end if;
         if Objects.Kind (Direct) /= Objects.Array_Object or else Objects.Length (Direct) = 0 then
            Fail;
            return;
         end if;
         Family_Array;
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

   --  Samples the appearance of the spot plates Item's tints name that have none yet (SPECIFICATION D33):
   --  the colour of the tint alone, every other component 0, as the renderer shows it in sRGB.
   --  Samples the appearance of the spot plates Item's tints name that have none yet (SPECIFICATION D33).
   procedure Sample_Spots (Tints : in out Functions.Store; Item : Space) is separate;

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
         Sample_Spots (Tints, Item);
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
         Sample_Spots (Tints, Item);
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

   function Index_Values (Item : Space; Index : Natural) return Value_Array is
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
      return Values;
   end Index_Values;

   function Lookup_Colour (Item : Space; Tints : Functions.Store; Index : Natural) return DC.Colour is
     (To_Colour (Item, Tints, Index_Values (Item, Index)));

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
