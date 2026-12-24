with Ada.Strings.Unbounded;

--  @summary
--  The substitute fonts a caller names for fonts a document does not embed.
--
--  @description
--  Settings travel from a document's state to every page build: the
--  standard font directory (the URW base35 files under their own names) and
--  one caller-chosen font file and face for each CJK collection and style
--  (SPECIFICATION D31). Only these caller-given paths are ever opened.
package Pdflib.Internal.Font_Substitutes is

   --  The Adobe character collections a CJK substitute can stand for.
   --  @enum Japan1 Adobe-Japan1.
   --  @enum GB1 Adobe-GB1.
   --  @enum CNS1 Adobe-CNS1.
   --  @enum Korea1 Adobe-Korea1.
   type Collection is (Japan1, GB1, CNS1, Korea1);

   --  The design of a CJK substitute.
   --  @enum Sans Gothic, hei or dotum designs.
   --  @enum Serif Mincho, song, ming or batang designs.
   type Style is (Sans, Serif);

   --  One substitute font: a file and the face to use in it.
   --  @field Path The caller's font file, or "" for none.
   --  @field Face The face of a collection file, counted from 0.
   type Role is record
      Path : Ada.Strings.Unbounded.Unbounded_String;
      Face : Natural := 0;
   end record;

   type Role_Table is array (Collection, Style) of Role;

   --  A language, as far as the choice of a CJK substitute needs it.
   --  @field Found Whether it names a CJK collection.
   --  @field Item That collection, when Found (else Japan1).
   --  @field Hong_Kong Whether it is Traditional Chinese of Hong Kong or
   --  Macao (region HK or MO with the collection CNS1; else False).
   type Language_Choice is record
      Found     : Boolean := False;
      Item      : Collection := Japan1;
      Hong_Kong : Boolean := False;
   end record;

   --  No language, or one that names no CJK collection.
   No_Language : constant Language_Choice := (others => <>);

   --  Everything a page build may substitute from.
   --  @field Directory The standard font directory, or "".
   --  @field CJK The CJK substitutes by collection and style.
   --  @field Language The language in effect where a font is loaded
   --  (the catalog's /Lang, or a marked-content /Lang; SPECIFICATION D31).
   type Settings is record
      Directory : Ada.Strings.Unbounded.Unbounded_String;
      CJK       : Role_Table;
      Language  : Language_Choice;
   end record;

   --  No substitutes at all.
   None : constant Settings := (others => <>);

   --  @param Item Settings.
   --  @return The standard font directory, or "".
   function Directory (Item : Settings) return String is (Ada.Strings.Unbounded.To_String (Item.Directory));

   --  @param Item Settings.
   --  @return Whether a CJK substitute of some collection and style is set.
   function Has_CJK (Item : Settings) return Boolean;

   --  The collection a BCP 47 language tag names (SPECIFICATION D31),
   --  ignoring case, subtags separated by '-' (or '_'): ja and jpn Japan1;
   --  ko and kor Korea1; zh, zho and chi by their script subtag (Hans GB1,
   --  Hant CNS1), else their region (CN and SG GB1; TW, HK and MO CNS1),
   --  else GB1. Any other tag names none. Hong_Kong is set for CNS1 with the
   --  region HK or MO (zh-HK, zh-Hant-MO).
   --  @param Tag The tag.
   --  @return The language.
   function Language_Of (Tag : String) return Language_Choice;

   --  Language_Of, in parts.
   --  @param Tag The tag.
   --  @param Found Whether it names a collection.
   --  @param Item The collection, when Found.
   procedure Language_Collection (Tag : String; Found : out Boolean; Item : out Collection);

   --  The language of a PDF text string holding a language tag (a /Lang
   --  value): PDFDocEncoding, UTF-16BE with its byte order mark (every code
   --  unit must be ASCII) or UTF-8 with its byte order mark; its first 64
   --  characters are read.
   --  @param Raw The string's bytes.
   --  @param Valid Whether it is a tag in one of those encodings (a UTF-16
   --  string with a code unit past ASCII, or of odd length, is not).
   --  @param Language The language, when Valid; else No_Language.
   procedure Decode_Language (Raw : Byte_Array; Valid : out Boolean; Language : out Language_Choice);

   --  An OpenType language system tag, for the substitute's vertical forms.
   --  @param Item A collection.
   --  @param Hong_Kong Whether the language is that of Hong Kong or Macao.
   --  @return "JAN " for Japan1, "ZHS " for GB1, "ZHT " for CNS1 ("ZHH " when Hong_Kong), "KOR " for Korea1.
   function OpenType_Language (Item : Collection; Hong_Kong : Boolean) return String
   with Post => OpenType_Language'Result'Length = 4;

   --  The collection a font's name suggests by a well-known family name
   --  (SPECIFICATION D31). The name is split into tokens: runs of ASCII
   --  letters and digits, any other character separating them, and a token
   --  also ending between a lowercase and an uppercase letter, between a
   --  letter and a digit, and before the last capital of a run of capitals
   --  that a lowercase letter follows (MS|Mincho, Koz|Min|Pr|6|N). A Words
   --  entry matches when a run of consecutive tokens, lowercased and joined,
   --  spells it exactly (so "MS Mincho", "MS-Mincho" and "MSMincho" all spell
   --  msmincho, while "Osakana" spells no osaka); a Head entry matches,
   --  case-sensitively, a token of capitals only that is the entry itself or
   --  begins with it, has at most two more capitals and is directly followed
   --  by another token beginning with a capital (IPA in IPAPGothic; HY in
   --  HYSMyeongJo and HY Gothic; not HYUNDAI or IPANEMA). The
   --  first entry of a fixed table that matches decides; the first 255
   --  characters and 64 tokens are read.
   --  @param Name A font name, without a subset prefix.
   --  @param Found Whether a family name matched.
   --  @param Item The collection, when Found.
   procedure Name_Collection (Name : String; Found : out Boolean; Item : out Collection);

   --  Whether a font's name names a serif design (Mincho, Min, Ryumin, Ming,
   --  Song, Songti, Sung, SimSun, Batang, Myungjo, Myeongjo, Serif), matched
   --  on whole tokens as Name_Collection's Words entries are: "STSong" and
   --  "KozMinPr6N" are serif, "Booksong" and "Mingus" are not.
   --  @param Name A font name, without a subset prefix.
   --  @return Whether a serif design name matched.
   function Name_Serif (Name : String) return Boolean;

end Pdflib.Internal.Font_Substitutes;
