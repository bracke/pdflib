separate (Pdflib.Internal.Appearances.Synthesize)
procedure Markup is
   Q : constant Objects.Object := Direct (Objects.Get (Dict, "QuadPoints"));
begin
   if Objects.Kind (Q) /= Objects.Array_Object or else Objects.Length (Q) = 0
     or else Objects.Length (Q) mod 8 /= 0
   then
      raise Malformed_Entry;
   end if;
   Count (Objects.Length (Q) / 2);
   if Length (Stroke_Op) = 0 then
      Kind := Nothing;
      return;
   end if;
   for K in 1 .. Objects.Length (Q) / 8 loop
      declare
         UL : constant Point := Point_At (Q, 4 * K - 3);
         UR : constant Point := Point_At (Q, 4 * K - 2);
         LL : constant Point := Point_At (Q, 4 * K - 1);
         LR : constant Point := Point_At (Q, 4 * K);
         Up     : constant Point := 0.5 * ((UL + UR) - (LL + LR));
         Height : constant Long_Float := Norm (Up);
      begin
         if Height > 0.0 then
            declare
               Unit  : constant Point := (1.0 / Height) * Up;
               Thick : constant Long_Float := Long_Float'Max (Height / 14.0, 0.5);
            begin
               if Annotation_Kind = "Highlight" then
                  Emit (Image (LL) & " m " & Image (LR) & " l " & Image (UR) & " l " & Image (UL) & " l h f");
               elsif Annotation_Kind = "Underline" then
                  Emit (Image (Thick) & " w " & Image (LL + Thick * Unit) & " m " & Image (LR + Thick * Unit)
                        & " l S");
               elsif Annotation_Kind = "StrikeOut" then
                  Emit (Image (Thick) & " w " & Image (0.5 * (UL + LL)) & " m " & Image (0.5 * (UR + LR))
                        & " l S");
               else   --  Squiggly: a zigzag along the bottom
                  declare
                     Base   : constant Point := LL + Thick * Unit;
                     Span   : constant Point := LR - LL;
                     Steps  : constant Positive :=
                       Positive'Max (1, Natural'Min (Natural (Long_Float'Floor (Norm (Span) / (Height / 6.0))),
                                                     4_096));
                     Rise   : constant Long_Float := Height / 8.0;
                  begin
                     Count (Steps);
                     Emit (Image (Thick) & " w " & Image (Base) & " m");
                     for S in 1 .. Steps loop
                        Emit (Image (Base + (Long_Float (S) / Long_Float (Steps)) * Span
                                     + (if S mod 2 = 1 then Rise else 0.0) * Unit) & " l");
                     end loop;
                     Emit ("S");
                  end;
               end if;
            end;
         end if;
      end;
   end loop;
   if Length (Text) = 0 then
      Kind := Nothing;
      return;
   end if;
   Text := To_Unbounded_String
     ((if Annotation_Kind = "Highlight" then To_String (Fill_Op) else "0 J " & To_String (Stroke_Op)) & " ")
     & Text;
end Markup;
