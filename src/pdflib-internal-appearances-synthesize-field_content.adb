separate (Pdflib.Internal.Appearances.Synthesize)
procedure Field_Content (Clip : Point_Pair) is
   Field_Type : constant Objects.Object := Inherited ("FT");
   MK         : constant Objects.Object := Get (Dict, "MK");
   Own_DA     : constant Objects.Object := Inherited ("DA");
   DA         : constant Texts.Default_Appearance :=
     Appearance_Of (if Objects.Is_Null (Own_DA) then Get (Form, "DA") else Own_DA);
   Own_Q      : constant Objects.Object := Inherited ("Q");
   Align      : constant Natural := Alignment (if Objects.Is_Null (Own_Q) then Get (Form, "Q") else Own_Q);
   Inner      : constant Point_Pair :=
     ((Clip.Low.X + Padding, Clip.Low.Y + Padding), (Clip.High.X - Padding, Clip.High.Y - Padding));

   procedure Begin_Clip is
   begin
      Emit ("q " & Box_Path (Clip, 0.0) & " W n");
   end Begin_Clip;

   --  Option K of /Opt: its export value (Export) or the text shown.
   function Option (Opt : Objects.Object; K : Positive; Export : Boolean) return Wide_Wide_String is
      Item : constant Objects.Object := Direct (Objects.Element (Opt, K));
   begin
      if Objects.Kind (Item) = Objects.String_Object then
         return Text_Of (Item);
      elsif Objects.Kind (Item) = Objects.Array_Object and then Objects.Length (Item) = 2 then
         return Text_Of (Direct (Objects.Element (Item, (if Export then 1 else 2))));
      end if;
      raise Malformed_Entry;
   end Option;

   procedure Text_Field is
      Value  : constant Objects.Object := Inherited ("V");
      Max    : constant Objects.Object := Inherited ("MaxLen");
      Comb   : constant Boolean :=
        Flag_Set (24) and then not Flag_Set (12) and then not Flag_Set (20)
        and then Objects.Kind (Max) = Objects.Integer_Object and then Objects.Integer_Value (Max) in 1 .. 10_000;
   begin
      if Flag_Set (13) then
         return;   --  a password field: its value is never drawn
      end if;
      if Objects.Kind (Value) = Objects.Stream_Object then
         raise Unavailable_Entry;   --  a text stream value is not read
      end if;
      declare
         Words : constant Wide_Wide_String :=
           (if Objects.Kind (Value) = Objects.String_Object then Text_Of (Value)
            else Texts.Plain_Text (Text_Of (Inherited ("RV"))));
      begin
         if Words'Length = 0 then
            return;
         end if;
         Choose_Font (To_String (DA.Font_Name));
         Begin_Clip;
         if Comb then
            Text_Block (Words, ((Clip.Low.X, Inner.Low.Y), (Clip.High.X, Inner.High.Y)), DA.Size, Fill_Of (DA),
                        0, Comb_Cells, Cells => Natural (Objects.Integer_Value (Max)));
         else
            Text_Block (Words, Inner, DA.Size, Fill_Of (DA), Align,
                        (if Flag_Set (12) then Wrapped else Single_Line));
         end if;
         Emit ("Q");
      end;
   end Text_Field;

   procedure Choice_Field is
      Opt   : constant Objects.Object := Inherited ("Opt");
      Value : constant Objects.Object := Inherited ("V");
      Count_Of : constant Natural :=
        (if Objects.Kind (Opt) = Objects.Array_Object then Objects.Length (Opt)
         elsif Objects.Is_Null (Opt) then 0 else raise Malformed_Entry);

      --  Whether Value (a string or an array of strings) holds Export.
      function Holds (Export : Wide_Wide_String) return Boolean is
      begin
         if Objects.Kind (Value) = Objects.String_Object then
            return Text_Of (Value) = Export;
         elsif Objects.Kind (Value) = Objects.Array_Object then
            for K in 1 .. Objects.Length (Value) loop
               if Text_Of (Direct (Objects.Element (Value, K))) = Export then
                  return True;
               end if;
            end loop;
         end if;
         return False;
      end Holds;
   begin
      if Flag_Set (17) then   --  combo box: the value, shown by its option's text
         declare
            Shown : constant Wide_Wide_String :=
              (if Objects.Kind (Value) = Objects.String_Object then Text_Of (Value)
               elsif Objects.Kind (Value) = Objects.Array_Object and then Objects.Length (Value) > 0
               then Text_Of (Direct (Objects.Element (Value, 1))) else "");

            function Display return Wide_Wide_String is
            begin
               for K in 1 .. Count_Of loop
                  if Option (Opt, K, Export => True) = Shown then
                     return Option (Opt, K, Export => False);
                  end if;
               end loop;
               return Shown;
            end Display;
         begin
            if Shown'Length = 0 then
               return;
            end if;
            Choose_Font (To_String (DA.Font_Name));
            Begin_Clip;
            Text_Block (Display, Inner, DA.Size, Fill_Of (DA), Align, Single_Line);
            Emit ("Q");
         end;
         return;
      end if;
      --  List box: the options from /TI down, selected ones (/I, else /V) highlighted.
      declare
         TI       : constant Objects.Object := Inherited ("TI");
         Indices  : constant Objects.Object := Inherited ("I");
         First    : constant Natural :=
           (if Objects.Kind (TI) = Objects.Integer_Object and then Objects.Integer_Value (TI) in 0 .. 1_000_000
            then Natural (Objects.Integer_Value (TI)) else 0);
         Size     : constant Long_Float := (if DA.Size > 0.0 then DA.Size else 12.0);
         Step     : constant Long_Float := Line_Factor * Size;
         Top      : Long_Float := Inner.High.Y;

         function Selected (K : Positive) return Boolean is
         begin
            if Objects.Kind (Indices) = Objects.Array_Object then
               for J in 1 .. Objects.Length (Indices) loop
                  declare
                     E : constant Objects.Object := Direct (Objects.Element (Indices, J));
                  begin
                     if Objects.Kind (E) = Objects.Integer_Object
                       and then Objects.Integer_Value (E) = Long_Long_Integer (K - 1)
                     then
                        return True;
                     end if;
                  end;
               end loop;
               return False;
            end if;
            return Holds (Option (Opt, K, Export => True));
         end Selected;
      begin
         if Count_Of = 0 then
            return;
         end if;
         Choose_Font (To_String (DA.Font_Name));
         Begin_Clip;
         for K in First + 1 .. Count_Of loop
            exit when Top <= Clip.Low.Y;
            if Selected (K) then
               --  pdf.js's selection colour; ISO 32000-2 leaves it to the viewer.
               Emit ("0.6 0.7569 0.8549 rg " & Image (Checked (Clip.Low.X)) & " " & Image (Checked (Top - Step))
                     & " " & Image (Checked (Clip.High.X - Clip.Low.X)) & " " & Image (Checked (Step)) & " re f");
            end if;
            Text_Block (Option (Opt, K, Export => False), ((Inner.Low.X, Top - Step), (Inner.High.X, Top)), Size,
                        Fill_Of (DA), Align, Single_Line);
            Top := Top - Step;
         end loop;
         Emit ("Q");
      end;
   end Choice_Field;

   procedure Button_Field is
   begin
      if Flag_Set (16) then   --  push button: the caption; an icon is not drawn
         if not Objects.Is_Null (Get (MK, "I")) then
            raise Unavailable_Entry;
         end if;
         declare
            Caption : constant Wide_Wide_String := Text_Of (Get (MK, "CA"));
         begin
            if Caption'Length = 0 then
               return;
            end if;
            Choose_Font (To_String (DA.Font_Name));
            Begin_Clip;
            Text_Block (Caption, Inner, DA.Size, Fill_Of (DA), 1, Single_Line);
            Emit ("Q");
         end;
         return;
      end if;
      declare
         State : constant Objects.Object := Get (Dict, "AS");
         On    : constant Objects.Object := (if Objects.Is_Null (State) then Inherited ("V") else State);
         Radio : constant Boolean := Flag_Set (15);
         Mark  : constant Objects.Object := Get (MK, "CA");
         Glyphs : Texts.Glyph_Vectors.Vector;
         W     : constant Long_Float := Clip.High.X - Clip.Low.X;
         H     : constant Long_Float := Clip.High.Y - Clip.Low.Y;
         Size  : constant Long_Float := (if DA.Size > 0.0 then DA.Size else 0.8 * Long_Float'Min (W, H));
      begin
         if Objects.Kind (On) /= Objects.Name_Object or else Objects.Is_Name (On, "Off") or else W <= 0.0
           or else H <= 0.0
         then
            return;
         end if;
         --  The /MK /CA character in ZapfDingbats: by default '4' (check mark) or 'l' (filled circle).
         Use_Standard ("ZapfDingbats", Direct_Codes => True);
         Encode ((if Objects.Kind (Mark) = Objects.String_Object and then Text_Of (Mark)'Length > 0
                  then Text_Of (Mark) elsif Radio then "l" else "4"), False, Glyphs);
         if Glyphs.Is_Empty then
            return;
         end if;
         declare
            Whole : constant Texts.Line := (First => 1, Last => Natural (Glyphs.Length));
            Mark_Width : constant Long_Float := Texts.Width_Of (Glyphs, Whole) * Size / 1_000.0;
         begin
            Begin_Clip;
            Emit ("BT /F1 " & Image (Checked (Size)) & " Tf " & Fill_Of (DA));
            --  Centred; ZapfDingbats marks stand about 0.7 of the size high.
            Show (Glyphs, Whole, (Clip.Low.X + Clip.High.X - Mark_Width) / 2.0,
                  (Clip.Low.Y + Clip.High.Y) / 2.0 - 0.35 * Size);
            Emit ("ET Q");
         end;
      end;
   end Button_Field;
begin
   if Objects.Is_Name (Field_Type, "Tx") then
      Text_Field;
   elsif Objects.Is_Name (Field_Type, "Ch") then
      Choice_Field;
   elsif Objects.Is_Name (Field_Type, "Btn") then
      Button_Field;
   end if;
end Field_Content;
