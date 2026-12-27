separate (Pdflib.Internal.Content.Compile_Page)
procedure Execute (Code : Operator) is

   --  Operator groups, each executed by one of the procedures below.
   subtype General_State_Operator is Operator range Op_q .. Op_gs;
   subtype Stack_Operator is Operator range Op_q .. Op_cm;
   subtype Line_Operator is Operator range Op_w .. Op_d;
   subtype Rendering_Operator is Operator range Op_ri .. Op_gs;
   subtype Construction_Operator is Operator range Op_m .. Op_re;
   subtype Curve_Operator is Operator range Op_c .. Op_y;
   subtype Painting_Operator is Operator range Op_S_Stroke .. Op_W_Star;
   subtype Text_Operator is Operator range Op_BT .. Op_Double_Quote;
   subtype Position_Operator is Operator range Op_Td .. Op_T_Star;
   subtype Show_Operator is Operator range Op_Tj .. Op_Double_Quote;
   subtype Colour_Operator is Operator range Op_CS_Stroke .. Op_EI;
   subtype Marked_Operator is Operator range Op_BMC .. Op_DP;
   subtype Compatibility_Operator is Operator range Op_BX .. Op_d1;

   --  Context rules (ISO 32000-1 Figure 9). Proceed is False when Code
   --  must not execute: after Bad_Context, or for the accepted lone 'n'.
   procedure Check_Context (Proceed : out Boolean) is
      Allowed : Boolean;
   begin
      case Code is
         when Op_m | Op_re =>
            Allowed := C.Context /= Text_Object;
         when Op_l | Op_c | Op_v | Op_y | Op_h | Op_W_Clip | Op_W_Star =>
            Allowed := C.Context = Path_Object;
         when Op_S_Stroke .. Op_n =>
            if Code = Op_n and then C.Context = Page_Level and then Count = 0 then
               --  'n' with no path object (PGF/TikZ ends pictures so) is
               --  outside ISO 32000's grammar but paints nothing and changes
               --  no state: accepted as a no-op with a warning (ROADMAP B6).
               --  Every other painting operator stays an error here.
               Op.Note (Diag.Operator_Context_Invalid, Diag.Warning, Local_Offset);
               Result := Success;
               Proceed := False;
               return;
            end if;
            Allowed := C.Context = Path_Object;
         when Op_q | Op_Q_Restore | Op_cm | Op_BT | Op_sh | Op_Do | Op_BI | Op_d0 | Op_d1 =>
            Allowed := C.Context = Page_Level;
         when Op_ET | Op_Td | Op_TD_Lead | Op_Tm | Op_T_Star | Op_Tj | Op_TJ_Array | Op_Quote
            | Op_Double_Quote =>
            Allowed := C.Context = Text_Object;
         when others =>
            Allowed := C.Context /= Path_Object;   --  only path construction/painting inside a path object
      end case;
      if not Allowed then
         Bad_Context;
      end if;
      Proceed := Allowed;
   end Check_Context;

   --  q, Q and cm.
   procedure Stack_Or_Matrix (Code : Stack_Operator) is
   begin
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
      end case;
   end Stack_Or_Matrix;

   --  J and j.
   procedure Cap_Or_Join (Code : Line_Operator) is
   begin
      if not Numbers (1) or else not Is_Integral (1) or else Objects.Integer_Value (Arg (1)) not in 0 .. 2 then
         Bad_Operands;
         return;
      end if;
      if Code = Op_J_Cap then
         C.GS.Stroke.Cap := DC.Line_Cap'Val (Objects.Integer_Value (Arg (1)));
      else
         C.GS.Stroke.Join := DC.Line_Join'Val (Objects.Integer_Value (Arg (1)));
      end if;
   end Cap_Or_Join;

   --  w, J, j, M and d.
   procedure Line_Style (Code : Line_Operator) is
   begin
      case Code is
         when Op_w =>
            if not Numbers (1) or else Num (1) < 0.0 then
               Bad_Operands;
               return;
            end if;
            C.GS.Stroke.Width := Num (1);
         when Op_J_Cap | Op_j_Join =>
            Cap_Or_Join (Code);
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
      end case;
   end Line_Style;

   --  ri, i and gs.
   procedure Rendering (Code : Rendering_Operator) is
   begin
      case Code is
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
      end case;
   end Rendering;

   --  The general graphics state operators q .. gs.
   procedure General_State (Code : General_State_Operator) is
   begin
      case Code is
         when Stack_Operator =>
            Stack_Or_Matrix (Code);
         when Line_Operator =>
            Line_Style (Code);
         when Rendering_Operator =>
            Rendering (Code);
      end case;
   end General_State;

   --  c, v and y.
   procedure Curve_Segment (Code : Curve_Operator) is
   begin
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
   end Curve_Segment;

   --  re, after its operands were checked.
   procedure Rectangle_Path is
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
   end Rectangle_Path;

   --  The path construction operators m .. re.
   procedure Path_Construction (Code : Construction_Operator) is
   begin
      case Code is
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
         when Curve_Operator =>
            Curve_Segment (Code);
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
            Rectangle_Path;
      end case;
   end Path_Construction;

   --  The path painting operators S .. n and the clipping operators W, W*.
   procedure Path_Painting (Code : Painting_Operator) is
   begin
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
         when Op_n => Finish_Path (None, DC.Nonzero, False);
         when Op_W_Clip | Op_W_Star => C.Pending := (if Code = Op_W_Star then Clip_Even_Odd else Clip_Nonzero);
      end case;
   end Path_Painting;

   --  BT.
   procedure Begin_Text is
   begin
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
   end Begin_Text;

   --  ET.
   procedure End_Text is
   begin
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
   end End_Text;

   --  Tc, Tw, Tz, TL and Ts.
   procedure Text_Spacing (Code : Text_Operator) is
   begin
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
   end Text_Spacing;

   --  Tr.
   procedure Text_Render is
   begin
      if not Numbers (1) or else not Is_Integral (1) or else Objects.Integer_Value (Arg (1)) not in 0 .. 7 then
         Bad_Operands;
         return;
      end if;
      C.GS.Text.Render_Mode := Natural (Objects.Integer_Value (Arg (1)));
   end Text_Render;

   --  Tf.
   procedure Text_Font is
   begin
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
   end Text_Font;

   --  Td, TD, Tm and T*.
   procedure Text_Position (Code : Position_Operator) is
      Tx, Ty : Long_Float;
   begin
      case Code is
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
      end case;
   end Text_Position;

   --  TJ.
   procedure Show_Array is
   begin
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
                  C.Element := K;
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
   end Show_Array;

   --  Tj, TJ, ' and ".
   procedure Text_Show (Code : Show_Operator) is
   begin
      C.Element := 1;
      case Code is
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
            Show_Array;
      end case;
   end Text_Show;

   --  The text operators BT .. ".
   procedure Text_Group (Code : Text_Operator) is
   begin
      case Code is
         when Op_BT =>
            Begin_Text;
         when Op_ET =>
            End_Text;
         when Op_Tc | Op_Tw | Op_Tz | Op_TL | Op_Ts =>
            Text_Spacing (Code);
         when Op_Tr =>
            Text_Render;
         when Op_Tf =>
            Text_Font;
         when Position_Operator =>
            Text_Position (Code);
         when Show_Operator =>
            Text_Show (Code);
      end case;
   end Text_Group;

   --  The colour operators CS .. k, sh, Do and the inline image operators.
   procedure Colour_Or_Object (Code : Colour_Operator) is
   begin
      case Code is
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
      end case;
   end Colour_Or_Object;

   --  BMC and MP.
   procedure Marked_Without_Properties (Code : Marked_Operator) is
   begin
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
   end Marked_Without_Properties;

   --  Decides the visibility of an optional content BDC with the properties Raw.
   --  Result /= Success when the operator fails.
   procedure Check_Visibility (Code : Marked_Operator; Raw : Objects.Object; Outcome : out Optional_Content.Decision)
   is
   begin
      Outcome := (Optional_Content.Shown, 0);
      if Objects.Is_Name (Arg (1), "OC") and then Code = Op_BDC and then C.Hidden_At = 0 then
         Decide_Visibility (Raw, Outcome);
      end if;
   end Check_Visibility;

   --  Opens the marked-content sequence of a BDC with the given properties:
   --  hidden content paints nothing up to its EMC, and content that usage
   --  application decides is painted under its condition (SPECIFICATION D34).
   procedure Begin_Properties (Properties : Objects.Object; Outcome : Optional_Content.Decision) is
      Saved : constant Natural := C.Condition;
   begin
      if C.Marked >= Natural (Op.Profile.Marked_Content_Depth) then
         Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
         return;
      end if;
      C.Marked := C.Marked + 1;
      if Outcome.Kind = Optional_Content.Hidden then
         C.Hidden_At := C.Marked;
      elsif Outcome.Kind = Optional_Content.Depends then
         Enter_Condition (Outcome.Condition);
         if Result /= Success then
            return;
         end if;
      end if;
      Open_Mark (Properties);
      if Result = Success and then Outcome.Kind = Optional_Content.Depends and then not C.Marks.Is_Empty then
         C.Marks.Reference (C.Marks.Last_Index).Restores := True;
         C.Marks.Reference (C.Marks.Last_Index).Saved_Condition := Saved;
      end if;
   end Begin_Properties;

   --  BDC and DP.
   procedure Marked_With_Properties (Code : Marked_Operator) is
   begin
      if Count /= 2 or else Objects.Kind (Arg (1)) /= Objects.Name_Object
        or else Objects.Kind (Arg (2)) not in Objects.Name_Object | Objects.Dictionary_Object
      then
         Bad_Operands;
         return;
      end if;
      declare
         Properties : Objects.Object := Arg (2);
         Raw        : Objects.Object := Arg (2);
         Visible    : Optional_Content.Decision;
      begin
         if Objects.Kind (Arg (2)) = Objects.Name_Object then
            Resource ("Properties", Arg (2), Properties, Raw);
            if Result /= Success then
               return;
            end if;
         end if;
         Check_Visibility (Code, Raw, Visible);
         if Result /= Success then
            return;
         end if;
         if Code = Op_BDC then
            Begin_Properties (Properties, Visible);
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
   end Marked_With_Properties;

   --  EMC.
   procedure End_Marked is
   begin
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
         if C.Marks.Last_Element.Restores then
            C.Condition := C.Marks.Last_Element.Saved_Condition;
         end if;
         C.Marks.Delete_Last;
      end if;
      Emit (Base_Command (DC.End_Marked_Content));
   end End_Marked;

   --  The marked-content operators BMC .. DP.
   procedure Marked_Content (Code : Marked_Operator) is
   begin
      case Code is
         when Op_BMC | Op_MP =>
            Marked_Without_Properties (Code);
         when Op_BDC | Op_DP =>
            if C.Log /= null and then C.Sub.Is_Empty and then C.In_Glyph = 0 and then Natural (C.Operands.Length) = 2
              and then Objects.Kind (Arg (2)) = Objects.Dictionary_Object
              and then (Objects.Has_Key (Arg (2), "ActualText") or else Objects.Has_Key (Arg (2), "Alt")
                        or else Objects.Has_Key (Arg (2), "E"))
            then
               C.Log.Hits.Append
                 (Redaction_Log.Hit'(Kind     => Redaction_Log.Marked_Text,
                                     Stream   => C.Form,
                                     Op_First => C.Op_First,
                                     Op_Last  => C.Op_Last,
                                     Element  => (if Code = Op_BDC then 1 else 0),
                                     others   => <>));
            end if;
            Marked_With_Properties (Code);
         when Op_EMC =>
            End_Marked;
      end case;
   end Marked_Content;

   --  d0 and d1, Type3 glyph operators: only as the first operator of a glyph procedure.
   procedure Glyph_Setter (Code : Compatibility_Operator) is
   begin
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
   end Glyph_Setter;

   --  BX, EX, d0 and d1.
   procedure Compatibility_Or_Glyph (Code : Compatibility_Operator) is
   begin
      case Code is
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
            Glyph_Setter (Code);
      end case;
   end Compatibility_Or_Glyph;

   Proceed : Boolean;
begin
   Result := Success;
   Check_Context (Proceed);
   if not Proceed then
      return;
   end if;
   case Code is
      when General_State_Operator =>
         General_State (Code);
      when Construction_Operator =>
         Path_Construction (Code);
      when Painting_Operator =>
         Path_Painting (Code);
      when Text_Operator =>
         Text_Group (Code);
      when Colour_Operator =>
         Colour_Or_Object (Code);
      when Marked_Operator =>
         Marked_Content (Code);
      when Compatibility_Operator =>
         Compatibility_Or_Glyph (Code);
   end case;
end Execute;
