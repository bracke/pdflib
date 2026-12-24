separate (Pdflib.Internal.Content.Compile_Page)
procedure Execute (Code : Operator) is
   Tx, Ty : Long_Float;
begin
   Result := Success;
   --  Context rules (ISO 32000-1 Figure 9).
   case Code is
      when Op_m | Op_re =>
         if C.Context = Text_Object then
            Bad_Context;
            return;
         end if;
      when Op_l | Op_c | Op_v | Op_y | Op_h | Op_W_Clip | Op_W_Star =>
         if C.Context /= Path_Object then
            Bad_Context;
            return;
         end if;
      when Op_S_Stroke .. Op_n =>
         if Code = Op_n and then C.Context = Page_Level and then Count = 0 then
            --  'n' with no path object (PGF/TikZ ends pictures so) is
            --  outside ISO 32000's grammar but paints nothing and changes
            --  no state: accepted as a no-op with a warning (ROADMAP B6).
            --  Every other painting operator stays an error here.
            Op.Note (Diag.Operator_Context_Invalid, Diag.Warning, Local_Offset);
            Result := Success;
            return;
         elsif C.Context /= Path_Object then
            Bad_Context;
            return;
         end if;
      when Op_q | Op_Q_Restore | Op_cm | Op_BT | Op_sh | Op_Do | Op_BI | Op_d0 | Op_d1 =>
         if C.Context /= Page_Level then
            Bad_Context;
            return;
         end if;
      when Op_ET | Op_Td | Op_TD_Lead | Op_Tm | Op_T_Star | Op_Tj | Op_TJ_Array | Op_Quote
         | Op_Double_Quote =>
         if C.Context /= Text_Object then
            Bad_Context;
            return;
         end if;
      when others =>
         if C.Context = Path_Object then
            Bad_Context;   --  only path construction/painting inside a path object
            return;
         end if;
   end case;

   case Code is
      when Op_q =>
         if Count /= 0 then
            Bad_Operands;
            return;
         end if;
         Push_State;
      when Op_Q_Restore =>
         if Count /= 0 then
            Bad_Operands;
            return;
         end if;
         if Natural (C.Stack.Length) <= C.Base then   --  underflow, also below a form's entry
            Fail (Diag.Graphics_State_Unbalanced);
            return;
         end if;
         Pop_State;
      when Op_cm =>
         if not Coordinates (6) then
            return;
         end if;
         C.GS.CTM := Geometry.Multiply (Matrix_Operands, C.GS.CTM);
         if not Bounded (C.GS.CTM) then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
         end if;
      when Op_w =>
         if not Numbers (1) or else Num (1) < 0.0 then
            Bad_Operands;
            return;
         end if;
         C.GS.Stroke.Width := Num (1);
      when Op_J_Cap | Op_j_Join =>
         if not Numbers (1) or else not Is_Integral (1) or else Objects.Integer_Value (Arg (1)) not in 0 .. 2 then
            Bad_Operands;
            return;
         end if;
         if Code = Op_J_Cap then
            C.GS.Stroke.Cap := DC.Line_Cap'Val (Objects.Integer_Value (Arg (1)));
         else
            C.GS.Stroke.Join := DC.Line_Join'Val (Objects.Integer_Value (Arg (1)));
         end if;
      when Op_M_Miter =>
         if not Numbers (1) or else Num (1) < 1.0 then
            Bad_Operands;
            return;
         end if;
         C.GS.Stroke.Miter_Limit := Num (1);
      when Op_d =>
         if Count /= 2 then
            Bad_Operands;
            return;
         end if;
         Set_Dash (Arg (1), Arg (2));
      when Op_ri =>
         if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.Name_Object then
            Bad_Operands;
         else
            Set_Intent (ICC.Intent_Of (Objects.Name_Text (Arg (1))));
         end if;
      when Op_i =>
         if not Numbers (1) or else Num (1) < 0.0 or else Num (1) > 100.0 then
            Bad_Operands;
         end if;
      when Op_gs =>
         Apply_Graphics_State;
      when Op_m =>
         if not Coordinates (2) then
            return;
         end if;
         C.Context := Path_Object;
         C.Current := (Num (1), Num (2));
         C.Start := C.Current;
         C.Has_Current := True;
         Add_Segment ((DC.Move_To, C.Current, others => <>));
      when Op_l =>
         if not C.Has_Current then
            Bad_Operands;
            return;
         elsif not Coordinates (2) then
            return;
         end if;
         C.Current := (Num (1), Num (2));
         Add_Segment ((DC.Line_To, C.Current, others => <>));
      when Op_c | Op_v | Op_y =>
         if not C.Has_Current then
            Bad_Operands;
            return;
         elsif not Coordinates (if Code = Op_c then 6 else 4) then
            return;
         end if;
         declare
            P1, P2, P3 : Geometry.Point;
         begin
            case Code is
               when Op_c =>
                  P1 := (Num (1), Num (2));
                  P2 := (Num (3), Num (4));
                  P3 := (Num (5), Num (6));
               when Op_v =>   --  first control point is the current point
                  P1 := C.Current;
                  P2 := (Num (1), Num (2));
                  P3 := (Num (3), Num (4));
               when others => --  y: second control point is the end point
                  P1 := (Num (1), Num (2));
                  P2 := (Num (3), Num (4));
                  P3 := P2;
            end case;
            C.Current := P3;
            Add_Segment ((DC.Curve_To, P1, P2, P3));
         end;
      when Op_h =>
         if Count /= 0 then
            Bad_Operands;
            return;
         end if;
         if C.Has_Current then
            Add_Segment ((Kind => DC.Close_Path, others => <>));
            C.Current := C.Start;
         end if;
      when Op_re =>
         if not Coordinates (4) then
            return;
         end if;
         declare
            X : constant Long_Float := Num (1);
            Y : constant Long_Float := Num (2);
            W : constant Long_Float := Num (3);
            H : constant Long_Float := Num (4);
         begin
            --  m, l, l, l, h with the orientation of the signed sizes.
            C.Context := Path_Object;
            Add_Segment ((DC.Move_To, (X, Y), others => <>));
            Add_Segment ((DC.Line_To, (X + W, Y), others => <>));
            Add_Segment ((DC.Line_To, (X + W, Y + H), others => <>));
            Add_Segment ((DC.Line_To, (X, Y + H), others => <>));
            Add_Segment ((Kind => DC.Close_Path, others => <>));
            C.Current := (X, Y);
            C.Start := C.Current;
            C.Has_Current := True;
         end;
      when Op_S_Stroke .. Op_n =>
         if Count /= 0 then
            Bad_Operands;
            return;
         end if;
         case Code is
            when Op_S_Stroke => Finish_Path (Stroke, DC.Nonzero, False);
            when Op_s_Close_Stroke => Finish_Path (Stroke, DC.Nonzero, True);
            when Op_f | Op_F_Fill => Finish_Path (Fill, DC.Nonzero, False);
            when Op_f_Star => Finish_Path (Fill, DC.Even_Odd, False);
            when Op_B_Fill_Stroke => Finish_Path (Fill_Stroke, DC.Nonzero, False);
            when Op_B_Star => Finish_Path (Fill_Stroke, DC.Even_Odd, False);
            when Op_b_Close => Finish_Path (Fill_Stroke, DC.Nonzero, True);
            when Op_b_Star_Close => Finish_Path (Fill_Stroke, DC.Even_Odd, True);
            when others => Finish_Path (None, DC.Nonzero, False);
         end case;
      when Op_W_Clip | Op_W_Star =>
         if Count /= 0 then
            Bad_Operands;
            return;
         end if;
         C.Pending := (if Code = Op_W_Star then Clip_Even_Odd else Clip_Nonzero);
      when Op_BT =>
         if Count /= 0 then
            Bad_Operands;
            return;
         end if;
         C.Context := Text_Object;
         C.Text_Matrix := Geometry.Identity;
         C.Line_Matrix := Geometry.Identity;
         C.Matrix_Known := True;
         C.Text_Clip.Clear;
         C.Clip_Text := False;
      when Op_ET =>
         if Count /= 0 then
            Bad_Operands;
            return;
         end if;
         C.Context := Page_Level;
         if C.Clip_Text then
            --  The accumulated glyph outlines become the clip (§9.3.6).
            declare
               Stored : DC.Item_Range;
               Item   : DC.Command;
            begin
               Store_Segments (C.Text_Clip, Stored);
               if Result /= Success then
                  return;
               end if;
               Item := Base_Command (DC.Push_Clip);
               Item.Path := Stored;
               Item.Rule := DC.Nonzero;
               Emit (Item);
               if Result /= Success then
                  return;
               end if;
               C.GS.Clips := C.GS.Clips + 1;
               C.Text_Clip.Clear;
               C.Clip_Text := False;
            end;
         end if;
      when Op_Tc | Op_Tw | Op_Tz | Op_TL | Op_Ts =>
         if not Numbers (1) then
            Bad_Operands;
            return;
         end if;
         case Code is
            when Op_Tc => C.GS.Text.Character_Spacing := Num (1);
            when Op_Tw => C.GS.Text.Word_Spacing := Num (1);
            when Op_Tz => C.GS.Text.Horizontal_Scale := Num (1);
            when Op_TL => C.GS.Text.Leading := Num (1);
            when others => C.GS.Text.Rise := Num (1);
         end case;
      when Op_Tr =>
         if not Numbers (1) or else not Is_Integral (1) or else Objects.Integer_Value (Arg (1)) not in 0 .. 7 then
            Bad_Operands;
            return;
         end if;
         C.GS.Text.Render_Mode := Natural (Objects.Integer_Value (Arg (1)));
      when Op_Tf =>
         if Count /= 2 or else Objects.Kind (Arg (1)) /= Objects.Name_Object
           or else not Objects.Is_Number (Arg (2))
         then
            Bad_Operands;
            return;
         end if;
         declare
            Font, Raw : Objects.Object;
         begin
            Resource ("Font", Arg (1), Font, Raw);
            if Result /= Success then
               return;
            end if;
            C.GS.Text.Font := Add_Name (Objects.Name_Text (Arg (1)));
            C.GS.Text.Size := Num (2);
            Select_Font (Font, Raw);
         end;
      when Op_Td | Op_TD_Lead =>
         if not Numbers (2) then
            Bad_Operands;
            return;
         end if;
         Tx := Num (1);
         Ty := Num (2);
         if Code = Op_TD_Lead then
            C.GS.Text.Leading := -Ty;
         end if;
         Next_Line (Tx, Ty);
      when Op_Tm =>
         if not Numbers (6) then
            Bad_Operands;
            return;
         end if;
         C.Line_Matrix := Matrix_Operands;
         C.Text_Matrix := C.Line_Matrix;
         C.Matrix_Known := True;
      when Op_T_Star =>
         if Count /= 0 then
            Bad_Operands;
            return;
         end if;
         Next_Line (0.0, -C.GS.Text.Leading);
      when Op_Tj | Op_Quote =>
         if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.String_Object then
            Bad_Operands;
            return;
         end if;
         if Code = Op_Quote then
            Next_Line (0.0, -C.GS.Text.Leading);
         end if;
         Show (Objects.Bytes (Arg (1)), 0.0);
      when Op_Double_Quote =>
         if Count /= 3 or else not Objects.Is_Number (Arg (1)) or else not Objects.Is_Number (Arg (2))
           or else Objects.Kind (Arg (3)) /= Objects.String_Object
         then
            Bad_Operands;
            return;
         end if;
         C.GS.Text.Word_Spacing := Num (1);
         C.GS.Text.Character_Spacing := Num (2);
         Next_Line (0.0, -C.GS.Text.Leading);
         Show (Objects.Bytes (Arg (3)), 0.0);
      when Op_TJ_Array =>
         if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.Array_Object then
            Bad_Operands;
            return;
         end if;
         declare
            Items  : constant Objects.Object := Arg (1);
            Adjust : Long_Float := 0.0;
         begin
            for K in 1 .. Objects.Length (Items) loop
               declare
                  E : constant Objects.Object := Objects.Element (Items, K);
               begin
                  if Objects.Is_Number (E) then
                     Adjust := Adjust + Objects.Number_Value (E);
                  elsif Objects.Kind (E) = Objects.String_Object then
                     Show (Objects.Bytes (E), Adjust);
                     if Result /= Success then
                        return;
                     end if;
                     Adjust := 0.0;
                  else
                     Bad_Operands;
                     return;
                  end if;
               end;
            end loop;
            if Adjust /= 0.0 then
               C.Matrix_Known := False;
            end if;
         end;
      when Op_CS_Stroke | Op_cs =>
         Set_Colour_Space (Code = Op_CS_Stroke);
      when Op_SC_Stroke | Op_sc | Op_SCN_Stroke | Op_scn =>
         declare
            Stroking : constant Boolean := Code in Op_SC_Stroke | Op_SCN_Stroke;
         begin
            Set_Space_Colour (Stroking, Code in Op_SCN_Stroke | Op_scn);
         end;
      when Op_G_Stroke | Op_g =>
         Set_Device_Colour (DC.Device_Gray, Code = Op_G_Stroke);
      when Op_RG_Stroke | Op_rg =>
         Set_Device_Colour (DC.Device_RGB, Code = Op_RG_Stroke);
      when Op_K_Stroke | Op_k =>
         Set_Device_Colour (DC.Device_CMYK, Code = Op_K_Stroke);
      when Op_sh =>
         if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.Name_Object then
            Bad_Operands;
            return;
         end if;
         Paint_Shading;
      when Op_Do =>
         Draw_XObject;
      when Op_BI =>
         null;   --  handled by Inline_Image, which needs the lexer
      when Op_ID | Op_EI =>
         Fail (Diag.Image_Invalid);   --  only valid inside BI ... EI
      when Op_BMC | Op_MP =>
         if Count /= 1 or else Objects.Kind (Arg (1)) /= Objects.Name_Object then
            Bad_Operands;
            return;
         end if;
         if Code = Op_BMC then
            if C.Marked >= Natural (Op.Profile.Marked_Content_Depth) then
               Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
               return;
            end if;
            C.Marked := C.Marked + 1;
            C.Marks.Append (Mark'(Language => Current_Language, others => <>));
         end if;
         declare
            Item : DC.Command :=
              Base_Command (if Code = Op_BMC then DC.Begin_Marked_Content else DC.Marked_Point);
         begin
            Item.Tag := Add_Name (Objects.Name_Text (Arg (1)));
            Emit (Item);
         end;
      when Op_BDC | Op_DP =>
         if Count /= 2 or else Objects.Kind (Arg (1)) /= Objects.Name_Object
           or else Objects.Kind (Arg (2)) not in Objects.Name_Object | Objects.Dictionary_Object
         then
            Bad_Operands;
            return;
         end if;
         declare
            Properties : Objects.Object := Arg (2);
            Raw        : Objects.Object := Arg (2);
            Visible    : Boolean := True;
         begin
            if Objects.Kind (Arg (2)) = Objects.Name_Object then
               Resource ("Properties", Arg (2), Properties, Raw);
               if Result /= Success then
                  return;
               end if;
            end if;
            if Objects.Is_Name (Arg (1), "OC") and then Code = Op_BDC and then C.Hidden_At = 0 then
               Optional_Content.Is_Visible (Walk, C.Visibility, Raw, Visible, Result);
               if Result /= Success then
                  if Result = Unsupported_Feature and then C.Mode = Best_Effort then
                     --  Undecidable visibility: the content is omitted, never shown by default.
                     Later_Phase (Diag.Optional_Content_Unsupported);
                     Visible := False;
                  else
                     return;
                  end if;
               end if;
            end if;
            if Code = Op_BDC then
               if C.Marked >= Natural (Op.Profile.Marked_Content_Depth) then
                  Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
                  return;
               end if;
               C.Marked := C.Marked + 1;
               if not Visible then
                  C.Hidden_At := C.Marked;
               end if;
               Open_Mark (Properties);
               if Result /= Success then
                  return;
               end if;
            end if;
         end;
         declare
            Item : DC.Command :=
              Base_Command (if Code = Op_BDC then DC.Begin_Marked_Content else DC.Marked_Point);
         begin
            Item.Tag := Add_Name (Objects.Name_Text (Arg (1)));
            Emit (Item);
         end;
      when Op_EMC =>
         if Count /= 0 then
            Bad_Operands;
            return;
         end if;
         if C.Marked = 0 then
            Fail (Diag.Graphics_State_Unbalanced);
            return;
         end if;
         if C.Hidden_At = C.Marked then
            C.Hidden_At := 0;
         end if;
         C.Marked := C.Marked - 1;
         if not C.Marks.Is_Empty then
            C.Marks.Delete_Last;
         end if;
         Emit (Base_Command (DC.End_Marked_Content));
      when Op_BX =>
         if Count /= 0 then
            Bad_Operands;
            return;
         end if;
         C.Compat := C.Compat + 1;
      when Op_EX =>
         if Count /= 0 then
            Bad_Operands;
            return;
         end if;
         if C.Compat = 0 then
            Fail (Diag.Graphics_State_Unbalanced);
            return;
         end if;
         C.Compat := C.Compat - 1;
      when Op_d0 | Op_d1 =>
         --  Type3 glyph operators: only as the first operator of a glyph procedure.
         if not C.Expect_Setter then
            Bad_Context;
            return;
         end if;
         C.Expect_Setter := False;
         if not Numbers (if Code = Op_d0 then 2 else 6) then
            Bad_Operands;
            return;
         end if;
         if Code = Op_d1 then
            if not (for all K in 3 .. 6 => Small (Num (K))) then
               Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
               return;
            end if;
            C.Uncoloured_Glyph := C.Uncoloured_Glyph + 1;
            C.Glyph_Box := Geometry.Normalize (Num (3), Num (4), Num (5), Num (6));
            C.Has_Glyph_Box := True;
         end if;
   end case;
end Execute;
