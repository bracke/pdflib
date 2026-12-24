with Interfaces;
with Pdflib.Internal.Budgets;
private with Ada.Containers.Vectors;

--  @summary
--  CMaps: the restricted CMap parser, predefined maps and code decoding.
--
--  @description
--  A CMap is read as inert data, never run: the PostScript wrapper
--  (findresource, begin, dict, def, defineresource...) is parsed as tokens
--  and only these are given meaning: codespacerange, cidrange, cidchar,
--  notdefrange, notdefchar, bfchar, bfrange, usecmap, and /WMode and
--  /CMapName with def. Counts before each begin... must equal the entries
--  that follow; codes are 1 to 4 bytes and must lie in a code space of their
--  length; ranges of one map must not overlap (a map's own entries take
--  precedence over those it inherits through usecmap). usecmap names a
--  predefined map; chains are bounded by CMap_Use_Depth, and every entry is
--  counted against CMap_Entries.
--
--  Codes are decoded as ISO 32000-2 §9.7.6.2 specifies: the shortest code
--  space match wins; a code matching no code space takes as many bytes as
--  the shortest code space whose first byte matches (else one) and selects
--  CID 0.
package Pdflib.Internal.CMaps is

   Max_Code_Bytes : constant := 4;

   subtype Code_Length is Natural range 0 .. Max_Code_Bytes;

   type CMap is tagged private;

   --  Identity-H (WMode 0) or Identity-V (WMode 1): two-byte codes, CID =
   --  code.
   function Identity (Vertical : Boolean) return CMap;

   --  @param Name A CMap name.
   --  @return Whether Name is Identity-H/V or one of the bundled predefined maps.
   function Is_Predefined (Name : String) return Boolean;

   --  Loads a predefined map (Identity-H/V or a bundled one).
   --  @param Op Operation charged for decoding and entries.
   --  @param Name The map's name.
   --  @param Item The map.
   --  @param Result Success; Unsupported_Feature with CMap_Invalid for a name
   --  that is not bundled; a limit or cancellation.
   --  @param Depth The usecmap depth at which it is loaded.
   procedure Load_Predefined
     (Op     : in out Budgets.Operation;
      Name   : String;
      Item   : out CMap;
      Result : out Status;
      Depth  : Natural := 0);

   --  @param Ordering A CIDSystemInfo /Ordering of registry Adobe.
   --  @return Whether its collection-to-Unicode map (Adobe-<Ordering>-UCS2)
   --  is bundled: GB1, CNS1, Japan1 and Korea1.
   function Has_Collection (Ordering : String) return Boolean;

   --  Loads a bundled collection-to-Unicode map, a ToUnicode map whose codes
   --  are two-byte CIDs of the collection.
   --  @param Op Operation charged for decoding and entries.
   --  @param Ordering A collection for which Has_Collection holds.
   --  @param Item The map.
   --  @param Result Success, or a limit or cancellation.
   procedure Load_Collection
     (Op       : in out Budgets.Operation;
      Ordering : String;
      Item     : out CMap;
      Result   : out Status)
   with Pre => Has_Collection (Ordering);

   --  @param Item A map.
   --  @return Whether it is a predefined Uni...-UCS2 or -UTF16 map, whose
   --  codes are UTF-16BE (one or two units).
   function Unicode_Codes (Item : CMap) return Boolean;

   --  Parses CMap text (an embedded CMap stream's data or a ToUnicode map).
   --  @param Op Operation charged for tokens and entries.
   --  @param Data The decoded bytes.
   --  @param Item The map; it may already hold inherited entries (Inherit).
   --  @param Result Success, Invalid_Document with CMap_Invalid, or a limit.
   --  @param Depth The usecmap depth of this map.
   --  @param Text_Map A ToUnicode map, which may omit codespacerange (its
   --  codes are those of the font's encoding).
   procedure Parse
     (Op     : in out Budgets.Operation;
      Data   : Byte_Array;
      Item   : in out CMap;
      Result : out Status;
      Depth  : Natural := 0;
      Text_Map : Boolean := False);

   --  Makes every entry of Parent available to Item, below Item's own.
   --  @param Item The map.
   --  @param Parent The map it uses.
   procedure Inherit (Item : in out CMap; Parent : CMap);

   --  @param Item A map.
   --  @return 0 horizontal, 1 vertical.
   function Writing_Mode (Item : CMap) return Natural;

   --  @param Item A map.
   --  @return Its number of code spaces (0: none was given).
   function Code_Space_Count (Item : CMap) return Natural;

   --  Reads the next code of a string.
   --  @param Item A map.
   --  @param Bytes The string.
   --  @param Position Index of the first unread byte; advanced past the code.
   --  @param Code The code's value (big-endian bytes).
   --  @param Length Its length in bytes (at least 1).
   --  @param Matched Whether it lies in a code space (False: CID 0 is used).
   procedure Next_Code
     (Item     : CMap;
      Bytes    : Byte_Array;
      Position : in out Natural;
      Code     : out Interfaces.Unsigned_32;
      Length   : out Code_Length;
      Matched  : out Boolean)
   with Pre => Position in Bytes'Range;

   --  The CID of a code.
   --  @param Item A map.
   --  @param Code The code.
   --  @param Length Its length.
   --  @param CID The CID (the notdef CID when unmapped; 0 when no notdef range).
   --  @return Whether a cidrange or cidchar maps it.
   function Lookup_CID
     (Item   : CMap;
      Code   : Interfaces.Unsigned_32;
      Length : Code_Length;
      CID    : out Natural) return Boolean;

   Max_Units : constant := 16;

   type Unit_Array is array (1 .. Max_Units) of Interfaces.Unsigned_16;

   --  The UTF-16 code units a ToUnicode map gives a code (bfchar/bfrange).
   --  @param Item A map.
   --  @param Code The code.
   --  @param Length Its length.
   --  @param Units The UTF-16BE units, Units (1 .. Count).
   --  @param Count How many (0: unmapped).
   procedure Lookup_Unicode
     (Item   : CMap;
      Code   : Interfaces.Unsigned_32;
      Length : Code_Length;
      Units  : out Unit_Array;
      Count  : out Natural);

   --  @param Item A map.
   --  @return Number of entries it holds, its own and inherited.
   function Entry_Count (Item : CMap) return Natural;

   --  A range of UTF-16 code units.
   --  @field First The first unit.
   --  @field Last The last unit.
   type Unit_Range is record
      First, Last : Interfaces.Unsigned_16 := 0;
   end record;

   type Unit_Range_Array is array (Positive range <>) of Unit_Range;

   --  How many codes of a text map (a ToUnicode map) map to one code unit in
   --  one of Ranges, reading at most Limit of its bfchar and bfrange entries
   --  and of a bfrange's listed destinations, so the work is bounded.
   --  @param Item A text map.
   --  @param Ranges The units counted.
   --  @param Limit The most entries and destinations read.
   --  @return The count.
   function Count_Values (Item : CMap; Ranges : Unit_Range_Array; Limit : Positive) return Natural;

private

   use type Interfaces.Unsigned_32;

   type Byte_Bounds is array (1 .. Max_Code_Bytes) of Byte;

   type Code_Space is record
      Length : Code_Length := 1;
      Low    : Byte_Bounds := [others => 0];
      High   : Byte_Bounds := [others => 0];
   end record;

   package Space_Vectors is new Ada.Containers.Vectors (Positive, Code_Space);

   type Range_Entry is record
      Length : Code_Length := 1;
      Low    : Interfaces.Unsigned_32 := 0;
      High   : Interfaces.Unsigned_32 := 0;
      Value  : Natural := 0;   --  CID of Low; bf: first unit, or first destination when Listed
      Units  : Natural := 0;   --  bf: units of the destination
      Listed : Boolean := False;   --  bfrange with an array: one destination per code
   end record;

   package Range_Vectors is new Ada.Containers.Vectors (Positive, Range_Entry);

   package Unit_Vectors is new Ada.Containers.Vectors (Positive, Interfaces.Unsigned_16, Interfaces."=");

   --  A bfrange array destination: Units (First .. First + Count - 1).
   type Destination is record
      First : Positive := 1;
      Count : Natural := 0;
   end record;

   package Destination_Vectors is new Ada.Containers.Vectors (Positive, Destination);

   --  The entries of one map of a usecmap chain, each vector sorted by
   --  (length, low) without overlaps.
   type Level is record
      CIDs    : Range_Vectors.Vector;
      Notdefs : Range_Vectors.Vector;
      BF      : Range_Vectors.Vector;
   end record;

   package Level_Vectors is new Ada.Containers.Vectors (Positive, Level);

   type Kind_Type is (Table, Identity_Map);

   --  Levels (1) holds the map's own entries; the rest come from usecmap,
   --  nearest first, and are searched in order.
   type CMap is tagged record
      Kind         : Kind_Type := Table;
      WMode        : Natural := 0;
      Spaces       : Space_Vectors.Vector;
      Levels       : Level_Vectors.Vector := Level_Vectors.To_Vector ((others => <>), 1);
      Units        : Unit_Vectors.Vector;
      Destinations : Destination_Vectors.Vector;
      Unicode_Coded : Boolean := False;
   end record;

end Pdflib.Internal.CMaps;
