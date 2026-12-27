with Ada.Unchecked_Deallocation;
with Pdflib.Diagnostics;
with Pdflib.Internal.Content;
with Pdflib.Internal.Optional_Content;
with Pdflib.Internal.Page_Tree;

separate (Pdflib.Page_Copies.Redactions.Write)
procedure Redact_Page (Page : Positive) is
   procedure Free is new Ada.Unchecked_Deallocation (Log.Log, Log.Log_Access);

   Descriptor : Pages.Page_Descriptor;
   Messages   : Diagnostics.Diagnostic_List;
   Op         : aliased Internal.Budgets.Operation;
   Boxes      : constant Box_Vectors.Vector := Boxes_Of (Page);
   Found      : Log.Log_Access := new Log.Log;
   Page_Edits : Edit_Maps.Map;
   Groups     : Group_Maps.Map;
   Added      : Added_Vectors.Vector;

   --  Records that H draws its name; Gone: that the redaction took that drawing away.
   procedure Use_Name (H : Log.Hit; Gone : Boolean) is
      Key : constant String := Name_Key (H.Stream, H.Name);
   begin
      if not Tallies.Contains (Key) then
         Tallies.Insert (Key, (others => <>));
      end if;
      Tallies (Key).Uses.Include (H.Op_First);
      if Gone then
         Tallies (Key).Gone.Include (H.Op_First);
      end if;
   end Use_Name;

   --  Takes H's operator out of its stream, putting Text in its place.
   procedure Drop (H : Log.Hit; Text : String := " ") is
   begin
      if H.Stream = 0 then
         Add_Edit (Page_Edits, 0, H.Op_First, H.Op_Last, Text);
      else
         Add_Edit (Form_Edits, H.Stream, H.Op_First, H.Op_Last, Text);
      end if;
   end Drop;

   procedure Group (H : Log.Hit) is
      Key : constant String := Key_Of (H.Stream, H.Op_First);
   begin
      if H.Stream = 0 then
         if not Groups.Contains (Key) then
            Groups.Insert (Key, Log.Hit_Vectors.Empty_Vector);
         end if;
         Groups (Key).Append (H);
      else
         if not Form_Groups.Contains (Key) then
            Form_Groups.Insert (Key, Log.Hit_Vectors.Empty_Vector);
         end if;
         if not (for some G of Form_Groups (Key) => G.Element = H.Element and then G.Code_First = H.Code_First)
         then
            Form_Groups (Key).Append (H);
         end if;
      end if;
   end Group;

   --  The annotations of Page_Dictionary, those meeting an area left out and recorded as removed.
   function Kept_Annotations
     (Walk : in out Internal.Resolver.Traversal; Page_Dictionary : Objects.Object) return Objects.Object is separate;

   --  The black boxes over the areas, in the page's default user space.
   function Black_Boxes return String is
      Back : constant Geometry.Matrix := Inverse (Descriptor.To_Canonical);
      Text : Unbounded_String := To_Unbounded_String (ASCII.LF & "q 0 g" & ASCII.LF);
   begin
      for B of Boxes loop
         declare
            P1 : constant Geometry.Point := Geometry.Apply (Back, B.Lower_Left);
            P2 : constant Geometry.Point := Geometry.Apply (Back, B.Upper_Right);
            P3 : constant Geometry.Point := Geometry.Apply (Back, (B.Lower_Left.X, B.Upper_Right.Y));
            P4 : constant Geometry.Point := Geometry.Apply (Back, (B.Upper_Right.X, B.Lower_Left.Y));
            X0 : constant Long_Float := Long_Float'Min (Long_Float'Min (P1.X, P2.X), Long_Float'Min (P3.X, P4.X));
            Y0 : constant Long_Float := Long_Float'Min (Long_Float'Min (P1.Y, P2.Y), Long_Float'Min (P3.Y, P4.Y));
            X1 : constant Long_Float := Long_Float'Max (Long_Float'Max (P1.X, P2.X), Long_Float'Max (P3.X, P4.X));
            Y1 : constant Long_Float := Long_Float'Max (Long_Float'Max (P1.Y, P2.Y), Long_Float'Max (P3.Y, P4.Y));
         begin
            Append (Text, Real_Image (X0) & " " & Real_Image (Y0) & " " & Real_Image (X1 - X0) & " "
                    & Real_Image (Y1 - Y0) & " re f" & ASCII.LF);
         end;
      end loop;
      return To_String (Text) & "Q" & ASCII.LF;
   end Black_Boxes;
