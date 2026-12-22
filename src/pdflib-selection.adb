with Ada.Numerics.Long_Elementary_Functions;

package body Pdflib.Selection is

   package Math renames Ada.Numerics.Long_Elementary_Functions;

   function Minus (Left, Right : Geometry.Point) return Geometry.Point is ((Left.X - Right.X, Left.Y - Right.Y));
   function Dot (A, B : Geometry.Point) return Long_Float is (A.X * B.X + A.Y * B.Y);
   function Cross (A, B : Geometry.Point) return Long_Float is (A.X * B.Y - A.Y * B.X);

   --  Distance from P to the segment A .. B.
   function Segment_Distance (P, A, B : Geometry.Point) return Long_Float is
      D   : constant Geometry.Point := Minus (B, A);
      Len : constant Long_Float := Dot (D, D);
      T   : Long_Float := 0.0;
   begin
      if Len > 0.0 then
         T := Long_Float'Max (0.0, Long_Float'Min (1.0, Dot (Minus (P, A), D) / Len));
      end if;
      declare
         Q : constant Geometry.Point := (A.X + T * D.X, A.Y + T * D.Y);
         E : constant Geometry.Point := Minus (P, Q);
      begin
         return Math.Sqrt (Dot (E, E));
      end;
   end Segment_Distance;

   --  Whether P lies in the convex quad Q (either winding; a degenerate quad
   --  contains nothing).
   function Contains (Q : Text.Quad; P : Geometry.Point) return Boolean is
      Positive_Side, Negative_Side : Boolean := False;
   begin
      for K in 1 .. 4 loop
         declare
            A : constant Geometry.Point := Q (K);
            B : constant Geometry.Point := Q (if K = 4 then 1 else K + 1);
            C : constant Long_Float := Cross (Minus (B, A), Minus (P, A));
         begin
            if C > 0.0 then
               Positive_Side := True;
            elsif C < 0.0 then
               Negative_Side := True;
            end if;
         end;
      end loop;
      return not (Positive_Side and then Negative_Side)
        and then abs Cross (Minus (Q (2), Q (1)), Minus (Q (4), Q (1))) > 0.0;
   end Contains;

   function Hit_Test (Item : Text.Extracted_Text; Point : Geometry.Point; Max_Distance : Long_Float := Long_Float'Last)
                      return Hit
   is
      Best : Hit;
      Best_First : Natural := Natural'Last;
   begin
      for K in 1 .. Text.Cluster_Count (Item) loop
         declare
            C      : constant Text.Text_Cluster := Text.Cluster (Item, K);
            Inside : constant Boolean := Contains (C.Box, Point);
            D      : Long_Float := 0.0;
         begin
            if not Inside then
               D := Long_Float'Last;
               for J in 1 .. 4 loop
                  D := Long_Float'Min (D, Segment_Distance (Point, C.Box (J), C.Box (if J = 4 then 1 else J + 1)));
               end loop;
            end if;
            if D <= Max_Distance
              and then (not Best.Found or else D < Best.Distance
                        or else (D = Best.Distance and then C.Text_First < Best_First))
            then
               declare
                  Axis : Geometry.Point := C.Advance;
                  T    : Long_Float := 0.0;
                  Side : Edge;
               begin
                  if Dot (Axis, Axis) = 0.0 then
                     Axis := Minus (C.Baseline_End, C.Baseline_Start);
                  end if;
                  --  Position along the advance, over the quad's own extent.
                  declare
                     Low  : Long_Float := Long_Float'Last;
                     High : Long_Float := Long_Float'First;
                  begin
                     for J in 1 .. 4 loop
                        Low := Long_Float'Min (Low, Dot (C.Box (J), Axis));
                        High := Long_Float'Max (High, Dot (C.Box (J), Axis));
                     end loop;
                     if High > Low then
                        T := (Dot (Point, Axis) - Low) / (High - Low);
                     end if;
                  end;
                  Side := (if (T < 0.5) /= C.Right_To_Left then Leading else Trailing);
                  Best := (Found    => True,
                           Cluster  => K,
                           Distance => D,
                           Inside   => Inside,
                           Side     => Side,
                           Position => (if Side = Leading or else C.Text_Last < C.Text_First then C.Text_First
                                        else C.Text_Last + 1));
                  Best_First := C.Text_First;
               end;
            end if;
         end;
      end loop;
      return Best;
   end Hit_Test;

   procedure Bounds (Item : Text.Extracted_Text; From, To : Positive; First : out Positive; Last : out Natural) is
      Low  : constant Positive := Positive'Min (From, To);
      High : constant Positive := Positive'Max (From, To);   --  the range is Low .. High - 1
   begin
      First := Low;
      Last := High - 1;
      if Last < First then
         return;
      end if;
      --  Widen to the groups of the end characters.
      declare
         C : constant Natural := Text.Cluster_Of (Item, First);
      begin
         if C /= 0 then
            First := Positive'Min (First, Text.Cluster (Item, C).Text_First);
         end if;
      end;
      declare
         C : constant Natural := Text.Cluster_Of (Item, Last);
      begin
         if C /= 0 then
            Last := Natural'Max (Last, Text.Cluster (Item, C).Text_Last);
         end if;
      end;
   end Bounds;

   function Range_Text (Item : Text.Extracted_Text; From, To : Positive) return Wide_Wide_String is
      First : Positive;
      Last  : Natural;
   begin
      Bounds (Item, From, To, First, Last);
      declare
         All_Text : constant Wide_Wide_String := Text.Text (Item);
      begin
         return All_Text (First .. Last);
      end;
   end Range_Text;

   function Range_Clusters (Item : Text.Extracted_Text; From, To : Positive) return Cluster_List is
      First  : Positive;
      Last   : Natural;
      Result : Cluster_List (1 .. Text.Cluster_Count (Item));
      N      : Natural := 0;
   begin
      Bounds (Item, From, To, First, Last);
      for K in 1 .. Text.Cluster_Count (Item) loop
         declare
            C : constant Text.Text_Cluster := Text.Cluster (Item, K);
         begin
            if C.Text_Last >= C.Text_First and then C.Text_First <= Last and then C.Text_Last >= First then
               N := N + 1;
               Result (N) := K;
            end if;
         end;
      end loop;
      return Result (1 .. N);
   end Range_Clusters;

   function Range_Quads (Item : Text.Extracted_Text; From, To : Positive) return Quad_List is
      Clusters : constant Cluster_List := Range_Clusters (Item, From, To);
   begin
      return Result : Quad_List (Clusters'Range) do
         for K in Clusters'Range loop
            Result (K) := Text.Cluster (Item, Clusters (K)).Box;
         end loop;
      end return;
   end Range_Quads;

end Pdflib.Selection;
