separate (Pdflib.Internal.Content.Compile_Page)
procedure Annotation (Position : Positive; Value : Objects.Object) is
   Dict    : Objects.Object;
   Kind_Name : Objects.Object;
   Flags   : Long_Long_Integer := 0;
   AP      : Objects.Object;
   Normal  : Objects.Object;
   Raw     : Objects.Object;
   Stream  : Objects.Object;
   --  An appearance drawn from the annotation's own entries (Appearances).
   Synthetic           : Boolean := False;
   Generated           : Ada.Strings.Unbounded.Unbounded_String;
   Generated_Resources : Objects.Object;

   --  Actions are recognized and never run.
   procedure Note_Actions is
      Action : Objects.Object;
      Kind   : Objects.Object;
   begin
      if Objects.Has_Key (Dict, "AA") then
         Op.Note (Diag.Active_Content_Present, Diag.Warning, Arguments => [1 => Long_Long_Integer (Position)]);
         Op.Messages.Flag (Diag.Active_Content_Ignored);
      end if;
      Walk.Direct (Objects.Get (Dict, "A"), Action, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Action) = Objects.Dictionary_Object then
         Walk.Direct (Objects.Get (Action, "S"), Kind, Result);
         if Result = Success and then not (Objects.Is_Name (Kind, "GoTo") or else Objects.Is_Name (Kind, "URI"))
         then
            Op.Note (Diag.Active_Content_Present, Diag.Warning, Arguments => [1 => Long_Long_Integer (Position)]);
            Op.Messages.Flag (Diag.Active_Content_Ignored);
         end if;
      end if;
   end Note_Actions;

   --  Reads the annotation dictionary, its subtype and flags and notes its
   --  actions. Proceed is False when the annotation is not drawn.
   procedure Read_Annotation (Proceed : out Boolean) is
   begin
      Proceed := False;
      Walk.Direct (Value, Dict, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Dict) /= Objects.Dictionary_Object then
         Op.Note (Diag.Object_Malformed, Diag.Warning, Arguments => [1 => Long_Long_Integer (Position)]);
         return;
      end if;
      Walk.Direct (Objects.Get (Dict, "Subtype"), Kind_Name, Result);
      if Result /= Success then
         return;
      end if;
      declare
         F : Objects.Object;
      begin
         Walk.Direct (Objects.Get (Dict, "F"), F, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (F) = Objects.Integer_Object and then Objects.Integer_Value (F) >= 0 then
            Flags := Objects.Integer_Value (F) mod 2 ** 32;
         elsif not Objects.Is_Null (F) then
            Op.Note (Diag.Object_Malformed, Diag.Warning, Arguments => [1 => Long_Long_Integer (Position)]);
         end if;
      end;
      Note_Actions;
      if Result /= Success then
         return;
      end if;
      Proceed := True;
   end Read_Annotation;

   --  Whether the flags or the subtype hide the annotation for the intent.
   function Hidden_By_Flags return Boolean is
     (Objects.Is_Name (Kind_Name, "Popup") or else Has_Flag (Flags, Flag_Hidden)
      or else (Intent = Optional_Content.View and then Has_Flag (Flags, Flag_No_View))
      or else (Intent = Optional_Content.Print and then not Has_Flag (Flags, Flag_Print))
      or else (Has_Flag (Flags, Flag_Invisible)
               and then not (Objects.Kind (Kind_Name) = Objects.Name_Object
                             and then Is_Standard (Objects.Name_Text (Kind_Name)))));

   --  Proceed is False when the annotation's optional content hides it
   --  (Result tells whether that is a failure); an annotation that usage
   --  application decides is painted under its condition (SPECIFICATION D34).
   procedure Annotation_Visible (Proceed : out Boolean) is
      Outcome : Optional_Content.Decision;
   begin
      Proceed := True;
      if Objects.Has_Key (Dict, "OC") then
         Decide_Visibility (Objects.Get (Dict, "OC"), Outcome);
         Proceed := Result = Success and then Outcome.Kind /= Optional_Content.Hidden;
         if Proceed and then Outcome.Kind = Optional_Content.Depends then
            Enter_Condition (Outcome.Condition);
            Proceed := Result = Success;
         end if;
      end if;
   end Annotation_Visible;

   --  The normal appearance, selected by /AS when it is a state dictionary.
   --  Proceed is False when nothing is drawn.
   procedure Select_Appearance (Proceed : out Boolean) is
   begin
      Proceed := False;
      Walk.Direct (Objects.Get (Dict, "AP"), AP, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (AP) = Objects.Dictionary_Object then
         Raw := Objects.Get (AP, "N");
         Walk.Direct (Raw, Normal, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Normal) = Objects.Dictionary_Object then
            declare
               State : Objects.Object;
            begin
               Walk.Direct (Objects.Get (Dict, "AS"), State, Result);
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (State) /= Objects.Name_Object then
                  Missing_Appearance;   --  a state dictionary needs /AS
                  return;
               end if;
               if not Objects.Has_Key (Normal, Objects.Name_Text (State)) then
                  return;   --  no appearance for this state: nothing is drawn
               end if;
               Raw := Objects.Get (Normal, Objects.Name_Text (State));
               Walk.Direct (Raw, Stream, Result);
               if Result /= Success then
                  return;
               end if;
            end;
         else
            Stream := Normal;
         end if;
      end if;
      Proceed := True;
   end Select_Appearance;

   --  Synthesizes the appearance from the annotation's own entries.
   --  Proceed is False when nothing is drawn.
   procedure Synthesize (Proceed : out Boolean) is
      Kind : Appearances.Outcome;
   begin
      Proceed := False;
      Appearances.Synthesize
        (Walk, Dict, (if Objects.Kind (Kind_Name) = Objects.Name_Object then Objects.Name_Text (Kind_Name)
                      else ""),
         Catalog, Natural (Op.Profile.Path_Segments), Magnitude, Generated, Generated_Resources, Kind, Result);
      if Result /= Success then
         return;
      end if;
      case Kind is
         when Appearances.Drawn =>
            null;
         when Appearances.Nothing =>
            return;   --  transparent colours or no width: nothing to draw
         when Appearances.Unavailable =>
            Missing_Appearance;   --  what Appearances does not draw
            return;
         when Appearances.Malformed =>
            Op.Note (Diag.Object_Malformed, Diag.Warning, Arguments => [1 => Long_Long_Integer (Position)]);
            return;
         when Appearances.Too_Large =>
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
      end case;
      Proceed := True;
   end Synthesize;

   --  Paints the selected or synthesized appearance; in Best_Effort a
   --  failure drops this annotation only.
   procedure Paint_Appearance is
      Saved_Length   : constant Natural := Natural (Target.Commands.Length);
      Saved_Clusters : constant Ada.Containers.Count_Type := Target.Clusters.Length;
      Saved_Spans    : constant Ada.Containers.Count_Type := Target.Spans.Length;
      Saved_Messages : constant Diagnostics.Diagnostic_List := Op.Messages.all;
      --  NoZoom is applied when rendering, about Anchor; NoRotate here.
      Fixed_Size     : constant Boolean := Has_Flag (Flags, Flag_No_Zoom);
      Corner         : constant Geometry.Point := Upper_Left (Dict);
      Anchor         : constant Geometry.Point := Geometry.Apply (To_Canonical, Corner);
      Placement      : constant Geometry.Matrix :=
        (if Rotated and then Has_Flag (Flags, Flag_No_Rotate) then Unrotated (Corner) else To_Canonical);

      --  Runs the synthesized appearance, which is in default user space.
      procedure Paint_Generated is
         Item    : DC.Command;
         Builder : Byte_Buffers.Builder;
         Buffer  : Byte_Buffers.Owned;
         Bytes   : Sources.Source;
         Text    : constant String := Ada.Strings.Unbounded.To_String (Generated);
      begin
         Builder.Start (Op.all'Unchecked_Access, Op.Profile.Total_Decoded_Bytes);
         Builder.Append ([for Ch of Text => Byte (Character'Pos (Ch))], Result);
         if Result /= Success then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
         end if;
         Builder.Finish (Buffer, Result);
         if Result /= Success then
            return;
         end if;
         Byte_Buffers.Give_To_Source (Buffer, Bytes);
         C.GS := (others => <>);
         C.GS.CTM := Placement;
         C.Resources := Objects.Null_Value;
         C.Default_Space := Placement;
         Item := Base_Command (DC.Begin_Annotation);
         Item.Annotation := Position;
         Item.Fixed_Size := Fixed_Size;
         Item.Anchor := Anchor;
         Emit (Item);
         if Result = Success then
            Run (Bytes, Generated_Resources,
                 (if Objects.Kind (Value) = Objects.Reference_Object
                  then Natural (Objects.Reference_Value (Value).Number) else 0));
         end if;
         if Result = Success then
            Item := Base_Command (DC.End_Annotation);
            Item.Annotation := Position;
            Emit (Item);
         end if;
      end Paint_Generated;

      --  Maps the appearance's transformed bounding box onto /Rect.
      procedure Paint is
         Rect, Box : DD.Box_Values;
         Matrix    : Geometry.Matrix;
         Form_Dict : constant Objects.Object := Objects.Stream_Dictionary (Stream);
         Corners   : array (1 .. 4) of Geometry.Point;
         Low, High : Geometry.Point;
      begin
         if not Box_Entry (Dict, "Rect", Rect) or else not Box_Entry (Form_Dict, "BBox", Box)
           or else not Matrix_Entry (Form_Dict, "Matrix", Matrix)
         then
            return;
         end if;
         Corners := [Geometry.Apply (Matrix, (Box (1), Box (2))), Geometry.Apply (Matrix, (Box (3), Box (2))),
                     Geometry.Apply (Matrix, (Box (3), Box (4))), Geometry.Apply (Matrix, (Box (1), Box (4)))];
         Low := Corners (1);
         High := Corners (1);
         for P of Corners loop
            Low := (Long_Float'Min (Low.X, P.X), Long_Float'Min (Low.Y, P.Y));
            High := (Long_Float'Max (High.X, P.X), Long_Float'Max (High.Y, P.Y));
         end loop;
         declare
            R  : constant Geometry.Rectangle := Geometry.Normalize (Rect (1), Rect (2), Rect (3), Rect (4));
            BW : constant Long_Float := High.X - Low.X;
            BH : constant Long_Float := High.Y - Low.Y;
         begin
            if BW <= 0.0 or else BH <= 0.0 or else R.Upper_Right.X <= R.Lower_Left.X
              or else R.Upper_Right.Y <= R.Lower_Left.Y
            then
               return;   --  empty appearance or rectangle: nothing to draw
            end if;
            declare
               SX : constant Long_Float := (R.Upper_Right.X - R.Lower_Left.X) / BW;
               SY : constant Long_Float := (R.Upper_Right.Y - R.Lower_Left.Y) / BH;
               A  : constant Geometry.Matrix :=
                 (A => SX, B => 0.0, C => 0.0, D => SY,
                  E => R.Lower_Left.X - SX * Low.X, F => R.Lower_Left.Y - SY * Low.Y);
               Item : DC.Command;
            begin
               C.GS := (others => <>);
               C.GS.CTM := Geometry.Multiply (A, Placement);
               if not Bounded (C.GS.CTM) then
                  Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
                  return;
               end if;
               C.Resources := Objects.Null_Value;
               C.Default_Space := Placement;
               Item := Base_Command (DC.Begin_Annotation);
               Item.Annotation := Position;
               Item.Fixed_Size := Fixed_Size;
               Item.Anchor := Anchor;
               Emit (Item);
               if Result = Success then
                  Draw_Stream (Raw, Stream, Appearance => True);
               end if;
               if Result = Success then
                  Item.Kind := DC.End_Annotation;
                  Emit (Item);
               end if;
            end;
         end;
      end Paint;
      Item_Mark : Natural := 0;
   begin
      --  An annotation that is a content item: its element's language.
      if not Parent_Tree.Is_Empty then
         declare
            Key : Objects.Object;
         begin
            Walk.Direct (Objects.Get (Dict, "StructParent"), Key, Result);
            if Result = Success then
               Push_Item_Language (Key, Item_Mark);
            end if;
         end;
      end if;
      if Result = Success then
         if Synthetic then
            Paint_Generated;
         else
            Paint;
         end if;
      end if;
      Pop_Item_Language (Item_Mark);
      if Result in Unsupported_Feature | Invalid_Document and then C.Mode = Best_Effort then
         --  Only this annotation is affected: drop its commands and report it.
         Target.Commands.Set_Length (Ada.Containers.Count_Type (Saved_Length));
         if Target.Clusters.Length /= Saved_Clusters then
            Target.Text_Complete := False;   --  the text it showed is gone
         end if;
         Target.Clusters.Set_Length (Saved_Clusters);
         Target.Spans.Set_Length (Saved_Spans);
         declare
            --  The failure becomes a warning that keeps where it happened inside the appearance
            --  (object, operator, offset) and adds the annotation's position in /Annots (argument 1).
            Failure : Diagnostics.Diagnostic := Op.Messages.Primary_Failure;
         begin
            Op.Messages.all := Saved_Messages;
            Failure.Level := Diag.Warning;
            Failure.Argument_Count := 1;
            Failure.Arguments := [Long_Long_Integer (Position), 0, 0, 0];
            Op.Messages.Add (Failure);
         end;
         Op.Messages.Flag (Diag.Unsupported_Visible_Content);
         C.Complete := False;
         C.Stack.Clear;
         C.Operands.Clear;
         C.Context := Page_Level;
         C.Path.Clear;
         C.Has_Current := False;
         C.Pending := No_Clip;
         C.Base := 0;
         C.Marked := 0;
         C.Marks.Clear;
         C.Hidden_At := 0;
         C.Compat := 0;
         C.Form := 0;
         C.Active_Forms.Clear;
         C.Sub.Clear;
         C.Uncoloured := 0;
         C.Uncoloured_Glyph := 0;
         C.In_Glyph := 0;
         C.Expect_Setter := False;
         Result := Success;
      end if;
   end Paint_Appearance;

   --  Paints the annotation once its optional content shows it.
   procedure Paint_Visible is
      Proceed : Boolean;
   begin
      Select_Appearance (Proceed);
      if not Proceed then
         return;
      end if;
      Synthetic :=
        Objects.Kind (Stream) /= Objects.Stream_Object or else Objects.Kind (Raw) /= Objects.Reference_Object;
      if Synthetic then
         Synthesize (Proceed);
         if not Proceed then
            return;
         end if;
      end if;
      Paint_Appearance;
   end Paint_Visible;

   Saved_Condition : constant Natural := C.Condition;
   Proceed         : Boolean;
begin
   Read_Annotation (Proceed);
   if not Proceed then
      return;
   end if;
   --  Visibility for the intent.
   if Hidden_By_Flags then
      return;
   end if;
   Annotation_Visible (Proceed);
   if Proceed then
      Paint_Visible;
   end if;
   C.Condition := Saved_Condition;
end Annotation;
