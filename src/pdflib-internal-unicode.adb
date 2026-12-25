with Pdflib.Internal.Unicode_Data;

package body Pdflib.Internal.Unicode is

   package UD renames Pdflib.Internal.Unicode_Data;

   function Version return String is (UD.Version);

   --  Hangul syllable constants (Unicode §3.12).
   S_Base  : constant := 16#AC00#;
   L_Base  : constant := 16#1100#;
   V_Base  : constant := 16#1161#;
   T_Base  : constant := 16#11A7#;
   L_Count : constant := 19;
   V_Count : constant := 21;
   T_Count : constant := 28;
   N_Count : constant := V_Count * T_Count;
   S_Count : constant := L_Count * N_Count;

   --  The index of C in the ascending Codes, or 0.
   function Find (Codes : UD.Natural_Array; C : Natural) return Natural is
      Low  : Natural := Codes'First;
      High : Natural := Codes'Last;
   begin
      while Low <= High loop
         declare
            Mid : constant Natural := Low + (High - Low) / 2;
         begin
            if Codes (Mid) = C then
               return Mid;
            elsif Codes (Mid) < C then
               Low := Mid + 1;
            else
               exit when Mid = Codes'First;
               High := Mid - 1;
            end if;
         end;
      end loop;
      return 0;
   end Find;

   --  The index of the range of Firsts/Lasts holding C, or 0.
   function Find_Range (Firsts, Lasts : UD.Natural_Array; C : Natural) return Natural is
      Low  : Natural := Firsts'First;
      High : Natural := Firsts'Last;
   begin
      while Low <= High loop
         declare
            Mid : constant Natural := Low + (High - Low) / 2;
         begin
            if C < Firsts (Mid) then
               exit when Mid = Firsts'First;
               High := Mid - 1;
            elsif C > Lasts (Mid) then
               Low := Mid + 1;
            else
               return Mid;
            end if;
         end;
      end loop;
      return 0;
   end Find_Range;

   function Combining_Class (C : Code_Point) return Natural is
      K : constant Natural := Find_Range (UD.Class_First, UD.Class_Last, C);
   begin
      return (if K = 0 then 0 else UD.Class_Value (K));
   end Combining_Class;

   function Is_White (C : Code_Point) return Boolean is (Find_Range (UD.White_First, UD.White_Last, C) /= 0);

   function Is_Word (C : Code_Point) return Boolean is (Find_Range (UD.Word_First, UD.Word_Last, C) /= 0);

   procedure Fold (C : Code_Point; Into : out Folding; Count : out Positive; Turkic : Boolean := False) is
      T : constant Natural := (if Turkic then Find (UD.Turkic_Codes, C) else 0);
      K : constant Natural := (if T = 0 then Find (UD.Fold_Codes, C) else 0);
   begin
      Into := [others => 0];
      if T /= 0 then
         Count := UD.Turkic_Offsets (T + 1) - UD.Turkic_Offsets (T);
         for J in 1 .. Count loop
            Into (J) := UD.Turkic_Targets (UD.Turkic_Offsets (T) + J - 1);
         end loop;
      elsif K = 0 then
         Into (1) := C;
         Count := 1;
      else
         Count := UD.Fold_Offsets (K + 1) - UD.Fold_Offsets (K);
         for J in 1 .. Count loop
            Into (J) := UD.Fold_Targets (UD.Fold_Offsets (K) + J - 1);
         end loop;
      end if;
   end Fold;

   procedure Decompose (U : Unit; Compatibility : Boolean; Output : in out Unit_Vectors.Vector);

   --  Appends the full decomposition of U when it has a compatibility decomposition (Found), else nothing.
   procedure Decompose_Compatibility (U : Unit; Output : in out Unit_Vectors.Vector; Found : out Boolean) is
      K : constant Natural := Find (UD.Compatibility_Codes, U.Value);
      R : constant Natural := (if K = 0 then Find_Range (UD.Compatibility_Run_First, UD.Compatibility_Run_Last, U.Value)
                               else 0);
   begin
      Found := K /= 0 or else R /= 0;
      if K /= 0 then
         for J in UD.Compatibility_Offsets (K) .. UD.Compatibility_Offsets (K + 1) - 1 loop
            Decompose (Unit'(UD.Compatibility_Targets (J), U.First, U.Last), True, Output);
         end loop;
      elsif R /= 0 then
         Decompose
           (Unit'(UD.Compatibility_Run_Target (R) + (U.Value - UD.Compatibility_Run_First (R)), U.First, U.Last),
            True, Output);
      end if;
   end Decompose_Compatibility;

   --  Appends the full canonical decomposition of U, with Compatibility its full compatibility decomposition.
   procedure Decompose (U : Unit; Compatibility : Boolean; Output : in out Unit_Vectors.Vector) is
      C : constant Natural := U.Value;
   begin
      if C in S_Base .. S_Base + S_Count - 1 then
         declare
            S_Index : constant Natural := C - S_Base;
            T       : constant Natural := S_Index mod T_Count;
         begin
            Output.Append (Unit'(L_Base + S_Index / N_Count, U.First, U.Last));
            Output.Append (Unit'(V_Base + (S_Index mod N_Count) / T_Count, U.First, U.Last));
            if T /= 0 then
               Output.Append (Unit'(T_Base + T, U.First, U.Last));
            end if;
         end;
         return;
      end if;
      declare
         K     : constant Natural := Find (UD.Decomposition_Codes, C);
         Found : Boolean := False;
      begin
         if K /= 0 then
            for J in UD.Decomposition_Offsets (K) .. UD.Decomposition_Offsets (K + 1) - 1 loop
               Decompose (Unit'(UD.Decomposition_Targets (J), U.First, U.Last), Compatibility, Output);
            end loop;
            return;
         end if;
         if Compatibility then
            Decompose_Compatibility (U, Output, Found);
         end if;
         if not Found then
            Output.Append (U);
         end if;
      end;
   end Decompose;

   --  How Fold_All decomposes each folding.
   type Decomposition_Kind is (None, Canonical, Compatible);

   --  For the I at Items (K): the index of the U+0307 after it with no intervening character of class 0 or
   --  230 (the Before_Dot condition of Unicode §3.13 Table 3-17), or 0.
   function Dot_After (Items : Unit_Vectors.Vector; K : Positive) return Natural is
   begin
      for J in K + 1 .. Natural (Items.Length) loop
         if Items (J).Value = 16#307# then
            return J;
         end if;
         exit when Combining_Class (Items (J).Value) in 0 | 230;
      end loop;
      return 0;
   end Dot_After;

   --  Appends Value with the origin of U, decomposed as Kind says.
   procedure Put (Value : Code_Point; U : Unit; Kind : Decomposition_Kind; Next : in out Unit_Vectors.Vector) is
   begin
      if Kind = None then
         Next.Append (Unit'(Value, U.First, U.Last));
      else
         Decompose (Unit'(Value, U.First, U.Last), Kind = Compatible, Next);
      end if;
   end Put;

   --  Case folds Work into Next, each folding decomposed as Kind says. With Turkic, status T replaces C and
   --  F, and an I before a dot (Dot_After) becomes i covering both, the dot dropped.
   procedure Fold_All
     (Work : Unit_Vectors.Vector; Turkic : Boolean; Kind : Decomposition_Kind; Next : out Unit_Vectors.Vector)
   is
      Dropped : Natural := 0;   --  index in Work of a dot folded into an I before it
   begin
      Next.Clear;
      for K in 1 .. Natural (Work.Length) loop
         declare
            U   : constant Unit := Work (K);
            Dot : constant Natural := (if Turkic and then U.Value = 16#49# then Dot_After (Work, K) else 0);
            F   : Folding;
            N   : Positive;
         begin
            if Dot /= 0 then
               Dropped := Dot;
               Put (16#69#, Unit'(16#69#, Positive'Min (U.First, Work (Dot).First),
                                  Positive'Max (U.Last, Work (Dot).Last)), Kind, Next);
            elsif K /= Dropped then
               Fold (U.Value, F, N, Turkic);
               for J in 1 .. N loop
                  Put (F (J), U, Kind, Next);
               end loop;
            end if;
         end;
      end loop;
   end Fold_All;

   --  Canonical ordering: a stable sort of each run of non-starters by class.
   procedure Reorder (Items : in out Unit_Vectors.Vector) is
      K : Positive := 1;
   begin
      while K <= Natural (Items.Length) loop
         if Combining_Class (Items (K).Value) = 0 then
            K := K + 1;
         else
            declare
               First : constant Positive := K;
            begin
               while K <= Natural (Items.Length) and then Combining_Class (Items (K).Value) /= 0 loop
                  K := K + 1;
               end loop;
               --  Insertion sort of First .. K - 1 (runs are short).
               for J in First + 1 .. K - 1 loop
                  declare
                     Item : constant Unit := Items (J);
                     Cls  : constant Natural := Combining_Class (Item.Value);
                     I    : Natural := J - 1;
                  begin
                     while I >= First and then Combining_Class (Items (I).Value) > Cls loop
                        Items.Replace_Element (I + 1, Items (I));
                        I := I - 1;
                     end loop;
                     Items.Replace_Element (I + 1, Item);
                  end;
               end loop;
            end;
         end if;
      end loop;
   end Reorder;

   --  The primary composite of First and Second, or -1.
   function Compose (First, Second : Natural) return Integer is
   begin
      if First in L_Base .. L_Base + L_Count - 1 and then Second in V_Base .. V_Base + V_Count - 1 then
         return S_Base + ((First - L_Base) * V_Count + (Second - V_Base)) * T_Count;
      end if;
      if First in S_Base .. S_Base + S_Count - 1 and then (First - S_Base) mod T_Count = 0
        and then Second in T_Base + 1 .. T_Base + T_Count - 1
      then
         return First + (Second - T_Base);
      end if;
      declare
         Low  : Natural := UD.Compose_First'First;
         High : Natural := UD.Compose_First'Last;
      begin
         while Low <= High loop
            declare
               Mid : constant Natural := Low + (High - Low) / 2;
               A   : constant Natural := UD.Compose_First (Mid);
               B   : constant Natural := UD.Compose_Second (Mid);
            begin
               if A = First and then B = Second then
                  return UD.Compose_Result (Mid);
               elsif A < First or else (A = First and then B < Second) then
                  Low := Mid + 1;
               else
                  exit when Mid = UD.Compose_First'First;
                  High := Mid - 1;
               end if;
            end;
         end loop;
      end;
      return -1;
   end Compose;

   --  Canonical composition of a decomposed, ordered sequence.
   procedure Recompose (Items : Unit_Vectors.Vector; Output : out Unit_Vectors.Vector) is
      Starter : Natural := 0;   --  index in Output of the last starter, 0 none
      Last_CC : Natural := 0;   --  class of the last unit appended
   begin
      Output.Clear;
      for U of Items loop
         declare
            CC       : constant Natural := Combining_Class (U.Value);
            Composed : Boolean := False;
         begin
            if Starter /= 0 then
               declare
                  Adjacent : constant Boolean := Natural (Output.Length) = Starter;
               begin
                  if Adjacent or else (Last_CC /= 0 and then Last_CC < CC) then
                     declare
                        S : constant Unit := Output (Starter);
                        R : constant Integer := Compose (S.Value, U.Value);
                     begin
                        if R >= 0 then
                           Output.Replace_Element
                             (Starter, Unit'(R, Positive'Min (S.First, U.First), Positive'Max (S.Last, U.Last)));
                           Composed := True;
                        end if;
                     end;
                  end if;
               end;
            end if;
            if not Composed then
               Output.Append (U);
               if CC = 0 then
                  Starter := Natural (Output.Length);
                  Last_CC := 0;
               else
                  Last_CC := CC;
               end if;
            end if;
         end;
      end loop;
   end Recompose;

   --  Each maximal run of White_Space units of Work becomes one U+0020 covering the run.
   procedure Collapse_Whitespace (Work : Unit_Vectors.Vector; Next : out Unit_Vectors.Vector);

   procedure Normalize (Input : Wide_Wide_String; Options : Transform; Output : out Unit_Vectors.Vector) is
      Decomposing : constant Boolean := Options.NFC or else Options.NFKC;
      Kind        : constant Decomposition_Kind :=
        (if Options.NFKC then Compatible elsif Options.NFC then Canonical else None);
      Work : Unit_Vectors.Vector;
      Next : Unit_Vectors.Vector;
   begin
      Output.Clear;
      for K in Input'Range loop
         Work.Append (Unit'(Wide_Wide_Character'Pos (Input (K)), K - Input'First + 1, K - Input'First + 1));
      end loop;
      if Decomposing then
         --  D145/D146 start from NFD when folding; NFKC alone starts from NFKD.
         for U of Work loop
            Decompose (U, Options.NFKC and then not Options.Fold, Next);
         end loop;
         Unit_Vectors.Move (Work, Next);
      end if;
      if Options.Fold then
         Fold_All (Work, Options.Turkic, Kind, Next);
         Unit_Vectors.Move (Work, Next);
         if Options.NFKC then
            Fold_All (Work, Options.Turkic, Kind, Next);
            Unit_Vectors.Move (Work, Next);
         end if;
      end if;
      if Decomposing then
         Reorder (Work);
         if not Options.Decompose_Only then
            Recompose (Work, Next);
            Unit_Vectors.Move (Work, Next);
         end if;
      end if;
      if Options.Whitespace then
         Collapse_Whitespace (Work, Next);
         Unit_Vectors.Move (Work, Next);
      end if;
      Unit_Vectors.Move (Output, Work);
   end Normalize;

   procedure Collapse_Whitespace (Work : Unit_Vectors.Vector; Next : out Unit_Vectors.Vector) is
      In_Run : Boolean := False;   --  Next's last unit is a collapsed run
   begin
      Next.Clear;
      for U of Work loop
         if Is_White (U.Value) then
            if In_Run then
               declare
                  Last : constant Unit := Next.Last_Element;
               begin
                  Next.Replace_Element
                    (Next.Last_Index,
                     Unit'(16#20#, Positive'Min (Last.First, U.First), Positive'Max (Last.Last, U.Last)));
               end;
            else
               Next.Append (Unit'(16#20#, U.First, U.Last));
               In_Run := True;
            end if;
         else
            Next.Append (U);
            In_Run := False;
         end if;
      end loop;
   end Collapse_Whitespace;

end Pdflib.Internal.Unicode;
