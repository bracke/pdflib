with Ada.Numerics.Long_Elementary_Functions;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Pdflib.Internal.Display_Data;

package body Pdflib.Text is

   package DD renames Pdflib.Internal.Display_Data;
   package Diag renames Pdflib.Diagnostics;
   package Math renames Ada.Numerics.Long_Elementary_Functions;

   use type Ada.Containers.Count_Type;
   use type DD.Text_Source;

   Replacement : constant Natural := 16#FFFD#;
   Space       : constant Natural := 16#20#;
   Line_Feed   : constant Natural := 16#0A#;

   --  Accounted bytes of the stored result.
   Character_Bytes : constant := 12;
   Cluster_Bytes   : constant := 256;
   Line_Bytes      : constant := 64;
   Item_Bytes      : constant := 256;

   --  Heuristic thresholds, in ems of the larger of two glyphs' sizes.
   Space_Gap      : constant := 0.15;   --  a gap wider than this is a space
   Segment_Gap    : constant := 1.5;    --  a gap wider than this splits a line
   Baseline_Slack : constant := 0.4;    --  baselines closer than this share a line
   Line_Break_Shift : constant := 0.5;  --  source order: a baseline moved further starts a line
   Block_Distance : constant := 2.0;    --  segments within this stack into one block
   --  Writing directions within this many degrees form one group (lines of a
   --  slightly skewed scan, each with its own angle, are read together).
   Direction_Tolerance : constant := 3;

   overriding procedure Finalize (Item : in out Extracted_Text) is
   begin
      Clear (Item);
   end Finalize;

   procedure Clear (Item : in out Extracted_Text) is
   begin
      Item.Characters.Clear;
      Item.Owners.Clear;
      Item.Inserted.Clear;
      Item.Clusters.Clear;
      Item.Lines.Clear;
      Item.Words.Clear;
      Item.Complete := True;
      Item.Pool.Release_All;
   end Clear;

   function Text (Item : Extracted_Text) return Wide_Wide_String is
      Result : Wide_Wide_String (1 .. Natural (Item.Characters.Length));
   begin
      for K in Result'Range loop
         Result (K) := Item.Characters (K);
      end loop;
      return Result;
   end Text;

   function UTF_8 (Item : Extracted_Text) return Ada.Strings.UTF_Encoding.UTF_8_String is
     (Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode (Text (Item)));

   function Length (Item : Extracted_Text) return Natural is (Natural (Item.Characters.Length));

   function Cluster_Of (Item : Extracted_Text; Index : Positive) return Natural is (Item.Owners (Index));

   function Is_Inserted (Item : Extracted_Text; Index : Positive) return Boolean is (Item.Inserted (Index) = 1);

   function Cluster_Count (Item : Extracted_Text) return Natural is (Natural (Item.Clusters.Length));

   function Cluster (Item : Extracted_Text; Index : Positive) return Text_Cluster is (Item.Clusters (Index));

   function Line_Count (Item : Extracted_Text) return Natural is (Natural (Item.Lines.Length));

   function Line (Item : Extracted_Text; Index : Positive) return Text_Line is (Item.Lines (Index));

   function Word_Count (Item : Extracted_Text) return Natural is (Natural (Item.Words.Length));

   function Word (Item : Extracted_Text; Index : Positive) return Text_Word is (Item.Words (Index));

   function Is_Complete (Item : Extracted_Text) return Boolean is (Item.Complete);

   ---------------------------------------------------------------------------
   --  Geometry

   function Apply (M : Geometry.Matrix; X, Y : Long_Float) return Geometry.Point is
     ((M.A * X + M.C * Y + M.E, M.B * X + M.D * Y + M.F));

   function Dot (P, Q : Geometry.Point) return Long_Float is (P.X * Q.X + P.Y * Q.Y);

   function Box_Of (C : DD.Cluster) return Quad is
     [Apply (C.Placement, 0.0, C.Descent), Apply (C.Placement, C.Width, C.Descent),
      Apply (C.Placement, C.Width, C.Ascent), Apply (C.Placement, 0.0, C.Ascent)];

   function Bounds_Of (Q : Quad) return Geometry.Rectangle is
     (((Long_Float'Min (Long_Float'Min (Q (1).X, Q (2).X), Long_Float'Min (Q (3).X, Q (4).X)),
        Long_Float'Min (Long_Float'Min (Q (1).Y, Q (2).Y), Long_Float'Min (Q (3).Y, Q (4).Y))),
       (Long_Float'Max (Long_Float'Max (Q (1).X, Q (2).X), Long_Float'Max (Q (3).X, Q (4).X)),
        Long_Float'Max (Long_Float'Max (Q (1).Y, Q (2).Y), Long_Float'Max (Q (3).Y, Q (4).Y)))));

   function Union (A, B : Geometry.Rectangle) return Geometry.Rectangle is
     (((Long_Float'Min (A.Lower_Left.X, B.Lower_Left.X), Long_Float'Min (A.Lower_Left.Y, B.Lower_Left.Y)),
       (Long_Float'Max (A.Upper_Right.X, B.Upper_Right.X), Long_Float'Max (A.Upper_Right.Y, B.Upper_Right.Y))));

   --  Whether a convex quad and an axis-aligned rectangle share a point
   --  (separating axes: the rectangle's two and the quad's edge normals).
   function Intersects (Q : Quad; R : Geometry.Rectangle) return Boolean is
      Corners : constant Quad :=
        [R.Lower_Left, (R.Upper_Right.X, R.Lower_Left.Y), R.Upper_Right, (R.Lower_Left.X, R.Upper_Right.Y)];

      function Separated (Axis : Geometry.Point) return Boolean is
         Q_Low, R_Low   : Long_Float := Long_Float'Last;
         Q_High, R_High : Long_Float := Long_Float'First;
      begin
         if Axis.X = 0.0 and then Axis.Y = 0.0 then
            return False;
         end if;
         for K in Quad'Range loop
            Q_Low := Long_Float'Min (Q_Low, Dot (Q (K), Axis));
            Q_High := Long_Float'Max (Q_High, Dot (Q (K), Axis));
            R_Low := Long_Float'Min (R_Low, Dot (Corners (K), Axis));
            R_High := Long_Float'Max (R_High, Dot (Corners (K), Axis));
         end loop;
         return Q_High < R_Low or else R_High < Q_Low;
      end Separated;
   begin
      if Separated ((1.0, 0.0)) or else Separated ((0.0, 1.0)) then
         return False;
      end if;
      for K in Quad'Range loop
         declare
            Next : constant Geometry.Point := Q (K mod 4 + 1);
         begin
            if Separated ((-(Next.Y - Q (K).Y), Next.X - Q (K).X)) then
               return False;
            end if;
         end;
      end loop;
      return True;
   end Intersects;

   function Center_In (Q : Quad; R : Geometry.Rectangle) return Boolean is
      X : constant Long_Float := (Q (1).X + Q (2).X + Q (3).X + Q (4).X) / 4.0;
      Y : constant Long_Float := (Q (1).Y + Q (2).Y + Q (3).Y + Q (4).Y) / 4.0;
   begin
      return X >= R.Lower_Left.X and then X <= R.Upper_Right.X and then Y >= R.Lower_Left.Y
        and then Y <= R.Upper_Right.Y;
   end Center_In;

   ---------------------------------------------------------------------------
   --  Characters

   function Is_White (C : Natural) return Boolean is
     (C in 16#09# .. 16#0D# | 16#20# | 16#85# | 16#A0# | 16#1680# | 16#2000# .. 16#200A# | 16#2028# | 16#2029#
        | 16#202F# | 16#205F# | 16#3000#);

   type Direction_Class is (Left_To_Right, Right_To_Left, Number, Neutral);

   --  An approximation of the bidirectional class: the right-to-left
   --  scripts' blocks are strong right-to-left, ASCII and other digits are
   --  numbers, punctuation, symbols and spaces neutral, other letters strong
   --  left-to-right.
   function Class_Of (C : Natural) return Direction_Class is
     (if C in 16#0590# .. 16#08FF# | 16#FB1D# .. 16#FDFF# | 16#FE70# .. 16#FEFF# | 16#1_0800# .. 16#1_0FFF#
           | 16#1_E800# .. 16#1_EFFF#
      then Right_To_Left
      elsif C in 16#30# .. 16#39# | 16#0660# .. 16#0669# | 16#06F0# .. 16#06F9# | 16#FF10# .. 16#FF19# then Number
      elsif C < 16#41# or else C in 16#5B# .. 16#60# | 16#7B# .. 16#BF# | 16#D7# | 16#F7# | 16#2000# .. 16#2BFF#
        | 16#3000# .. 16#303F# | 16#FE30# .. 16#FE4F# | 16#FF00# .. 16#FF0F# | 16#FF1A# .. 16#FF20#
        | 16#FFF0# .. 16#FFFF#
      then Neutral
      else Left_To_Right);

   ---------------------------------------------------------------------------
   --  Extraction

   type Item is record
      Members_First : Positive := 1;   --  in Members
      Members_Count : Natural := 0;
      Text_First    : Positive := 1;   --  in Texts
      Text_Count    : Natural := 0;
      Geometric     : Boolean := True;
      Anchor        : Natural := 0;    --  a text-only item: the item it follows
      Faulty        : Boolean := False;   --  unmapped or invalid text
      Invalid       : Boolean := False;
      Start         : Geometry.Point := (0.0, 0.0);
      Finish        : Geometry.Point := (0.0, 0.0);
      Dir           : Geometry.Point := (1.0, 0.0);
      Size          : Long_Float := 1.0;
      Key           : Natural := 0;    --  writing direction in whole degrees
      U0, U1, V     : Long_Float := 0.0;   --  along the line, and across it
      Bounds        : Geometry.Rectangle := ((0.0, 0.0), (0.0, 0.0));
      Left, Right   : Natural := 0;    --  strong characters of each direction
      Reversed      : Boolean := False;   --  read against its advance (right to left)
   end record;

   package Item_Vectors is new Ada.Containers.Vectors (Positive, Item);

   type Index_Array is array (Positive range <>) of Positive;

   --  A stable merge sort of indices by Less.
   procedure Sort (Data : in out Index_Array; Less : not null access function (A, B : Positive) return Boolean) is
      Work : Index_Array (Data'Range);
      Width : Natural := 1;
   begin
      while Width < Data'Length loop
         declare
            Low : Natural := Data'First;
         begin
            while Low <= Data'Last loop
               declare
                  Mid  : constant Natural := Natural'Min (Low + Width - 1, Data'Last);
                  High : constant Natural := Natural'Min (Low + 2 * Width - 1, Data'Last);
                  I    : Natural := Low;
                  J    : Natural := Mid + 1;
               begin
                  for K in Low .. High loop
                     if I <= Mid and then (J > High or else not Less (Data (J), Data (I))) then
                        Work (K) := Data (I);
                        I := I + 1;
                     else
                        Work (K) := Data (J);
                        J := J + 1;
                     end if;
                  end loop;
               end;
               Low := Low + 2 * Width;
            end loop;
         end;
         Data := Work;
         Width := 2 * Width;
      end loop;
   end Sort;

   function Log_Cost (N : Natural) return Byte_Count is
      Bits : Byte_Count := 1;
      V    : Natural := N;
   begin
      while V > 1 loop
         V := V / 2;
         Bits := Bits + 1;
      end loop;
      return Byte_Count (N) * Bits;
   end Log_Cost;

   procedure Run
     (List       : Display_Lists.Display_List;
      Use_Region : Boolean;
      Region     : Geometry.Rectangle;
      Mode       : Selection_Mode;
      Target     : in out Extracted_Text;
      Messages   : out Diagnostics.Diagnostic_List;
      Result     : out Status;
      Options    : Extraction_Options;
      Cancel     : Cancellation.Token_Access)
   is
      Data     : DD.Snapshot renames DD.Get (List).all;
      Op       : Internal.Budgets.Operation;
      Cap      : Natural;
      Items    : Item_Vectors.Vector;
      Members  : Natural_Vectors.Vector;   --  cluster indices, grouped by item
      Texts    : Natural_Vectors.Vector;   --  item texts
      Order    : Natural_Vectors.Vector;   --  items in output order
      Breaks   : Natural_Vectors.Vector;   --  per Order position: 0 none, 1 space, 2 line break before it
      Reserved : Byte_Count := 0;
      Unmapped_Seen, Invalid_Seen : Boolean := False;

      procedure Fail (Id : Diag.Code; Value : Status) is
      begin
         Op.Fail (Id, Value, Result);
      end Fail;

      function Eligible (C : DD.Cluster) return Boolean is
        (not C.In_Program and then not C.Hidden and then (C.Visible or else Options.Include_Invisible));

      function Selected (C : DD.Cluster) return Boolean is
        (not Use_Region
         or else (case Mode is
                     when Intersecting => Intersects (Box_Of (C), Region),
                     when Center_Inside => Center_In (Box_Of (C), Region)));

      procedure Charge (Units : Byte_Count) is
      begin
         Op.Charge (Units, Result);
      end Charge;

      --  Spans: whether any glyph is eligible, and selected.
      Span_Glyphs   : array (1 .. Natural (Data.Spans.Length)) of Natural := [others => 0];
      Span_Selected : array (1 .. Natural (Data.Spans.Length)) of Boolean := [others => False];

      procedure Add_Text_Only (S : Positive) is
         Sp : constant DD.Span := Data.Spans (S);
         It : Item := (Geometric => False, Text_First => Natural (Texts.Length) + 1, Text_Count => Sp.Text_Count,
                       Members_First => Natural (Members.Length) + 1, others => <>);
      begin
         for K in 0 .. Sp.Text_Count - 1 loop
            Texts.Append (Data.Scalars (Sp.Text_First + K));
         end loop;
         It.Invalid := not Sp.Valid;
         It.Faulty := not Sp.Valid;
         --  It follows the last geometric item before it.
         for K in reverse 1 .. Natural (Items.Length) loop
            if Items (K).Geometric then
               It.Anchor := K;
               exit;
            end if;
         end loop;
         Items.Append (It);
      end Add_Text_Only;

      procedure Build_Items is
         Next_Span : Positive := 1;
         Last_Span : Natural := 0;   --  span of the last item, if it is one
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
         Charge (Byte_Count (Data.Clusters.Length) + 1);
         if Result /= Success then
            return;
         end if;
         for K in 1 .. Natural (Data.Clusters.Length) + 1 loop
            --  ActualText spans that carry no eligible glyph, at their place.
            while Next_Span <= Natural (Data.Spans.Length) and then Data.Spans (Next_Span).Before < K loop
               declare
                  Sp : constant DD.Span := Data.Spans (Next_Span);
               begin
                  if Span_Glyphs (Next_Span) = 0 and then not Use_Region and then not Sp.Hidden
                    and then not Sp.In_Program
                  then
                     Add_Text_Only (Next_Span);
                     Last_Span := 0;
                  end if;
               end;
               Next_Span := Next_Span + 1;
            end loop;
            exit when K > Natural (Data.Clusters.Length);
            declare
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
                     declare
                        P   : constant Geometry.Matrix := C.Placement;
                        Raw : constant Geometry.Point := (if C.Vertical then (-P.C, -P.D) else (P.A, P.B));
                        N   : constant Long_Float := Math.Sqrt (Raw.X * Raw.X + Raw.Y * Raw.Y);
                        It  : Item;
                     begin
                        It.Members_First := Natural (Members.Length) + 1;
                        It.Members_Count := 1;
                        Members.Append (K);
                        It.Text_First := Natural (Texts.Length) + 1;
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
                     end;
                  end if;
               elsif Eligible (C) or else C.Span /= Last_Span then
                  Last_Span := 0;
               end if;
            end;
         end loop;
         --  Direction groups: each whole-degree direction joins the most
         --  frequent direction within Direction_Tolerance of it (taken in order
         --  of frequency, ties by the smaller angle), and the group's direction
         --  is the frame of all its items.
         declare
            Counts : array (0 .. 359) of Natural := [others => 0];
            Group  : array (0 .. 359) of Integer := [others => -1];

            function Distance (A, B : Natural) return Natural is
              (Natural'Min (abs (A - B), 360 - abs (A - B)));
         begin
            for It of Items loop
               if It.Geometric then
                  Counts (It.Key) := Counts (It.Key) + 1;
               end if;
            end loop;
            loop
               declare
                  Best : Integer := -1;
               begin
                  for K in Counts'Range loop
                     if Group (K) < 0 and then Counts (K) > 0
                       and then (Best < 0 or else Counts (K) > Counts (Best))
                     then
                        Best := K;
                     end if;
                  end loop;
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
         end;
         --  Frame coordinates and direction counts.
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
         Op.Reserve_Work (Item_Bytes * Byte_Count (Items.Length) + 8 * Byte_Count (Texts.Length), Result);
         if Result /= Success then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
         end if;
         Reserved := Item_Bytes * Byte_Count (Items.Length) + 8 * Byte_Count (Texts.Length);
      end Build_Items;

      function Gap_Kind (A, B : Item) return Natural is
         S : constant Long_Float := Long_Float'Max (A.Size, B.Size);
      begin
         if A.Key /= B.Key or else abs (B.V - A.V) > Line_Break_Shift * S then
            return 2;
         elsif B.U0 - A.U1 > Space_Gap * S or else B.U0 < A.U0 - S then
            return 1;
         else
            return 0;
         end if;
      end Gap_Kind;

      --  Source order: the items as shown, separators from their geometry.
      procedure Source_Layout is
         Previous : Natural := 0;
      begin
         for K in 1 .. Natural (Items.Length) loop
            Order.Append (K);
            if Items (K).Geometric and then Previous /= 0 then
               Breaks.Append (Gap_Kind (Items (Previous), Items (K)));
            else
               Breaks.Append (0);
            end if;
            if Items (K).Geometric then
               Previous := K;
            end if;
         end loop;
      end Source_Layout;

      --  Reading order: directions, lines, segments, blocks.
      procedure Reading_Layout is
         Count : Natural := 0;
      begin
         for It of Items loop
            if It.Geometric then
               Count := Count + 1;
            end if;
         end loop;
         if Count = 0 then
            Source_Layout;
            return;
         end if;
         Charge (3 * Log_Cost (Count) + 1);
         if Result /= Success then
            return;
         end if;
         declare
            All_Items : Index_Array (1 .. Count);
            Group_Size : array (0 .. 359) of Natural := [others => 0];
            N : Natural := 0;

            function By_Group_Then_Position (A, B : Positive) return Boolean is
               IA : Item renames Items (A);
               IB : Item renames Items (B);
            begin
               if IA.Key /= IB.Key then
                  return Group_Size (IA.Key) > Group_Size (IB.Key)
                    or else (Group_Size (IA.Key) = Group_Size (IB.Key) and then IA.Key < IB.Key);
               elsif IA.V /= IB.V then
                  return IA.V > IB.V;
               else
                  return IA.U0 < IB.U0;
               end if;
            end By_Group_Then_Position;

            function By_Position (A, B : Positive) return Boolean is (Items (A).U0 < Items (B).U0);

            --  Segments: Seg_First (S) .. Seg_Last (S) in Visual; Seg_Line (S).
            Visual    : Index_Array (1 .. Count);
            Seg_First, Seg_Last, Seg_Line : Natural_Vectors.Vector;
            Line_Count_Value : Natural := 0;
         begin
            for K in 1 .. Natural (Items.Length) loop
               if Items (K).Geometric then
                  N := N + 1;
                  All_Items (N) := K;
                  Group_Size (Items (K).Key) := Group_Size (Items (K).Key) + 1;
               end if;
            end loop;
            Sort (All_Items, By_Group_Then_Position'Access);
            --  Lines: consecutive items of one direction within the
            --  baseline slack of the line's first item; then segments.
            declare
               K : Positive := 1;
               V_Pos : Natural := 0;
            begin
               while K <= Count loop
                  declare
                     First : constant Positive := K;
                     Lead  : Item renames Items (All_Items (First));
                  begin
                     while K + 1 <= Count
                       and then Items (All_Items (K + 1)).Key = Lead.Key
                       and then abs (Items (All_Items (K + 1)).V - Lead.V)
                         <= Baseline_Slack * Long_Float'Max (Lead.Size, Items (All_Items (K + 1)).Size)
                     loop
                        K := K + 1;
                     end loop;
                     declare
                        Line_Items : Index_Array := All_Items (First .. K);
                     begin
                        Sort (Line_Items, By_Position'Access);
                        Line_Count_Value := Line_Count_Value + 1;
                        Seg_First.Append (V_Pos + 1);
                        Seg_Line.Append (Line_Count_Value);
                        for J in Line_Items'Range loop
                           if J > Line_Items'First then
                              declare
                                 A : Item renames Items (Line_Items (J - 1));
                                 B : Item renames Items (Line_Items (J));
                              begin
                                 if B.U0 - A.U1 > Segment_Gap * Long_Float'Max (A.Size, B.Size) then
                                    Seg_Last.Append (V_Pos);
                                    Seg_First.Append (V_Pos + 1);
                                    Seg_Line.Append (Line_Count_Value);
                                 end if;
                              end;
                           end if;
                           V_Pos := V_Pos + 1;
                           Visual (V_Pos) := Line_Items (J);
                        end loop;
                        Seg_Last.Append (V_Pos);
                     end;
                     K := K + 1;
                  end;
               end loop;
            end;
            --  Blocks: each segment joins the oldest open block of its
            --  direction whose last segment is on an earlier line, overlaps
            --  it along the line and lies within Block_Distance.
            declare
               Segments : constant Natural := Natural (Seg_First.Length);
               type Block is record
                  First_Segment : Positive := 1;
                  Last_Segment  : Positive := 1;
                  Open          : Boolean := True;
               end record;
               package Block_Vectors is new Ada.Containers.Vectors (Positive, Block);
               Blocks : Block_Vectors.Vector;
               Next_In_Block : array (1 .. Segments) of Natural := [others => 0];

               function Low (S : Positive) return Long_Float is (Items (Visual (Seg_First (S))).U0);
               function High (S : Positive) return Long_Float is (Items (Visual (Seg_Last (S))).U1);
               function Base (S : Positive) return Long_Float is (Items (Visual (Seg_First (S))).V);
               function Size (S : Positive) return Long_Float is (Items (Visual (Seg_First (S))).Size);
               function Key (S : Positive) return Natural is (Items (Visual (Seg_First (S))).Key);

               Open_Blocks : Natural_Vectors.Vector;

               function Block_Before (A, B : Positive) return Boolean is
                 (Seg_Line (Blocks (A).First_Segment) < Seg_Line (Blocks (B).First_Segment)
                  or else (Seg_Line (Blocks (A).First_Segment) = Seg_Line (Blocks (B).First_Segment)
                           and then Low (Blocks (A).First_Segment) < Low (Blocks (B).First_Segment)));
            begin
               for S in 1 .. Segments loop
                  declare
                     Found : Natural := 0;
                     Keep  : Natural_Vectors.Vector;
                  begin
                     for B of Open_Blocks loop
                        Charge (1);
                        if Result /= Success then
                           return;
                        end if;
                        declare
                           L : constant Positive := Blocks (B).Last_Segment;
                           Reach : constant Long_Float := Block_Distance * Long_Float'Max (Size (L), Size (S));
                        begin
                           if Key (L) /= Key (S) or else Base (L) - Base (S) <= Reach then
                              Keep.Append (B);   --  still open
                           end if;
                           if Found = 0 and then Key (L) = Key (S) and then Seg_Line (L) /= Seg_Line (S)
                             and then Base (L) - Base (S) <= Reach
                             and then Long_Float'Min (High (L), High (S)) > Long_Float'Max (Low (L), Low (S))
                           then
                              Found := B;
                           end if;
                        end;
                     end loop;
                     Open_Blocks := Keep;
                     if Found = 0 then
                        Blocks.Append (Block'(First_Segment => S, Last_Segment => S, Open => True));
                        Found := Natural (Blocks.Length);
                        Open_Blocks.Append (Found);
                     else
                        Next_In_Block (Blocks (Found).Last_Segment) := S;
                        Blocks.Reference (Found).Last_Segment := S;
                     end if;
                  end;
               end loop;
               declare
                  Block_Order : Index_Array (1 .. Natural (Blocks.Length));
                  First_Out   : Boolean := True;

                  --  More strong right-to-left than left-to-right characters on the page.
                  function Dominant_Right_To_Left return Boolean is
                     Lefts, Rights : Natural := 0;
                  begin
                     for It of Items loop
                        Lefts := Lefts + It.Left;
                        Rights := Rights + It.Right;
                     end loop;
                     return Rights > Lefts;
                  end Dominant_Right_To_Left;

                  Page_Right_To_Left : constant Boolean := Dominant_Right_To_Left;
               begin
                  for B in Block_Order'Range loop
                     Block_Order (B) := B;
                  end loop;
                  Sort (Block_Order, Block_Before'Access);
                  for B of Block_Order loop
                     declare
                        S : Natural := Blocks (B).First_Segment;
                     begin
                        while S /= 0 loop
                           --  The segment's items, right to left when it is
                           --  mostly right-to-left (left-to-right and number
                           --  runs kept in order).
                           declare
                              F       : constant Positive := Seg_First (S);
                              L       : constant Positive := Seg_Last (S);
                              Lefts, Rights : Natural := 0;
                              Out_Seq : Index_Array (F .. L);
                              Space_Before : array (F .. L) of Boolean := [others => False];
                           begin
                              for J in F .. L loop
                                 Lefts := Lefts + Items (Visual (J)).Left;
                                 Rights := Rights + Items (Visual (J)).Right;
                                 if J > F then
                                    declare
                                       A : Item renames Items (Visual (J - 1));
                                       Bi : Item renames Items (Visual (J));
                                    begin
                                       Space_Before (J) := Bi.U0 - A.U1 > Space_Gap * Long_Float'Max (A.Size, Bi.Size);
                                    end;
                                 end if;
                              end loop;
                              --  A segment of one direction reads in it; a mixed
                              --  segment in the page's dominant direction
                              --  (UAX #9 P2 cannot be applied to visual order).
                              if Rights > 0 and then (Lefts = 0 or else Page_Right_To_Left) then
                                 declare
                                    Pos : Natural := F;
                                    J   : Integer := L;
                                 begin
                                    while J >= F loop
                                       if Items (Visual (J)).Right = 0 and then Items (Visual (J)).Left + 1 > 0
                                         and then (Items (Visual (J)).Left > 0
                                                   or else Class_Of (Texts (Items (Visual (J)).Text_First)) = Number)
                                       then
                                          --  A left-to-right run: back to its start, then forward.
                                          declare
                                             Run_End : constant Integer := J;
                                          begin
                                             while J - 1 >= F and then Items (Visual (J - 1)).Right = 0 loop
                                                J := J - 1;
                                             end loop;
                                             for R in J .. Run_End loop
                                                Out_Seq (Pos) := R;
                                                Pos := Pos + 1;
                                             end loop;
                                             J := J - 1;
                                          end;
                                       else
                                          Out_Seq (Pos) := J;
                                          Items.Reference (Visual (J)).Reversed := True;
                                          Pos := Pos + 1;
                                          J := J - 1;
                                       end if;
                                    end loop;
                                 end;
                              else
                                 --  Left to right: each embedded right-to-left run
                                 --  (from a right-to-left item to the last one
                                 --  before a left-to-right item, neutrals and
                                 --  numbers included) is reversed in place,
                                 --  number runs inside it kept in order.
                                 declare
                                    Pos : Natural := F;
                                    J   : Natural := F;

                                    function Is_Number (X : Positive) return Boolean is
                                      (Items (Visual (X)).Right = 0 and then Items (Visual (X)).Left = 0
                                       and then Items (Visual (X)).Text_Count > 0
                                       and then Class_Of (Texts (Items (Visual (X)).Text_First)) = Number);
                                 begin
                                    while J <= L loop
                                       if Items (Visual (J)).Right > 0 then
                                          declare
                                             Run_End : Natural := J;
                                             R       : Integer;
                                          begin
                                             for K in J + 1 .. L loop
                                                exit when Items (Visual (K)).Left > 0;
                                                if Items (Visual (K)).Right > 0 then
                                                   Run_End := K;
                                                end if;
                                             end loop;
                                             R := Run_End;
                                             while R >= J loop
                                                if Is_Number (R) then
                                                   declare
                                                      Number_End : constant Natural := R;
                                                   begin
                                                      while R - 1 >= J and then Is_Number (R - 1) loop
                                                         R := R - 1;
                                                      end loop;
                                                      for X in R .. Number_End loop
                                                         Out_Seq (Pos) := X;
                                                         Pos := Pos + 1;
                                                      end loop;
                                                      R := R - 1;
                                                   end;
                                                else
                                                   Out_Seq (Pos) := R;
                                                   Items.Reference (Visual (R)).Reversed := True;
                                                   Pos := Pos + 1;
                                                   R := R - 1;
                                                end if;
                                             end loop;
                                             J := Run_End + 1;
                                          end;
                                       else
                                          Out_Seq (Pos) := J;
                                          Pos := Pos + 1;
                                          J := J + 1;
                                       end if;
                                    end loop;
                                 end;
                              end if;
                              for P in Out_Seq'Range loop
                                 Order.Append (Visual (Out_Seq (P)));
                                 if P = F then
                                    Breaks.Append (if First_Out then 0 else 2);
                                 else
                                    --  A space when any visual gap between the two is one.
                                    declare
                                       Lo : constant Positive := Natural'Min (Out_Seq (P - 1), Out_Seq (P)) + 1;
                                       Hi : constant Positive := Natural'Max (Out_Seq (P - 1), Out_Seq (P));
                                    begin
                                       Breaks.Append (if (for some G in Lo .. Hi => Space_Before (G)) then 1 else 0);
                                    end;
                                 end if;
                                 First_Out := False;
                              end loop;
                           end;
                           S := Next_In_Block (S);
                        end loop;
                     end;
                  end loop;
               end;
            end;
         end;
         --  Text-only items after their anchors (at the start without one).
         declare
            Placed : Natural_Vectors.Vector;
            Placed_Breaks : Natural_Vectors.Vector;

            procedure Followers (Anchor : Natural) is
            begin
               for K in 1 .. Natural (Items.Length) loop
                  if not Items (K).Geometric and then Items (K).Anchor = Anchor then
                     Placed.Append (K);
                     Placed_Breaks.Append (0);
                  end if;
               end loop;
            end Followers;
         begin
            if (for some It of Items => not It.Geometric) then
               Charge (Byte_Count (Items.Length) * Byte_Count (Order.Length + 1));
               if Result /= Success then
                  return;
               end if;
               Followers (0);
               for P in 1 .. Natural (Order.Length) loop
                  Placed.Append (Order (P));
                  Placed_Breaks.Append (Breaks (P));
                  Followers (Order (P));
               end loop;
               Order := Placed;
               Breaks := Placed_Breaks;
            end if;
         end;
         Op.Messages.Flag (Diag.Heuristic_Reading_Order);
      end Reading_Layout;

      --  Writes the result.
      procedure Emit is
         Line_Start : Positive := 1;
         Line_Bounds : Geometry.Rectangle := ((0.0, 0.0), (0.0, 0.0));
         Line_Dir : Geometry.Point := (1.0, 0.0);
         Line_Has : Boolean := False;

         procedure Put (Ch : Natural; Owner : Natural; Inserted : Boolean) is
         begin
            if Natural (Target.Characters.Length) >= Cap then
               Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
               return;
            end if;
            Target.Characters.Append (Wide_Wide_Character'Val (Ch));
            Target.Owners.Append (Owner);
            Target.Inserted.Append (if Inserted then 1 else 0);
         end Put;

         function Last_Is_White return Boolean is
           (not Target.Characters.Is_Empty
            and then Is_White (Wide_Wide_Character'Pos (Target.Characters.Last_Element)));

         procedure Close_Line is
         begin
            if Line_Has then
               Target.Lines.Append (Text_Line'(Text_First => Line_Start,
                                     Text_Last  => Natural (Target.Characters.Length),
                                     Bounds     => Line_Bounds,
                                     Direction  => Line_Dir));
            end if;
            Line_Has := False;
         end Close_Line;
      begin
         for P in 1 .. Natural (Order.Length) loop
            declare
               It    : constant Item := Items (Order (P));
               Kind  : constant Natural := Breaks (P);
               Leads_White : constant Boolean := It.Text_Count > 0 and then Is_White (Texts (It.Text_First));
            begin
               if Kind = 2 then
                  Close_Line;
                  if Options.Insert_Line_Breaks then
                     if Target.Characters.Is_Empty
                       or else Wide_Wide_Character'Pos (Target.Characters.Last_Element) /= Line_Feed
                     then
                        Put (Line_Feed, 0, True);
                     end if;
                  elsif Options.Insert_Spaces and then not Last_Is_White and then not Leads_White then
                     Put (Space, 0, True);
                  end if;
                  Line_Start := Natural (Target.Characters.Length) + 1;
               elsif Kind = 1 and then Options.Insert_Spaces and then not Last_Is_White and then not Leads_White then
                  Put (Space, 0, True);
               end if;
               exit when Result /= Success;
               if Target.Characters.Is_Empty and then not Line_Has then
                  Line_Start := 1;
               end if;
               declare
                  First_Char   : constant Positive := Natural (Target.Characters.Length) + 1;
                  First_Member : constant Positive := Natural (Target.Clusters.Length) + 1;
               begin
                  for J in 0 .. It.Text_Count - 1 loop
                     Put (Texts (It.Text_First + J), (if It.Members_Count > 0 then First_Member else 0), False);
                     exit when Result /= Success;
                  end loop;
                  exit when Result /= Success;
                  for J in 0 .. It.Members_Count - 1 loop
                     declare
                        Index : constant Positive := Members (It.Members_First + J);
                        C     : constant DD.Cluster := Data.Clusters (Index);
                        Q     : constant Quad := Box_Of (C);
                     begin
                        Target.Clusters.Append
                          (Text_Cluster'(Text_First        => First_Char,
                            Text_Last         => First_Char + It.Text_Count - 1,
                            Source_Index      => Index,
                            Code              => C.Code,
                            Code_Length       => C.Code_Length,
                            Font              => C.Font,
                            Glyph             => C.Glyph,
                            Box               => Q,
                            Baseline_Start    => Apply (C.Placement, 0.0, 0.0),
                            Baseline_End      => Apply (C.Placement, C.Width, 0.0),
                            Advance           => C.Advance,
                            Ink               => C.Ink,
                            Has_Ink           => C.Has_Ink,
                            Visible           => C.Visible,
                            Vertical          => C.Vertical,
                            Right_To_Left     => It.Reversed,
                            Source            =>
                              (if C.Span /= 0 then Actual_Text
                               else (case C.Source is
                                        when DD.From_To_Unicode => To_Unicode,
                                        when DD.From_Unicode_Encoding => Unicode_Encoding,
                                        when DD.From_Collection => Collection_Map,
                                        when DD.From_Glyph_Name => Glyph_Name,
                                        when DD.From_Font_Cmap => Font_Cmap,
                                        when DD.No_Text => Unmapped,
                                        when DD.Invalid_Text => Invalid_Mapping)),
                            Marked_Content_Id => C.Marked_Id));
                     end;
                  end loop;
               end;
               if It.Geometric then
                  if not Line_Has then
                     Line_Bounds := It.Bounds;
                     Line_Dir := It.Dir;
                     Line_Has := True;
                  else
                     Line_Bounds := Union (Line_Bounds, It.Bounds);
                  end if;
               end if;
               if It.Faulty then
                  if It.Invalid then
                     Invalid_Seen := True;
                  else
                     Unmapped_Seen := True;
                  end if;
               end if;
            end;
         end loop;
         if Result = Success then
            Close_Line;
         end if;
      end Emit;

      --  Words: runs of non-white-space characters within each line.
      procedure Find_Words is
      begin
         for L of Target.Lines loop
            declare
               K : Natural := L.Text_First;
            begin
               while K <= L.Text_Last loop
                  if Is_White (Wide_Wide_Character'Pos (Target.Characters (K))) then
                     K := K + 1;
                  else
                     declare
                        First  : constant Positive := K;
                        Bounds : Geometry.Rectangle := ((0.0, 0.0), (0.0, 0.0));
                        Has    : Boolean := False;
                     begin
                        while K <= L.Text_Last and then not Is_White (Wide_Wide_Character'Pos (Target.Characters (K)))
                        loop
                           declare
                              Owner : constant Natural := Target.Owners (K);
                           begin
                              if Owner /= 0 and then (K = First or else Target.Owners (K - 1) /= Owner) then
                                 --  Every cluster of the owner's group.
                                 declare
                                    J : Natural := Owner;
                                 begin
                                    while J <= Natural (Target.Clusters.Length)
                                      and then Target.Clusters (J).Text_First = Target.Clusters (Owner).Text_First
                                    loop
                                       declare
                                          B : constant Geometry.Rectangle := Bounds_Of (Target.Clusters (J).Box);
                                       begin
                                          Bounds := (if Has then Union (Bounds, B) else B);
                                          Has := True;
                                       end;
                                       J := J + 1;
                                    end loop;
                                 end;
                              end if;
                           end;
                           K := K + 1;
                        end loop;
                        Target.Words.Append (Text_Word'(Text_First => First, Text_Last => K - 1, Bounds => Bounds));
                     end;
                  end if;
               end loop;
            end;
         end loop;
      end Find_Words;

   begin
      Clear (Target);
      Messages.Clear;
      Op.Start (Data.Session, Data.Profile, Cancel, Result => Result);
      if Result /= Success then
         Messages := Op.Messages.all;
         return;
      end if;
      Op.Set_Page (Data.Page_Index);
      Result := Op.Poll;   --  a token cancelled before the call is honoured at once
      if Result /= Success then
         Messages := Op.Messages.all;
         return;
      end if;
      Cap := Natural (Data.Profile.Extracted_Characters);
      if Options.Max_Characters > 0 then
         Cap := Natural'Min (Cap, Options.Max_Characters);
      end if;
      Build_Items;
      if Result = Success then
         if Options.Order = Source_Order then
            Source_Layout;
         else
            Reading_Layout;
         end if;
      end if;
      if Result = Success then
         Charge (Byte_Count (Texts.Length) + Byte_Count (Order.Length) + 1);
      end if;
      if Result = Success then
         Emit;
      end if;
      if Result = Success then
         Find_Words;
         Charge (Byte_Count (Target.Characters.Length) + 1);
      end if;
      if Reserved > 0 then
         Op.Release_Work (Reserved);
      end if;
      if Result = Success then
         declare
            Bytes  : constant Byte_Count :=
              Character_Bytes * Byte_Count (Target.Characters.Length)
              + Cluster_Bytes * Byte_Count (Target.Clusters.Length)
              + Line_Bytes * Byte_Count (Target.Lines.Length + Target.Words.Length);
         begin
            Target.Pool.Bind (Data.Session, Data.Profile.Total_Live_Bytes);
            Target.Pool.Reserve (Bytes, Result);
            if Result /= Success then
               Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            end if;
         end;
      end if;
      if Result /= Success then
         Clear (Target);
         Messages := Op.Messages.all;
         return;
      end if;
      Target.Complete := Data.Text_Complete and then not Unmapped_Seen and then not Invalid_Seen;
      if not Data.Text_Complete or else Unmapped_Seen then
         Op.Note (Diag.Text_Unmapped, Diag.Warning);
         Op.Messages.Flag (Diag.Unmapped_Text);
      end if;
      if Invalid_Seen then
         Op.Note (Diag.Text_Invalid_Unicode, Diag.Warning);
         Op.Messages.Flag (Diag.Unmapped_Text);
      end if;
      Result := (if Target.Complete then Success else Incomplete_Text);
      Messages := Op.Messages.all;
   end Run;

   procedure Extract
     (List     : Display_Lists.Display_List;
      Target   : in out Extracted_Text;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Options  : Extraction_Options := Default_Options;
      Cancel   : Cancellation.Token_Access := null) is
   begin
      Run (List, False, ((0.0, 0.0), (0.0, 0.0)), Intersecting, Target, Messages, Result, Options, Cancel);
   end Extract;

   procedure Extract_Region
     (List     : Display_Lists.Display_List;
      Region   : Geometry.Rectangle;
      Mode     : Selection_Mode;
      Target   : in out Extracted_Text;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Options  : Extraction_Options := Default_Options;
      Cancel   : Cancellation.Token_Access := null) is
   begin
      --  'Valid on the components themselves (it is False for an infinity or a NaN): passed to
      --  Geometry.Is_Finite, a non-finite value would fail that call's validity check instead.
      if not (Region.Lower_Left.X'Valid and then Region.Lower_Left.Y'Valid and then Region.Upper_Right.X'Valid
              and then Region.Upper_Right.Y'Valid)
      then
         Clear (Target);
         Messages.Clear;
         Messages.Add (Diag.Invalid_Argument_Value, Diag.Error);
         Result := Invalid_Argument;
         return;
      end if;
      Run (List, True, Geometry.Normalize (Region.Lower_Left.X, Region.Lower_Left.Y, Region.Upper_Right.X,
                                           Region.Upper_Right.Y),
           Mode, Target, Messages, Result, Options, Cancel);
   end Extract_Region;

end Pdflib.Text;
