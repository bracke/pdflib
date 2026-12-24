separate (Pdflib.Text.Run)
procedure Reading_Layout is
   Count : Natural := 0;

   type Flag_Array is array (Positive range <>) of Boolean;

   --  The geometric items in reading order: by direction group, lines, segments and blocks.
   procedure Order_Geometric is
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
      V_Pos : Natural := 0;

      --  One line, All_Items (First .. Last): its items by position into Visual, split into segments.
      procedure Add_Line (First, Last : Positive) is
         Line_Items : Index_Array := All_Items (First .. Last);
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
      end Add_Line;

      --  Lines: consecutive items of one direction within the
      --  baseline slack of the line's first item; then segments.
      procedure Build_Lines is
         K : Positive := 1;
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
               Add_Line (First, K);
               K := K + 1;
            end;
         end loop;
      end Build_Lines;

      --  Blocks: each segment joins the oldest open block of its
      --  direction whose last segment is on an earlier line, overlaps
      --  it along the line and lies within Block_Distance.
      procedure Build_Blocks is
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

         --  Whether segment S joins the block whose last segment is L, within Reach.
         function Joins (L, S : Positive; Reach : Long_Float) return Boolean is
           (Key (L) = Key (S) and then Seg_Line (L) /= Seg_Line (S)
            and then Base (L) - Base (S) <= Reach
            and then Long_Float'Min (High (L), High (S)) > Long_Float'Max (Low (L), Low (S)));

         --  Segment S joins an open block or opens one; blocks out of its reach close.
         procedure Assign_Segment (S : Positive) is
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
                  if Found = 0 and then Joins (L, S, Reach) then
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
         end Assign_Segment;

         --  The blocks in order, each segment's items in its reading direction.
         procedure Emit_Blocks is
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

            --  Right to left: Visual (F .. L) from its end, left-to-right and number runs kept in order.
            procedure Right_To_Left_Order (F, L : Positive; Out_Seq : in out Index_Array) is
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
            end Right_To_Left_Order;

            --  Whether Visual (X) is a number item.
            function Is_Number (X : Positive) return Boolean is
              (Items (Visual (X)).Right = 0 and then Items (Visual (X)).Left = 0
               and then Items (Visual (X)).Text_Count > 0
               and then Class_Of (Texts (Items (Visual (X)).Text_First)) = Number);

            --  The right-to-left run Visual (J .. Run_End) reversed from Pos, number runs inside it kept in
            --  order.
            procedure Reverse_Run (J, Run_End : Positive; Pos : in out Natural; Out_Seq : in out Index_Array) is
               R : Integer := Run_End;
            begin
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
            end Reverse_Run;

            --  Left to right: each embedded right-to-left run
            --  (from a right-to-left item to the last one
            --  before a left-to-right item, neutrals and
            --  numbers included) is reversed in place,
            --  number runs inside it kept in order.
            procedure Left_To_Right_Order (F, L : Positive; Out_Seq : in out Index_Array) is
               Pos : Natural := F;
               J   : Natural := F;
            begin
               while J <= L loop
                  if Items (Visual (J)).Right > 0 then
                     declare
                        Run_End : Natural := J;
                     begin
                        for K in J + 1 .. L loop
                           exit when Items (Visual (K)).Left > 0;
                           if Items (Visual (K)).Right > 0 then
                              Run_End := K;
                           end if;
                        end loop;
                        Reverse_Run (J, Run_End, Pos, Out_Seq);
                        J := Run_End + 1;
                     end;
                  else
                     Out_Seq (Pos) := J;
                     Pos := Pos + 1;
                     J := J + 1;
                  end if;
               end loop;
            end Left_To_Right_Order;

            --  Appends the segment's items in the order Out_Seq, with their separators.
            procedure Append_Segment (F : Positive; Out_Seq : Index_Array; Space_Before : Flag_Array) is
            begin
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
            end Append_Segment;

            --  The segment's items, right to left when it is
            --  mostly right-to-left (left-to-right and number
            --  runs kept in order).
            procedure Emit_Segment (S : Positive) is
               F       : constant Positive := Seg_First (S);
               L       : constant Positive := Seg_Last (S);
               Lefts, Rights : Natural := 0;
               Out_Seq : Index_Array (F .. L);
               Space_Before : Flag_Array (F .. L) := [others => False];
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
                  Right_To_Left_Order (F, L, Out_Seq);
               else
                  Left_To_Right_Order (F, L, Out_Seq);
               end if;
               Append_Segment (F, Out_Seq, Space_Before);
            end Emit_Segment;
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
                     Emit_Segment (S);
                     S := Next_In_Block (S);
                  end loop;
               end;
            end loop;
         end Emit_Blocks;
      begin
         for S in 1 .. Segments loop
            Assign_Segment (S);
            if Result /= Success then
               return;
            end if;
         end loop;
         Emit_Blocks;
      end Build_Blocks;
   begin
      for K in 1 .. Natural (Items.Length) loop
         if Items (K).Geometric then
            N := N + 1;
            All_Items (N) := K;
            Group_Size (Items (K).Key) := Group_Size (Items (K).Key) + 1;
         end if;
      end loop;
      Sort (All_Items, By_Group_Then_Position'Access);
      Build_Lines;
      Build_Blocks;
   end Order_Geometric;

   --  Text-only items after their anchors (at the start without one).
   procedure Place_Text_Only is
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
   end Place_Text_Only;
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
   Order_Geometric;
   if Result /= Success then
      return;
   end if;
   Place_Text_Only;
   if Result /= Success then
      return;
   end if;
   Op.Messages.Flag (Diag.Heuristic_Reading_Order);
end Reading_Layout;
