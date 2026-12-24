separate (Pdflib.Internal.Content.Compile_Page)
procedure Use_Pattern (Name : Objects.Object; Stroking : Boolean; Values : CS.Value_Array) is
   Value   : Objects.Object;
   Raw     : Objects.Object;
   Dict    : Objects.Object;
   Kind    : Objects.Object;
   Item    : DD.Pattern;
   Matrix  : Geometry.Matrix;
   Space   : constant CS.Space := (if Stroking then C.GS.Stroke_Space else C.GS.Fill_Space);
begin
   Resource ("Pattern", Name, Value, Raw);
   if Result /= Success then
      return;
   end if;
   if Objects.Kind (Value) = Objects.Stream_Object then
      Dict := Objects.Stream_Dictionary (Value);
   elsif Objects.Kind (Value) = Objects.Dictionary_Object then
      Dict := Value;
   else
      Fail (Diag.Pattern_Invalid);
      return;
   end if;
   Walk.Direct (Objects.Get (Dict, "PatternType"), Kind, Result);
   if Result /= Success then
      return;
   end if;
   if not Matrix_Entry (Dict, "Matrix", Matrix) then
      return;
   end if;
   Item.Matrix := Geometry.Multiply (Matrix, C.Default_Space);
   if not Bounded (Item.Matrix) then
      Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
      return;
   end if;
   if Objects.Kind (Kind) = Objects.Integer_Object and then Objects.Integer_Value (Kind) = 1 then
      declare
         Paint  : Objects.Object;
         Tiling : Objects.Object;
         Step   : Objects.Object;
      begin
         if Objects.Kind (Value) /= Objects.Stream_Object or else Objects.Kind (Raw) /= Objects.Reference_Object
         then
            Fail (Diag.Pattern_Invalid);
            return;
         end if;
         Walk.Direct (Objects.Get (Dict, "PaintType"), Paint, Result);
         if Result = Success then
            Walk.Direct (Objects.Get (Dict, "TilingType"), Tiling, Result);
         end if;
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Paint) /= Objects.Integer_Object or else Objects.Integer_Value (Paint) not in 1 .. 2
           or else Objects.Kind (Tiling) /= Objects.Integer_Object
           or else Objects.Integer_Value (Tiling) not in 1 .. 3
         then
            Fail (Diag.Pattern_Invalid);
            return;
         end if;
         Item.Kind := DD.Tiling;
         Item.Uncoloured := Objects.Integer_Value (Paint) = 2;
         if not Box_Entry (Dict, "BBox", Item.BBox) then
            return;
         end if;
         if Item.BBox (1) = Item.BBox (3) or else Item.BBox (2) = Item.BBox (4) then
            Fail (Diag.Pattern_Invalid);
            return;
         end if;
         for Key in 1 .. 2 loop
            Walk.Direct (Objects.Get (Dict, (if Key = 1 then "XStep" else "YStep")), Step, Result);
            if Result /= Success then
               return;
            end if;
            if not Objects.Is_Number (Step) or else Objects.Number_Value (Step) = 0.0
              or else not Small (Objects.Number_Value (Step))
            then
               Fail (Diag.Pattern_Invalid);
               return;
            end if;
            if Key = 1 then
               Item.X_Step := Objects.Number_Value (Step);
            else
               Item.Y_Step := Objects.Number_Value (Step);
            end if;
         end loop;
         if Item.Uncoloured and then not Space.Has_Base then
            Fail (Diag.Pattern_Invalid);   --  an uncoloured pattern needs [/Pattern base]
            return;
         end if;
         --  TilingType 1 .. 3 differ only in device-pixel spacing
         --  adjustments; cells are placed exactly at the steps.
         Compile_Program (Objects.Reference_Value (Raw).Number, Value, Geometry.Identity, False,
                          Item.Uncoloured, Item.Program);
         if Result /= Success then
            return;
         end if;
      end;
   elsif Objects.Kind (Kind) = Objects.Integer_Object and then Objects.Integer_Value (Kind) = 2 then
      declare
         State : Objects.Object;
      begin
         Item.Kind := DD.Shaded;
         Walk.Direct (Objects.Get (Dict, "ExtGState"), State, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (State) = Objects.Dictionary_Object and then Objects.Length (State) > 0 then
            Later_Phase;   --  graphics state of shading patterns: not supported in V1
            if Result /= Success then
               return;
            end if;
         end if;
         if not Objects.Has_Key (Dict, "Shading") then
            Fail (Diag.Pattern_Invalid);
            return;
         end if;
         Store_Shading (Objects.Get (Dict, "Shading"), Item.Shading);
         if Result /= Success then
            return;
         end if;
      end;
   else
      Fail (Diag.Pattern_Invalid);
      return;
   end if;
   Reserve (256);
   if Result /= Success then
      return;
   end if;
   Target.Patterns.Append (Item);
   declare
      Colour : constant DC.Colour :=
        (if Space.Has_Base then CS.To_Colour (Under_Intent (Space), Target.Functions, Values) else DC.Black);
   begin
      if Stroking then
         C.GS.Stroke_Pattern := Natural (Target.Patterns.Length);
         C.GS.Stroke_Colour := Colour;
         C.GS.Stroke_Source := (Kind => From_Pattern, Values => Values, Index => 0);
      else
         C.GS.Fill_Pattern := Natural (Target.Patterns.Length);
         C.GS.Fill_Colour := Colour;
         C.GS.Fill_Source := (Kind => From_Pattern, Values => Values, Index => 0);
      end if;
   end;
   Result := Success;
end Use_Pattern;
