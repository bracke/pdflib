separate (Pdflib.Internal.Content.Compile_Page)
procedure Set_Black_Generation (Removal : Boolean; Raw : Objects.Object) is
   use type Functions.Function_Id;
   use type DD.Black_Functions;

   Before : constant Diagnostics.Diagnostic_List := Op.Messages.all;
   Size   : constant Byte_Count := Functions.Footprint (Target.Functions);
   Value  : Objects.Object;
   Id     : Functions.Function_Id := Functions.No_Function;

   --  Samples the pair into a new set, or finds the set already made of it.
   procedure Store_Set (Pair : DD.Black_Functions) is
      Item : DD.Black_Set;

      --  The function Id sampled at Transfer_Steps + 1 inputs, clipped to Low .. 1.
      procedure Sample (Id : Functions.Function_Id; Low : Long_Float; Curve : out DD.Transfer_Curve) is
         Output : Functions.Value_Array (1 .. 1);
      begin
         for S in Curve'Range loop
            if Id = Functions.No_Function then
               Curve (S) := 0.0;
            else
               Functions.Evaluate (Target.Functions, Id, [1 => Long_Float (S) / Long_Float (DD.Transfer_Steps)],
                                   Output);
               Curve (S) := Float (Long_Float'Max (Low, Long_Float'Min (1.0, Output (1))));
            end if;
         end loop;
      end Sample;
   begin
      C.GS.Black_Generation := 0;
      if Pair = [Pair'Range => Functions.No_Function] then
         return;
      end if;
      for K in 1 .. Natural (Target.Blacks.Length) loop
         if Target.Blacks (K).Functions = Pair then
            C.GS.Black_Generation := K;
            return;
         end if;
      end loop;
      Reserve (DD.Black_Bytes);
      if Result /= Success then
         return;
      end if;
      Op.Charge (2 * (DD.Transfer_Steps + 1), Result);
      if Result /= Success then
         return;
      end if;
      Item.Functions := Pair;
      Sample (Pair (1), 0.0, Item.Black);
      Sample (Pair (2), -1.0, Item.Removal);
      Target.Blacks.Append (Item);
      C.GS.Black_Generation := Natural (Target.Blacks.Length);
   end Store_Set;
begin
   --  ISO 32000-2 8.4.5 Table 57: BG and UCR are functions of one input and
   --  one output; BG2 and UCR2 may also be /Default, the function in effect at
   --  the start of the page, which is pdflib's device default.
   Walk.Direct (Raw, Value, Result);
   if Result /= Success then
      return;
   end if;
   if not Objects.Is_Name (Value, "Default") then
      if Objects.Kind (Value) not in Objects.Dictionary_Object | Objects.Stream_Object then
         Fail (Diag.Function_Invalid);
         return;
      end if;
      Functions.Parse (Walk, Raw, Target.Functions, 1, 1, Id, Result);
      if Result /= Success then
         --  A Type 4 function is never run (§5): Best_Effort keeps the
         --  default and marks the list incomplete.
         Image_Failed (Before);
         return;
      end if;
      Reserve (Functions.Footprint (Target.Functions) - Size);
      if Result /= Success then
         return;
      end if;
   end if;
   C.GS.Black_Functions ((if Removal then 2 else 1)) := Id;
   Store_Set (C.GS.Black_Functions);
end Set_Black_Generation;
