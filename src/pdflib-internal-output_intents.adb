with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Filters;

package body Pdflib.Internal.Output_Intents is

   use type Objects.Object_Kind;
   use type ICC.Outcome;
   use type Objects.Object_Number;

   procedure Read (Walk : in out Resolver.Traversal; Catalog : Objects.Object; Item : out Selection;
                   Result : out Status)
   is
      Op      : constant not null access Budgets.Operation := Walk.Op;
      Intents : Objects.Object;

      --  Whether a failure ends the build rather than this profile.
      function Fatal (Value : Status) return Boolean is
        (Value in Cancelled | IO_Error | Resource_Limit_Exceeded | Internal_Error);

      --  Tries entry K; Done when it was selected or the build must stop.
      procedure Try (K : Positive; Done : out Boolean) is
         Intent  : Objects.Object;
         Raw     : Objects.Object;
         Stream  : Objects.Object;
         N       : Objects.Object;
         Data    : Byte_Buffers.Owned;
         Profile : ICC.Profile;
         Outcome : ICC.Outcome := ICC.Malformed;
         Saved   : constant Budgets.Location := Op.Here;
         Before  : constant Diagnostics.Diagnostic_List := Op.Messages.all;
         Number  : Long_Long_Integer := Diagnostics.No_Value;
         Gen     : Long_Long_Integer := Diagnostics.No_Value;
      begin
         Done := False;
         Walk.Direct (Objects.Element (Intents, K), Intent, Result);
         if Result /= Success then
            Done := Fatal (Result);
            Result := (if Done then Result else Success);
            return;
         end if;
         if Objects.Kind (Intent) /= Objects.Dictionary_Object then
            Op.Note (Diagnostics.Object_Malformed, Diagnostics.Warning);
            return;
         end if;
         Raw := Objects.Get (Intent, "DestOutputProfile");
         Walk.Direct (Raw, Stream, Result);
         if Result /= Success then
            Done := Fatal (Result);
            Result := (if Done then Result else Success);
            return;
         end if;
         if Objects.Kind (Stream) /= Objects.Stream_Object then
            return;   --  no embedded profile (a registry name, or /DestOutputProfileRef, never followed)
         end if;
         Walk.Direct (Objects.Get (Objects.Stream_Dictionary (Stream), "N"), N, Result);
         if Result /= Success then
            Done := Fatal (Result);
            Result := (if Done then Result else Success);
            return;
         end if;
         if not Objects.Is_Null (N)
           and then (Objects.Kind (N) /= Objects.Integer_Object or else Objects.Integer_Value (N) /= 4)
         then
            return;   --  an RGB or gray output intent: DeviceRGB and DeviceGray keep their meaning
         end if;
         if Objects.Stream_Number (Stream) /= 0 then
            Number := Long_Long_Integer (Objects.Stream_Number (Stream));
            Gen := Long_Long_Integer (Objects.Stream_Generation (Stream));
            Op.Set_Object (Number, Gen);
         end if;
         Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Stream, Data, Result);
         Op.Set_Location (Saved);
         if Result /= Success then
            if Fatal (Result) then
               Done := True;
               return;
            end if;
            --  An undecodable profile only loses the conversion.
            Op.Messages.all := Before;
            Op.Note ((if Result = Unsupported_Feature then Diagnostics.Colour_Space_Unsupported
                      else Diagnostics.Resource_Invalid), Diagnostics.Warning, Object => Number, Generation => Gen);
            Result := Success;
            return;
         end if;
         if not Data.Is_Empty then
            ICC.Parse (Byte_Buffers.Data (Data) (1 .. Byte_Buffers.Length (Data)), 4,
                       Natural (Op.Profile.Function_Samples), Profile, Outcome);
         end if;
         case Outcome is
            when ICC.Usable =>
               Item.Found := True;
               Item.Profile := Profile;
               Item.Reference :=
                 (if Objects.Kind (Raw) = Objects.Reference_Object then Objects.Reference_Value (Raw) else (0, 0));
               Done := True;
            when ICC.Mismatch =>
               if not Objects.Is_Null (N) then
                  Op.Note (Diagnostics.Resource_Invalid, Diagnostics.Warning, Object => Number, Generation => Gen);
               end if;   --  without /N: an RGB or gray profile, skipped silently
            when ICC.Malformed =>
               Op.Note (Diagnostics.Resource_Invalid, Diagnostics.Warning, Object => Number, Generation => Gen);
            when ICC.Unsupported =>
               Op.Note (Diagnostics.Colour_Space_Unsupported, Diagnostics.Warning, Object => Number,
                        Generation => Gen);
            when ICC.Too_Large =>
               Op.Note (Diagnostics.Limit_Exceeded, Diagnostics.Warning, Object => Number, Generation => Gen);
         end case;
      end Try;

      Done : Boolean;
   begin
      Item := (others => <>);
      Result := Success;
      if Objects.Kind (Catalog) /= Objects.Dictionary_Object or else not Objects.Has_Key (Catalog, "OutputIntents")
      then
         return;
      end if;
      Walk.Direct (Objects.Get (Catalog, "OutputIntents"), Intents, Result);
      if Result /= Success then
         if not Fatal (Result) then
            Result := Success;
         end if;
         return;
      end if;
      if Objects.Kind (Intents) /= Objects.Array_Object then
         Op.Note (Diagnostics.Object_Malformed, Diagnostics.Warning);
         return;
      end if;
      for K in 1 .. Natural'Min (Objects.Length (Intents), Max_Entries) loop
         Try (K, Done);
         exit when Done;
      end loop;
   end Read;

   protected body Cache is

      function Is_Kept return Boolean is (Kept);

      procedure Get (Item : out Selection; Messages : out Diagnostics.Diagnostic_List) is
      begin
         Item := Value;
         Messages := Notes;
      end Get;

      procedure Keep (Item : Selection; Messages : Diagnostics.Diagnostic_List) is
      begin
         if not Kept then
            Kept := True;
            Value := Item;
            Notes := Messages;
         end if;
      end Keep;

   end Cache;

   procedure Obtain (Holder : in out Cache; Walk : in out Resolver.Traversal; Catalog : Objects.Object;
                     Item : out Selection; Result : out Status)
   is
      Op    : constant not null access Budgets.Operation := Walk.Op;
      Notes : Diagnostics.Diagnostic_List;
   begin
      Result := Success;
      if Holder.Is_Kept then
         Holder.Get (Item, Notes);
         Op.Messages.Append (Notes);   --  the same warnings as the reading
         return;
      end if;
      declare
         Before : constant Diagnostics.Diagnostic_List := Op.Messages.all;
      begin
         Op.Messages.Clear;
         Read (Walk, Catalog, Item, Result);
         Notes := Op.Messages.all;
         Op.Messages.all := Before;
         Op.Messages.Append (Notes);
      end;
      if Result /= Success then
         return;   --  not kept: a later build reads again
      end if;
      Holder.Keep (Item, Notes);
      Holder.Get (Item, Notes);   --  a concurrent first reading may have been kept instead: the same outcome
   end Obtain;

end Pdflib.Internal.Output_Intents;
