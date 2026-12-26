separate (Pdflib.Annotation_Copies.Write.Build_And_Emit)
procedure Put_Edits (Walk : in out Internal.Resolver.Traversal) is

   --  Kinds whose look readers draw again from their own entries (D46).
   function Recolourable (Kind : Objects.Object) return Boolean is
     (for some I in Recolour_Index => Objects.Is_Name (Kind, Recolour_Kind (I)));

   --  An array of numbers, or for /InkList an array of such arrays, written directly in the dictionary.
   function Direct_Numbers (Value : Objects.Object; Nested : Boolean) return Boolean is
     (Objects.Kind (Value) = Objects.Array_Object
      and then (for all I in 1 .. Objects.Length (Value) =>
                  (if Nested then Direct_Numbers (Objects.Element (Value, I), False)
                   else Objects.Is_Number (Objects.Element (Value, I)))));

   --  The old and new frames of a reframed annotation, in default space.
   procedure Frame_Of
     (Walk : in out Internal.Resolver.Traversal; Dict : Objects.Object; E : Annotation_Edit; C : in out Change)
   is
      Rect : Objects.Object;
      New_Frame : constant Geometry.Rectangle := Geometry.Transform_Bounds (Transforms (E.Page), E.Frame);
      function N (I : Positive) return Long_Float is (Objects.Number_Value (Objects.Element (Rect, I)));
   begin
      Walk.Direct (Objects.Get (Dict, "Rect"), Rect, Result);
      if Result /= Success then
         return;
      elsif not Direct_Numbers (Rect, False) or else Objects.Length (Rect) /= 4 then
         Result := Invalid_Document;
         return;
      end if;
      for I in Mapped_Index loop
         declare
            Value : constant Objects.Object := Objects.Get (Dict, Mapped_Key (I));
         begin
            if Objects.Kind (Value) /= Objects.Null_Object
              and then not Direct_Numbers (Value, Mapped_Key (I) = "InkList")
            then
               Result := Unsupported_Feature;
               return;
            end if;
         end;
      end loop;
      C.Reframe := True;
      C.Old_Frame := Geometry.Normalize (N (1), N (2), N (3), N (4));
      C.New_Frame := New_Frame;
      if Geometry.Width (C.Old_Frame) <= 0.0 or else Geometry.Height (C.Old_Frame) <= 0.0 then
         Result := Invalid_Document;
      end if;
   end Frame_Of;

   --  Whether the annotation's kind and flags refuse the edit.
   function Refused (Dict : Objects.Object; E : Annotation_Edit; Flags : Long_Long_Integer) return Boolean is
      function Bit (N : Natural) return Boolean is ((Flags / 2 ** N) mod 2 = 1);
      Changes_Look : constant Boolean := E.Action /= Remove and then (E.Reframe or else E.Recolour);
   begin
      return Objects.Is_Name (Objects.Get (Dict, "Subtype"), "Widget")
        or else Objects.Is_Name (Objects.Get (Dict, "Subtype"), "Popup")
        or else (E.Action = Remove and then Bit (7))
        or else (E.Action = Replace_Contents and then Bit (9))
        or else (Changes_Look and then Bit (7))
        or else (Changes_Look and then E.Recolour and then not Recolourable (Objects.Get (Dict, "Subtype")));
   end Refused;

   --  Leave the annotation, and its pop-up, out of its page's /Annots.
   procedure Leave_Out (Target : Objects.Reference; Dict : Objects.Object; Page : Positive) is
   begin
      Removed.Include (Target.Number);
      if Objects.Kind (Objects.Get (Dict, "Popup")) = Objects.Reference_Object then
         Removed.Include (Objects.Reference_Value (Objects.Get (Dict, "Popup")).Number);
      end if;
      if not Added.Contains (Page) then
         Added.Insert (Page, Number_Vectors.Empty_Vector);
      end if;
   end Leave_Out;

   --  Note the annotation's new text, colour or frame, to be written with it again.
   procedure Change_Entries
     (Walk : in out Internal.Resolver.Traversal; Target : Objects.Reference; Dict : Objects.Object;
      E : Annotation_Edit)
   is
      C : Change := Change_Of (Target);
   begin
      if E.Action = Replace_Contents then
         C.Text_Set := True;
         C.Text := E.Contents;
         C.Drop_Look := C.Drop_Look or else Objects.Is_Name (Objects.Get (Dict, "Subtype"), "FreeText");
      end if;
      if E.Recolour then
         C.Recolour := True;
         C.Colour := E.Colour;
         C.Drop_Look := True;
      end if;
      if E.Reframe then
         Frame_Of (Walk, Dict, E, C);
      end if;
      if Result = Success then
         Store (Target, C);
      end if;
   end Change_Entries;

   --  The annotation an edit names, and whether its flags allow the edit.
   procedure Put_Edit (Walk : in out Internal.Resolver.Traversal; E : Annotation_Edit; Seen : in out Number_Sets.Set)
   is
      Page_Dict, Annots, Item, Dict : Objects.Object;
      Target : Objects.Reference;
      Flags : Long_Long_Integer := 0;
   begin
      Walk.Resolve (Internal.Page_Tree.Element (State.Pages, E.Page).Ref, Page_Dict, Result);
      if Result = Success then
         Walk.Direct (Objects.Get (Page_Dict, "Annots"), Annots, Result);
      end if;
      if Result /= Success then
         return;
      elsif Objects.Kind (Annots) /= Objects.Array_Object or else E.Position > Objects.Length (Annots) then
         Result := Invalid_Argument;
         return;
      end if;
      Item := Objects.Element (Annots, E.Position);
      if Objects.Kind (Item) /= Objects.Reference_Object then
         Result := Unsupported_Feature;
         return;
      end if;
      Target := Objects.Reference_Value (Item);
      if Seen.Contains (Target.Number) then
         Result := Invalid_Argument;
         return;
      end if;
      Seen.Insert (Target.Number);
      Walk.Resolve (Target, Dict, Result);
      if Result = Success and then Objects.Kind (Dict) /= Objects.Dictionary_Object then
         Result := Invalid_Document;
      end if;
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Objects.Get (Dict, "F")) = Objects.Integer_Object then
         Flags := Long_Long_Integer'Max (0, Objects.Integer_Value (Objects.Get (Dict, "F")));
      end if;
      if Refused (Dict, E, Flags) then
         Result := Invalid_Argument;
      elsif E.Action = Remove then
         Leave_Out (Target, Dict, E.Page);
      else
         Change_Entries (Walk, Target, Dict, E);
      end if;
   end Put_Edit;

   Seen : Number_Sets.Set;
begin
   for E of Edits loop
      exit when Result /= Success;
      Put_Edit (Walk, E, Seen);
   end loop;
end Put_Edits;
