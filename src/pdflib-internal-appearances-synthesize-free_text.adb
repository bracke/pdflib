separate (Pdflib.Internal.Appearances.Synthesize)
procedure Free_Text is
   DA       : Texts.Default_Appearance := Annotation_Appearance;
   Box      : constant Point_Pair := Inner_Box;
   Background : constant String := Colour (Objects.Get (Dict, "C"), False, "");
   Border   : constant Boolean := Width > 0.0 and then Fits (Box, Width / 2.0);
   Callout  : constant Boolean := Objects.Is_Name (Get (Dict, "IT"), "FreeTextCallout");
   CL       : constant Objects.Object := Get (Dict, "CL");
   Inset    : constant Long_Float := (if Border then Width else 0.0);
   Words    : constant Wide_Wide_String := Annotation_Text;

   --  The callout line (/CL) and its ending.
   procedure Draw_Callout is
      Points : constant Objects.Object := Point_List (CL, 2);
      N      : constant Positive := Objects.Length (Points) / 2;
   begin
      if N > 3 then
         raise Malformed_Entry;
      end if;
      if Width > 0.0 then
         Emit (Stroke_Setup (To_String (Stroke_Op), Width) & " " & Image (Point_At (Points, 1)) & " m");
         for K in 2 .. N loop
            Emit (Image (Point_At (Points, K)) & " l");
         end loop;
         Emit ("S");
         declare
            LE : constant Objects.Object := Get (Dict, "LE");
            D  : constant Point := Point_At (Points, 1) - Point_At (Points, 2);
         begin
            if Objects.Kind (LE) = Objects.Name_Object and then Norm (D) > 0.0 then
               Ending (Objects.Name_Text (LE), Point_At (Points, 1), (1.0 / Norm (D)) * D);
            elsif not Objects.Is_Null (LE) and then Objects.Kind (LE) /= Objects.Name_Object then
               raise Malformed_Entry;
            end if;
         end;
      end if;
   end Draw_Callout;
begin
   Count (8);
   --  ISO 32000-2 12.5.6.6 leaves the border colour open: Acrobat and PDFBox use the DA colour.
   Stroke_Op := To_Unbounded_String (Stroke_Of (DA));
   Fill_Op := To_Unbounded_String (Background);   --  closed callout endings are filled with it
   if Background'Length > 0 then
      Emit (Background & " " & Box_Path (Box, 0.0) & " f");
   end if;
   if Border then
      Emit (Stroke_Setup (To_String (Stroke_Op), Width) & " " & Box_Path (Box, Width / 2.0) & " S");
   end if;
   if Callout and then not Objects.Is_Null (CL) then
      Draw_Callout;
   end if;
   if Words'Length > 0 then
      if Length (DA.Font_Name) = 0 then
         DA.Size := 10.0;   --  no Tf: Helvetica 10, as PDFBox and pdf.js default
      end if;
      Choose_Font (To_String (DA.Font_Name));
      declare
         Clip : constant Point_Pair := ((Box.Low.X + Inset, Box.Low.Y + Inset),
                                        (Box.High.X - Inset, Box.High.Y - Inset));
      begin
         if Fits (Clip, Padding) then
            Emit ("q " & Box_Path (Clip, 0.0) & " W n");
            Text_Block (Words, ((Clip.Low.X + Padding, Clip.Low.Y + Padding),
                               (Clip.High.X - Padding, Clip.High.Y - Padding)),
                        DA.Size, Fill_Of (DA), Alignment (Get (Dict, "Q")), Wrapped);
            Emit ("Q");
         end if;
      end;
   end if;
   if Length (Text) = 0 then
      Kind := Nothing;
   end if;
end Free_Text;
