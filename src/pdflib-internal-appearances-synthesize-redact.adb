separate (Pdflib.Internal.Appearances.Synthesize)
procedure Redact is
   Q    : constant Objects.Object := Get (Dict, "QuadPoints");
   Line : constant Long_Float := (if Width > 0.0 then Width else 1.0);
   Box  : constant Point_Pair := ((Rect (1), Rect (2)), (Rect (3), Rect (4)));
begin
   if Length (Stroke_Op) = 0 then
      Kind := Nothing;   --  /C [] : no colour, nothing visible
      return;
   end if;
   if Objects.Is_Null (Q) then
      Count (4);
      if not Fits (Box, Line / 2.0) then
         Kind := Nothing;
         return;
      end if;
      Emit (Stroke_Setup (To_String (Stroke_Op), Line) & " " & Box_Path (Box, Line / 2.0) & " S");
      return;
   end if;
   if Objects.Kind (Q) /= Objects.Array_Object or else Objects.Length (Q) = 0
     or else Objects.Length (Q) mod 8 /= 0
   then
      raise Malformed_Entry;
   end if;
   Count (Objects.Length (Q) / 2);
   Emit (Stroke_Setup (To_String (Stroke_Op), Line));
   for K in 1 .. Objects.Length (Q) / 8 loop
      Emit (Image (Point_At (Q, 4 * K - 1)) & " m " & Image (Point_At (Q, 4 * K)) & " l "
            & Image (Point_At (Q, 4 * K - 2)) & " l " & Image (Point_At (Q, 4 * K - 3)) & " l h S");
   end loop;
end Redact;
