with Pdflib.Internal.Word_Break_Data;

package body Pdflib.Internal.Word_Breaks is

   package WD renames Pdflib.Internal.Word_Break_Data;

   --  The Word_Break values in the order of the generated class values. The rules below take sot and eot
   --  as Other, which no rule after WB2 names.
   type Break_Class is
     (Other, CR, LF, Newline, Extend, ZWJ, Regional_Indicator, Format, Katakana, Hebrew_Letter, ALetter,
      Single_Quote, Double_Quote, MidNumLet, MidLetter, MidNum, Numeric, ExtendNumLet, WSegSpace);

   subtype Ignorable is Break_Class with Static_Predicate => Ignorable in Extend | Format | ZWJ;
   subtype Line_End is Break_Class with Static_Predicate => Line_End in CR | LF | Newline;
   subtype AHLetter is Break_Class with Static_Predicate => AHLetter in ALetter | Hebrew_Letter;
   subtype MidNumLetQ is Break_Class with Static_Predicate => MidNumLetQ in MidNumLet | Single_Quote;

   --  The generated class value of C (see Word_Break_Data), 0 for code points without one.
   function Value_Of (C : Wide_Wide_Character) return Natural is
      Code : constant Natural := Wide_Wide_Character'Pos (C);
      Low  : Positive := WD.Class_First'First;
      High : Natural := WD.Class_First'Last;
   begin
      while Low <= High loop
         declare
            Mid : constant Positive := Low + (High - Low) / 2;
         begin
            if Code < WD.Class_First (Mid) then
               High := Mid - 1;
            elsif Code > WD.Class_Last (Mid) then
               Low := Mid + 1;
            else
               return WD.Class_Value (Mid);
            end if;
         end;
      end loop;
      return 0;
   end Value_Of;

   function Class_Of (Value : Natural) return Break_Class is (Break_Class'Val (Value mod 32));

   function Is_Pictographic (Value : Natural) return Boolean is ((Value / 32) mod 2 = 1);

   --  The dictionary of a class value: 0 none, 1 Thai, 2 Lao, 3 Khmer, 4 Myanmar.
   function Dictionary_Of (Value : Natural) return Natural is ((Value / 64) mod 8);

   function Is_Dictionary_Mark (Value : Natural) return Boolean is ((Value / 512) mod 2 = 1);

   --  The class the rules use. Tailored is ICU's tailoring (its word.txt $ALetterPlus): the Line_Break=SA
   --  characters of the dictionary scripts other than marks count as ALetter, so that a run, and what is
   --  joined to it by WB4 .. WB13b, is one segment, which the dictionary then divides.
   function Rule_Class (Value : Natural; Tailored : Boolean) return Break_Class is
     (if Tailored and then Dictionary_Of (Value) /= 0 and then Class_Of (Value) not in Ignorable then ALetter
      else Class_Of (Value));

   --  Divides the dictionary run First .. Last (indices of Text) of dictionary Dictionary.
   procedure Segment_Run
     (Text : Wide_Wide_String; Boundaries : in out Boundary_Array; Dictionary : Positive; First, Last : Positive)
     with Pre => First <= Last and then First >= Text'First and then Last <= Text'Last;

   procedure Segment_Run
     (Text : Wide_Wide_String; Boundaries : in out Boundary_Array; Dictionary : Positive; First, Last : Positive)
     is separate;

   ---------------------------------------------------------------------------
   --  UAX #29 default rules

   --  The context of one position: the raw classes of the characters on either side, the effective
   --  classes (after WB4) before them and the next one after them, and the regional indicator parity.
   type Context is record
      Previous : Break_Class := Other;   --  the character before the position
      Right    : Break_Class := Other;   --  the character after it
      Pict     : Boolean := False;      --  whether Right is Extended_Pictographic
      Left     : Break_Class := Other;   --  the effective element before the position
      Before   : Break_Class := Other;   --  the effective element before Left
      Ahead    : Break_Class := Other;   --  the next effective element after Right
      Odd_RI   : Boolean := False;      --  an odd number of regional indicators ends at Left
   end record;

   type Verdict is (Break, Join, Undecided);

   --  WB3 .. WB4, which look at the raw characters around the position.
   function Raw_Verdict (X : Context) return Verdict is
     (if X.Previous = CR and then X.Right = LF then Join                   --  WB3
      elsif X.Previous in Line_End or else X.Right in Line_End then Break  --  WB3a, WB3b
      elsif X.Previous = ZWJ and then X.Pict then Join                     --  WB3c
      elsif X.Previous = WSegSpace and then X.Right = WSegSpace then Join  --  WB3d
      elsif X.Right in Ignorable then Join                                 --  WB4
      else Undecided);

   --  WB5 .. WB7.
   function Letters_Join (X : Context) return Boolean is
     ((X.Left in AHLetter and then X.Right in AHLetter)
      or else (X.Left in AHLetter and then X.Right in MidLetter | MidNumLetQ and then X.Ahead in AHLetter)
      or else (X.Before in AHLetter and then X.Left in MidLetter | MidNumLetQ and then X.Right in AHLetter));

   --  WB7a .. WB7c.
   function Hebrew_Join (X : Context) return Boolean is
     ((X.Left = Hebrew_Letter and then X.Right = Single_Quote)
      or else (X.Left = Hebrew_Letter and then X.Right = Double_Quote and then X.Ahead = Hebrew_Letter)
      or else (X.Before = Hebrew_Letter and then X.Left = Double_Quote and then X.Right = Hebrew_Letter));

   --  WB8 .. WB10.
   function Alphanumerics_Join (X : Context) return Boolean is
     ((X.Left = Numeric and then X.Right = Numeric)
      or else (X.Left in AHLetter and then X.Right = Numeric)
      or else (X.Left = Numeric and then X.Right in AHLetter));

   --  WB11, WB12.
   function Numbers_Join (X : Context) return Boolean is
     ((X.Before = Numeric and then X.Left in MidNum | MidNumLetQ and then X.Right = Numeric)
      or else (X.Left = Numeric and then X.Right in MidNum | MidNumLetQ and then X.Ahead = Numeric));

   --  WB13 .. WB13b.
   function Extenders_Join (X : Context) return Boolean is
     ((X.Left = Katakana and then X.Right = Katakana)
      or else (X.Left in AHLetter | Numeric | Katakana | ExtendNumLet and then X.Right = ExtendNumLet)
      or else (X.Left = ExtendNumLet and then X.Right in AHLetter | Numeric | Katakana));

   --  WB5 .. WB16 (WB15 and WB16: an odd number of regional indicators before the position).
   function Joins (X : Context) return Boolean is
     (Letters_Join (X) or else Hebrew_Join (X) or else Alphanumerics_Join (X) or else Numbers_Join (X)
      or else Extenders_Join (X)
      or else (X.Left = Regional_Indicator and then X.Right = Regional_Indicator and then X.Odd_RI));

   procedure Default_Rules (Text : Wide_Wide_String; Boundaries : out Boundary_Array; Tailored : Boolean) is
      N     : constant Natural := Text'Length;
      X     : Context;
      Ahead : Natural := 0;   --  the next character (1-based) of the effective element after the position

      function Class_At (K : Positive) return Break_Class is
        (Rule_Class (Value_Of (Text (Text'First + K - 1)), Tailored));
   begin
      Boundaries := [others => False];
      if N = 0 then
         return;
      end if;
      Boundaries (0) := True;   --  WB1
      Boundaries (N) := True;   --  WB2
      X.Left := Class_At (1);
      X.Previous := X.Left;
      X.Odd_RI := X.Left = Regional_Indicator;
      for I in 2 .. N loop
         declare
            Value : constant Natural := Value_Of (Text (Text'First + I - 1));
         begin
            X.Right := Rule_Class (Value, Tailored);
            X.Pict := Is_Pictographic (Value);
         end;
         case Raw_Verdict (X) is
            when Break =>
               Boundaries (I - 1) := True;
            when Join =>
               null;
            when Undecided =>
               --  Right is not ignorable: the next effective element starts at the next character that is not.
               Ahead := I + 1;
               while Ahead <= N and then Class_At (Ahead) in Ignorable loop
                  Ahead := Ahead + 1;
               end loop;
               X.Ahead := (if Ahead > N then Other else Class_At (Ahead));
               Boundaries (I - 1) := not Joins (X);   --  WB999 otherwise
         end case;
         --  WB4: an ignorable character after anything but a line end belongs to the element before it.
         if X.Right not in Ignorable or else X.Previous in Line_End then
            X.Odd_RI := X.Right = Regional_Indicator and then not (X.Left = Regional_Indicator and then X.Odd_RI);
            X.Before := X.Left;
            X.Left := X.Right;
         end if;
         X.Previous := X.Right;
      end loop;
   end Default_Rules;

   procedure Find_Boundaries
     (Text : Wide_Wide_String; Boundaries : out Boundary_Array; Dictionaries : Boolean := True)
   is
      K : Positive := Text'First;
   begin
      Default_Rules (Text, Boundaries, Tailored => Dictionaries);
      if not Dictionaries then
         return;
      end if;
      while K <= Text'Last loop
         declare
            D    : constant Natural := Dictionary_Of (Value_Of (Text (K)));
            Stop : Positive := K;
         begin
            if D /= 0 then
               --  A run within one segment of the rules, as ICU's dictionary ranges are.
               while Stop < Text'Last and then Dictionary_Of (Value_Of (Text (Stop + 1))) = D
                 and then not Boundaries (Stop + 1 - Text'First)
               loop
                  Stop := Stop + 1;
               end loop;
               Segment_Run (Text, Boundaries, D, K, Stop);
            end if;
            exit when Stop = Text'Last;
            K := Stop + 1;
         end;
      end loop;
   end Find_Boundaries;

end Pdflib.Internal.Word_Breaks;
