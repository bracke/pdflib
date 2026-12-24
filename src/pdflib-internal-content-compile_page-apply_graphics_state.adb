separate (Pdflib.Internal.Content.Compile_Page)
procedure Apply_Graphics_State is
   Dict : Objects.Object;
   Raw  : Objects.Object;
begin
   if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.Name_Object then
      Bad_Operands;
      return;
   end if;
   Resource ("ExtGState", Arg (1), Dict, Raw);
   if Result /= Success then
      return;
   end if;
   if Objects.Kind (Dict) /= Objects.Dictionary_Object then
      Fail (Diag.Resource_Invalid);
      return;
   end if;
   for K in 1 .. Objects.Length (Dict) loop
      declare
         Key   : constant String := Objects.Key_At (Dict, K);
         Value : Objects.Object;
      begin
         Walk.Direct (Objects.Value_At (Dict, K), Value, Result);
         if Result /= Success then
            return;
         end if;
         if Key = "Type" then
            null;
         elsif Key = "LW" then
            if not Objects.Is_Number (Value) or else Objects.Number_Value (Value) < 0.0 then
               Fail (Diag.Resource_Invalid);
               return;
            end if;
            C.GS.Stroke.Width := Objects.Number_Value (Value);
         elsif Key = "LC" or else Key = "LJ" then
            if Objects.Kind (Value) /= Objects.Integer_Object or else Objects.Integer_Value (Value) not in 0 .. 2
            then
               Fail (Diag.Resource_Invalid);
               return;
            end if;
            if Key = "LC" then
               C.GS.Stroke.Cap := DC.Line_Cap'Val (Objects.Integer_Value (Value));
            else
               C.GS.Stroke.Join := DC.Line_Join'Val (Objects.Integer_Value (Value));
            end if;
         elsif Key = "ML" then
            if not Objects.Is_Number (Value) or else Objects.Number_Value (Value) < 1.0 then
               Fail (Diag.Resource_Invalid);
               return;
            end if;
            C.GS.Stroke.Miter_Limit := Objects.Number_Value (Value);
         elsif Key = "D" then
            if Objects.Kind (Value) /= Objects.Array_Object or else Objects.Length (Value) /= 2 then
               Fail (Diag.Resource_Invalid);
               return;
            end if;
            Set_Dash (Objects.Element (Value, 1), Objects.Element (Value, 2));
            if Result /= Success then
               return;
            end if;
         elsif Key = "CA" or else Key = "ca" then
            if not Objects.Is_Number (Value) then
               Fail (Diag.Resource_Invalid);
               return;
            end if;
            if Key = "CA" then
               C.GS.Stroke_Alpha := Clamp (Objects.Number_Value (Value));
            else
               C.GS.Fill_Alpha := Clamp (Objects.Number_Value (Value));
            end if;
         elsif Key = "RI" then
            --  The rendering intent of ICC-based colour (SPECIFICATION D22).
            if Objects.Kind (Value) /= Objects.Name_Object then
               Fail (Diag.Resource_Invalid);
               return;
            end if;
            Set_Intent (ICC.Intent_Of (Objects.Name_Text (Value)));
         elsif Key = "FL" or else Key = "SM" then
            --  Flatness and smoothness are device tolerances; the
            --  renderer uses its own fixed tolerance.
            if not Objects.Is_Number (Value) or else Objects.Number_Value (Value) < 0.0 then
               Fail (Diag.Resource_Invalid);
               return;
            end if;
         elsif Key = "SA" or else Key = "TK" then
            --  Stroke adjustment is a device hint; text knockout only
            --  affects text, which is not painted before phase 8.
            if Objects.Kind (Value) /= Objects.Boolean_Object then
               Fail (Diag.Resource_Invalid);
               return;
            end if;
         elsif Key = "AIS" then
            if Objects.Kind (Value) /= Objects.Boolean_Object then
               Fail (Diag.Resource_Invalid);
               return;
            end if;
            C.GS.Alpha_Shape := Objects.Boolean_Value (Value);
         elsif Key = "OP" or else Key = "op" then
            if Objects.Kind (Value) /= Objects.Boolean_Object then
               Fail (Diag.Resource_Invalid);
               return;
            end if;
            if Objects.Boolean_Value (Value) then
               Later_Phase;   --  overprint changes visible output; not simulated
               if Result /= Success then
                  return;
               end if;
            end if;
         elsif Key = "OPM" then
            if Objects.Kind (Value) /= Objects.Integer_Object or else Objects.Integer_Value (Value) not in 0 .. 1
            then
               Fail (Diag.Resource_Invalid);
               return;
            end if;
         elsif Key = "HT" or else Key = "BG" or else Key = "BG2" or else Key = "UCR" or else Key = "UCR2" then
            --  Halftones, black generation and undercolour removal:
            --  only their defaults are neutral here.
            if not Objects.Is_Name (Value, "Default") then
               Later_Phase;
               if Result /= Success then
                  return;
               end if;
            end if;
         elsif Key = "BM" then
            Set_Blend_Mode (Value);
            if Result /= Success then
               return;
            end if;
         elsif Key = "SMask" then
            if Objects.Is_Name (Value, "None") then
               C.GS.Soft_Mask := 0;
            elsif Objects.Kind (Value) = Objects.Dictionary_Object then
               Set_Soft_Mask (Value);
               if Result /= Success then
                  return;
               end if;
            else
               Fail (Diag.Resource_Invalid);
               return;
            end if;
         elsif Key = "TR" or else Key = "TR2" then
            --  Transfer functions other than the identity change
            --  visible output and are not applied (Type 4 never).
            if not (Objects.Is_Name (Value, "Identity") or else Objects.Is_Name (Value, "Default")) then
               Later_Phase (Diag.Function_Invalid);
               if Result /= Success then
                  return;
               end if;
            end if;
         elsif Key = "Font" then
            --  [font size]: as Tf, with the font by reference.
            if Objects.Kind (Value) /= Objects.Array_Object or else Objects.Length (Value) /= 2
              or else not Objects.Is_Number (Objects.Element (Value, 2))
            then
               Fail (Diag.Resource_Invalid);
               return;
            end if;
            declare
               Font : Objects.Object;
            begin
               Walk.Direct (Objects.Element (Value, 1), Font, Result);
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (Font) /= Objects.Dictionary_Object then
                  Fail (Diag.Resource_Invalid);
                  return;
               end if;
               Select_Font (Font, Objects.Element (Value, 1));
               if Result /= Success then
                  return;
               end if;
               C.GS.Text.Font := DC.No_Name;
               C.GS.Text.Size := Objects.Number_Value (Objects.Element (Value, 2));
            end;
         else
            Op.Note (Diag.Resource_Invalid, Diag.Warning, Local_Offset);
         end if;
      end;
   end loop;
   Result := Success;
end Apply_Graphics_State;
