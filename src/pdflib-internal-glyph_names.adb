with Pdflib.Internal.Glyph_List_Data;

package body Pdflib.Internal.Glyph_Names is

   package GLD renames Pdflib.Internal.Glyph_List_Data;

   function Entry_Name (I : Positive) return String is
     (GLD.Names (GLD.Entries (I).Name_First .. GLD.Entries (I).Name_Last));

   function Hex_Value (Text : String; Value : out Natural) return Boolean is
   begin
      Value := 0;
      for C of Text loop
         case C is
            when '0' .. '9' => Value := Value * 16 + Character'Pos (C) - Character'Pos ('0');
            when 'A' .. 'F' => Value := Value * 16 + Character'Pos (C) - Character'Pos ('A') + 10;
            when others => return False;
         end case;
      end loop;
      return Text'Length > 0;
   end Hex_Value;

   procedure Component (Name : String; Values : out Scalar_Array; Count : out Natural);

   procedure To_Unicode (Name : String; Values : out Scalar_Array; Count : out Natural) is
      Dot   : Natural := 0;
      First : Natural;
   begin
      Values := [others => 0];
      Count := 0;
      for I in Name'Range loop
         if Name (I) = '.' then
            Dot := I;
            exit;
         end if;
      end loop;
      if Dot /= 0 then
         if Dot = Name'First then
            return;   --  ".notdef" and the like
         end if;
         To_Unicode (Name (Name'First .. Dot - 1), Values, Count);
         return;
      end if;
      --  Components separated by underscores map to the concatenation of
      --  their mappings ("f_f_i"); a component that maps to nothing makes
      --  the whole name unmapped.
      First := Name'First;
      for I in Name'First .. Name'Last + 1 loop
         if I > Name'Last or else Name (I) = '_' then
            if I = First and then I <= Name'Last then
               Values := [others => 0];
               Count := 0;
               return;   --  an empty component
            end if;
            declare
               Part   : Scalar_Array;
               Number : Natural;
            begin
               if I > Name'Last and then First = Name'First then
                  Component (Name, Values, Count);   --  no underscore
                  return;
               end if;
               Component (Name (First .. I - 1), Part, Number);
               if Number = 0 or else Count + Number > Max_Scalars then
                  Values := [others => 0];
                  Count := 0;
                  return;
               end if;
               Values (Count + 1 .. Count + Number) := Part (1 .. Number);
               Count := Count + Number;
            end;
            First := I + 1;
         end if;
      end loop;
   end To_Unicode;

   --  One component: the AGL, uniXXXX..., uXXXX[XX].
   procedure Component (Name : String; Values : out Scalar_Array; Count : out Natural) is
      --  The scalars of a uniXXXX[XXXX...] name; Count stays 0 when a group is not a BMP scalar.
      procedure Uni_Scalars is
         N : Natural := 0;
         V : Natural;
      begin
         for G in 0 .. (Name'Length - 3) / 4 - 1 loop
            if not Hex_Value (Name (Name'First + 3 + 4 * G .. Name'First + 6 + 4 * G), V)
              or else V in 16#D800# .. 16#DFFF#
            then
               return;
            end if;
            N := N + 1;
            Values (N) := V;
         end loop;
         Count := N;
      end Uni_Scalars;
   begin
      Values := [others => 0];
      Count := 0;
      if Name'Length = 0 then
         return;
      end if;
      --  The Adobe Glyph List, by binary search.
      declare
         Low  : Integer := GLD.Entries'First;
         High : Integer := GLD.Entries'Last;
      begin
         while Low <= High loop
            declare
               Mid  : constant Integer := (Low + High) / 2;
               Item : constant String := Entry_Name (Mid);
            begin
               if Item = Name then
                  for K in 1 .. Natural'Min (GLD.Entries (Mid).Value_Count, Max_Scalars) loop
                     Values (K) := GLD.Values (GLD.Entries (Mid).Value_First + K - 1);
                  end loop;
                  Count := Natural'Min (GLD.Entries (Mid).Value_Count, Max_Scalars);
                  return;
               elsif Item < Name then
                  Low := Mid + 1;
               else
                  High := Mid - 1;
               end if;
            end;
         end loop;
      end;
      --  uniXXXX[XXXX...]: BMP scalars, no surrogates.
      if Name'Length >= 7 and then Name (Name'First .. Name'First + 2) = "uni"
        and then (Name'Length - 3) mod 4 = 0 and then (Name'Length - 3) / 4 <= Max_Scalars
      then
         Uni_Scalars;
         return;
      end if;
      --  uXXXX .. uXXXXXX: one scalar.
      if Name'Length in 5 .. 7 and then Name (Name'First) = 'u' then
         declare
            V : Natural;
         begin
            if Hex_Value (Name (Name'First + 1 .. Name'Last), V) and then V <= 16#10FFFF#
              and then V not in 16#D800# .. 16#DFFF#
            then
               Values (1) := V;
               Count := 1;
            end if;
         end;
      end if;
   end Component;

   function Single_Scalar (Name : String) return Integer is
      Values : Scalar_Array;
      Count  : Natural;
   begin
      To_Unicode (Name, Values, Count);
      return (if Count = 1 then Values (1) else -1);
   end Single_Scalar;

end Pdflib.Internal.Glyph_Names;
