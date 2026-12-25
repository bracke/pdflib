with Pdflib.Internal.Dictionary_Data;

--  A port of ICU 79.1's DictionaryBreakEngine::findBreaks for one run and of divideUpDictionaryRange of
--  ThaiBreakEngine, LaoBreakEngine, KhmerBreakEngine and BurmeseBreakEngine (icu4c/source/common/
--  dictbe.cpp), with PossibleWord and BytesDictionaryMatcher::matches (dictionarydata.cpp). The four
--  engines differ only in their character sets, the minimum run (Thai needs more than four characters,
--  the others at least four) and Thai's PAIYANNOI and MAIYAMOK suffix rule. Positions are indices of
--  Text; every character of a run is in the Basic Multilingual Plane, so ICU's UTF-16 lengths are
--  character counts.
separate (Pdflib.Internal.Word_Breaks)
procedure Segment_Run
  (Text : Wide_Wide_String; Boundaries : in out Boundary_Array; Dictionary : Positive; First, Last : Positive)
is
   package DD renames Pdflib.Internal.Dictionary_Data;

   Lookahead                : constant := 3;    --  THAI_LOOKAHEAD and the others
   Root_Combine_Threshold   : constant := 3;
   Prefix_Combine_Threshold : constant := 3;
   Min_Word_Span            : constant := 4;    --  twice the minimum word length 2
   List_Max                 : constant := 20;   --  POSSIBLE_WORD_LIST_MAX
   Paiyannoi                : constant := 16#0E2F#;
   Maiyamok                 : constant := 16#0E46#;

   Range_End : constant Positive := Last + 1;
   Is_Thai   : constant Boolean := Dictionary = 1;
   Root      : constant Positive :=
     (case Dictionary is
         when 1 => DD.Thai_Root, when 2 => DD.Lao_Root, when 3 => DD.Khmer_Root, when others => DD.Burmese_Root);
   Offset    : constant Natural :=
     (case Dictionary is
         when 1 => DD.Thai_Offset, when 2 => DD.Lao_Offset, when 3 => DD.Khmer_Offset,
         when others => DD.Burmese_Offset);

   type Length_List is array (1 .. List_Max) of Natural;

   --  ICU's PossibleWord: the dictionary words starting at Offset (their lengths ascending), the longest
   --  prefix of a word matched there, the preferred and the current candidate.
   type Possible_Word is record
      Count   : Natural := 0;
      Prefix  : Natural := 0;
      Offset  : Integer := -1;
      Mark    : Natural := 0;
      Current : Natural := 0;
      Lengths : Length_List := [others => 0];
   end record;

   type Word_Ring is array (0 .. Lookahead - 1) of Possible_Word;

   Words : Word_Ring;
   Found : Natural := 0;           --  wordsFound
   Pos   : Positive := First;      --  the text position (ICU's native index)

   --  The code point at K, -1 outside the text (U_SENTINEL).
   function Char_At (K : Integer) return Integer is
     (if K in Text'Range then Wide_Wide_Character'Pos (Text (K)) else -1);

   function In_Set (C : Integer) return Boolean is
     (C >= 0 and then Dictionary_Of (Value_Of (Wide_Wide_Character'Val (C))) = Dictionary);

   --  fMarkSet: the set's General_Category M characters and U+0020.
   function Is_Mark (C : Integer) return Boolean is
     (C = 16#20# or else (In_Set (C) and then Is_Dictionary_Mark (Value_Of (Wide_Wide_Character'Val (C)))));

   --  fEndWordSet.
   function Ends_Word (C : Integer) return Boolean is
     (In_Set (C)
      and then (case Dictionary is
                   when 1 => C /= 16#0E31# and then C not in 16#0E40# .. 16#0E44#,
                   when 2 => C not in 16#0EC0# .. 16#0EC4#,
                   when 3 => C /= 16#17D2#,
                   when others => True));

   --  fBeginWordSet.
   function Begins_Word (C : Integer) return Boolean is
     (case Dictionary is
         when 1 => C in 16#0E01# .. 16#0E2E# | 16#0E40# .. 16#0E44#,
         when 2 => C in 16#0E81# .. 16#0EAE# | 16#0EDC# .. 16#0EDD# | 16#0EC0# .. 16#0EC4#,
         when 3 => C in 16#1780# .. 16#17B3#,
         when others => C in 16#1000# .. 16#102A#);

   --  fSuffixSet (Thai only).
   function Is_Suffix (C : Integer) return Boolean is (C in Paiyannoi | Maiyamok);

   --  BytesDictionaryMatcher::transform with BytesTrie's treatment of U_SENTINEL as the byte 16#FF#.
   function Byte_Of (C : Natural) return Natural is
     (if C = 16#200D# then 16#FF# elsif C = 16#200C# then 16#FE#
      elsif C < Offset or else C - Offset > 16#FD# then 16#FF# else C - Offset);

   --  Arc K of the dictionaries' automaton.
   function Arc (K : Positive) return Natural is
      Piece : String renames DD.Pieces ((K - 1) / DD.Arcs_Per_Piece + 1).all;
      Start : constant Positive := Piece'First + ((K - 1) mod DD.Arcs_Per_Piece) * DD.Arc_Width;
      Value : Natural := 0;
   begin
      for J in Start .. Start + DD.Arc_Width - 1 loop
         Value := Value * 92 + (Character'Pos (Piece (J)) - Character'Pos ('#'));
      end loop;
      return Value;
   end Arc;

   type Trie_Result is (No_Match, No_Value, Intermediate_Value, Final_Value);

   --  BytesTrie::next: follows Byte from the state whose arcs start at State (0: no arcs).
   procedure Step (State : in out Natural; Byte : Natural; Result : out Trie_Result) is
      K : Natural := State;
   begin
      Result := No_Match;
      State := 0;
      while K /= 0 loop
         declare
            A : constant Natural := Arc (K);
         begin
            if A mod 256 = Byte then
               State := A / 1_024;
               Result := (if (A / 256) mod 2 = 0 then No_Value elsif State = 0 then Final_Value
                          else Intermediate_Value);
               return;
            end if;
            exit when (A / 512) mod 2 = 1 or else A mod 256 > Byte;
            K := K + 1;
         end;
      end loop;
   end Step;

   --  BytesDictionaryMatcher::matches from Start, at most Max_Length characters, into W.
   procedure Match (Start : Positive; Max_Length : Positive; W : in out Possible_Word) is
      State   : Natural := Root;
      K       : Positive := Start;
      Result  : Trie_Result;
      Matched : Natural := 0;
   begin
      W.Count := 0;
      while K <= Text'Last loop
         Step (State, Byte_Of (Wide_Wide_Character'Pos (Text (K))), Result);
         K := K + 1;
         Matched := Matched + 1;
         if Result in Intermediate_Value | Final_Value then
            if W.Count < List_Max then
               W.Count := W.Count + 1;
               W.Lengths (W.Count) := K - Start;
            end if;
            exit when Result = Final_Value;
         end if;
         exit when Result = No_Match or else K - Start >= Max_Length;
      end loop;
      W.Prefix := Matched;
   end Match;

   --  PossibleWord::candidates for slot Slot at Pos: Count candidates, Pos after the longest.
   procedure Candidates (Slot : Natural; Count : out Natural) is
      W     : Possible_Word renames Words (Slot);
      Start : constant Positive := Pos;
   begin
      if Start /= W.Offset then
         W.Offset := Start;
         Match (Start, Range_End - Start, W);
      end if;
      if W.Count > 0 then
         Pos := Start + W.Lengths (W.Count);
      end if;
      W.Current := W.Count;
      W.Mark := W.Count;
      Count := W.Count;
   end Candidates;

   --  PossibleWord::acceptMarked.
   procedure Accept_Marked (Slot : Natural; Length : out Natural) is
   begin
      Length := Words (Slot).Lengths (Words (Slot).Mark);
      Pos := Words (Slot).Offset + Length;
   end Accept_Marked;

   --  PossibleWord::backUp.
   procedure Back_Up (Slot : Natural; Done : out Boolean) is
      W : Possible_Word renames Words (Slot);
   begin
      Done := W.Current <= 1;
      if not Done then
         W.Current := W.Current - 1;
         Pos := W.Offset + W.Lengths (W.Current);
      end if;
   end Back_Up;

   --  With more than one candidate: marks the first candidate followed by a word that is followed by a
   --  third one, else the last one followed by a word, else keeps the longest.
   procedure Find_Best is
      W0 : constant Natural := Found mod Lookahead;
      W1 : constant Natural := (Found + 1) mod Lookahead;
      W2 : constant Natural := (Found + 2) mod Lookahead;
      Count : Natural;
      Done  : Boolean;
   begin
      if Pos >= Range_End then
         return;
      end if;
      loop
         Candidates (W1, Count);
         if Count > 0 then
            Words (W0).Mark := Words (W0).Current;
            exit when Pos >= Range_End;
            loop
               Candidates (W2, Count);
               if Count > 0 then
                  Words (W0).Mark := Words (W0).Current;
                  return;
               end if;
               Back_Up (W1, Done);
               exit when Done;
            end loop;
         end if;
         Back_Up (W0, Done);
         exit when Done;
      end loop;
   end Find_Best;

   --  When no dictionary word follows, combines the following non-word with the word found (or makes it a
   --  word), up to a plausible word start followed by a dictionary word.
   procedure Combine (Current : Positive; Word_Length : in out Natural) is
      Slot   : constant Natural := Found mod Lookahead;
      Count  : Natural;
   begin
      Candidates (Slot, Count);
      if Count = 0 and then (Word_Length = 0 or else Words (Slot).Prefix < Prefix_Combine_Threshold) then
         declare
            Remaining : Integer := Range_End - (Current + Word_Length);
            Chars     : Natural := 0;
            Previous  : Integer;
         begin
            loop
               Previous := Char_At (Pos);
               Pos := Pos + 1;
               Chars := Chars + 1;
               Remaining := Remaining - 1;
               exit when Remaining <= 0;
               if Ends_Word (Previous) and then Begins_Word (Char_At (Pos)) then
                  Candidates ((Found + 1) mod Lookahead, Count);
                  Pos := Current + Word_Length + Chars;
                  exit when Count > 0;
               end if;
            end loop;
            if Word_Length = 0 then
               Found := Found + 1;
            end if;
            Word_Length := Word_Length + Chars;
         end;
      else
         Pos := Current + Word_Length;
      end if;
   end Combine;

   --  Thai: a PAIYANNOI or MAIYAMOK not followed by a dictionary word joins the word before it.
   procedure Thai_Suffixes (Current : Positive; Word_Length : in out Natural) is
      Count : Natural;
      C     : Integer;
   begin
      Candidates (Found mod Lookahead, Count);
      if Count = 0 and then Is_Suffix (Char_At (Pos)) then
         C := Char_At (Pos);
         if C = Paiyannoi and then not Is_Suffix (Char_At (Pos - 1)) then
            Pos := Pos + 1;
            Word_Length := Word_Length + 1;
            C := Char_At (Pos);
         end if;
         if C = Maiyamok and then Char_At (Pos - 1) /= Maiyamok then
            Pos := Pos + 1;
            Word_Length := Word_Length + 1;
         end if;
      else
         Pos := Current + Word_Length;
      end if;
   end Thai_Suffixes;

   --  One iteration of divideUpDictionaryRange's loop, from Pos.
   procedure Next_Word is
      Current     : constant Positive := Pos;
      Slot        : constant Natural := Found mod Lookahead;
      Count       : Natural;
      Word_Length : Natural := 0;
      Code_Points : Natural := 0;
   begin
      Candidates (Slot, Count);
      if Count > 1 then
         Find_Best;
      end if;
      if Count > 0 then
         Accept_Marked (Slot, Word_Length);
         Code_Points := Word_Length;
         Found := Found + 1;
      end if;
      if Pos < Range_End and then Code_Points < Root_Combine_Threshold then
         Combine (Current, Word_Length);
      end if;
      --  Never stop before a combining mark.
      while Pos < Range_End and then Is_Mark (Char_At (Pos)) loop
         Pos := Pos + 1;
         Word_Length := Word_Length + 1;
      end loop;
      if Is_Thai and then Pos < Range_End and then Word_Length > 0 then
         Thai_Suffixes (Current, Word_Length);
      end if;
      --  A break; none at the end of the run.
      if Word_Length > 0 and then Current + Word_Length < Range_End then
         Boundaries (Current + Word_Length - Text'First) := True;
      end if;
   end Next_Word;
begin
   for P in First + 1 .. Last loop
      Boundaries (P - Text'First) := False;
   end loop;
   if (if Is_Thai then First + Min_Word_Span >= Range_End else Range_End - First < Min_Word_Span) then
      return;   --  not enough characters for two words
   end if;
   while Pos < Range_End loop
      Next_Word;
   end loop;
end Segment_Run;
