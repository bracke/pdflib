separate (Pdflib.Internal.Content.Compile_Page)
procedure Set_Transfer (Raw : Objects.Object) is
   use type Functions.Function_Id;
   use type DD.Transfer_Functions;

   Before : constant Diagnostics.Diagnostic_List := Op.Messages.all;
   Value  : Objects.Object;
   Ids    : DD.Transfer_Functions := [others => Functions.No_Function];

   --  One transfer function: a function of one input and one output, or the
   --  name Identity.
   procedure Parse_One (Item : Objects.Object; Id : out Functions.Function_Id) is
      Direct : Objects.Object;
      Size   : constant Byte_Count := Functions.Footprint (Target.Functions);
   begin
      Id := Functions.No_Function;
      Walk.Direct (Item, Direct, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Is_Name (Direct, "Identity") then
         return;
      end if;
      if Objects.Kind (Direct) not in Objects.Dictionary_Object | Objects.Stream_Object then
         Fail (Diag.Function_Invalid);
         return;
      end if;
      Functions.Parse (Walk, Item, Target.Functions, 1, 1, Id, Result);
      if Result /= Success then
         return;
      end if;
      Reserve (Functions.Footprint (Target.Functions) - Size);
   end Parse_One;

   --  The functions of Value: one for every component, or an array of four
   --  (red, green, blue, gray; an RGB device uses the first three).
   procedure Parse_All is
   begin
      if Objects.Kind (Value) = Objects.Array_Object then
         if Objects.Length (Value) /= 4 then
            Fail (Diag.Function_Invalid);
            return;
         end if;
         for K in 1 .. 4 loop
            declare
               Id : Functions.Function_Id;
            begin
               Parse_One (Objects.Element (Value, K), Id);   --  the gray function is checked, not used
               if Result /= Success then
                  return;
               end if;
               if K <= 3 then
                  Ids (K) := Id;
               end if;
            end;
         end loop;
      else
         Parse_One (Raw, Ids (1));
         Ids := [others => Ids (1)];
      end if;
   end Parse_All;

   --  Samples the functions into a new set, or finds the set already made of them.
   procedure Store_Set is
      Item : DD.Transfer_Set;
   begin
      for K in 1 .. Natural (Target.Transfers.Length) loop
         if Target.Transfers (K).Functions = Ids then
            C.GS.Transfer := K;
            return;
         end if;
      end loop;
      Reserve (DD.Transfer_Bytes);
      if Result /= Success then
         return;
      end if;
      Op.Charge (3 * (DD.Transfer_Steps + 1), Result);
      if Result /= Success then
         return;
      end if;
      Item.Functions := Ids;
      for Channel in Item.Curves'Range loop
         for S in DD.Transfer_Curve'Range loop
            if Ids (Channel) = Functions.No_Function then
               Item.Curves (Channel) (S) := Float (S) / Float (DD.Transfer_Steps);
            else
               declare
                  Output : Functions.Value_Array (1 .. 1);
               begin
                  Functions.Evaluate
                    (Target.Functions, Ids (Channel), [1 => Long_Float (S) / Long_Float (DD.Transfer_Steps)], Output);
                  Item.Curves (Channel) (S) := Float (Long_Float'Max (0.0, Long_Float'Min (1.0, Output (1))));
               end;
            end if;
         end loop;
      end loop;
      Target.Transfers.Append (Item);
      C.GS.Transfer := Natural (Target.Transfers.Length);
   end Store_Set;
begin
   Walk.Direct (Raw, Value, Result);
   if Result /= Success then
      return;
   end if;
   C.GS.Transfer := 0;
   --  Default (TR2) is the transfer in effect at the start of the page,
   --  which is the identity for pdflib's output device.
   if Objects.Is_Name (Value, "Identity") or else Objects.Is_Name (Value, "Default") then
      return;
   end if;
   if Objects.Kind (Value) not in Objects.Array_Object | Objects.Dictionary_Object | Objects.Stream_Object then
      Fail (Diag.Function_Invalid);
      return;
   end if;
   Parse_All;
   if Result /= Success then
      --  A Type 4 function is never run (§5): Best_Effort keeps the
      --  identity and marks the list incomplete.
      Image_Failed (Before);
      return;
   end if;
   if Ids /= [Ids'Range => Functions.No_Function] then
      Store_Set;
   end if;
end Set_Transfer;
