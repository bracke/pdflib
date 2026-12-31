separate (Pdflib.Internal.Content.Compile_Page)
procedure Show (Bytes : Byte_Array; Adjustment : Long_Float) is
   T          : Text_State renames C.GS.Text;
   Paint      : constant Boolean := T.Render_Mode not in 3 | 7;
   Clip       : constant Boolean := T.Render_Mode >= 4;
   Scale      : constant Long_Float := T.Horizontal_Scale / 100.0;
   Glyph_Path : Segment_Vectors.Vector;
   Overflow   : Boolean := False;
   Index      : Natural;
   Item       : DC.Command;
   Run        : Natural := 0;
   Bytes_At   : constant Positive := Natural (Target.Bytes.Length) + 1;   --  where the run's bytes go

   procedure Add_Glyph_Segment (Segment : DC.Segment) is
   begin
      if Overflow then
         return;
      end if;
      C.Segments := C.Segments + 1;
      if C.Segments > Natural (Op.Profile.Path_Segments) then
         Overflow := True;
         return;
      end if;
      Glyph_Path.Append (Segment);
   end Add_Glyph_Segment;

   --  Emits the raw run, kept for text extraction, and sets Run.
   procedure Emit_Run is
   begin
      Reserve (Byte_Count (Bytes'Length));
      if Result /= Success then
         return;
      end if;
      Item := Base_Command (DC.Text_Run);
      Item.Text :=
        (Font              => T.Font,
         Size              => T.Size,
         Text_Matrix       => C.Text_Matrix,
         Matrix_Known      => C.Matrix_Known,
         Adjustment        => Adjustment,
         Character_Spacing => T.Character_Spacing,
         Word_Spacing      => T.Word_Spacing,
         Horizontal_Scale  => T.Horizontal_Scale,
         Leading           => T.Leading,
         Rise              => T.Rise,
         Render_Mode       => T.Render_Mode,
         Bytes             => (First => Natural (Target.Bytes.Length) + 1, Count => Bytes'Length));
      for B of Bytes loop
         Target.Bytes.Append (B);
      end loop;
      Emit (Item);
      if Result /= Success then
         return;
      end if;
      Run := (if C.Sub.Is_Empty and then C.Hidden_At = 0 and then C.In_Glyph = 0
              then Natural (Target.Commands.Length) else 0);
   end Emit_Run;

   --  The run's font is unavailable: nothing is drawn.
   procedure Without_Font is
   begin
      if Clip then
         --  The clip after ET would depend on the missing outlines.
         Fail (Diag.Feature_Unsupported, Unsupported_Feature);
         return;
      end if;
      C.Matrix_Known := False;   --  advances depend on the unavailable widths
      if C.Hidden_At = 0 and then C.Sub.Is_Empty and then C.In_Glyph = 0 then
         Target.Text_Complete := False;   --  its codes cannot be read
      end if;
   end Without_Font;

   --  Places, records and draws the glyphs of the run with the font of
   --  entry Index. Result /= Success when the run fails.
   procedure Show_Glyphs is
      F        : Fonts.Font renames C.Font_Set.Items (Index).Font.all;
      Vertical : constant Boolean := Fonts.Vertical (F);
      Position : Natural := Bytes'First;
      G        : Fonts.Glyph_Code;
      --  The rendering mode has no effect on a Type3 font's glyph procedures
      --  (SPECIFICATION D12): modes 4 .. 6 paint as 0 .. 2 and clip nothing.
      Type3    : constant Boolean := Fonts.Is_Type3 (F);
      Bitmaps  : constant Boolean := Fonts.Is_Bitmap (F);
      Draw     : Boolean := (Clip and then not Type3) or else (Paint and then C.Hidden_At = 0);
      Ascent   : constant Long_Float := Fonts.Ascent (F) / 1000.0;
      Descent  : constant Long_Float := Fonts.Descent (F) / 1000.0;
      Marked_Id : Integer := -1;
      Span      : Natural := 0;

      --  Text space (one unit an em) of glyph G to user space.
      --  A CJK substitute's glyph is first stretched to the PDF's width (D31).
      function Placement_Of (G : Fonts.Glyph_Code) return Geometry.Matrix is
        (Geometry.Multiply
           ((G.Stretch, 0.0, 0.0, 1.0, 0.0, 0.0),
            Geometry.Multiply
           ((if Vertical
             then (T.Size * Scale, 0.0, 0.0, T.Size, -G.Origin_X / 1000.0 * T.Size * Scale,
                   -G.Origin_Y / 1000.0 * T.Size + T.Rise)
             else (T.Size * Scale, 0.0, 0.0, T.Size, 0.0, T.Rise)),
            C.Text_Matrix)));

      --  Paints a bitmap glyph: its image over its box, a stencil in the
      --  fill colour (the stroke colour in mode 1); the box is its ink.
      procedure Paint_Bitmap (Picture : Fonts.Bitmap_Glyph; Glyph : Natural; Placement : Geometry.Matrix) is
         Saved : constant Graphics_State := C.GS;
         Key   : constant Long_Long_Integer := Long_Long_Integer (Index) * 2 ** 32 + Long_Long_Integer (Glyph);
         Id    : Natural;
         Low   : Geometry.Point := (Long_Float'Last, Long_Float'Last);
         High  : Geometry.Point := (Long_Float'First, Long_Float'First);
      begin
         if (if T.Render_Mode = 1 then Saved.Stroke_Space.No_Marks else Saved.Fill_Space.No_Marks) then
            return;   --  a /None colorant makes no marks
         end if;
         if C.Glyph_Images.Contains (Key) then
            Id := C.Glyph_Images.Element (Key);   --  listed once per build
         else
            Store_Image (Picture.Image, Id);
            if Result /= Success then
               return;
            end if;
            C.Glyph_Images.Insert (Key, Id);
         end if;
         C.GS.CTM := Geometry.Multiply
           (Geometry.Multiply ((Picture.Width, 0.0, 0.0, Picture.Height, Picture.Left, Picture.Bottom),
                               Placement), Saved.CTM);
         if T.Render_Mode = 1 then
            C.GS.Fill_Space := Saved.Stroke_Space;
            C.GS.Fill_Colour := Saved.Stroke_Colour;
            C.GS.Fill_Source := Saved.Stroke_Source;
            C.GS.Fill_Alpha := Saved.Stroke_Alpha;
            C.GS.Fill_Pattern := Saved.Stroke_Pattern;
            C.GS.Fill_Pattern_State := Saved.Stroke_Pattern_State;
            C.GS.Fill_Overprint := Saved.Stroke_Overprint;
         end if;
         Paint_Image (Id);
         for K in 0 .. 3 loop
            declare
               P : constant Geometry.Point :=
                 Geometry.Apply (C.GS.CTM, (Long_Float (K mod 2), Long_Float (K / 2)));
            begin
               Low := (Long_Float'Min (Low.X, P.X), Long_Float'Min (Low.Y, P.Y));
               High := (Long_Float'Max (High.X, P.X), Long_Float'Max (High.Y, P.Y));
            end;
         end loop;
         C.GS := Saved;
         if Result = Success then
            declare
               Last : DD.Cluster renames Target.Clusters.Reference (Target.Clusters.Last_Index);
            begin
               Last.Ink := (Low, High);
               Last.Has_Ink := True;
            end;
         end if;
      end Paint_Bitmap;

      --  The innermost MCID and the outermost ActualText span.
      procedure Find_Marks is
      begin
         for M of C.Marks loop
            if M.Marked_Id >= 0 then
               Marked_Id := M.Marked_Id;
            end if;
            if Span = 0 then
               Span := M.Span;
            end if;
         end loop;
      end Find_Marks;

      --  Checks that the run can clip and draw as asked; clears Draw for a
      --  font without a program in Best_Effort.
      procedure Check_Drawing is
      begin
         if Clip and then Bitmaps then
            --  A bitmap cannot join a clipping path.
            Fail (Diag.Feature_Unsupported, Unsupported_Feature);
            return;
         elsif Clip and then not Type3 then
            C.Clip_Text := True;
         end if;
         if Draw and then not Fonts.Has_Program (F) then
            --  Placed and extracted, but its glyphs cannot be drawn.
            if Clip then
               Fail (Fonts.Missing_Program (F), Unsupported_Feature);
               return;
            elsif C.Mode = Strict then
               Fail (Fonts.Missing_Program (F), Unsupported_Feature);
               return;
            end if;
            declare
               E : Font_Entry renames C.Font_Set.Items.Reference (Index);
            begin
               if not E.Reported then
                  E.Reported := True;
                  Op.Note (Fonts.Missing_Program (F), Diag.Warning, Local_Offset);
                  Op.Messages.Flag (Diag.Unsupported_Visible_Content);
               end if;
            end;
            C.Complete := False;
            Draw := False;
         end if;
      end Check_Drawing;

      --  Reads the next glyph G at Position and records its cluster.
      procedure Record_Glyph is
         Code_At : constant Positive := Position;
         Mapping : Fonts.Text_Mapping;
      begin
         Fonts.Next (F, Bytes, Position, G);
         Fonts.Map_Text (F, G, Mapping);
         Reserve (DD.Cluster_Bytes + DD.Scalar_Bytes * Byte_Count (Mapping.Count));
         if Result /= Success then
            return;
         end if;
         for K in 1 .. Mapping.Count loop
            Target.Scalars.Append (Mapping.Scalars (K));
         end loop;
         Target.Clusters.Append
           (DD.Cluster'(Run         => Run,
             Code_First  => Bytes_At + (Code_At - Bytes'First),
             Code_Length => G.Length,
             Code        => G.Code,
             Font        => Index,
             Glyph       => (if G.Found then G.Glyph else 0),
             Text_First  => Natural (Target.Scalars.Length) - Mapping.Count + 1,
             Text_Count  => Mapping.Count,
             Source      => DD.Text_Source'Val (Fonts.Text_Source'Pos (Mapping.Source)),
             Placement   => Geometry.Multiply
               (Geometry.Multiply
                  ((if Vertical
                    then (T.Size * Scale, 0.0, 0.0, T.Size, -G.Origin_X / 1000.0 * T.Size * Scale,
                          -G.Origin_Y / 1000.0 * T.Size + T.Rise)
                    else (T.Size * Scale, 0.0, 0.0, T.Size, 0.0, T.Rise)),
                   C.Text_Matrix),
                C.GS.CTM),
             Advance     => (0.0, 0.0),
             Width       => G.Width / 1000.0,
             Ascent      => Ascent,
             Descent     => Descent,
             Ink         => ((0.0, 0.0), (0.0, 0.0)),
             Has_Ink     => False,
             Visible     => Paint,
             Hidden      => C.Hidden_At > 0,
             Condition   => C.Condition,
             In_Program  => not C.Sub.Is_Empty or else C.In_Glyph > 0,
             Vertical    => Vertical,
             Marked_Id   => Marked_Id,
             Span        => Span));
         if C.Log /= null and then C.Sub.Is_Empty and then C.In_Glyph = 0 then
            declare
               Space : constant Long_Float := (if G.Length = 1 and then G.Code = 32 then T.Word_Spacing else 0.0);
               Width : constant Long_Float := Long_Float'Max (G.Width / 1000.0, 0.0);
            begin
               C.Log.Hits.Append
                 (Redaction_Log.Hit'(Kind         => Redaction_Log.Glyph,
                   Stream       => C.Form,
                   Op_First     => C.Op_First,
                   Op_Last      => C.Op_Last,
                   Element      => C.Element,
                   Code_First   => Code_At - Bytes'First + 1,
                   Code_Length  => G.Length,
                   Displacement =>
                     (if Vertical then G.Vertical_Advance / 1000.0 * T.Size else G.Width / 1000.0 * T.Size)
                     + T.Character_Spacing + Space,
                   Size         => T.Size,
                   Box          =>
                     Redaction_Log.Placed_Box
                       (Target.Clusters.Last_Element.Placement, 0.0, Descent, Width, Ascent),
                   others       => <>));
            end;
         end if;
      end Record_Glyph;

      --  Draws glyph G of a bitmap font.
      procedure Draw_Bitmap is
         Picture : Fonts.Bitmap_Glyph;
         Outcome : Fonts.Outline_Result;
      begin
         Fonts.Bitmap (F, G.Glyph, Picture, Outcome, Result);
         if Result /= Success then
            return;
         end if;
         case Outcome is
            when Fonts.Complete =>
               Paint_Bitmap (Picture, G.Glyph, Placement_Of (G));
            when Fonts.Malformed =>
               if C.Mode = Strict then
                  Fail (Diag.Font_Invalid);
                  return;
               end if;
               Later_Phase (Diag.Font_Invalid);
            when others =>
               Later_Phase (Diag.Glyph_Missing);
         end case;
      end Draw_Bitmap;

      --  The ink of the last cluster: the points of the glyph outline
      --  segments after Mark, control points included.
      procedure Record_Ink (Mark : Ada.Containers.Count_Type) is
         Low  : Geometry.Point := (Long_Float'Last, Long_Float'Last);
         High : Geometry.Point := (Long_Float'First, Long_Float'First);

         --  In canonical space.
         procedure Cover (User : Geometry.Point) is
            P : constant Geometry.Point := Geometry.Apply (C.GS.CTM, User);
         begin
            Low := (Long_Float'Min (Low.X, P.X), Long_Float'Min (Low.Y, P.Y));
            High := (Long_Float'Max (High.X, P.X), Long_Float'Max (High.Y, P.Y));
         end Cover;
      begin
         for K in Natural (Mark) + 1 .. Natural (Glyph_Path.Length) loop
            declare
               S : constant DC.Segment := Glyph_Path (K);
            begin
               case S.Kind is
                  when DC.Move_To | DC.Line_To =>
                     Cover (S.P1);
                  when DC.Curve_To =>
                     Cover (S.P1);
                     Cover (S.P2);
                     Cover (S.P3);
                  when DC.Close_Path =>
                     null;
               end case;
            end;
         end loop;
         if Low.X <= High.X then
            declare
               Last : DD.Cluster renames Target.Clusters.Reference (Target.Clusters.Last_Index);
            begin
               Last.Ink := (Low, High);
               Last.Has_Ink := True;
            end;
         end if;
      end Record_Ink;

      --  Draws glyph G of an outline font into Glyph_Path.
      procedure Draw_Outline is
         Placement : constant Geometry.Matrix := Placement_Of (G);
         Mark    : constant Ada.Containers.Count_Type := Glyph_Path.Length;
         Budget  : Natural := Natural (Op.Profile.Glyph_Outline_Points);
         Outcome : Fonts.Outline_Result;
      begin
         Fonts.Outline (F, G.Glyph, Placement, Budget, Add_Glyph_Segment'Access, Outcome);
         if Overflow then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
         end if;
         case Outcome is
            when Fonts.Complete =>
               if Glyph_Path.Length > Mark then
                  Record_Ink (Mark);
               end if;
            when Fonts.Budget_Exhausted | Fonts.Limit_Exceeded =>
               Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            when Fonts.Missing | Fonts.Malformed =>
               --  Never show part of a glyph as if it were whole.
               Glyph_Path.Set_Length (Mark);
               if Outcome = Fonts.Malformed and then C.Mode = Strict then
                  --  Malformed data, not an unsupported feature.
                  Fail (Diag.Font_Invalid);
                  return;
               end if;
               Later_Phase (if Outcome = Fonts.Missing then Diag.Glyph_Missing else Diag.Font_Invalid);
         end case;
      end Draw_Outline;

      --  Draws glyph G when the run draws.
      procedure Draw_Glyph is
      begin
         if not Draw then
            return;
         elsif not G.Found then
            Later_Phase (Diag.Glyph_Missing);
         elsif Type3 then
            Run_Glyph
              (F, Natural (G.Code),
               Geometry.Multiply
                 (Geometry.Multiply
                    (Fonts.Font_Matrix (F), Geometry.Multiply
                       ((T.Size * Scale, 0.0, 0.0, T.Size, 0.0, T.Rise), C.Text_Matrix)),
                  C.GS.CTM));
         elsif Bitmaps then
            Draw_Bitmap;
         else
            Draw_Outline;
         end if;
      end Draw_Glyph;

      --  Advances the text matrix past glyph G and records the advance.
      procedure Advance_Glyph is
         Space : constant Long_Float :=
           (if G.Length = 1 and then G.Code = 32 then T.Word_Spacing else 0.0);
         Before : constant Geometry.Matrix := C.Text_Matrix;
      begin
         if Vertical then
            Advance (G.Vertical_Advance / 1000.0 * T.Size + T.Character_Spacing + Space, True);
         else
            Advance ((G.Width / 1000.0 * T.Size + T.Character_Spacing + Space) * Scale, False);
         end if;
         declare
            From : constant Geometry.Point := Geometry.Apply (C.GS.CTM, (Before.E, Before.F));
            To   : constant Geometry.Point := Geometry.Apply (C.GS.CTM, (C.Text_Matrix.E, C.Text_Matrix.F));
         begin
            Target.Clusters.Reference (Target.Clusters.Last_Index).Advance := (To.X - From.X, To.Y - From.Y);
         end;
      end Advance_Glyph;
   begin
      Find_Marks;
      Check_Drawing;
      if Result /= Success then
         return;
      end if;
      if Adjustment /= 0.0 then
         Advance (-Adjustment / 1000.0 * T.Size * (if Vertical then 1.0 else Scale), Vertical);
      end if;
      while Position <= Bytes'Last loop
         Record_Glyph;
         if Result /= Success then
            return;
         end if;
         C.Glyphs := C.Glyphs + 1;
         if C.Glyphs > Natural (Op.Profile.Glyphs_Per_Page) then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
         end if;
         Op.Charge (1, Result);
         if Result /= Success then
            return;
         end if;
         Draw_Glyph;
         if Result /= Success then
            return;
         end if;
         Advance_Glyph;
      end loop;
   end Show_Glyphs;

   --  Paints the outlines collected for a painting rendering mode.
   procedure Paint_Glyph_Path is
      Stored : DC.Item_Range;
   begin
      Store_Segments (Glyph_Path, Stored);
      if Result /= Success then
         return;
      end if;
      declare
         --  A side whose space is a /None colorant makes no marks.
         Fills   : constant Boolean := T.Render_Mode in 0 | 2 | 4 | 6 and then not C.GS.Fill_Space.No_Marks;
         Strokes : constant Boolean :=
           T.Render_Mode in 1 | 2 | 5 | 6 and then not C.GS.Stroke_Space.No_Marks;
      begin
         if Fills or else Strokes then
            declare
               Saved : Graphics_State;
            begin
               Enter_Pattern_State (Fills, Strokes, Saved);
               if Result = Success then
                  Item := Base_Command ((if Fills and then Strokes then DC.Fill_And_Stroke_Path
                                         elsif Fills then DC.Fill_Path else DC.Stroke_Path));
                  Item.Path := Stored;
                  Item.Rule := DC.Nonzero;
                  Emit (Item);
               end if;
               Leave_Pattern_State (Saved);
            end;
         end if;
      end;
   end Paint_Glyph_Path;
begin
   Emit_Run;
   if Result /= Success then
      return;
   end if;
   Current_Font (Index);
   if Result /= Success then
      return;
   elsif Index = 0 then
      Without_Font;
      return;
   end if;
   --  The style of the entry, for its glyphs' Cluster.Font (D68).
   while Natural (Target.Fonts.Length) < Index loop
      Reserve (DD.Name_Bytes);
      if Result /= Success then
         return;
      end if;
      Target.Fonts.Append (DD.Font_Style'(others => <>));
   end loop;
   Target.Fonts.Replace_Element (Index, C.Font_Set.Items (Index).Style);
   Show_Glyphs;
   if Result /= Success then
      return;
   end if;
   if Paint and then not Glyph_Path.Is_Empty then
      Paint_Glyph_Path;
      if Result /= Success then
         return;
      end if;
   end if;
   if Clip then
      C.Text_Clip.Append (Glyph_Path);
   end if;
   C.Matrix_Known := True;
   Result := Success;
end Show;