begin
   Pages.Get (Doc, Page, Descriptor, Messages, Result);
   if Result = Success then
      Internal.Document_State.Begin_Query (State, Op, Cancel, Result, Page => Page);
   end if;
   if Result /= Success then
      Free (Found);
      return;
   end if;
   declare
      Entry_Value : constant Internal.Page_Tree.Page_Entry := Internal.Page_Tree.Element (State.Pages, Page);
      Walk        : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
      Snapshot    : DD.Snapshot_Access := DD.Create;
      Complete    : Boolean := False;
   begin
      Snapshot.Pool.Bind (State.Session, State.Settings.Document_Live_Bytes);
      Internal.Content.Compile_Page
        (Walk, Entry_Value.Dictionary, Entry_Value.Resources, Descriptor.To_Canonical, Internal.Content.Strict,
         State.Catalog, Internal.Optional_Content.View, False, Descriptor.Rotation /= 0, State.Images'Access,
         State.Fonts.Get, Snapshot.all, Complete, Result, Log => Found);
      DD.Free (Snapshot);
      if Result = Success and then not Complete then
         Result := Unsupported_Feature;
      end if;
      if Result /= Success then
         Free (Found);
         return;
      end if;
      for C in Found.Data.Iterate loop
         if Log.Data_Maps.Key (C) /= 0 then
            Form_Data.Include (Log.Data_Maps.Key (C), Log.Data_Maps.Element (C));
         end if;
      end loop;
      for C in Found.Forms.Iterate loop
         Form_Refs.Include (Log.Form_Maps.Key (C), Log.Form_Maps.Element (C));
      end loop;
      for H of Found.Hits loop
         if H.Kind in Log.Image | Log.Form | Log.Hidden_Object then
            Use_Name (H, Gone => False);
         end if;
      end loop;
      for H of Found.Hits loop
         exit when Result /= Success;
         case H.Kind is
            when Log.Glyph =>
               if Meets_Any (H.Box, Boxes) then
                  Removed.Glyphs := Removed.Glyphs + 1;
                  Group (H);
               end if;
            when Log.Image =>
               if Meets_Any (H.Box, Boxes) then
                  declare
                     Number : Objects.Object_Number := 0;
                     Done   : Boolean := False;
                  begin
                     if H.Stream = 0 then
                        Redact_Image (Walk, H, Entry_Value.Resources, Boxes, Next_New, Replacing, Number, Done,
                                      Result);
                     end if;
                     if Done then
                        Added_Count := Added_Count + 1;
                        declare
                           Name : constant String := "PdflibRedacted" & Natural'Image (Added_Count) (2 .. Natural'Image
                             (Added_Count)'Last);
                        begin
                           Added.Append (Added_Name'(To_Unbounded_String (Name), Number));
                           Drop (H, " /" & Name & " Do ");
                        end;
                        Removed.Images := Removed.Images + 1;
                     else
                        Drop (H);
                        Removed.Objects_Removed := Removed.Objects_Removed + 1;
                     end if;
                     Use_Name (H, Gone => True);
                  end;
               end if;
            when Log.Inline_Image =>
               if Meets_Any (H.Box, Boxes) then
                  Drop (H);
                  Removed.Objects_Removed := Removed.Objects_Removed + 1;
               end if;
            when Log.Hidden_Object =>
               Drop (H);
               Use_Name (H, Gone => True);
               Removed.Objects_Removed := Removed.Objects_Removed + 1;
            when Log.Marked_Text =>
               Drop (H, (if H.Element = 1 then " /Span BMC " else " "));
            when Log.Form =>
               null;
         end case;
      end loop;
      for C in Groups.Iterate loop
         exit when Result /= Success;
         declare
            G    : constant Log.Hit_Vectors.Vector := Group_Maps.Element (C);
            H    : constant Log.Hit := G.First_Element;
            Data : constant Byte_Array := Found.Data (0);
            Text : constant String :=
              Rewritten_Show (Data (Data'First + H.Op_First .. Data'First + H.Op_Last - 1), G, Op, Result);
         begin
            if Result = Success then
               Add_Edit (Page_Edits, 0, H.Op_First, H.Op_Last, Text);
            end if;
         end;
      end loop;
      if Result = Success and then Next_New <= Objects.Object_Number (Internal.Resolver.Index (Walk.Owner).Count) + 2
      then
         Result := Resource_Limit_Exceeded;
      end if;
      if Result /= Success then
         Free (Found);
         return;
      end if;
      declare
         Contents  : constant Objects.Object_Number := Next_New;
         Edits     : Edit_Vectors.Vector :=
           (if Page_Edits.Contains (0) then Page_Edits (0) else Edit_Vectors.Empty_Vector);
         Empty     : constant Byte_Array (1 .. 0) := [others => 0];
         Resources : constant Objects.Object :=
           (if Any_Gone (0) or else not Added.Is_Empty then Pruned (Walk, Entry_Value.Resources, 0, Added)
            else Entry_Value.Resources);
         Annots    : constant Objects.Object := Kept_Annotations (Walk, Entry_Value.Dictionary);
         Builder   : Objects.Dictionary_Builder;
         Dict      : Objects.Object;
         Fresh     : Boolean;
      begin
         Next_New := Next_New - 1;
         if Result = Success then
            Put_Stream ((if Found.Data.Contains (0) then Found.Data (0) else Empty), Edits, "q" & ASCII.LF,
                        ASCII.LF & "Q" & Black_Boxes, Objects.Null_Value, Objects.Null_Value, Contents);
         end if;
         if Result = Success then
            for I in 1 .. Objects.Length (Entry_Value.Dictionary) loop
               if Objects.Key_At (Entry_Value.Dictionary, I) not in
                 "Contents" | "Resources" | "Annots" | "Thumb" | "Metadata" | "PieceInfo" | "B" | "SeparationInfo"
               then
                  Builder.Insert (Objects.Key_At (Entry_Value.Dictionary, I),
                                  Objects.Value_At (Entry_Value.Dictionary, I), Fresh);
               end if;
            end loop;
            Builder.Insert ("Contents", Objects.Make_Reference ((Contents, 0)), Fresh);
            if Objects.Kind (Resources) = Objects.Dictionary_Object then
               Builder.Insert ("Resources", Resources, Fresh);
            end if;
            if Objects.Kind (Annots) = Objects.Array_Object and then Objects.Length (Annots) > 0 then
               Builder.Insert ("Annots", Annots, Fresh);
            end if;
            Builder.Finish (Dict);
            Replacing.Include (Entry_Value.Ref.Number, (Value => Dict, Is_Stream => False, Data => <>));
         end if;
      end;
   end;
   Free (Found);
end Redact_Page;
