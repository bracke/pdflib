separate (Pdflib.Internal.Appearances.Synthesize)
procedure Line_Annotation is
   L      : constant Objects.Object := Numbers (Objects.Get (Dict, "L"), 4, 4);
   P1     : constant Point := Point_At (L, 1);
   P2     : constant Point := Point_At (L, 2);
   Along  : constant Point := P2 - P1;
   Length_Of : constant Long_Float := Norm (Along);
   LL     : constant Long_Float := Number_Entry (Dict, "LL", 0.0);
   LLE    : constant Long_Float := Number_Entry (Dict, "LLE", 0.0);
   LLO    : constant Long_Float := Number_Entry (Dict, "LLO", 0.0);
begin
   Count (2);
   if Length (Stroke_Op) = 0 or else Width = 0.0 then
      Kind := Nothing;
      return;
   end if;
   if LLE < 0.0 or else LLO < 0.0 then
      raise Malformed_Entry;
   end if;
   declare
      --  Left of the line's direction, as Acrobat and PDFBox place a positive LL (above a line drawn
      --  left to right; ISO 32000-2 Table 180 words it as clockwise).
      Normal : constant Point :=
        (if Length_Of > 0.0 then (-Along.Y / Length_Of, Along.X / Length_Of) else (0.0, 0.0));
      Sign   : constant Long_Float := (if LL < 0.0 then -1.0 else 1.0);
      Q1     : constant Point := P1 + LL * Normal;
      Q2     : constant Point := P2 + LL * Normal;
      --  The caption (Cap, CP, CO; SPECIFICATION D21).
      Cap    : constant Objects.Object := Get (Dict, "Cap");
      Words  : constant Wide_Wide_String :=
        (if Objects.Kind (Cap) = Objects.Boolean_Object and then Objects.Boolean_Value (Cap)
         and then Length_Of > 0.0 then Annotation_Text else "");
      Inline : constant Boolean := not Objects.Is_Name (Get (Dict, "CP"), "Top");
      Unit   : constant Point := (if Length_Of > 0.0 then (1.0 / Length_Of) * Along else (1.0, 0.0));
      Glyphs : Texts.Glyph_Vectors.Vector;
      DA     : Texts.Default_Appearance;
      Size   : Long_Float := 9.0;
      Caption_Width : Long_Float := 0.0;
      Shift, Lift   : Long_Float := 0.0;   --  CO: along the line and to its left

      --  The caption's font, size, glyphs, width and offset (CO).
      procedure Read_Caption is
         CO : Objects.Object;
      begin
         DA := Annotation_Appearance;
         if DA.Size > 0.0 then
            Size := DA.Size;   --  else 9 points, as PDFBox draws captions
         end if;
         Choose_Font (To_String (DA.Font_Name));
         Encode (Words, False, Glyphs);
         if not Glyphs.Is_Empty then
            Caption_Width := Texts.Width_Of (Glyphs, (1, Natural (Glyphs.Length))) * Size / 1_000.0;
         end if;
         CO := Get (Dict, "CO");
         if not Objects.Is_Null (CO) then
            declare
               Value : constant Objects.Object := Numbers (CO, 2, 2);
            begin
               Shift := Number (Objects.Element (Value, 1));
               Lift := Number (Objects.Element (Value, 2));
            end;
         end if;
      end Read_Caption;

      --  The caption, centred on Middle: inline or on top of the line.
      procedure Show_Caption (Middle : Point) is
         Up     : constant Point := (-Unit.Y, Unit.X);
         Raise_By : constant Long_Float :=
           (if Inline then -(Ascent + Descent) / 2.0 * Size else Width / 2.0 + 1.0 - Descent * Size);
         Origin : constant Point := Middle - (Caption_Width / 2.0) * Unit + (Lift + Raise_By) * Up;
      begin
         Emit ("BT /F1 " & Image (Checked (Size)) & " Tf "
               & (if Length (DA.Fill) > 0 then To_String (DA.Fill)
                  else Colour (Objects.Get (Dict, "C"), False, "0 g"))
               & " " & Image (Unit.X) & " " & Image (Unit.Y) & " " & Image (Up.X) & " " & Image (Up.Y) & " "
               & Image (Checked (Origin.X)) & " " & Image (Checked (Origin.Y)) & " Tm "
               & Texts.Hex (Glyphs, (1, Natural (Glyphs.Length))) & " Tj ET");
      end Show_Caption;

      --  The line, interrupted by an inline caption, and the caption.
      procedure Draw_Line is
         Middle : constant Point := 0.5 * (Q1 + Q2) + Shift * Unit;
         Gap    : constant Long_Float := Caption_Width / 2.0 + 2.0;
      begin
         if Inline and then Caption_Width > 0.0 and then Lift = 0.0 and then 2.0 * Gap < Length_Of then
            --  An inline caption interrupts the line.
            Emit (Image (Q1) & " m " & Image (Middle - Gap * Unit) & " l " & Image (Middle + Gap * Unit) & " m "
                  & Image (Q2) & " l S");
         else
            Emit (Image (Q1) & " m " & Image (Q2) & " l S");
         end if;
         if Caption_Width > 0.0 then
            Show_Caption (Middle);
         end if;
      end Draw_Line;
   begin
      if Words'Length > 0 then
         Read_Caption;
      end if;
      Emit (Stroke_Setup (To_String (Stroke_Op), Width) & " " & To_String (Fill_Op));
      Draw_Line;
      if LL /= 0.0 or else LLE /= 0.0 then
         Count (4);
         Emit ("[] 0 d " & Image (P1 + (Sign * LLO) * Normal) & " m " & Image (P1 + (LL + Sign * LLE) * Normal)
               & " l " & Image (P2 + (Sign * LLO) * Normal) & " m " & Image (P2 + (LL + Sign * LLE) * Normal)
               & " l S");
      end if;
      Endings (Q1, Q2, Q1, Q2);
   end;
end Line_Annotation;
