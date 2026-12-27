separate (Pdflib.Page_Copies.Redactions.Write.Redact_Page)
function Kept_Annotations
  (Walk : in out Internal.Resolver.Traversal; Page_Dictionary : Objects.Object) return Objects.Object
is
   Annots  : Objects.Object;
   Builder : Objects.Array_Builder;
   Kept    : Objects.Object;
   Gone    : Number_Sets.Set;

   --  The annotation K of Annots, resolved.
   function Annotation (K : Positive) return Objects.Object is
      Value : Objects.Object;
   begin
      Walk.Direct (Objects.Element (Annots, K), Value, Result);
      return (if Result = Success then Value else Objects.Null_Value);
   end Annotation;

   --  Whether the /Rect of Dict meets an area.
   function Hit (Dict : Objects.Object) return Boolean is
      Rect : Objects.Object;
      N    : array (1 .. 4) of Long_Float := [others => 0.0];
   begin
      Walk.Direct (Objects.Get (Dict, "Rect"), Rect, Result);
      if Result /= Success or else Objects.Kind (Rect) /= Objects.Array_Object or else Objects.Length (Rect) /= 4
        or else (for some K in 1 .. 4 => not Objects.Is_Number (Objects.Element (Rect, K)))
      then
         --  An annotation without a usable /Rect cannot be placed: it is kept off a redacted page.
         Result := Success;
         return True;
      end if;
      for K in 1 .. 4 loop
         N (K) := Objects.Number_Value (Objects.Element (Rect, K));
      end loop;
      declare
         A : constant Geometry.Point := Geometry.Apply (Descriptor.To_Canonical, (N (1), N (2)));
         B : constant Geometry.Point := Geometry.Apply (Descriptor.To_Canonical, (N (3), N (4)));
      begin
         return Meets_Any
           (((Long_Float'Min (A.X, B.X), Long_Float'Min (A.Y, B.Y)), (Long_Float'Max (A.X, B.X),
             Long_Float'Max (A.Y, B.Y))), Boxes);
      end;
   end Hit;

   function Number_Of (Item : Objects.Object) return Objects.Object_Number is
     (if Objects.Kind (Item) = Objects.Reference_Object then Objects.Reference_Value (Item).Number else 0);
begin
   Walk.Direct (Objects.Get (Page_Dictionary, "Annots"), Annots, Result);
   if Result /= Success or else Objects.Kind (Annots) /= Objects.Array_Object then
      return Objects.Null_Value;
   end if;
   --  First the annotations that meet an area, with their pop-ups and fields.
   for K in 1 .. Objects.Length (Annots) loop
      declare
         Dict : constant Objects.Object := Annotation (K);
      begin
         exit when Result /= Success;
         if Objects.Kind (Dict) = Objects.Dictionary_Object and then Hit (Dict) then
            if Number_Of (Objects.Element (Annots, K)) /= 0 then
               Gone.Include (Number_Of (Objects.Element (Annots, K)));
            end if;
            if Number_Of (Objects.Get (Dict, "Popup")) /= 0 then
               Gone.Include (Number_Of (Objects.Get (Dict, "Popup")));
            end if;
            if Number_Of (Objects.Get (Dict, "Parent")) /= 0 then
               Parents.Include (Number_Of (Objects.Get (Dict, "Parent")));
            end if;
            Removed.Annotations := Removed.Annotations + 1;
         end if;
      end;
   end loop;
   --  Then the pop-ups of those, and what is kept.
   for K in 1 .. Objects.Length (Annots) loop
      declare
         Dict   : constant Objects.Object := Annotation (K);
         Number : constant Objects.Object_Number := Number_Of (Objects.Element (Annots, K));
      begin
         exit when Result /= Success;
         if Objects.Kind (Dict) = Objects.Dictionary_Object and then Number_Of (Objects.Get (Dict, "Parent")) /= 0
           and then Gone.Contains (Number_Of (Objects.Get (Dict, "Parent")))
         then
            Gone.Include (Number);
         end if;
         if Number = 0 and then Objects.Kind (Dict) = Objects.Dictionary_Object and then Hit (Dict) then
            null;   --  a direct annotation that meets an area is simply left out
         elsif Number = 0 or else not Gone.Contains (Number) then
            Builder.Append (Objects.Element (Annots, K));
         end if;
      end;
   end loop;
   for N of Gone loop
      Gone_Annots.Include (N);
      Replacing.Include (N, (Value => Objects.Null_Value, Is_Stream => False, Data => <>));
   end loop;
   Builder.Finish (Kept);
   return Kept;
end Kept_Annotations;
