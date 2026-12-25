--  @summary
--  Word boundaries: the UAX #29 default rules, with ICU's dictionary
--  segmentation of Thai, Lao, Khmer and Myanmar.
--
--  @description
--  Find_Boundaries applies the default word boundary rules WB1 .. WB999 of
--  UAX #29 (Unicode 17.0.0, the Word_Break and Extended_Pictographic data
--  compiled into Word_Break_Data) to a text. With Dictionaries it then
--  divides every maximal run of the Line_Break=SA characters of one of the
--  scripts Thai, Lao, Khmer and Myanmar (ICU's [[:Thai:]&[:LineBreak=SA:]]
--  and so on) as ICU 79.1's ThaiBreakEngine, LaoBreakEngine,
--  KhmerBreakEngine and BurmeseBreakEngine do, with ICU's word lists
--  (Dictionary_Data): the boundaries inside such a run are exactly the
--  dictionary breaks, the run's two ends keep their UAX #29 status. Han,
--  Hiragana and Katakana keep the UAX #29 rules, which put a boundary
--  around every ideograph and kana except between Katakana (WB13).
--
--  Time and memory are linear in the text: the rules keep a fixed state,
--  and a dictionary run is divided with three fixed-size candidate lists
--  and lookups bounded by the longest word.
package Pdflib.Internal.Word_Breaks is

   --  Boundaries (K) tells whether a word boundary lies after the first K
   --  characters of the text (0: its start, Text'Length: its end).
   type Boundary_Array is array (Natural range <>) of Boolean;

   --  @param Text The text; characters outside 0 .. 16#10FFFF# never occur
   --  in pdflib text and have the Word_Break value Other.
   --  @param Boundaries The boundaries, Boundaries (0 .. Text'Length). An
   --  empty text has none.
   --  @param Dictionaries Whether Thai, Lao, Khmer and Myanmar runs are
   --  divided with the dictionaries (otherwise only the UAX #29 rules
   --  apply, as in the UAX #29 conformance test).
   procedure Find_Boundaries
     (Text : Wide_Wide_String; Boundaries : out Boundary_Array; Dictionaries : Boolean := True)
     with Pre => Boundaries'First = 0 and then Boundaries'Last = Text'Length;

end Pdflib.Internal.Word_Breaks;
