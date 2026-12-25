separate (Pdflib.Text.Run)
procedure Build_Items is
   Next_Span : Positive := 1;
   Last_Span : Natural := 0;   --  span of the last item, if it is one

   --  Counts each span's eligible glyphs, and whether any is selected.
   procedure Count_Span_Glyphs is
   begin
      for K in 1 .. Natural (Data.Clusters.Length) loop
         declare
            C : constant DD.Cluster := Data.Clusters (K);
         begin
            if Eligible (C) and then C.Span /= 0 then
               Span_Glyphs (C.Span) := Span_Glyphs (C.Span) + 1;
               Span_Selected (C.Span) := Span_Selected (C.Span) or else Selected (C);
            end if;
         end;
      end loop;
   end Count_Span_Glyphs;

   --  ActualText spans that carry no eligible glyph, at their place before cluster K.
   procedure Add_Text_Only_Spans (K : Positive) is
   begin
      while Next_Span <= Natural (Data.Spans.Length) and then Data.Spans (Next_Span).Before < K loop
         declare
            Sp : constant DD.Span := Data.Spans (Next_Span);
         begin
            if Span_Glyphs (Next_Span) = 0 and then not Use_Region and then not Sp.Hidden
              and then Internal.Optional_Content_States.Is_Shown (Shown, Sp.Condition) and then not Sp.In_Program
            then
               Add_Text_Only (Next_Span);
               Last_Span := 0;
            end if;
         end;
         Next_Span := Next_Span + 1;
      end loop;
   end Add_Text_Only_Spans;

   --  The text of a new item for cluster C: its span's ActualText, its own text, or a replacement.
   procedure Item_Text (C : DD.Cluster; It : in out Item) is
   begin
      if C.Span /= 0 then
         declare
            Sp : constant DD.Span := Data.Spans (C.Span);
         begin
            for J in 0 .. Sp.Text_Count - 1 loop
               Texts.Append (Data.Scalars (Sp.Text_First + J));
            end loop;
            It.Text_Count := Sp.Text_Count;
            It.Invalid := not Sp.Valid;
            It.Faulty := not Sp.Valid;
         end;
         Last_Span := C.Span;
      elsif C.Text_Count = 0 then
         Texts.Append (Replacement);
         It.Text_Count := 1;
         It.Faulty := True;
         It.Invalid := C.Source = DD.Invalid_Text;
         Last_Span := 0;
      else
         for J in 0 .. C.Text_Count - 1 loop
            Texts.Append (Data.Scalars (C.Text_First + J));
         end loop;
         It.Text_Count := C.Text_Count;
         Last_Span := 0;
      end if;
   end Item_Text;

   --  A new item for cluster K (C, of box Q).
   procedure New_Item (K : Positive; C : DD.Cluster; Q : Quad) is
      P   : constant Geometry.Matrix := C.Placement;
      Raw : constant Geometry.Point := (if C.Vertical then (-P.C, -P.D) else (P.A, P.B));
      N   : constant Long_Float := Math.Sqrt (Raw.X * Raw.X + Raw.Y * Raw.Y);
      It  : Item;
   begin
      It.Members_First := Natural (Members.Length) + 1;
      It.Members_Count := 1;
      Members.Append (K);
      It.Text_First := Natural (Texts.Length) + 1;
      Item_Text (C, It);
      It.Start := (P.E, P.F);
      It.Finish := (P.E + C.Advance.X, P.F + C.Advance.Y);
      It.Dir := (if N > 1.0E-12 then (Raw.X / N, Raw.Y / N) else (1.0, 0.0));
      It.Size := Math.Sqrt (abs (P.A * P.D - P.B * P.C));
      if not (It.Size > 1.0E-9) then
         It.Size := 1.0E-9;
      end if;
      declare
         Degrees : constant Long_Float :=
           Math.Arctan (It.Dir.Y, It.Dir.X) * 180.0 / Ada.Numerics.Pi;
      begin
         It.Key := Natural (Long_Float'Rounding (Degrees + 360.0)) mod 360;
      end;
      It.Bounds := Bounds_Of (Q);
      Items.Append (It);
   end New_Item;

   --  Cluster K: another glyph of the last item's ActualText span, a new item, or skipped.
   procedure Add_Cluster (K : Positive) is
      C : constant DD.Cluster := Data.Clusters (K);
      Q : constant Quad := Box_Of (C);
   begin
      if Eligible (C) and then (if C.Span /= 0 then Span_Selected (C.Span) else Selected (C)) then
         if C.Span /= 0 and then C.Span = Last_Span then
            --  Another glyph of the same ActualText span.
            declare
               It : Item renames Items.Reference (Items.Last_Index);
            begin
               Members.Append (K);
               It.Members_Count := It.Members_Count + 1;
               It.Finish := (C.Placement.E + C.Advance.X, C.Placement.F + C.Advance.Y);
               It.Bounds := Union (It.Bounds, Bounds_Of (Q));
            end;
         else
            New_Item (K, C, Q);
         end if;
      elsif Eligible (C) or else C.Span /= Last_Span then
         Last_Span := 0;
      end if;
   end Add_Cluster;

   --  Direction groups: each whole-degree direction joins the most
   --  frequent direction within Direction_Tolerance of it (taken in order
   --  of frequency, ties by the smaller angle), and the group's direction
   --  is the frame of all its items.
   procedure Group_Directions is
      Counts : array (0 .. 359) of Natural := [others => 0];
      Group  : array (0 .. 359) of Integer := [others => -1];

      function Distance (A, B : Natural) return Natural is
        (Natural'Min (abs (A - B), 360 - abs (A - B)));

      --  The most frequent direction not yet grouped, or -1.
      function Most_Frequent return Integer is
         Best : Integer := -1;
      begin
         for K in Counts'Range loop
            if Group (K) < 0 and then Counts (K) > 0
              and then (Best < 0 or else Counts (K) > Counts (Best))
            then
               Best := K;
            end if;
         end loop;
         return Best;
      end Most_Frequent;
   begin
      for It of Items loop
         if It.Geometric then
            Counts (It.Key) := Counts (It.Key) + 1;
         end if;
      end loop;
      loop
         declare
            Best : constant Integer := Most_Frequent;
         begin
            exit when Best < 0;
            for K in Counts'Range loop
               if Group (K) < 0 and then Counts (K) > 0 and then Distance (K, Best) <= Direction_Tolerance then
                  Group (K) := Best;
               end if;
            end loop;
         end;
      end loop;
      for It of Items loop
         if It.Geometric and then Group (It.Key) /= It.Key then
            declare
               Radians : constant Long_Float := Long_Float (Group (It.Key)) * Ada.Numerics.Pi / 180.0;
            begin
               It.Key := Group (It.Key);
               It.Dir := (Math.Cos (Radians), Math.Sin (Radians));
            end;
         end if;
      end loop;
   end Group_Directions;

   --  Frame coordinates and direction counts.
   procedure Frame_Items is
   begin
      for It of Items loop
         if It.Geometric then
            declare
               Normal : constant Geometry.Point := (-It.Dir.Y, It.Dir.X);
            begin
               It.U0 := Dot (It.Start, It.Dir);
               It.U1 := Long_Float'Max (Dot (It.Finish, It.Dir), It.U0);
               It.V := Dot (It.Start, Normal);
            end;
         end if;
         for J in 0 .. It.Text_Count - 1 loop
            case Class_Of (Texts (It.Text_First + J)) is
               when Left_To_Right => It.Left := It.Left + 1;
               when Right_To_Left => It.Right := It.Right + 1;
               when Number | Neutral => null;
            end case;
         end loop;
      end loop;
   end Frame_Items;
begin
   Count_Span_Glyphs;
   Charge (Byte_Count (Data.Clusters.Length) + 1);
   if Result /= Success then
      return;
   end if;
   for K in 1 .. Natural (Data.Clusters.Length) + 1 loop
      Add_Text_Only_Spans (K);
      exit when K > Natural (Data.Clusters.Length);
      Add_Cluster (K);
   end loop;
   Group_Directions;
   Frame_Items;
   Op.Reserve_Work (Item_Bytes * Byte_Count (Items.Length) + 8 * Byte_Count (Texts.Length), Result);
   if Result /= Success then
      Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
      return;
   end if;
   Reserved := Item_Bytes * Byte_Count (Items.Length) + 8 * Byte_Count (Texts.Length);
end Build_Items;
