separate (Pdflib.Internal.Content.Compile_Page)
procedure Apply_State_Dictionary (Dict : Objects.Object; Entries : State_Entries := All_Entries) is

   --  /LC and /LJ.
   procedure Cap_Join_Entry (Key : String; Value : Objects.Object) is
   begin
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
   end Cap_Join_Entry;

   --  /LW, /LC, /LJ, /ML and /D.
   procedure Line_Entry (Key : String; Value : Objects.Object) is
   begin
      if Key = "LW" then
         if not Objects.Is_Number (Value) or else Objects.Number_Value (Value) < 0.0 then
            Fail (Diag.Resource_Invalid);
            return;
         end if;
         C.GS.Stroke.Width := Objects.Number_Value (Value);
      elsif Key in "LC" | "LJ" then
         Cap_Join_Entry (Key, Value);
      elsif Key = "ML" then
         if not Objects.Is_Number (Value) or else Objects.Number_Value (Value) < 1.0 then
            Fail (Diag.Resource_Invalid);
            return;
         end if;
         C.GS.Stroke.Miter_Limit := Objects.Number_Value (Value);
      else
         if Objects.Kind (Value) /= Objects.Array_Object or else Objects.Length (Value) /= 2 then
            Fail (Diag.Resource_Invalid);
            return;
         end if;
         Set_Dash (Objects.Element (Value, 1), Objects.Element (Value, 2));
      end if;
   end Line_Entry;

   --  /SMask.
   procedure Soft_Mask_Entry (Value : Objects.Object) is
   begin
      if Objects.Is_Name (Value, "None") then
         C.GS.Soft_Mask := 0;
      elsif Objects.Kind (Value) = Objects.Dictionary_Object then
         Set_Soft_Mask (Value);
      else
         Fail (Diag.Resource_Invalid);
      end if;
   end Soft_Mask_Entry;

   --  /CA, /ca, /RI, /AIS, /BM and /SMask.
   procedure Colour_Entry (Key : String; Value : Objects.Object) is
   begin
      if Key in "CA" | "ca" then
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
      elsif Key = "AIS" then
         if Objects.Kind (Value) /= Objects.Boolean_Object then
            Fail (Diag.Resource_Invalid);
            return;
         end if;
         C.GS.Alpha_Shape := Objects.Boolean_Value (Value);
      elsif Key = "BM" then
         Set_Blend_Mode (Value);
      else
         Soft_Mask_Entry (Value);
      end if;
   end Colour_Entry;

   --  /FL, /SM, /SA and /TK: checked, without effect here; /OPM: the overprint mode (SPECIFICATION D33).
   procedure Tolerance_Entry (Key : String; Value : Objects.Object) is
   begin
      if Key in "FL" | "SM" then
         --  Flatness and smoothness are device tolerances; the
         --  renderer uses its own fixed tolerance.
         if not Objects.Is_Number (Value) or else Objects.Number_Value (Value) < 0.0 then
            Fail (Diag.Resource_Invalid);
         end if;
      elsif Key in "SA" | "TK" then
         --  Stroke adjustment is a device hint; text knockout only
         --  affects text, which is not painted before phase 8.
         if Objects.Kind (Value) /= Objects.Boolean_Object then
            Fail (Diag.Resource_Invalid);
         end if;
      else
         if Objects.Kind (Value) /= Objects.Integer_Object or else Objects.Integer_Value (Value) not in 0 .. 1
         then
            Fail (Diag.Resource_Invalid);
            return;
         end if;
         C.GS.Nonzero_Overprint := Objects.Integer_Value (Value) = 1;
      end if;
   end Tolerance_Entry;

   --  /OP and /op: the overprint parameters, simulated by the renderer
   --  (SPECIFICATION D33); /op defaults to /OP when absent (ISO 32000-2
   --  Table 57). /HT: only its default is neutral. /BG, /BG2, /UCR, /UCR2 set
   --  black generation and undercolour removal (BG2 and UCR2 take precedence);
   --  /TR and /TR2 set the transfer function.
   procedure Output_Entry (Key : String; Value : Objects.Object) is
   begin
      if Key in "OP" | "op" then
         if Objects.Kind (Value) /= Objects.Boolean_Object then
            Fail (Diag.Resource_Invalid);
            return;
         end if;
         if Key = "op" then
            C.GS.Fill_Overprint := Objects.Boolean_Value (Value);
         else
            C.GS.Stroke_Overprint := Objects.Boolean_Value (Value);
            if not Objects.Has_Key (Dict, "op") then
               C.GS.Fill_Overprint := Objects.Boolean_Value (Value);
            end if;
         end if;
      elsif Key = "HT" then
         --  Halftones: only the default is neutral here.
         if not Objects.Is_Name (Value, "Default") then
            Later_Phase;
         end if;
      elsif Key in "BG2" | "UCR2" or else (Key in "BG" | "UCR" and then not Objects.Has_Key (Dict, Key & "2")) then
         Set_Black_Generation (Key (Key'First) = 'U', Objects.Get (Dict, Key));
      elsif Key = "TR2" or else not Objects.Has_Key (Dict, "TR2") then
         --  Transfer functions (SPECIFICATION D32); TR2 takes precedence over TR.
         Set_Transfer (Objects.Get (Dict, Key));
      end if;
   end Output_Entry;

   --  /Font [font size]: as Tf, with the font by reference.
   procedure Font_Entry_Of (Value : Objects.Object) is
      Font : Objects.Object;
   begin
      if Objects.Kind (Value) /= Objects.Array_Object or else Objects.Length (Value) /= 2
        or else not Objects.Is_Number (Objects.Element (Value, 2))
      then
         Fail (Diag.Resource_Invalid);
         return;
      end if;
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
   end Font_Entry_Of;

   --  Whether Key is skipped for Entries: a shading pattern's dictionary sets only
   --  what affects how its colour is painted (not the shape: line, font and
   --  tolerance entries), and only the opacity and overprint of its own side.
   function Skipped (Key : String) return Boolean is
     (case Entries is
         when All_Entries => False,
         when Fill_Paint => Key in "LW" | "LC" | "LJ" | "ML" | "D" | "Font" | "FL" | "SM" | "SA" | "TK"
                                 | "CA" | "OP",
         when Stroke_Paint => Key in "LW" | "LC" | "LJ" | "ML" | "D" | "Font" | "FL" | "SM" | "SA" | "TK"
                                   | "ca" | "op");

   --  Applies one entry of the ExtGState dictionary; Result /= Success when it fails.
   procedure Apply_Entry (Key : String; Value : Objects.Object) is
   begin
      if Key = "Type" or else Skipped (Key) then
         null;
      elsif Key in "LW" | "LC" | "LJ" | "ML" | "D" then
         Line_Entry (Key, Value);
      elsif Key in "CA" | "ca" | "RI" | "AIS" | "BM" | "SMask" then
         Colour_Entry (Key, Value);
      elsif Key in "FL" | "SM" | "SA" | "TK" | "OPM" then
         Tolerance_Entry (Key, Value);
      elsif Key in "OP" | "op" | "HT" | "BG" | "BG2" | "UCR" | "UCR2" | "TR" | "TR2" then
         Output_Entry (Key, Value);
      elsif Key = "Font" then
         Font_Entry_Of (Value);
      else
         Op.Note (Diag.Resource_Invalid, Diag.Warning, Local_Offset);
      end if;
   end Apply_Entry;
begin
   for K in 1 .. Objects.Length (Dict) loop
      declare
         Key   : constant String := Objects.Key_At (Dict, K);
         Value : Objects.Object;
      begin
         Walk.Direct (Objects.Value_At (Dict, K), Value, Result);
         if Result /= Success then
            return;
         end if;
         Apply_Entry (Key, Value);
         if Result /= Success then
            return;
         end if;
      end;
   end loop;
   Result := Success;
end Apply_State_Dictionary;
