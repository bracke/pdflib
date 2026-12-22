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

   procedure Fold (C : Code_Point; Into : out Folding; Count : out Positive) is
      K : constant Natural := Find (UD.Fold_Codes, C);
   begin
      Into := [others => 0];
      if K = 0 then
         Into (1) := C;
         Count := 1;
         return;
      end if;
      Count := UD.Fold_Offsets (K + 1) - UD.Fold_Offsets (K);
      for J in 1 .. Count loop
         Into (J) := UD.Fold_Targets (UD.Fold_Offsets (K) + J - 1);
      end loop;
   end Fold;

   --  Appends the full canonical decomposition of U.
   procedure Decompose (U : Unit; Output : in out Unit_Vectors.Vector) is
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
         K : constant Natural := Find (UD.Decomposition_Codes, C);
      begin
         if K = 0 then
            Output.Append (U);
         else
            for J in UD.Decomposition_Offsets (K) .. UD.Decomposition_Offsets (K + 1) - 1 loop
               Decompose (Unit'(UD.Decomposition_Targets (J), U.First, U.Last), Output);
            end loop;
         end if;
      end;
   end Decompose;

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

   procedure Normalize (Input : Wide_Wide_String; Options : Transform; Output : out Unit_Vectors.Vector) is
      Work : Unit_Vectors.Vector;
      Next : Unit_Vectors.Vector;
   begin
      Output.Clear;
      for K in Input'Range loop
         Work.Append (Unit'(Wide_Wide_Character'Pos (Input (K)), K - Input'First + 1, K - Input'First + 1));
      end loop;
      if Options.NFC then
         for U of Work loop
            Decompose (U, Next);
         end loop;
         Unit_Vectors.Move (Work, Next);
      end if;
      if Options.Fold then
         Next.Clear;
         for U of Work loop
            declare
               F : Folding;
               N : Positive;
            begin
               Fold (U.Value, F, N);
               for J in 1 .. N loop
                  if Options.NFC then
                     Decompose (Unit'(F (J), U.First, U.Last), Next);
                  else
                     Next.Append (Unit'(F (J), U.First, U.Last));
                  end if;
               end loop;
            end;
         end loop;
         Unit_Vectors.Move (Work, Next);
      end if;
      if Options.NFC then
         Reorder (Work);
         Recompose (Work, Next);
         Unit_Vectors.Move (Work, Next);
      end if;
      if Options.Whitespace then
         Next.Clear;
         declare
            In_Run : Boolean := False;   --  Next's last unit is a collapsed run
         begin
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
         end;
         Unit_Vectors.Move (Work, Next);
      end if;
      Unit_Vectors.Move (Output, Work);
   end Normalize;

end Pdflib.Internal.Unicode;
