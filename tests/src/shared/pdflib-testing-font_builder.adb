with Ada.Unchecked_Deallocation;
with Ada.Strings.Unbounded;
with Interfaces;

with Jpeglib;
with Jpeglib.Encoding;
with Jpeglib.Images;
with Jpeglib.Results;
with Jpeglib.Streams;

package body Pdflib.Testing.Font_Builder is

   use Ada.Strings.Unbounded;

   function U8 (Value : Natural) return String is [1 => Character'Val (Value mod 256)];

   function U16 (Value : Natural) return String is (U8 (Value / 256) & U8 (Value));

   function I16 (Value : Integer) return String is (U16 (if Value < 0 then Value + 65_536 else Value));

   function U32 (Value : Natural) return String is (U16 (Value / 65_536) & U16 (Value mod 65_536));

   function Pad4 (Data : String) return String is
     (Data & [1 .. (4 - Data'Length mod 4) mod 4 => Character'Val (0)]);

   ---------------------------------------------------------------------------
   --  sfnt

   type Table is record
      Tag  : String (1 .. 4);
      Data : Unbounded_String;
   end record;

   type Table_Array is array (Positive range <>) of Table;

   --  The font file: table directory (sorted tags) then the tables.
   function Sfnt (Version : String; Tables : Table_Array) return String is
      Sorted : Table_Array := Tables;
      Result : Unbounded_String;
      Body_Data : Unbounded_String;
      Offset : Natural := 12 + 16 * Tables'Length;
      Power  : Natural := 1;
      Log    : Natural := 0;
   begin
      for I in Sorted'Range loop
         for J in I + 1 .. Sorted'Last loop
            if Sorted (J).Tag < Sorted (I).Tag then
               declare
                  T : constant Table := Sorted (I);
               begin
                  Sorted (I) := Sorted (J);
                  Sorted (J) := T;
               end;
            end if;
         end loop;
      end loop;
      while Power * 2 <= Tables'Length loop
         Power := Power * 2;
         Log := Log + 1;
      end loop;
      Append (Result, Version & U16 (Tables'Length) & U16 (16 * Power) & U16 (Log)
              & U16 (16 * Tables'Length - 16 * Power));
      for T of Sorted loop
         Append (Result, T.Tag & U32 (0) & U32 (Offset) & U32 (Ada.Strings.Unbounded.Length (T.Data)));
         Append (Body_Data, Pad4 (To_String (T.Data)));
         Offset := Offset + Pad4 (To_String (T.Data))'Length;
      end loop;
      return To_String (Result & Body_Data);
   end Sfnt;

   function Make (Tag : String; Data : String) return Table is (Tag, To_Unbounded_String (Data));

   function Head return String is
     (U32 (16#0001_0000#) & U32 (16#0001_0000#) & U32 (0) & U32 (16#5F0F_3CF5#) & U16 (0) & U16 (1000)
      & U32 (0) & U32 (0) & U32 (0) & U32 (0)
      & I16 (0) & I16 (0) & I16 (1300) & I16 (500) & U16 (0) & U16 (8) & I16 (2) & I16 (1) & I16 (0));

   function Hhea (Metrics : Natural) return String is
     (U32 (16#0001_0000#) & I16 (800) & I16 (-200) & I16 (0) & U16 (1300) & I16 (0) & I16 (0) & I16 (1300)
      & I16 (1) & I16 (0) & I16 (0) & I16 (0) & I16 (0) & I16 (0) & I16 (0) & I16 (0) & U16 (Metrics));

   Advances : constant array (0 .. 5) of Natural := [500, 700, 600, 1300, 500, 250];
   Bearings : constant array (0 .. 5) of Integer := [0, 100, 0, 0, 0, 0];

   function Hmtx return String is
      Result : Unbounded_String;
   begin
      for G in Advances'Range loop
         Append (Result, U16 (Advances (G)) & I16 (Bearings (G)));
      end loop;
      return To_String (Result);
   end Hmtx;

   --  A format 4 subtable mapping each Codes (K) to glyph Glyphs (K).
   type Code_Array is array (Positive range <>) of Natural;

   function Format_4 (Codes, Glyphs : Code_Array) return String is
      Segments : constant Natural := Codes'Length + 1;
      Ends, Starts, Deltas, Ranges : Unbounded_String;
      Power : Natural := 1;
      Log   : Natural := 0;
   begin
      for K in Codes'Range loop
         Append (Ends, U16 (Codes (K)));
         Append (Starts, U16 (Codes (K)));
         Append (Deltas, U16 ((Glyphs (K) - Codes (K) + 65_536) mod 65_536));
         Append (Ranges, U16 (0));
      end loop;
      Append (Ends, U16 (16#FFFF#));
      Append (Starts, U16 (16#FFFF#));
      Append (Deltas, U16 (1));
      Append (Ranges, U16 (0));
      while Power * 2 <= Segments loop
         Power := Power * 2;
         Log := Log + 1;
      end loop;
      declare
         Data : constant String :=
           U16 (2 * Segments) & U16 (2 * Power) & U16 (Log) & U16 (2 * Segments - 2 * Power)
           & To_String (Ends) & U16 (0) & To_String (Starts) & To_String (Deltas) & To_String (Ranges);
      begin
         return U16 (4) & U16 (6 + Data'Length) & U16 (0) & Data;
      end;
   end Format_4;

   function Format_0 (Codes, Glyphs : Code_Array) return String is
      Map : String (1 .. 256) := [others => Character'Val (0)];
   begin
      for K in Codes'Range loop
         Map (Codes (K) + 1) := Character'Val (Glyphs (K));
      end loop;
      return U16 (0) & U16 (262) & U16 (0) & Map;
   end Format_0;

   Latin  : constant Code_Array := [16#20#, 16#41#, 16#42#, 16#43#, 16#44#];
   CJK        : constant Code_Array := [16#3042#, 16#65E5#, 16#672C#, 16#D55C#];
   CJK_Glyphs : constant Code_Array := [1, 2, 4, 1];
   Symbol : constant Code_Array := [16#F020#, 16#F041#, 16#F042#, 16#F043#, 16#F044#];
   Glyphs : constant Code_Array := [5, 1, 2, 3, 4];

   function Cmap (Maps : Cmap_Kind) return String is
   begin
      case Maps is
         when Unicode_And_Mac =>
            declare
               Win : constant String := Format_4 (Latin, Glyphs);
            begin
               return U16 (0) & U16 (2) & U16 (1) & U16 (0) & U32 (20) & U16 (3) & U16 (1) & U32 (20 + 262)
                 & Format_0 (Latin, Glyphs) & Win;
            end;
         when Mac_Only =>
            return U16 (0) & U16 (1) & U16 (1) & U16 (0) & U32 (12) & Format_0 (Latin, Glyphs);
         when Symbol_Only =>
            return U16 (0) & U16 (1) & U16 (3) & U16 (0) & U32 (12) & Format_4 (Symbol, Glyphs);
         when No_Cmap =>
            return "";
         when CJK_Unicode =>
            return U16 (0) & U16 (1) & U16 (3) & U16 (1) & U32 (12) & Format_4 (CJK, CJK_Glyphs);
         when Unicode_Trimmed =>
            declare
               Map : Unbounded_String;
            begin
               for Code in 16#20# .. 16#44# loop
                  Append (Map, U16 (case Code is
                                       when 16#20# => 5, when 16#41# .. 16#44# => Code - 16#40#, when others => 0));
               end loop;
               return U16 (0) & U16 (1) & U16 (3) & U16 (1) & U32 (12)
                 & U16 (6) & U16 (10 + Length (Map)) & U16 (0) & U16 (16#20#) & U16 (16#25#) & To_String (Map);
            end;
         when Unicode_Groups =>
            declare
               function Group (First, Last, Glyph : Natural) return String is (U32 (First) & U32 (Last) & U32 (Glyph));
               Groups : constant String :=
                 Group (16#20#, 16#20#, 5) & Group (16#41#, 16#42#, 1) & Group (16#1_F600#, 16#1_F601#, 3);
            begin
               return U16 (0) & U16 (2) & U16 (3) & U16 (1) & U32 (20) & U16 (3) & U16 (10) & U32 (20)
                 & U16 (12) & U16 (0) & U32 (16 + Groups'Length) & U32 (0) & U32 (3) & Groups;
            end;
         when Unicode_Glyph_Array =>
            declare
               --  Segments U+0020 (by delta), U+0041 .. U+0045 (offset 4: the glyph array follows the
               --  idRangeOffset words) and the final U+FFFF.
               Data : constant String :=
                 U16 (6) & U16 (4) & U16 (1) & U16 (2)
                 & U16 (16#20#) & U16 (16#45#) & U16 (16#FFFF#) & U16 (0)
                 & U16 (16#20#) & U16 (16#41#) & U16 (16#FFFF#)
                 & U16 ((5 - 16#20# + 65_536) mod 65_536) & U16 (0) & U16 (1)
                 & U16 (0) & U16 (4) & U16 (0)
                 & U16 (1) & U16 (2) & U16 (3) & U16 (4) & U16 (0);
            begin
               return U16 (0) & U16 (1) & U16 (3) & U16 (1) & U32 (12) & U16 (4) & U16 (6 + Data'Length) & U16 (0)
                 & Data;
            end;
      end case;
   end Cmap;

   --  A simple glyph of one contour; points as (x, y, on-curve).
   type Point is record
      X, Y : Integer;
      On   : Boolean;
   end record;

   type Point_Array is array (Positive range <>) of Point;

   function Simple (Points : Point_Array; Corrupt : Boolean := False) return String is
      X_Min, Y_Min : Integer := Integer'Last;
      X_Max, Y_Max : Integer := Integer'First;
      Flags, Xs, Ys : Unbounded_String;
      Last_X, Last_Y : Integer := 0;
   begin
      for P of Points loop
         X_Min := Integer'Min (X_Min, P.X);
         Y_Min := Integer'Min (Y_Min, P.Y);
         X_Max := Integer'Max (X_Max, P.X);
         Y_Max := Integer'Max (Y_Max, P.Y);
         Append (Flags, U8 (if P.On then 1 else 0));
         Append (Xs, I16 (P.X - Last_X));
         Append (Ys, I16 (P.Y - Last_Y));
         Last_X := P.X;
         Last_Y := P.Y;
      end loop;
      if Corrupt then
         --  Two contours whose end points decrease.
         return I16 (2) & I16 (X_Min) & I16 (Y_Min) & I16 (X_Max) & I16 (Y_Max) & U16 (Points'Length - 1)
           & U16 (0) & U16 (0) & To_String (Flags & Xs & Ys);
      end if;
      return I16 (1) & I16 (X_Min) & I16 (Y_Min) & I16 (X_Max) & I16 (Y_Max) & U16 (Points'Length - 1) & U16 (0)
        & To_String (Flags & Xs & Ys);
   end Simple;

   function Composite return String is
     (I16 (-1) & I16 (0) & I16 (0) & I16 (1200) & I16 (500)
      & U16 (16#0023#) & U16 (1) & I16 (0) & I16 (0)
      & U16 (16#0003#) & U16 (2) & I16 (700) & I16 (0));

   --  GSUB: script DFLT's default language system names feature 'vert',
   --  whose one lookup is a single substitution (format 1) of glyph 1 by
   --  glyph 1 + 1.
   function Vertical_GSUB return String is
      Scripts  : constant String := U16 (1) & "DFLT" & U16 (8) & U16 (4) & U16 (0)
        & U16 (0) & U16 (16#FFFF#) & U16 (1) & U16 (0);
      Features : constant String := U16 (1) & "vert" & U16 (8) & U16 (0) & U16 (1) & U16 (0);
      Lookups  : constant String := U16 (1) & U16 (4) & U16 (1) & U16 (0) & U16 (1) & U16 (8)
        & U16 (1) & U16 (6) & U16 (1) & U16 (1) & U16 (1) & U16 (1);
   begin
      return U16 (1) & U16 (0) & U16 (10) & U16 (10 + Scripts'Length) & U16 (10 + Scripts'Length + Features'Length)
        & Scripts & Features & Lookups;
   end Vertical_GSUB;

   --  GSUB: script DFLT's default language system names 'vert' feature 0
   --  (glyph 2 by glyph 1), its JAN language system 'vert' feature 1 (glyph
   --  2 by glyph 4) and its ZHH language system 'vert' feature 2 (glyph 2
   --  by glyph 3).
   function Language_GSUB return String is
      function Single (Delta_Value : Natural) return String is
        (U16 (1) & U16 (0) & U16 (1) & U16 (8) & U16 (1) & U16 (6) & U16 (Delta_Value) & U16 (1) & U16 (1) & U16 (2));
      function Language_System (Feature : Natural) return String is
        (U16 (0) & U16 (16#FFFF#) & U16 (1) & U16 (Feature));
      Scripts  : constant String := U16 (1) & "DFLT" & U16 (8)
        & U16 (16) & U16 (2) & "JAN " & U16 (24) & "ZHH " & U16 (32)
        & Language_System (0) & Language_System (1) & Language_System (2);
      Features : constant String := U16 (3) & "vert" & U16 (20) & "vert" & U16 (26) & "vert" & U16 (32)
        & U16 (0) & U16 (1) & U16 (0) & U16 (0) & U16 (1) & U16 (1) & U16 (0) & U16 (1) & U16 (2);
      Lookups  : constant String := U16 (3) & U16 (8) & U16 (28) & U16 (48) & Single (65_535) & Single (2) & Single (1);
   begin
      return U16 (1) & U16 (0) & U16 (10) & U16 (10 + Scripts'Length) & U16 (10 + Scripts'Length + Features'Length)
        & Scripts & Features & Lookups;
   end Language_GSUB;

   function TrueType (Maps : Cmap_Kind := Unicode_And_Mac; Corrupt_Glyph : Natural := 0;
                      Vertical_Forms : Boolean := False; Language_Forms : Boolean := False) return String is
      Glyph_Data : constant array (0 .. 5) of Unbounded_String :=
        [To_Unbounded_String (""),
         To_Unbounded_String (Simple ([(100, 0, True), (600, 0, True), (600, 500, True), (100, 500, True)],
                                      Corrupt_Glyph = 1)),
         To_Unbounded_String (Simple ([(0, 0, True), (500, 0, True), (250, 500, True)], Corrupt_Glyph = 2)),
         To_Unbounded_String (Composite),
         To_Unbounded_String (Simple ([(0, 0, True), (250, 500, False), (500, 0, True)], Corrupt_Glyph = 4)),
         To_Unbounded_String ("")];
      Glyf, Loca : Unbounded_String;
   begin
      for G of Glyph_Data loop
         Append (Loca, U32 (Length (Glyf)));
         Append (Glyf, Pad4 (To_String (G)));
      end loop;
      Append (Loca, U32 (Length (Glyf)));
      declare
         Common : constant Table_Array :=
           [Make ("head", Head), Make ("hhea", Hhea (6)), Make ("maxp", U32 (16#0000_5000#) & U16 (6)),
            Make ("hmtx", Hmtx), Make ("loca", To_String (Loca)), Make ("glyf", To_String (Glyf))];
      begin
         if Language_Forms and then Maps /= No_Cmap then
            return Sfnt (U32 (16#0001_0000#), Common & Make ("cmap", Cmap (Maps)) & Make ("GSUB", Language_GSUB));
         elsif Vertical_Forms and then Maps /= No_Cmap then
            return Sfnt (U32 (16#0001_0000#), Common & Make ("cmap", Cmap (Maps)) & Make ("GSUB", Vertical_GSUB));
         elsif Maps = No_Cmap then
            return Sfnt (U32 (16#0001_0000#), Common);
         end if;
         return Sfnt (U32 (16#0001_0000#), Common & Make ("cmap", Cmap (Maps)));
      end;
   end TrueType;

   --  The big-endian number of Count bytes at Data (At ..).
   function Get (Data : String; At_Index, Count : Positive) return Natural is
      Value : Natural := 0;
   begin
      for K in 0 .. Count - 1 loop
         Value := Value * 256 + Character'Pos (Data (Data'First + At_Index - 1 + K));
      end loop;
      return Value;
   end Get;

   --  An sfnt file whose table offsets are moved by Base, for a place in a collection.
   function Relocate (Font : String; Base : Natural) return String is
      Result : String := Font;
      Count  : constant Natural := Get (Font, 5, 2);
   begin
      for T in 0 .. Count - 1 loop
         declare
            At_Index : constant Positive := Result'First + 12 + 16 * T + 8;
         begin
            Result (At_Index .. At_Index + 3) := U32 (Get (Font, 12 + 16 * T + 9, 4) + Base);
         end;
      end loop;
      return Result;
   end Relocate;

   function Collection (First, Second : String) return String is
      Header : constant Natural := 20;
      One    : constant String := Pad4 (First);
   begin
      return "ttcf" & U32 (16#0001_0000#) & U32 (2) & U32 (Header) & U32 (Header + One'Length)
        & Relocate (One, Header) & Relocate (Second, Header + One'Length);
   end Collection;

   ---------------------------------------------------------------------------
   --  CFF

   --  A Type 2 / DICT integer operand.
   function Number (Value : Integer) return String is
   begin
      if Value in -107 .. 107 then
         return U8 (Value + 139);
      elsif Value in 108 .. 1131 then
         return U8 ((Value - 108) / 256 + 247) & U8 ((Value - 108) mod 256);
      elsif Value in -1131 .. -108 then
         return U8 ((-Value - 108) / 256 + 251) & U8 ((-Value - 108) mod 256);
      end if;
      return U8 (28) & I16 (Value);
   end Number;

   --  A DICT operand of fixed size (5 bytes), for offsets.
   function Fixed (Value : Natural) return String is (U8 (29) & U32 (Value));

   type String_List is array (Positive range <>) of Unbounded_String;

   function Index (Items : String_List) return String is
      Result : Unbounded_String;
      Offset : Natural := 1;
   begin
      if Items'Length = 0 then
         return U16 (0);
      end if;
      Append (Result, U16 (Items'Length) & U8 (4) & U32 (1));
      for S of Items loop
         Offset := Offset + Length (S);
         Append (Result, U32 (Offset));
      end loop;
      for S of Items loop
         Append (Result, S);
      end loop;
      return To_String (Result);
   end Index;

   function "+" (S : String) return Unbounded_String renames To_Unbounded_String;

   Endchar  : constant String := U8 (14);
   Rmoveto  : constant String := U8 (21);
   Rlineto  : constant String := U8 (5);
   Rrcurveto : constant String := U8 (8);
   Callgsubr : constant String := U8 (29);
   Return_Op : constant String := U8 (11);

   --  Global subroutines (bias 107): 0 calls 1, 1 draws the arch of glyph 3.
   function Global_Subrs return String_List is
     [+(Number (-106) & Callgsubr & Return_Op),
      +(Number (0) & Number (300) & Number (500) & Number (0) & Number (0) & Number (-300) & Rrcurveto
        & Return_Op)];

   function Charstrings return String_List is
     [+Endchar,
      +(Number (100) & Number (0) & Rmoveto & Number (500) & Number (0) & Rlineto & Number (0) & Number (500)
        & Rlineto & Number (-500) & Number (0) & Rlineto & Endchar),
      +(Number (0) & Number (0) & Rmoveto & Number (500) & Number (0) & Rlineto & Number (-250) & Number (500)
        & Rlineto & Endchar),
      +(Number (0) & Number (0) & Rmoveto & Number (-107) & Callgsubr & Endchar),
      +(Number (50) & Number (0) & Rmoveto & Number (100) & Number (0) & Rlineto & Number (0) & Number (100)
        & Rlineto & Number (-100) & Number (0) & Rlineto & Endchar),
      +Endchar];

   Private_Dict : constant String := Number (0) & U8 (20);   --  defaultWidthX 0

   --  The Top DICT; every offset is 5 bytes, so its size does not depend on them.
   function Top_Dict (CID : Boolean; Charset_At, Encoding_At, Chars_At, Select_At, FD_Array_At, Private_At : Natural)
                      return String is
     (if CID then
         Number (391) & Number (392) & Number (0) & U8 (12) & U8 (30)
         & Fixed (Charset_At) & U8 (15) & Fixed (Chars_At) & U8 (17)
         & Fixed (FD_Array_At) & U8 (12) & U8 (36) & Fixed (Select_At) & U8 (12) & U8 (37)
         & Fixed (401) & U8 (12) & U8 (34)
      else
         Fixed (Charset_At) & U8 (15) & Fixed (Encoding_At) & U8 (16) & Fixed (Chars_At) & U8 (17)
         & Fixed (Private_Dict'Length) & Fixed (Private_At) & U8 (18));

   function FD_Dict (Private_At : Natural) return String is
     (Number (Private_Dict'Length) & Fixed (Private_At) & U8 (18));

   --  Lays out a CFF: header, Name, Top DICT, String, Global Subr, then the
   --  rest at the offsets the Top DICT gives.
   function CFF (CID : Boolean) return String is
      Header  : constant String := U8 (1) & U8 (0) & U8 (4) & U8 (4);
      Names   : constant String := Index ([+"TestFont"]);
      Strings : constant String :=
        (if CID then Index ([+"Adobe", +"Identity"]) else Index ([+"custom.glyph"]));
      Globals : constant String := Index (Global_Subrs);
      Chars   : constant String := Index (Charstrings);
      --  charset format 0: SIDs (name-keyed) or CIDs of glyphs 1 .. 5.
      Charset : constant String :=
        (if CID then U8 (0) & U16 (100) & U16 (200) & U16 (300) & U16 (400) & U16 (1)
         else U8 (0) & U16 (34) & U16 (35) & U16 (36) & U16 (391) & U16 (1));
      --  Encoding format 0: codes of glyphs 1 .. 5.
      Encoding  : constant String := U8 (0) & U8 (5) & U8 (65) & U8 (66) & U8 (67) & U8 (97) & U8 (32);
      FD_Select : constant String := U8 (0) & [1 .. 6 => Character'Val (0)];
      Top_Index_Size : constant Natural := Index ([+Top_Dict (CID, 0, 0, 0, 0, 0, 0)])'Length;
      Charset_At  : constant Natural :=
        Header'Length + Names'Length + Top_Index_Size + Strings'Length + Globals'Length;
      Encoding_At : constant Natural := Charset_At + Charset'Length;
      Chars_At    : constant Natural := Encoding_At + (if CID then 0 else Encoding'Length);
      After_Chars : constant Natural := Chars_At + Chars'Length;
      FD_Array_At : constant Natural := After_Chars + FD_Select'Length;
      FD_Array    : constant String := Index ([+FD_Dict (0)]);
      Private_At  : constant Natural := (if CID then FD_Array_At + FD_Array'Length else After_Chars);
      Top_Index   : constant String :=
        Index ([+Top_Dict (CID, Charset_At, Encoding_At, Chars_At, After_Chars, FD_Array_At, Private_At)]);
   begin
      pragma Assert (Top_Index'Length = Top_Index_Size, "Top DICT size");
      if CID then
         return Header & Names & Top_Index & Strings & Globals & Charset & Chars & FD_Select
           & Index ([+FD_Dict (Private_At)]) & Private_Dict;
      end if;
      return Header & Names & Top_Index & Strings & Globals & Charset & Encoding & Chars & Private_Dict;
   end CFF;

   function Name_Keyed_CFF return String is (CFF (CID => False));

   function CID_Keyed_CFF return String is (CFF (CID => True));

   function OpenType (CFF : String) return String is
     (Sfnt ("OTTO",
            [Make ("head", Head), Make ("hhea", Hhea (6)), Make ("maxp", U32 (16#0000_5000#) & U16 (6)),
             Make ("hmtx", Hmtx), Make ("cmap", Cmap (Unicode_And_Mac)), Make ("CFF ", CFF)]));

   ---------------------------------------------------------------------------
   --  PNG

   function CRC (Data : String) return String is
      use type Interfaces.Unsigned_32;
      C : Interfaces.Unsigned_32 := 16#FFFF_FFFF#;
   begin
      for Ch of Data loop
         C := C xor Interfaces.Unsigned_32 (Character'Pos (Ch));
         for K in 1 .. 8 loop
            C := (if (C and 1) /= 0 then 16#EDB8_8320# xor Interfaces.Shift_Right (C, 1)
                  else Interfaces.Shift_Right (C, 1));
         end loop;
      end loop;
      C := C xor 16#FFFF_FFFF#;
      return U16 (Natural (Interfaces.Shift_Right (C, 16))) & U16 (Natural (C and 16#FFFF#));
   end CRC;

   function Chunk (Kind, Data : String) return String is (U32 (Data'Length) & Kind & Data & CRC (Kind & Data));

   --  zlib of stored (uncompressed) blocks.
   function Zlib_Stored (Data : String) return String is
      Result : Unbounded_String := To_Unbounded_String (U8 (16#78#) & U8 (16#01#));
      A      : Natural := 1;
      B      : Natural := 0;
      From   : Natural := Data'First;
   begin
      loop
         declare
            Size : constant Natural := Natural'Min (65_535, Data'Last - From + 1);
            Last : constant Boolean := From + Size > Data'Last;
         begin
            Append (Result, U8 (if Last then 1 else 0) & U8 (Size mod 256) & U8 (Size / 256)
                    & U8 ((65_535 - Size) mod 256) & U8 ((65_535 - Size) / 256) & Data (From .. From + Size - 1));
            From := From + Size;
            exit when Last;
         end;
      end loop;
      for Ch of Data loop
         A := (A + Character'Pos (Ch)) mod 65_521;
         B := (B + A) mod 65_521;
      end loop;
      return To_String (Result) & U16 (B) & U16 (A);
   end Zlib_Stored;

   function PNG
     (Width, Height, Colour_Type, Depth : Natural; Samples : Sample_Array; Palette : String := "";
      Transparency : String := ""; Interlaced : Boolean := False; Filter : Natural := 0;
      Extra : String := "") return String
   is
      type Pass is record
         X0, Y0, DX, DY : Natural;
      end record;
      Adam7 : constant array (1 .. 7) of Pass :=
        [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)];
      Channels : constant Natural :=
        (case Colour_Type is when 0 | 3 => 1, when 2 => 3, when 4 => 2, when others => 4);
      Step : constant Natural := Natural'Max (1, Channels * Depth / 8);
      Raw  : Unbounded_String;
      Row_Count : Natural := 0;

      procedure Encode (P : Pass) is
         Columns : constant Natural := (if Width <= P.X0 then 0 else (Width - P.X0 + P.DX - 1) / P.DX);
         Rows    : constant Natural := (if Height <= P.Y0 then 0 else (Height - P.Y0 + P.DY - 1) / P.DY);
         Length  : constant Natural := (Columns * Channels * Depth + 7) / 8;
         Above   : String (1 .. Length) := [others => Character'Val (0)];
      begin
         if Columns = 0 then
            return;
         end if;
         for Y in 0 .. Rows - 1 loop
            declare
               Line : String (1 .. Length) := [others => Character'Val (0)];
               Bit  : Natural := 0;
               Kind : constant Natural := (if Filter = 5 then Row_Count mod 5 else Filter);
               Out_Line : String (1 .. Length);
            begin
               for X in 0 .. Columns - 1 loop
                  for C in 1 .. Channels loop
                     declare
                        V : constant Natural :=
                          Samples (((P.Y0 + Y * P.DY) * Width + P.X0 + X * P.DX) * Channels + C);
                     begin
                        if Depth = 16 then
                           Line (Bit / 8 + 1) := Character'Val (V / 256);
                           Line (Bit / 8 + 2) := Character'Val (V mod 256);
                        elsif 8 mod Depth = 0 then
                           Line (Bit / 8 + 1) := Character'Val
                             (Character'Pos (Line (Bit / 8 + 1)) + V * 2 ** (8 - Depth - Bit mod 8));
                        end if;   --  other depths are invalid: their rows stay zero
                        Bit := Bit + Depth;
                     end;
                  end loop;
               end loop;
               for I in 1 .. Length loop
                  declare
                     L  : constant Natural := (if I > Step then Character'Pos (Line (I - Step)) else 0);
                     U  : constant Natural := Character'Pos (Above (I));
                     UL : constant Natural := (if I > Step then Character'Pos (Above (I - Step)) else 0);
                     E  : constant Integer := L + U - UL;
                     PL : constant Natural := abs (E - L);
                     PU : constant Natural := abs (E - U);
                     PC : constant Natural := abs (E - UL);
                     Predicted : constant Natural :=
                       (case Kind is
                           when 1 => L,
                           when 2 => U,
                           when 3 => (L + U) / 2,
                           when 4 => (if PL <= PU and then PL <= PC then L elsif PU <= PC then U else UL),
                           when others => 0);
                  begin
                     Out_Line (I) := Character'Val ((Character'Pos (Line (I)) - Predicted + 256) mod 256);
                  end;
               end loop;
               Append (Raw, U8 (Kind) & Out_Line);
               Above := Line;
               Row_Count := Row_Count + 1;
            end;
         end loop;
      end Encode;
   begin
      if Interlaced then
         for P of Adam7 loop
            Encode (P);
         end loop;
      else
         Encode ((0, 0, 1, 1));
      end if;
      declare
         Data : constant String := Zlib_Stored (To_String (Raw));
         Half : constant Natural := Data'First + Data'Length / 2;
      begin
         return U8 (137) & "PNG" & U8 (13) & U8 (10) & U8 (26) & U8 (10)
           & Chunk ("IHDR", U32 (Width) & U32 (Height) & U8 (Depth) & U8 (Colour_Type) & U8 (0) & U8 (0)
                    & U8 (if Interlaced then 1 else 0))
           & Extra
           & (if Palette'Length > 0 then Chunk ("PLTE", Palette) else "")
           & (if Transparency'Length > 0 then Chunk ("tRNS", Transparency) else "")
           & Chunk ("IDAT", Data (Data'First .. Half - 1)) & Chunk ("IDAT", Data (Half .. Data'Last))
           & Chunk ("IEND", "");
      end;
   end PNG;

   function PNG_Chunk (Kind, Data : String) return String is (Chunk (Kind, Data));

   ---------------------------------------------------------------------------
   --  Bitmap fonts

   --  A strike index (EBLC or CBLC) of one strike at 10 ppem holding glyph 1
   --  only (index format 1), whose image of Image_Length bytes starts right
   --  after the data table's 4-byte header.
   function Strike_Index (Version, Depth, Image_Format, Image_Length : Natural) return String is
     (U32 (Version) & U32 (1)
      & U32 (56) & U32 (24) & U32 (1) & U32 (0) & [1 .. 24 => Character'Val (0)]
      & U16 (1) & U16 (1) & U8 (10) & U8 (10) & U8 (Depth) & U8 (1)
      & U16 (1) & U16 (1) & U32 (8)
      & U16 (1) & U16 (Image_Format) & U32 (4) & U32 (0) & U32 (Image_Length));

   --  Glyph 1's colour picture: 5 x 5 opaque red.
   function Red_Square (Palette : Boolean) return String is
     (if Palette
      then PNG (5, 5, 3, 2, [1 .. 25 => 1], Palette => U8 (0) & U8 (0) & U8 (0) & U8 (255) & U8 (0) & U8 (0),
                Interlaced => True, Filter => 5)
      else PNG (5, 5, 6, 8, [for I in 1 .. 100 => (if I mod 4 in 1 | 0 then 255 else 0)], Filter => 5));

   function TIFF
     (Width, Height : Positive;
      Pixels        : String;
      Alpha         : Boolean := False;
      Orientation   : Positive := 1;
      Strip_Past    : Boolean := False;
      Compression   : Positive := 1) return String
   is
      Samples : constant Natural := (if Alpha then 4 else 3);
      Count   : constant Natural := (if Alpha then 11 else 10);
      Bits_At : constant Natural := 8 + 2 + 12 * Count + 4;   --  BitsPerSample's values, after the directory
      Data_At : constant Natural := Bits_At + 2 * Samples;

      function L16 (V : Natural) return String is (U8 (V mod 256) & U8 (V / 256 mod 256));
      function L32 (V : Natural) return String is (L16 (V mod 65_536) & L16 (V / 65_536));
      function W16 (V : Natural) return String is (if Alpha then L16 (V) else U16 (V));
      function W32 (V : Natural) return String is (if Alpha then L32 (V) else U32 (V));
      --  A directory entry: SHORT (3) or LONG (4), one value unless Count is given.
      function Short (Tag, V : Natural) return String is (W16 (Tag) & W16 (3) & W32 (1) & W16 (V) & W16 (0));
      function Long (Tag, V : Natural) return String is (W16 (Tag) & W16 (4) & W32 (1) & W32 (V));

      Bits : Unbounded_String;
   begin
      for I in 1 .. Samples loop
         Append (Bits, W16 (8));
      end loop;
      return (if Alpha then "II" & L16 (42) & L32 (8) else "MM" & U16 (42) & U32 (8))
        & W16 (Count)
        & Long (256, Width) & Long (257, Height)
        & W16 (258) & W16 (3) & W32 (Samples) & W32 (Bits_At)
        & Short (259, Compression) & Short (262, 2)
        & Long (273, (if Strip_Past then Data_At + Pixels'Length + 100 else Data_At))
        & Short (274, Orientation) & Short (277, Samples) & Long (278, Height) & Long (279, Pixels'Length)
        & (if Alpha then Short (338, 2) else "")
        & W32 (0) & To_String (Bits) & Pixels;
   end TIFF;

   function JPEG (Width, Height : Positive; Pixels : String; Components : Positive := 3) return String is
      Input   : aliased Jpeglib.Streams.Byte_Array := [1 .. Pixels'Length => 0];
      Storage : Jpeglib.Streams.Byte_Array_Access := new Jpeglib.Streams.Byte_Array (1 .. Pixels'Length + 65_536);
      Target  : aliased Jpeglib.Streams.Fixed_Buffer_Destination;
      Coder   : Jpeglib.Encoding.Encoder;
      Outcome : Jpeglib.Results.Result;
      procedure Free is new Ada.Unchecked_Deallocation
        (Jpeglib.Streams.Byte_Array, Jpeglib.Streams.Byte_Array_Access);
   begin
      for K in Pixels'Range loop
         Input (K - Pixels'First + 1) := Jpeglib.Byte (Character'Pos (Pixels (K)));
      end loop;
      Jpeglib.Streams.Open (Target, Storage);
      Jpeglib.Encoding.Initialize (Coder, Target'Access, (Quality => 95, others => <>));
      Outcome := Jpeglib.Encoding.Encode_Image
        (Coder, (Descriptor => (Width => Jpeglib.Image_Width (Width), Height => Jpeglib.Image_Height (Height),
                                Format => (case Components is
                                              when 1 => Jpeglib.Images.Gray_8, when 4 => Jpeglib.Images.CMYK_32,
                                              when others => Jpeglib.Images.RGB_24),
                                Stride => Jpeglib.Row_Stride (Width * Components),
                                Accessible_Bytes => Jpeglib.Byte_Count (Input'Length)),
                 Storage => Input'Unchecked_Access));
      if not Jpeglib.Results.Succeeded (Outcome) then
         raise Program_Error with "test JPEG encode failed";
      end if;
      declare
         Last   : constant Natural := Natural (Jpeglib.Streams.Offset (Target));
         Result : String (1 .. Last);
      begin
         for K in 1 .. Last loop
            Result (K) := Character'Val (Natural (Storage (K)));
         end loop;
         Free (Storage);
         return Result;
      end;
   end JPEG;

   --  5 x 5 opaque red as RGB samples.
   Red_Pixels : constant String := [for I in 1 .. 75 => Character'Val (if I mod 3 = 1 then 255 else 0)];

   function Bitmap_Font (Kind : Bitmap_Kind; Corrupt : Boolean := False) return String is
      Common : constant Table_Array :=
        [Make ("head", Head), Make ("hhea", Hhea (6)), Make ("maxp", U32 (16#0000_5000#) & U16 (6)),
         Make ("hmtx", Hmtx), Make ("cmap", Cmap (Unicode_And_Mac))];
      --  Glyph 1's metrics: 5 x 5 pixels, left 1, top 5, advance 6.
      Metrics : constant String := U8 (5) & U8 (5) & U8 (1) & U8 (5) & U8 (6);

      function Broken (Picture : String) return String is
        (if Corrupt then Picture (Picture'First .. Picture'Last - 20) & U8 (Character'Pos (Picture (Picture'Last - 19))
                                                                             + 1)
                         & Picture (Picture'Last - 18 .. Picture'Last)
         else Picture);
   begin
      case Kind is
         when Coverage_Strike =>
            declare
               --  1 bit, byte-aligned rows; Corrupt leaves rows out of the image.
               Image : constant String :=
                 Metrics & (if Corrupt then [1 .. 2 => Character'Val (16#F8#)] else [1 .. 5 => Character'Val (16#F8#)]);
            begin
               return Sfnt (U32 (16#0001_0000#),
                            Common & Table_Array'[Make ("EBLC", Strike_Index (16#0002_0000#, 1, 1, Image'Length)),
                                      Make ("EBDT", U32 (16#0002_0000#) & Image)]);
            end;
         when CBDT_Strike =>
            declare
               Picture : constant String := Broken (Red_Square (Palette => False));
               Image   : constant String := Metrics & U32 (Picture'Length) & Picture;
            begin
               return Sfnt (U32 (16#0001_0000#),
                            Common & Table_Array'[Make ("CBLC", Strike_Index (16#0003_0000#, 32, 17, Image'Length)),
                                      Make ("CBDT", U32 (16#0003_0000#) & Image)]);
            end;
         when Sbix_Strike | Sbix_Jpeg_Strike | Sbix_Tiff_Strike =>
            declare
               --  A damaged JPEG ends inside its scan (jpeglib writes the frame header after the
               --  Huffman tables, so a deeper cut leaves no size to read: the glyph would be
               --  missing, not damaged); a damaged TIFF's strip lies past its end.
               Picture : constant String :=
                 (case Kind is
                     when Sbix_Jpeg_Strike =>
                       (if Corrupt then JPEG (5, 5, Red_Pixels) (1 .. JPEG (5, 5, Red_Pixels)'Length - 10)
                        else JPEG (5, 5, Red_Pixels)),
                     when Sbix_Tiff_Strike => TIFF (5, 5, Red_Pixels, Strip_Past => Corrupt),
                     when others => Broken (Red_Square (Palette => True)));
               Tag : constant String :=
                 (case Kind is when Sbix_Jpeg_Strike => "jpg ", when Sbix_Tiff_Strike => "tiff", when others => "png ");
            begin
               return Sbix_Font (Tag, Picture);
            end;
      end case;
   end Bitmap_Font;

   function Sbix_Font (Tag, Picture : String) return String is
      Common : constant Table_Array :=
        [Make ("head", Head), Make ("hhea", Hhea (6)), Make ("maxp", U32 (16#0000_5000#) & U16 (6)),
         Make ("hmtx", Hmtx), Make ("cmap", Cmap (Unicode_And_Mac))];
      Record_Data : constant String := I16 (1) & I16 (0) & Tag & Picture;
      --  Strike: ppem, ppi, then 7 glyph offsets from the strike's start.
      Offsets : constant String :=
        U32 (32) & U32 (32) & U32 (32 + Record_Data'Length) & U32 (32 + Record_Data'Length)
        & U32 (32 + Record_Data'Length) & U32 (32 + Record_Data'Length) & U32 (32 + Record_Data'Length);
   begin
      return Sfnt (U32 (16#0001_0000#),
                   Common & Table_Array'[Make ("sbix", U16 (1) & U16 (1) & U32 (1) & U32 (12)
                                      & U16 (10) & U16 (72) & Offsets & Record_Data)]);
   end Sbix_Font;

   ---------------------------------------------------------------------------
   --  CFF2

   --  A CFF2 INDEX: a 32-bit count.
   function Index_2 (Items : String_List) return String is
      Result : Unbounded_String;
      Offset : Natural := 1;
   begin
      if Items'Length = 0 then
         return U32 (0);
      end if;
      Append (Result, U32 (Items'Length) & U8 (4) & U32 (1));
      for S of Items loop
         Offset := Offset + Length (S);
         Append (Result, U32 (Offset));
      end loop;
      for S of Items loop
         Append (Result, S);
      end loop;
      return To_String (Result);
   end Index_2;

   function CFF2 return String is
      Blend : constant String := U8 (16);
      --  Global subroutines (bias 107), without return: 0 calls 1, 1 draws the arch.
      Globals : constant String :=
        Index_2 ([+(Number (-106) & Callgsubr),
                  +(Number (0) & Number (300) & Number (500) & Number (0) & Number (0) & Number (-300)
                    & Rrcurveto)]);
      --  No widths and no endchar. Glyph 1's dy is blended: default 0, delta 50.
      Chars : constant String :=
        Index_2 ([+"",
                  +(Number (100) & Number (0) & Number (50) & Number (1) & Blend & Rmoveto & Number (500)
                    & Number (0) & Rlineto & Number (0) & Number (500) & Rlineto & Number (-500) & Number (0)
                    & Rlineto),
                  +(Number (0) & Number (0) & Rmoveto & Number (500) & Number (0) & Rlineto & Number (-250)
                    & Number (500) & Rlineto),
                  +(Number (0) & Number (0) & Rmoveto & Number (-107) & Callgsubr),
                  +(Number (50) & Number (0) & Rmoveto & Number (100) & Number (0) & Rlineto & Number (0)
                    & Number (100) & Rlineto & Number (-100) & Number (0) & Rlineto),
                  +""]);
      --  Item variation store: one axis, one region (0, 1, 1), one data set
      --  using region 0; offsets from the store's format field.
      Store : constant String :=
        U16 (1) & U32 (12) & U16 (1) & U32 (22)
        & U16 (1) & U16 (1) & U16 (0) & U16 (16_384) & U16 (16_384)
        & U16 (0) & U16 (0) & U16 (1) & U16 (0);
      VStore  : constant String := U16 (Store'Length) & Store;
      FD_Dict : constant String := Number (0) & Number (0) & U8 (18);
      FDs     : constant String := Index_2 ([+FD_Dict]);
      Top_Size : constant Natural := 3 * 5 + 1 + 2 + 1;   --  three fixed offsets, operators 17, 12 36, 24
      Globals_At : constant Natural := 5 + Top_Size;
      VStore_At  : constant Natural := Globals_At + Globals'Length;
      Chars_At   : constant Natural := VStore_At + VStore'Length;
      FDs_At     : constant Natural := Chars_At + Chars'Length;
      Top : constant String :=
        Fixed (Chars_At) & U8 (17) & Fixed (FDs_At) & U8 (12) & U8 (36) & Fixed (VStore_At) & U8 (24);
   begin
      pragma Assert (Top'Length = Top_Size, "CFF2 Top DICT size");
      return U8 (2) & U8 (0) & U8 (5) & U16 (Top'Length) & Top & Globals & VStore & Chars & FDs;
   end CFF2;

   function OpenType_CFF2 (Table : String) return String is
     (Sfnt ("OTTO",
            [Make ("head", Head), Make ("hhea", Hhea (6)), Make ("maxp", U32 (16#0000_5000#) & U16 (6)),
             Make ("hmtx", Hmtx), Make ("cmap", Cmap (Unicode_And_Mac)), Make ("CFF2", Table)]));

   ---------------------------------------------------------------------------
   --  Type 1

   --  A Type 1 charstring number in its shortest encoding.
   function T1_Number (Value : Integer) return String is
   begin
      if Value in -107 .. 107 then
         return U8 (Value + 139);
      elsif Value in 108 .. 1131 then
         return U8 (247 + (Value - 108) / 256) & U8 ((Value - 108) mod 256);
      elsif Value in -1131 .. -108 then
         return U8 (251 + (-Value - 108) / 256) & U8 ((-Value - 108) mod 256);
      elsif Value >= 0 then
         return U8 (255) & U32 (Value);
      end if;
      raise Program_Error with "large negative Type 1 numbers are not built";
   end T1_Number;

   type Integer_List is array (Positive range <>) of Integer;

   function T1 (Values : Integer_List) return String is
      Result : Unbounded_String;
   begin
      for V of Values loop
         Append (Result, T1_Number (V));
      end loop;
      return To_String (Result);
   end T1;

   --  Type 1 operators beyond those CFF shares (rmoveto, rlineto, rrcurveto, endchar, return).
   Closepath : constant String := U8 (9);
   Callsubr  : constant String := U8 (10);
   Ret       : String renames Return_Op;
   Hsbw      : constant String := U8 (13);
   Othersubr : constant String := U8 (12) & U8 (16);
   Pop       : constant String := U8 (12) & U8 (17);
   Setpoint  : constant String := U8 (12) & U8 (33);

   --  Type 1 encryption of Plain after four zero bytes.
   function Encrypt (Plain : String; Key : Natural) return String is
      Text   : constant String := [1 .. 4 => Character'Val (0)] & Plain;
      Result : String (Text'Range);
      R      : Long_Long_Integer := Long_Long_Integer (Key);
   begin
      for I in Text'Range loop
         declare
            P : constant Long_Long_Integer := Long_Long_Integer (Character'Pos (Text (I)));
            M : constant Long_Long_Integer := R / 256;
            C : Long_Long_Integer := 0;
         begin
            for Bit in 0 .. 7 loop   --  P xor M, bit by bit
               if ((P / 2 ** Bit) mod 2) /= ((M / 2 ** Bit) mod 2) then
                  C := C + 2 ** Bit;
               end if;
            end loop;
            Result (I) := Character'Val (Natural (C));
            R := ((C + R) * 52_845 + 22_719) mod 65_536;
         end;
      end loop;
      return Result;
   end Encrypt;

   Type1_Clear : constant String :=
     "%!PS-AdobeFont-1.0: TestT1 001.000" & ASCII.LF
     & "11 dict begin" & ASCII.LF
     & "/FontName /TestT1 def" & ASCII.LF
     & "/PaintType 0 def" & ASCII.LF
     & "/FontType 1 def" & ASCII.LF
     & "/FontMatrix [0.001 0 0 0.001 0 0] readonly def" & ASCII.LF
     & "/Encoding 256 array" & ASCII.LF
     & "0 1 255 {1 index exch /.notdef put} for" & ASCII.LF
     & "dup 32 /space put" & ASCII.LF
     & "dup 65 /A put" & ASCII.LF
     & "dup 66 /B put" & ASCII.LF
     & "dup 67 /C put" & ASCII.LF
     & "dup 97 /custom.glyph put" & ASCII.LF
     & "readonly def" & ASCII.LF
     & "/FontBBox {0 0 1300 500} readonly def" & ASCII.LF
     & "currentdict end" & ASCII.LF
     & "currentfile eexec" & ASCII.CR;

   function Type1_Private return String is
      type Entry_Text is record
         Name, Program : Unbounded_String;
      end record;
      Subrs : constant String_List :=
        [+(T1 ([3, 0]) & Othersubr & Pop & Pop & Setpoint & Ret),
         +(T1 ([0, 1]) & Othersubr & Ret),
         +(T1 ([0, 2]) & Othersubr & Ret),
         +Ret,
         +(T1 ([3]) & Callsubr & Ret),
         --  5: the arch; 6 calls it, so C nests two deep.
         +(T1 ([0, 0]) & Rmoveto & T1 ([0, 300, 500, 0, 0, -300]) & Rrcurveto & Closepath & Ret),
         +(T1 ([5]) & Callsubr & Ret)];
      Glyphs : constant array (1 .. 6) of Entry_Text :=
        [(+".notdef", +(T1 ([0, 500]) & Hsbw & Endchar)),
         (+"A", +(T1 ([0, 700]) & Hsbw & T1 ([100, 0]) & Rmoveto & T1 ([500, 0]) & Rlineto & T1 ([0, 500])
                  & Rlineto & T1 ([-500, 0]) & Rlineto & Closepath & Endchar)),
         (+"B", +(T1 ([0, 600]) & Hsbw & T1 ([0, 0]) & Rmoveto & T1 ([500, 0]) & Rlineto & T1 ([-250, 500])
                  & Rlineto & Closepath & Endchar)),
         (+"C", +(T1 ([0, 500]) & Hsbw & T1 ([6]) & Callsubr & Endchar)),
         (+"custom.glyph", +(T1 ([0, 200]) & Hsbw & T1 ([50, 0]) & Rmoveto & T1 ([100, 0]) & Rlineto
                             & T1 ([0, 100]) & Rlineto & T1 ([-100, 0]) & Rlineto & Closepath & Endchar)),
         (+"space", +(T1 ([0, 250]) & Hsbw & Endchar))];
      Text : Unbounded_String :=
        +("dup /Private 8 dict dup begin" & ASCII.LF
          & "/RD {string currentfile exch readstring pop} executeonly def" & ASCII.LF
          & "/ND {noaccess def} executeonly def" & ASCII.LF
          & "/NP {noaccess put} executeonly def" & ASCII.LF
          & "/lenIV 4 def" & ASCII.LF
          & "/Subrs" & Subrs'Length'Image & " array" & ASCII.LF);
   begin
      for I in Subrs'Range loop
         declare
            P : constant String := Encrypt (To_String (Subrs (I)), 4_330);
         begin
            Append (Text, "dup" & Natural'Image (I - Subrs'First) & P'Length'Image & " RD " & P & " NP" & ASCII.LF);
         end;
      end loop;
      Append (Text, "ND" & ASCII.LF & "2 index /CharStrings" & Glyphs'Length'Image & " dict dup begin" & ASCII.LF);
      for G of Glyphs loop
         declare
            P : constant String := Encrypt (To_String (G.Program), 4_330);
         begin
            Append (Text, "/" & To_String (G.Name) & P'Length'Image & " RD " & P & " ND" & ASCII.LF);
         end;
      end loop;
      Append (Text, "end" & ASCII.LF & "end" & ASCII.LF & "readonly put" & ASCII.LF & "noaccess put" & ASCII.LF
              & "dup /FontName get exch definefont pop" & ASCII.LF & "mark currentfile closefile" & ASCII.LF);
      return To_String (Text);
   end Type1_Private;

   function Type1 (Hexadecimal : Boolean := False) return String is
      Cipher  : constant String := Encrypt (Type1_Private, 55_665);
      Digit   : constant String := "0123456789abcdef";
      Trailer : constant String := [1 .. 512 => '0'] & ASCII.LF & "cleartomark" & ASCII.LF;
      Hex     : Unbounded_String;
   begin
      if not Hexadecimal then
         return Type1_Clear & Cipher & Trailer;
      end if;
      for I in Cipher'Range loop
         Append (Hex, Digit (Character'Pos (Cipher (I)) / 16 + 1) & Digit (Character'Pos (Cipher (I)) mod 16 + 1));
         if (I - Cipher'First) mod 32 = 31 then
            Append (Hex, ASCII.LF);
         end if;
      end loop;
      return Type1_Clear & To_String (Hex) & ASCII.LF & Trailer;
   end Type1;

   function Type1_Clear_Length return Natural is (Type1_Clear'Length);

end Pdflib.Testing.Font_Builder;
