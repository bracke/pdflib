with Interfaces;
with Ada.Characters.Handling;

package body Pdflib.Internal.Font_Substitutes is

   use Ada.Characters.Handling;
   use type Ada.Strings.Unbounded.Unbounded_String;
   use type Interfaces.Unsigned_8;

   function Has_CJK (Item : Settings) return Boolean is
     (for some Role of Item.CJK => Role.Path /= Ada.Strings.Unbounded.Null_Unbounded_String);

   --  The language of a non-Chinese primary subtag: Japanese, Korean or none.
   function Primary_Language (Subtag : String) return Language_Choice is
     (if Subtag in "ja" | "jpn" then (Found => True, Item => Japan1, Hong_Kong => False)
      elsif Subtag in "ko" | "kor" then (Found => True, Item => Korea1, Hong_Kong => False)
      else No_Language);

   --  Notes a later subtag of a Chinese tag: its script (0 none, 1 GB1, 2 CNS1), its region (0 none, 1 GB1,
   --  2 CNS1), whether the region is HK or MO; Stop when a private use or an extension subtag ends the scan.
   procedure Note_Subtag
     (Subtag  : String;
      Script  : in out Natural;
      Region  : in out Natural;
      Special : in out Boolean;
      Stop    : out Boolean) is
   begin
      Stop := False;
      if Script = 0 and then Subtag = "hans" then
         Script := 1;
      elsif Script = 0 and then Subtag = "hant" then
         Script := 2;
      elsif Region = 0 and then Subtag in "cn" | "sg" then
         Region := 1;
      elsif Region = 0 and then Subtag in "tw" | "hk" | "mo" then
         Region := 2;
         Special := Subtag /= "tw";
      elsif Subtag in "x" | "u" | "t" then
         Stop := True;   --  private use or an extension: no script or region follows
      end if;
   end Note_Subtag;

   function Language_Of (Tag : String) return Language_Choice is
      Lower   : constant String := To_Lower (Tag);
      First   : Natural := Lower'First;
      Index   : Natural := 0;   --  which subtag, from 1
      Script  : Natural := 0;   --  0 none, 1 GB1 (Hans), 2 CNS1 (Hant)
      Region  : Natural := 0;   --  0 none, 1 GB1, 2 CNS1
      Special : Boolean := False;   --  the region is HK or MO
   begin
      while First <= Lower'Last loop
         declare
            Last : Natural := First;
         begin
            while Last <= Lower'Last and then Lower (Last) not in '-' | '_' loop
               Last := Last + 1;
            end loop;
            Index := Index + 1;
            declare
               Subtag : constant String := Lower (First .. Last - 1);
               Stop   : Boolean := False;
            begin
               if Index = 1 then
                  if Subtag not in "zh" | "zho" | "chi" then
                     return Primary_Language (Subtag);
                  end if;
               else
                  Note_Subtag (Subtag, Script, Region, Special, Stop);
               end if;
               exit when Stop;
            end;
            First := Last + 1;
         end;
      end loop;
      if Index = 0 then
         return No_Language;
      end if;
      declare
         Item : constant Collection :=
           (if Script /= 0 then (if Script = 1 then GB1 else CNS1) elsif Region = 2 then CNS1 else GB1);
      begin
         return (Found => True, Item => Item, Hong_Kong => Item = CNS1 and then Special);
      end;
   end Language_Of;

   procedure Language_Collection (Tag : String; Found : out Boolean; Item : out Collection) is
      Language : constant Language_Choice := Language_Of (Tag);
   begin
      Found := Language.Found;
      Item := Language.Item;
   end Language_Collection;

   procedure Decode_Language (Raw : Byte_Array; Valid : out Boolean; Language : out Language_Choice) is
      Tag   : String (1 .. 64);
      Last  : Natural := 0;
      First : Natural := Raw'First;
      Step  : Positive := 1;
   begin
      Valid := False;
      Language := No_Language;
      if Raw'Length >= 2 and then Raw (Raw'First) = 16#FE# and then Raw (Raw'First + 1) = 16#FF# then
         if Raw'Length mod 2 /= 0 then
            return;   --  a code unit cut short
         end if;
         First := Raw'First + 3;   --  UTF-16BE: the low byte of each unit (the tag is ASCII)
         Step := 2;
      elsif Raw'Length >= 3 and then Raw (Raw'First) = 16#EF# and then Raw (Raw'First + 1) = 16#BB#
        and then Raw (Raw'First + 2) = 16#BF#
      then
         First := Raw'First + 3;   --  UTF-8
      end if;
      while First <= Raw'Last and then Last < Tag'Last loop
         if Step = 2 and then (Raw (First - 1) /= 0 or else Raw (First) >= 16#80#) then
            return;   --  not an ASCII tag
         end if;
         Last := Last + 1;
         Tag (Last) := Character'Val (Raw (First));
         First := First + Step;
      end loop;
      Valid := True;
      Language := Language_Of (Tag (1 .. Last));
   end Decode_Language;

   function OpenType_Language (Item : Collection; Hong_Kong : Boolean) return String is
     (case Item is
         when Japan1 => "JAN ",
         when GB1    => "ZHS ",
         when CNS1   => (if Hong_Kong then "ZHH " else "ZHT "),
         when Korea1 => "KOR ");

   --  How a family name is matched.
   --  @enum Words Lowercase letters and digits that the tokens of a run of consecutive tokens spell, lowercased.
   --  @enum Head A case-sensitive start of a token, followed by an uppercase letter or the token's end.
   type Match_Kind is (Words, Head);

   Max_Hint : constant := 12;

   type Hint is record
      Kind       : Match_Kind;
      Text       : String (1 .. Max_Hint);
      Length     : Positive;
      Collection : Font_Substitutes.Collection;
   end record;

   function H (Kind : Match_Kind; Text : String; Item : Collection) return Hint is
     (Kind, Text & [Text'Length + 1 .. Max_Hint => ' '], Text'Length, Item)
   with Pre => Text'Length in 1 .. Max_Hint;

   --  The family names, in order: the first that matches decides. A
   --  collection's long names come before another's short ones (simhei
   --  before CNS1's MHei; Japanese gothic names before Korean ones), and the
   --  generic design names (song, hei, kai, ming) come last.
   Hints : constant array (Positive range <>) of Hint :=
     [
      --  Japanese
      H (Words, "msmincho", Japan1), H (Words, "mspmincho", Japan1), H (Words, "msgothic", Japan1),
      H (Words, "mspgothic", Japan1), H (Words, "msuigothic", Japan1), H (Words, "meiryo", Japan1),
      H (Words, "yugothic", Japan1), H (Words, "yumincho", Japan1), H (Words, "hiragino", Japan1),
      H (Words, "kozuka", Japan1), H (Words, "heiseimin", Japan1), H (Words, "heiseikakugo", Japan1),
      H (Words, "osaka", Japan1), H (Words, "ryumin", Japan1), H (Words, "gothicbbb", Japan1),
      H (Words, "japan", Japan1), H (Words, "koz", Japan1), H (Words, "ipaex", Japan1), H (Head, "IPA", Japan1),
      --  Simplified Chinese
      H (Words, "simsun", GB1), H (Words, "nsimsun", GB1), H (Words, "simhei", GB1), H (Words, "kaiti", GB1),
      H (Words, "stkaiti", GB1), H (Words, "fangsong", GB1), H (Words, "stfangsong", GB1),
      H (Words, "yahei", GB1), H (Words, "stsong", GB1), H (Words, "stheiti", GB1), H (Words, "stxihei", GB1),
      H (Words, "dengxian", GB1), H (Words, "gb", GB1),
      --  Traditional Chinese
      H (Words, "mingliu", CNS1), H (Words, "pmingliu", CNS1), H (Words, "dfkai", CNS1),
      H (Words, "jhenghei", CNS1), H (Words, "big5", CNS1), H (Words, "msung", CNS1), H (Words, "mhei", CNS1),
      --  Korean
      H (Words, "batang", Korea1), H (Words, "gulim", Korea1), H (Words, "dotum", Korea1),
      H (Words, "gungsuh", Korea1), H (Words, "malgun", Korea1), H (Words, "myungjo", Korea1),
      H (Words, "myeongjo", Korea1), H (Words, "nanum", Korea1), H (Head, "HY", Korea1), H (Words, "ks", Korea1),
      --  Generic design names
      H (Words, "song", GB1), H (Words, "heiti", GB1), H (Words, "hei", GB1), H (Words, "kai", GB1),
      H (Words, "ming", CNS1)];

   Max_Name   : constant := 255;
   Max_Tokens : constant := 64;

   --  One token of a name: Text (First .. Last).
   type Token is record
      First, Last : Positive := 1;
   end record;

   type Token_Array is array (1 .. Max_Tokens) of Token;

   --  A name's first Max_Name characters split into at most Max_Tokens
   --  tokens (Name_Collection's description gives the rule).
   type Token_List (Length : Natural) is record
      Text   : String (1 .. Length);
      Tokens : Token_Array;
      Count  : Natural := 0;
   end record;

   function Split (Name : String) return Token_List is
      L : Token_List (Natural'Min (Name'Length, Max_Name));

      function Alphanumeric (C : Character) return Boolean is (C in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9');

      --  Whether a token ends between Text (K - 1) and Text (K), both
      --  alphanumeric: after a lowercase letter before an uppercase one,
      --  between a letter and a digit, and before the last capital of a run
      --  of capitals that a lowercase letter follows (MS|Mincho).
      function Boundary (K : Positive) return Boolean is
        ((L.Text (K - 1) in 'a' .. 'z' and then L.Text (K) in 'A' .. 'Z')
         or else (Is_Digit (L.Text (K - 1)) /= Is_Digit (L.Text (K)))
         or else (L.Text (K - 1) in 'A' .. 'Z' and then L.Text (K) in 'A' .. 'Z' and then K < L.Text'Last
                  and then L.Text (K + 1) in 'a' .. 'z'));

      K : Natural := 1;
   begin
      L.Text := Name (Name'First .. Name'First - 1 + L.Length);
      while K <= L.Text'Last and then L.Count < Max_Tokens loop
         if Alphanumeric (L.Text (K)) then
            L.Count := L.Count + 1;
            L.Tokens (L.Count).First := K;
            while K + 1 <= L.Text'Last and then Alphanumeric (L.Text (K + 1)) and then not Boundary (K + 1) loop
               K := K + 1;
            end loop;
            L.Tokens (L.Count).Last := K;
         end if;
         K := K + 1;
      end loop;
      return L;
   end Split;

   --  Whether token I of L matches the Head hint Wanted: capitals only, beginning with Wanted: Wanted
   --  itself, or at most two more capitals when a camel-case token follows directly (HYSMyeongJo,
   --  IPAPGothic; not HYUNDAI, IPANEMA).
   function Head_Matches (L : Token_List; I : Positive; Wanted : String) return Boolean is
      Text   : String renames L.Text;
      T      : constant Token := L.Tokens (I);
      Length : constant Positive := T.Last - T.First + 1;
   begin
      return Length >= Wanted'Length
        and then Text (T.First .. T.First + Wanted'Length - 1) = Wanted
        and then (for all K in T.First .. T.Last => Text (K) in 'A' .. 'Z')
        and then (Length = Wanted'Length
                  or else (Length <= Wanted'Length + 2 and then I < L.Count
                           and then L.Tokens (I + 1).First = T.Last + 1
                           and then Text (T.Last + 1) in 'A' .. 'Z'));
   end Head_Matches;

   --  Whether the tokens of L from I on spell the Words hint Wanted (lower case), case ignored.
   function Words_Match (L : Token_List; I : Positive; Wanted : String) return Boolean is
      Text    : String renames L.Text;
      Spelled : Natural := 0;   --  characters of Wanted the run has spelled
      Same    : Boolean := True;
   begin
      for J in I .. L.Count loop
         for K in L.Tokens (J).First .. L.Tokens (J).Last loop
            Spelled := Spelled + 1;
            Same := Spelled <= Wanted'Length and then To_Lower (Text (K)) = Wanted (Spelled);
            exit when not Same;
         end loop;
         exit when not Same;
         if Spelled = Wanted'Length then
            return True;
         end if;
      end loop;
      return False;
   end Words_Match;

   --  Whether Entry_Value matches the tokens of L.
   function Matches (L : Token_List; Entry_Value : Hint) return Boolean is
      Wanted : String renames Entry_Value.Text (1 .. Entry_Value.Length);
   begin
      for I in 1 .. L.Count loop
         case Entry_Value.Kind is
            when Head =>
               if Head_Matches (L, I, Wanted) then
                  return True;
               end if;
            when Words =>
               if Words_Match (L, I, Wanted) then
                  return True;
               end if;
         end case;
      end loop;
      return False;
   end Matches;

   procedure Name_Collection (Name : String; Found : out Boolean; Item : out Collection) is
      L : constant Token_List := Split (Name);
   begin
      for Entry_Value of Hints loop
         if Matches (L, Entry_Value) then
            Found := True;
            Item := Entry_Value.Collection;
            return;
         end if;
      end loop;
      Found := False;
      Item := Japan1;
   end Name_Collection;

   --  Serif design names (Ming, Song and Mincho styles and their families).
   Serif_Hints : constant array (Positive range <>) of Hint :=
     [H (Words, "mincho", Japan1), H (Words, "min", Japan1), H (Words, "ryumin", Japan1),
      H (Words, "ming", CNS1), H (Words, "song", GB1), H (Words, "songti", GB1), H (Words, "sung", CNS1),
      H (Words, "simsun", GB1), H (Words, "batang", Korea1), H (Words, "myungjo", Korea1),
      H (Words, "myeongjo", Korea1), H (Words, "serif", Japan1)];

   function Name_Serif (Name : String) return Boolean is
      L : constant Token_List := Split (Name);
   begin
      return (for some Entry_Value of Serif_Hints => Matches (L, Entry_Value));
   end Name_Serif;

end Pdflib.Internal.Font_Substitutes;
