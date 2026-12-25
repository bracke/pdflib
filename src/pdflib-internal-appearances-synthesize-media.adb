separate (Pdflib.Internal.Appearances.Synthesize)
procedure Media is
   Box : constant Point_Pair := ((Rect (1), Rect (2)), (Rect (3), Rect (4)));
begin
   if Annotation_Kind = "Movie" then
      --  ISO 32000-2 12.5.6.17, 13.4 Table 309: a /Poster stream is the image
      --  shown for the movie, placed proportionally in Rect; true (a poster
      --  taken from the movie file) or absent has no static image.
      declare
         Movie  : constant Objects.Object := Get (Dict, "Movie");
         Poster : constant Objects.Object := Entry_Of (Movie, "Poster");
      begin
         if Objects.Kind (Direct (Poster)) /= Objects.Stream_Object then
            raise Unavailable_Entry;
         end if;
         Place_Icon (Poster, Objects.Null_Value, Box);
      end;
   else
      --  A Screen annotation (12.5.6.18): its /MK background, border and icon (/I, /IF), as for a widget.
      declare
         MK         : constant Objects.Object := Get (Dict, "MK");
         Background : constant String := Colour (Entry_Of (MK, "BG"), False, "");
         Border     : constant String := Colour (Entry_Of (MK, "BC"), True, "");
         Inset      : constant Long_Float := (if Border'Length > 0 then Width else 0.0);
      begin
         Count (8);
         if Background'Length > 0 then
            Emit (Background & " " & Box_Path (Box, 0.0) & " f");
         end if;
         if Border'Length > 0 and then Width > 0.0 and then Fits (Box, Width / 2.0) then
            Emit (Stroke_Setup (Border, Width) & " " & Box_Path (Box, Width / 2.0) & " S");
         end if;
         if not Objects.Is_Null (Get (MK, "I")) and then Fits (Box, Inset) then
            Place_Icon (Entry_Of (MK, "I"), Get (MK, "IF"),
                        ((Rect (1) + Inset, Rect (2) + Inset), (Rect (3) - Inset, Rect (4) - Inset)));
         end if;
      end;
   end if;
   if Length (Text) = 0 then
      Kind := Nothing;
   end if;
end Media;
