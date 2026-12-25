with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Generated_Units; use Generated_Units;

--  src/pdflib-internal-unicode_data.ads from the Unicode Character
--  Database files under share/data/unicode.
separate (Import_Assets)
procedure Unicode_Tables is
   Dir : constant String := "share/data/unicode/";
   Max_Code : constant := 16#10FFFF#;

   package Nat_Vectors is new Ada.Containers.Vectors (Positive, Natural);

   --  Per code point, on the heap (the tables are large).
   type Category_Table is array (0 .. Max_Code) of String (1 .. 2);
   type Natural_Table is array (0 .. Max_Code) of Natural;
   type Vector_Table is array (0 .. Max_Code) of Nat_Vectors.Vector;
   type Boolean_Table is array (0 .. Max_Code) of Boolean;
   type Category_Access is access Category_Table;
   type Natural_Access is access Natural_Table;
   type Vector_Access is access Vector_Table;
   type Boolean_Access is access Boolean_Table;
   Category : constant Category_Access := new Category_Table'[others => "Cn"];
   Classes  : constant Natural_Access := new Natural_Table'[others => 0];
   Decomp   : constant Vector_Access := new Vector_Table;   --  canonical, one level
   Compat   : constant Vector_Access := new Vector_Table;   --  compatibility (<tag> forms), one level
   Excluded : constant Boolean_Access := new Boolean_Table'[others => False];
   Folds    : constant Vector_Access := new Vector_Table;
   Turkic   : constant Vector_Access := new Vector_Table;   --  CaseFolding status T
   White    : constant Boolean_Access := new Boolean_Table'[others => False];

   --  The value of the hexadecimal digits Text.
   function Hex (Text : String) return Natural is
      Value : Natural := 0;
   begin
      for C of Text loop
         Value := Value * 16 + (case C is
                                   when '0' .. '9' => Character'Pos (C) - Character'Pos ('0'),
                                   when 'A' .. 'F' => Character'Pos (C) - Character'Pos ('A') + 10,
                                   when 'a' .. 'f' => Character'Pos (C) - Character'Pos ('a') + 10,
                                   when others => raise Constraint_Error with "hex: " & Text);
      end loop;
      return Value;
   end Hex;

   --  The ';'-separated fields of Line, trimmed.
   package Field_Vectors is new Ada.Containers.Vectors (Positive, Unbounded_String);
   function Fields (Line : String) return Field_Vectors.Vector is
      Result : Field_Vectors.Vector;
      Start  : Positive := Line'First;
      Stop   : Natural := Line'Last;
   begin
      for K in Line'Range loop
         if Line (K) = '#' then
            Stop := K - 1;
            exit;
         end if;
      end loop;
      for K in Line'First .. Stop + 1 loop
         if K > Stop or else Line (K) = ';' then
            Result.Append (To_Unbounded_String (Ada.Strings.Fixed.Trim (Line (Start .. K - 1), Ada.Strings.Both)));
            Start := K + 1;
         end if;
      end loop;
      return Result;
   end Fields;

   --  Space-separated hex code points.
   function Codes (Text : String) return Nat_Vectors.Vector is
      Result : Nat_Vectors.Vector;
      Start  : Natural := 0;
   begin
      for K in Text'First .. Text'Last + 1 loop
         if K > Text'Last or else Text (K) = ' ' then
            if Start /= 0 then
               Result.Append (Hex (Text (Start .. K - 1)));
               Start := 0;
            end if;
         elsif Start = 0 then
            Start := K;
         end if;
      end loop;
      return Result;
   end Codes;

   --  "First..Last" or "Code".
   procedure Code_Range (Text : String; First, Last : out Natural) is
      Dots : constant Natural := Ada.Strings.Fixed.Index (Text, "..");
   begin
      if Dots = 0 then
         First := Hex (Text);
         Last := First;
      else
         First := Hex (Text (Text'First .. Dots - 1));
         Last := Hex (Text (Dots + 2 .. Text'Last));
      end if;
   end Code_Range;

   --  Value as an Ada based literal "16#...#" with uppercase digits.
   function Hex_Token (Value : Natural) return String is
      Hexed : Unbounded_String;
      V     : Natural := Value;
      Digits_Text : constant String := "0123456789ABCDEF";
   begin
      if V = 0 then
         Hexed := To_Unbounded_String ("0");
      end if;
      while V > 0 loop
         Hexed := Digits_Text (V mod 16 + 1) & Hexed;
         V := V / 16;
      end loop;
      return "16#" & To_String (Hexed) & "#";
   end Hex_Token;

   --  True when Name ends with Suffix.
   function Ends_With (Name, Suffix : String) return Boolean is
     (Name'Length > Suffix'Length and then Name (Name'Last - Suffix'Length + 1 .. Name'Last) = Suffix);

   --  Reads UnicodeData.txt: general categories, combining classes, canonical and compatibility
   --  decompositions.
   procedure Load_Unicode_Data (Text : String) is
      Range_Start : Natural := 0;
   begin
      for Line of Lines (Text) loop
         declare
            F : constant Field_Vectors.Vector := Fields (To_String (Line));
         begin
            if Natural (F.Length) >= 6 then
               declare
                  Code : constant Natural := Hex (To_String (F (1)));
                  Name : constant String := To_String (F (2));
                  GC   : constant String := To_String (F (3));
                  CCC  : constant Natural := Natural'Value (To_String (F (4)));
                  Dec  : constant String := To_String (F (6));
               begin
                  if Ends_With (Name, ", Last>") then
                     for C in Range_Start .. Code loop
                        Category (C) := GC;
                        Classes (C) := CCC;
                     end loop;
                  else
                     Category (Code) := GC;
                     Classes (Code) := CCC;
                     if Ends_With (Name, ", First>") then
                        Range_Start := Code;
                     end if;
                     if Dec'Length > 0 and then Dec (Dec'First) /= '<' then
                        Decomp (Code) := Codes (Dec);
                     elsif Dec'Length > 0 then
                        Compat (Code) := Codes (Dec (Ada.Strings.Fixed.Index (Dec, ">") + 1 .. Dec'Last));
                     end if;
                  end if;
               end;
            end if;
         end;
      end loop;
   end Load_Unicode_Data;

   --  Reads CompositionExclusions.txt, then adds the rest of Full_Composition_Exclusion:
   --  singletons and non-starter decompositions.
   procedure Load_Exclusions (Text : String) is
   begin
      for Line of Lines (Text) loop
         declare
            F : constant Field_Vectors.Vector := Fields (To_String (Line));
            First, Last : Natural;
         begin
            if not F.Is_Empty and then Length (F (1)) > 0 then
               Code_Range (To_String (F (1)), First, Last);
               for C in First .. Last loop
                  Excluded (C) := True;
               end loop;
            end if;
         end;
      end loop;
      for C in Decomp'Range loop
         if not Decomp (C).Is_Empty
           and then (Natural (Decomp (C).Length) = 1 or else Classes (C) /= 0
                     or else Classes (Decomp (C).First_Element) /= 0)
         then
            Excluded (C) := True;
         end if;
      end loop;
   end Load_Exclusions;

   --  Reads CaseFolding.txt (status C and F; status T apart).
   procedure Load_Folding (Text : String) is
   begin
      for Line of Lines (Text) loop
         declare
            F : constant Field_Vectors.Vector := Fields (To_String (Line));
         begin
            if Natural (F.Length) >= 3 and then To_String (F (2)) in "C" | "F" then
               Folds (Hex (To_String (F (1)))) := Codes (To_String (F (3)));
            elsif Natural (F.Length) >= 3 and then To_String (F (2)) = "T" then
               Turkic (Hex (To_String (F (1)))) := Codes (To_String (F (3)));
            end if;
         end;
      end loop;
   end Load_Folding;

   --  Reads White_Space from PropList.txt.
   procedure Load_White_Space (Text : String) is
   begin
      for Line of Lines (Text) loop
         declare
            F : constant Field_Vectors.Vector := Fields (To_String (Line));
            First, Last : Natural;
         begin
            if Natural (F.Length) >= 2 and then To_String (F (2)) = "White_Space" then
               Code_Range (To_String (F (1)), First, Last);
               for C in First .. Last loop
                  White (C) := True;
               end loop;
            end if;
         end;
      end loop;
   end Load_White_Space;

   W     : Writer;
   Decls : Unbounded_String;

   --  Appends the Natural_Array constant Name with components Values, after the comment Comment.
   procedure Put_Array (Name, Comment : String; Values : Nat_Vectors.Vector) is
      Elements : Text_Vectors.Vector;
   begin
      for V of Values loop
         Elements.Append (To_Unbounded_String (Hex_Token (V)));
      end loop;
      Append (Decls, LF & "   --  " & Comment & LF);
      Add_Array (W, Decls, Name, "Natural_Array", Elements);
   end Put_Array;

   --  Appends the code points with a nonempty entry in Table (Prefix_Codes), the offsets of their entries
   --  (Prefix_Offsets) and the entries concatenated (Prefix_Targets), after the given comments. Only entries
   --  of at least Min_Length code points are included.
   procedure Put_Mapping (Table : Vector_Table; Prefix, Codes_Comment, Offsets_Comment, Targets_Comment : String;
                          Min_Length : Positive := 1) is
      Codes_Out, Offsets, Targets : Nat_Vectors.Vector;
   begin
      for C in Table'Range loop
         if Natural (Table (C).Length) >= Min_Length then
            Codes_Out.Append (C);
            Offsets.Append (Natural (Targets.Length) + 1);
            Targets.Append_Vector (Table (C));
         end if;
      end loop;
      Offsets.Append (Natural (Targets.Length) + 1);
      Put_Array (Prefix & "_Codes", Codes_Comment, Codes_Out);
      Put_Array (Prefix & "_Offsets", Offsets_Comment, Offsets);
      Put_Array (Prefix & "_Targets", Targets_Comment, Targets);
   end Put_Mapping;

   --  Appends the compatibility decompositions: those to one code point as runs First .. Last mapped to
   --  Target .. Target + (Last - First) (Compatibility_Run_*), the others as a mapping (Compatibility_*).
   procedure Put_Compatibility is
      Firsts, Lasts, Starts : Nat_Vectors.Vector;
   begin
      for C in Compat'Range loop
         if Natural (Compat (C).Length) = 1 then
            if not Lasts.Is_Empty and then Lasts.Last_Element = C - 1
              and then Starts.Last_Element + (C - Firsts.Last_Element) = Compat (C).First_Element
            then
               Lasts.Replace_Element (Lasts.Last_Index, C);
            else
               Firsts.Append (C);
               Lasts.Append (C);
               Starts.Append (Compat (C).First_Element);
            end if;
         end if;
      end loop;
      Put_Array ("Compatibility_Run_First",
                 "Compatibility decompositions to one code point (one level): runs, ascending.", Firsts);
      Put_Array ("Compatibility_Run_Last", "Last code point of each run.", Lasts);
      Put_Array ("Compatibility_Run_Target", "The decomposition of each run's first code point; the next ones "
                 & "follow consecutively.", Starts);
      Put_Mapping (Compat.all, "Compatibility",
                   "Compatibility decompositions to several code points (one level): code points, ascending.",
                   "As Fold_Offsets, into Compatibility_Targets.", "The decompositions, concatenated.",
                   Min_Length => 2);
   end Put_Compatibility;

   --  Appends the ranges of equal nonzero canonical combining classes.
   procedure Put_Classes is
      Firsts, Lasts, Values : Nat_Vectors.Vector;
      C : Natural := 0;
   begin
      while C <= Max_Code loop
         if Classes (C) /= 0 then
            declare
               Start : constant Natural := C;
            begin
               while C < Max_Code and then Classes (C + 1) = Classes (Start) loop
                  C := C + 1;
               end loop;
               Firsts.Append (Start);
               Lasts.Append (C);
               Values.Append (Classes (Start));
            end;
         end if;
         C := C + 1;
      end loop;
      Put_Array ("Class_First", "Canonical combining classes other than 0: ranges, ascending.", Firsts);
      Put_Array ("Class_Last", "Last code point of each range.", Lasts);
      Put_Array ("Class_Value", "The class of each range.", Values);
   end Put_Classes;

   --  Appends the primary composites, sorted by their two code points.
   procedure Put_Compositions is
      type Pair is record
         First, Second, Composite : Natural;
      end record;
      function "<" (L, R : Pair) return Boolean is
        (L.First < R.First or else (L.First = R.First and then L.Second < R.Second));
      package Pair_Vectors is new Ada.Containers.Vectors (Positive, Pair);
      package Pair_Sort is new Pair_Vectors.Generic_Sorting;
      Pairs : Pair_Vectors.Vector;
      Firsts, Seconds, Composites : Nat_Vectors.Vector;
   begin
      for C in Decomp'Range loop
         if Natural (Decomp (C).Length) = 2 and then not Excluded (C) then
            Pairs.Append (Pair'(Decomp (C) (1), Decomp (C) (2), C));
         end if;
      end loop;
      Pair_Sort.Sort (Pairs);
      for P of Pairs loop
         Firsts.Append (P.First);
         Seconds.Append (P.Second);
         Composites.Append (P.Composite);
      end loop;
      Put_Array ("Compose_First", "Primary composites (not Full_Composition_Exclusion): starters, ascending.",
                 Firsts);
      Put_Array ("Compose_Second", "The second code point (ascending for each starter).", Seconds);
      Put_Array ("Compose_Result", "The composite.", Composites);
   end Put_Compositions;

   --  Appends the ranges of code points for which Test holds as Prefix_First and Prefix_Last.
   procedure Put_Ranges (Test : not null access function (C : Natural) return Boolean; Prefix, Comment : String) is
      Firsts, Lasts : Nat_Vectors.Vector;
      C : Natural := 0;
   begin
      while C <= Max_Code loop
         if Test (C) then
            Firsts.Append (C);
            while C < Max_Code and then Test (C + 1) loop
               C := C + 1;
            end loop;
            Lasts.Append (C);
         end if;
         C := C + 1;
      end loop;
      Put_Array (Prefix & "_First", Comment, Firsts);
      Put_Array (Prefix & "_Last", "Last code point of each range.", Lasts);
   end Put_Ranges;

   --  Word characters: General_Category L*, M*, N* and Pc.
   function Is_Word (C : Natural) return Boolean is
     (Category (C) (1) in 'L' | 'M' | 'N' or else Category (C) = "Pc");

   --  White_Space.
   function Is_White (C : Natural) return Boolean is (White (C));

   Unicode_Data_Text : constant String := Read (Dir & "UnicodeData.txt");
   Exclusions_Text   : constant String := Read (Dir & "CompositionExclusions.txt");
   Folding_Text      : constant String := Read (Dir & "CaseFolding.txt");
   Props_Text        : constant String := Read (Dir & "PropList.txt");
begin
   Load_Unicode_Data (Unicode_Data_Text);
   Load_Exclusions (Exclusions_Text);
   Load_Folding (Folding_Text);
   Load_White_Space (Props_Text);
   Start (W, "Pdflib.Internal.Unicode_Data", "Pdflib.Internal.Unicode_Parts",
          "   type Natural_Array is array (Positive range <>) of Natural;" & LF);
   Append (Decls, LF & "   Version : constant String := ""17.0.0"";" & LF & LF
           & "   subtype Natural_Array is Pdflib.Internal.Unicode_Parts.Natural_Array;" & LF);
   Put_Mapping (Folds.all, "Fold", "Full case folding (CaseFolding status C and F): code points, ascending.",
                "Fold_Targets (Fold_Offsets (K) .. Fold_Offsets (K + 1) - 1) is the folding.",
                "The foldings, concatenated.");
   Put_Mapping (Decomp.all, "Decomposition", "Canonical decompositions (one level, Hangul syllables excluded).",
                "As Fold_Offsets, into Decomposition_Targets.", "The decompositions, concatenated.");
   Put_Compatibility;
   Put_Mapping (Turkic.all, "Turkic", "Turkic case folding (CaseFolding status T): code points, ascending.",
                "As Fold_Offsets, into Turkic_Targets.", "The foldings, concatenated.");
   Put_Classes;
   Put_Compositions;
   Put_Ranges (Is_Word'Access, "Word", "Word characters (General_Category L*, M*, N* and Pc): ranges, ascending.");
   Put_Ranges (Is_White'Access, "White", "White_Space (PropList): ranges, ascending.");
   Finish (W,
           Header
           & "--  Source: Unicode Character Database 17.0.0, share/data/unicode:" & LF
           & "--  UnicodeData.txt " & Hex_Digest (Unicode_Data_Text) & LF
           & "--  CompositionExclusions.txt " & Hex_Digest (Exclusions_Text) & LF
           & "--  CaseFolding.txt " & Hex_Digest (Folding_Text) & LF
           & "--  PropList.txt " & Hex_Digest (Props_Text) & LF
           & "--  Copyright Unicode, Inc., Unicode License v3 (share/data/unicode/LICENSE.txt)." & LF & LF,
           To_String (Decls));
end Unicode_Tables;
