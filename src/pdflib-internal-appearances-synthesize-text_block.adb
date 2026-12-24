separate (Pdflib.Internal.Appearances.Synthesize)
procedure Text_Block
  (Words      : Wide_Wide_String;
   Box        : Point_Pair;
   Size       : Long_Float;
   Fill       : String;
   Align      : Natural;
   Mode       : Layout_Kind;
   Cells      : Natural := 0;
   Auto_Start : Long_Float := 12.0)
is
   W      : constant Long_Float := Box.High.X - Box.Low.X;
   H      : constant Long_Float := Box.High.Y - Box.Low.Y;
   Glyphs : Texts.Glyph_Vectors.Vector;
   Lines  : Texts.Line_Vectors.Vector;
   S      : Long_Float := Size;
   Whole  : Texts.Line;

   function Start_X (Line_Width : Long_Float) return Long_Float is
     (case Align is
         when 1 => Box.Low.X + (W - Line_Width) / 2.0,
         when 2 => Box.High.X - Line_Width,
         when others => Box.Low.X);

   function Single_Baseline return Long_Float is
     (Box.Low.Y + (H - (Ascent - Descent) * S) / 2.0 - Descent * S);

   --  The automatic size (Size 0) of the layout, and the wrapped lines.
   procedure Choose_Size is
   begin
      case Mode is
         when Single_Line =>
            if S = 0.0 then
               S := H / Line_Factor;
               if Texts.Width_Of (Glyphs, Whole) > 0.0 then
                  S := Long_Float'Min (S, W * 1_000.0 / Texts.Width_Of (Glyphs, Whole));
               end if;
            end if;
         when Comb_Cells =>
            if S = 0.0 then
               S := H / Line_Factor;
               for G of Glyphs loop
                  if G.Width > 0.0 then
                     S := Long_Float'Min (S, W / Long_Float (Cells) * 1_000.0 / G.Width);
                  end if;
               end loop;
            end if;
         when Wrapped =>
            if S = 0.0 then
               S := Auto_Start;
               loop
                  Lines := Texts.Layout (Glyphs, W * 1_000.0 / S, Wrap => True);
                  exit when Long_Float (Lines.Length) * Line_Factor * S <= H or else S <= 4.0;
                  S := S - 0.5;
               end loop;
            else
               Lines := Texts.Layout (Glyphs, W * 1_000.0 / S, Wrap => True);
            end if;
      end case;
   end Choose_Size;

   --  Shows the glyphs at size S.
   procedure Show_Layout is
   begin
      case Mode is
         when Single_Line =>
            Show (Glyphs, Whole, Start_X (Texts.Width_Of (Glyphs, Whole) * S / 1_000.0), Single_Baseline);
         when Comb_Cells =>
            declare
               Cell : constant Long_Float := W / Long_Float (Cells);
            begin
               for K in 1 .. Natural'Min (Cells, Natural (Glyphs.Length)) loop
                  Show (Glyphs, (First => K, Last => K),
                        Box.Low.X + Long_Float (K - 1) * Cell + (Cell - Glyphs (K).Width * S / 1_000.0) / 2.0,
                        Single_Baseline);
               end loop;
            end;
         when Wrapped =>
            declare
               Y : Long_Float := Box.High.Y - Ascent * S;
            begin
               for L of Lines loop
                  exit when Y < Box.Low.Y - S;   --  the rest is clipped away
                  Show (Glyphs, L, Start_X (Texts.Width_Of (Glyphs, L) * S / 1_000.0), Y);
                  Y := Y - Line_Factor * S;
               end loop;
            end;
      end case;
   end Show_Layout;
begin
   if W <= 0.0 or else H <= 0.0 then
      return;
   end if;
   Encode (Words, Mode = Wrapped, Glyphs);
   if Glyphs.Is_Empty then
      return;
   end if;
   Whole := (First => 1, Last => Natural (Glyphs.Length));
   Choose_Size;
   if S <= 0.0 then
      return;
   end if;
   Emit ("BT /F1 " & Image (Checked (S)) & " Tf " & Fill);
   Show_Layout;
   Emit ("ET");
end Text_Block;
