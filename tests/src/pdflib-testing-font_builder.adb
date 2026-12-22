with Ada.Strings.Unbounded;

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

   function TrueType (Maps : Cmap_Kind := Unicode_And_Mac; Corrupt_Glyph : Natural := 0) return String is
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
         if Maps = No_Cmap then
            return Sfnt (U32 (16#0001_0000#), Common);
         end if;
         return Sfnt (U32 (16#0001_0000#), Common & Make ("cmap", Cmap (Maps)));
      end;
   end TrueType;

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

end Pdflib.Testing.Font_Builder;
