with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Filters;

package body Pdflib.Internal.Output_Intents is

   use type Objects.Object_Kind;
   use type ICC.Outcome;
   use type Objects.Object_Number;
   use type Objects.Reference;

   procedure Read (Walk : in out Resolver.Traversal; Owner : Objects.Object; Item : out Selection;
                   Result : out Status; Holder : access Cache := null)
   is
      Op      : constant not null access Budgets.Operation := Walk.Op;
      Intents : Objects.Object;

      --  Whether a failure ends the build rather than this profile.
      function Fatal (Value : Status) return Boolean is
        (Value in Cancelled | IO_Error | Resource_Limit_Exceeded | Internal_Error);

      --  The profile outcome of an ICC parse.
      procedure Classify (Outcome : ICC.Outcome; Has_N : Boolean; Value : in out Profile_Outcome) is
      begin
         case Outcome is
            when ICC.Usable =>
               Value.Usable := True;
            when ICC.Mismatch =>
               --  Without /N: an RGB or gray profile, skipped silently.
               Value.Warned := Has_N;
            when ICC.Malformed =>
               Value.Warned := True;
            when ICC.Unsupported =>
               Value.Warned := True;
               Value.Warning := Diagnostics.Colour_Space_Unsupported;
            when ICC.Too_Large =>
               Value.Warned := True;
               Value.Warning := Diagnostics.Limit_Exceeded;
         end case;
      end Classify;

      --  Whether /N is present and is not the integer 4.
      function Not_CMYK (N : Objects.Object) return Boolean is
        (not Objects.Is_Null (N)
         and then (Objects.Kind (N) /= Objects.Integer_Object or else Objects.Integer_Value (N) /= 4));

      --  Tries entry K; Done when it was selected or the build must stop.
      procedure Try (K : Positive; Done : out Boolean) is
         Intent  : Objects.Object;
         Raw     : Objects.Object;
         Stream  : Objects.Object;
         N       : Objects.Object;
         Data    : Byte_Buffers.Owned;
         Value   : Profile_Outcome;
         Ref     : Objects.Reference := (0, 0);
         Keyed   : Boolean;
         Hit     : Boolean := False;
         Outcome : ICC.Outcome := ICC.Malformed;
         Saved   : constant Budgets.Location := Op.Here;
         Before  : constant Diagnostics.Diagnostic_List := Op.Messages.all;
         Number  : Long_Long_Integer := Diagnostics.No_Value;
         Gen     : Long_Long_Integer := Diagnostics.No_Value;

         --  Resolves From into Target; Failed (and Done when fatal, else Result is Success again) on failure.
         procedure Resolve (From : Objects.Object; Target : out Objects.Object; Failed : out Boolean) is
         begin
            Walk.Direct (From, Target, Result);
            Failed := Result /= Success;
            if Failed then
               Done := Fatal (Result);
               Result := (if Done then Result else Success);
            end if;
         end Resolve;

         --  The stream's object identity, for diagnostics and the cache key.
         procedure Identify is
         begin
            if Objects.Stream_Number (Stream) /= 0 then
               Number := Long_Long_Integer (Objects.Stream_Number (Stream));
               Gen := Long_Long_Integer (Objects.Stream_Generation (Stream));
               Ref := (Objects.Stream_Number (Stream), Objects.Stream_Generation (Stream));
            elsif Objects.Kind (Raw) = Objects.Reference_Object then
               Ref := Objects.Reference_Value (Raw);
            end if;
         end Identify;

         --  Decodes and parses the profile stream into Value (kept in the cache when Keyed); Done when fatal.
         procedure Load is
         begin
            if Number /= Diagnostics.No_Value then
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
               Value.Warned := True;
               Value.Warning := (if Result = Unsupported_Feature then Diagnostics.Colour_Space_Unsupported
                                 else Diagnostics.Resource_Invalid);
               Result := Success;
            else
               if not Data.Is_Empty then
                  ICC.Parse (Byte_Buffers.Data (Data) (1 .. Byte_Buffers.Length (Data)), 4,
                             Natural (Op.Profile.Function_Samples), Value.Profile, Outcome);
               end if;
               Classify (Outcome, not Objects.Is_Null (N), Value);
            end if;
            if Keyed then
               Holder.Keep_Profile (Ref, Value);   --  later pages and builds sharing the stream reuse it
            end if;
         end Load;

         Failed : Boolean;
      begin
         Done := False;
         Resolve (Objects.Element (Intents, K), Intent, Failed);
         if Failed then
            return;
         end if;
         if Objects.Kind (Intent) /= Objects.Dictionary_Object then
            Op.Note (Diagnostics.Object_Malformed, Diagnostics.Warning);
            return;
         end if;
         Raw := Objects.Get (Intent, "DestOutputProfile");
         Resolve (Raw, Stream, Failed);
         if Failed then
            return;
         end if;
         if Objects.Kind (Stream) /= Objects.Stream_Object then
            return;   --  no embedded profile (a registry name, or /DestOutputProfileRef, never followed)
         end if;
         Resolve (Objects.Get (Objects.Stream_Dictionary (Stream), "N"), N, Failed);
         if Failed then
            return;
         end if;
         if Not_CMYK (N) then
            return;   --  an RGB or gray output intent: DeviceRGB and DeviceGray keep their meaning
         end if;
         Identify;
         Keyed := Holder /= null and then Ref.Number /= 0;
         if Keyed then
            Holder.Find_Profile (Ref, Hit, Value);
         end if;
         if not Hit then
            Load;
            if Done then
               return;
            end if;
         end if;
         if Value.Usable then
            Item.Found := True;
            Item.Profile := Value.Profile;
            Item.Reference := Ref;
            Done := True;
         elsif Value.Warned then
            Op.Note (Value.Warning, Diagnostics.Warning, Object => Number, Generation => Gen);
         end if;
      end Try;

      Done : Boolean;
   begin
      Item := (others => <>);
      Result := Success;
      if Objects.Kind (Owner) /= Objects.Dictionary_Object or else not Objects.Has_Key (Owner, "OutputIntents")
      then
         return;
      end if;
      Walk.Direct (Objects.Get (Owner, "OutputIntents"), Intents, Result);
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

      procedure Find_Profile (Reference : Objects.Reference; Found : out Boolean; Value : out Profile_Outcome) is
      begin
         Found := False;
         for K in 1 .. Count loop
            if Slots (K).Reference = Reference then
               Found := True;
               Value := Slots (K).Value;
               return;
            end if;
         end loop;
      end Find_Profile;

      procedure Keep_Profile (Reference : Objects.Reference; Value : Profile_Outcome) is
      begin
         for K in 1 .. Count loop
            if Slots (K).Reference = Reference then
               return;
            end if;
         end loop;
         if Count < Max_Profiles then   --  past the bound: not kept, read again when used
            Count := Count + 1;
            Slots (Count) := (Reference, Value);
         end if;
      end Keep_Profile;

      function Profile_Count return Natural is (Count);

   end Cache;

   procedure Obtain (Holder : not null access Cache; Walk : in out Resolver.Traversal; Catalog : Objects.Object;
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
         Read (Walk, Catalog, Item, Result, Holder);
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

   procedure Obtain_Page (Holder : not null access Cache; Walk : in out Resolver.Traversal;
                          Page, Catalog : Objects.Object; Item : out Selection; Result : out Status) is
   begin
      if Objects.Kind (Page) = Objects.Dictionary_Object and then Objects.Has_Key (Page, "OutputIntents") then
         Read (Walk, Page, Item, Result, Holder);
         if Result /= Success or else Item.Found then
            return;
         end if;
         --  No usable CMYK profile among the page's intents: the document's applies (SPECIFICATION D30).
      end if;
      Obtain (Holder, Walk, Catalog, Item, Result);
   end Obtain_Page;

end Pdflib.Internal.Output_Intents;
