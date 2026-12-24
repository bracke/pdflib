with Ada.Characters.Handling;
with Ada.Strings.Fixed;

package body Pdflib.Internal.Font_Substitutes is

   use Ada.Characters.Handling;

   procedure Language_Collection (Tag : String; Found : out Boolean; Item : out Collection) is
      Lower : constant String := To_Lower (Tag);
      First : Natural := Lower'First;
      Index : Natural := 0;   --  which subtag, from 1
      Chinese : Boolean := False;
      Region  : Natural := 0;   --  0 none, 1 GB1, 2 CNS1
   begin
      Found := False;
      Item := Japan1;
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
            begin
               if Index = 1 then
                  if Subtag in "ja" | "jpn" then
                     Found := True;
                     Item := Japan1;
                     return;
                  elsif Subtag in "ko" | "kor" then
                     Found := True;
                     Item := Korea1;
                     return;
                  elsif Subtag in "zh" | "zho" | "chi" then
                     Chinese := True;
                  else
                     return;
                  end if;
               elsif Subtag = "hans" then
                  Found := True;
                  Item := GB1;
                  return;
               elsif Subtag = "hant" then
                  Found := True;
                  Item := CNS1;
                  return;
               elsif Region = 0 and then Subtag in "cn" | "sg" then
                  Region := 1;
               elsif Region = 0 and then Subtag in "tw" | "hk" | "mo" then
                  Region := 2;
               elsif Subtag in "x" | "u" | "t" then
                  exit;   --  private use or an extension: no script or region follows
               end if;
            end;
            First := Last + 1;
         end;
      end loop;
      if Chinese then
         Found := True;
         Item := (if Region = 2 then CNS1 else GB1);
      end if;
   end Language_Collection;

   --  How a family name is matched.
   --  @enum Folded A lowercase substring of the name with spaces, hyphens and underscores removed and folded.
   --  @enum Prefix A case-sensitive prefix of the name.
   --  @enum Word A case-sensitive substring not preceded by a capital letter nor followed by a lowercase one.
   type Match_Kind is (Folded, Prefix, Word);

   Max_Hint : constant := 12;

   type Hint is record
      Kind       : Match_Kind;
      Text       : String (1 .. Max_Hint);
      Length     : Positive;
      Collection : Font_Substitutes.Collection;
   end record;

   function H (Kind : Match_Kind; Text : String; Item : Collection) return Hint is
     (Kind, Ada.Strings.Fixed.Head (Text, Max_Hint), Text'Length, Item)
   with Pre => Text'Length in 1 .. Max_Hint;

   --  The family names, in order: the first that matches decides. A
   --  collection's long names come before another's short ones (simhei
   --  before CNS1's MHei; Japanese gothic names before Korean ones).
   Hints : constant array (Positive range <>) of Hint :=
     [
      --  Japanese
      H (Folded, "msmincho", Japan1), H (Folded, "mspmincho", Japan1), H (Folded, "msgothic", Japan1),
      H (Folded, "mspgothic", Japan1), H (Folded, "msuigothic", Japan1), H (Folded, "meiryo", Japan1),
      H (Folded, "yugothic", Japan1), H (Folded, "yumincho", Japan1), H (Folded, "hiragino", Japan1),
      H (Folded, "kozuka", Japan1), H (Folded, "heiseimin", Japan1), H (Folded, "heiseikakugo", Japan1),
      H (Folded, "osaka", Japan1), H (Folded, "ryumin", Japan1), H (Folded, "gothicbbb", Japan1),
      H (Folded, "japan", Japan1), H (Prefix, "Koz", Japan1), H (Prefix, "IPA", Japan1),
      --  Simplified Chinese
      H (Folded, "simsun", GB1), H (Folded, "simhei", GB1), H (Folded, "kaiti", GB1),
      H (Folded, "fangsong", GB1), H (Folded, "yahei", GB1), H (Folded, "stsong", GB1),
      H (Folded, "stheiti", GB1), H (Folded, "stxihei", GB1), H (Folded, "dengxian", GB1),
      H (Word, "GB", GB1),
      --  Traditional Chinese
      H (Folded, "mingliu", CNS1), H (Folded, "dfkai", CNS1), H (Folded, "jhenghei", CNS1),
      H (Folded, "big5", CNS1), H (Prefix, "MSung", CNS1), H (Prefix, "MHei", CNS1),
      --  Korean
      H (Folded, "batang", Korea1), H (Folded, "gulim", Korea1), H (Folded, "dotum", Korea1),
      H (Folded, "gungsuh", Korea1), H (Folded, "malgun", Korea1), H (Folded, "myungjo", Korea1),
      H (Folded, "myeongjo", Korea1), H (Folded, "nanum", Korea1), H (Prefix, "HY", Korea1),
      H (Word, "KS", Korea1)];

   procedure Name_Collection (Name : String; Found : out Boolean; Item : out Collection) is
      Folded_Name : String (1 .. Name'Length);
      Last        : Natural := 0;

      function Matches (Item : Hint) return Boolean is
         Text : String renames Item.Text (1 .. Item.Length);
      begin
         case Item.Kind is
            when Folded =>
               return Ada.Strings.Fixed.Index (Folded_Name (1 .. Last), Text) /= 0;
            when Prefix =>
               return Name'Length >= Text'Length and then Name (Name'First .. Name'First + Text'Length - 1) = Text;
            when Word =>
               for K in Name'First .. Name'Last - Text'Length + 1 loop
                  if Name (K .. K + Text'Length - 1) = Text
                    and then (K = Name'First or else not Is_Upper (Name (K - 1)))
                    and then (K + Text'Length > Name'Last or else not Is_Lower (Name (K + Text'Length)))
                  then
                     return True;
                  end if;
               end loop;
               return False;
         end case;
      end Matches;
   begin
      for C of Name loop
         if C not in ' ' | '-' | '_' then
            Last := Last + 1;
            Folded_Name (Last) := To_Lower (C);
         end if;
      end loop;
      for Entry_Value of Hints loop
         if Matches (Entry_Value) then
            Found := True;
            Item := Entry_Value.Collection;
            return;
         end if;
      end loop;
      Found := False;
      Item := Japan1;
   end Name_Collection;

end Pdflib.Internal.Font_Substitutes;
