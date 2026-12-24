with Ada.Strings.Fixed;
with Ada.Containers.Generic_Array_Sort;
with Ada.Unchecked_Deallocation;
with Pdflib.Diagnostics;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Lexer;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Predefined_CMap_Data;
with Pdflib.Internal.Sources;

package body Pdflib.Internal.CMaps is

   package Diag renames Pdflib.Diagnostics;
   package PCD renames Pdflib.Internal.Predefined_CMap_Data;

   use type Ada.Containers.Count_Type;
   use type Interfaces.Unsigned_16;
   use type Lexer.Token_Kind;
   use type Pdflib.Byte;

   --  Entries per begin...end block, as the CMap specification limits them.
   Max_Block : constant := 100;

   function Identity (Vertical : Boolean) return CMap is
      Item : CMap;
   begin
      Item.Kind := Identity_Map;
      Item.WMode := (if Vertical then 1 else 0);
      Item.Spaces.Append (Code_Space'(Length => 2, Low => [0, 0, 0, 0], High => [255, 255, 0, 0]));
      return Item;
   end Identity;

   --  The bundled collection-to-Unicode maps are named Adobe-<Ordering>-UCS2;
   --  they are no encoding CMaps.
   function Is_Collection_Map (Name : String) return Boolean is
     (Name'Length > 6 and then Name (Name'First .. Name'First + 5) = "Adobe-");

   function Find_Map (Name : String) return Natural is
   begin
      for I in PCD.Maps'Range loop
         if PCD.Maps (I).Name.all = Name then
            return I;
         end if;
      end loop;
      return 0;
   end Find_Map;

   function Find_Predefined (Name : String) return Natural is
   begin
      for I in PCD.Maps'Range loop
         if not Is_Collection_Map (Name) and then PCD.Maps (I).Name.all = Name then
            return I;
         end if;
      end loop;
      return 0;
   end Find_Predefined;

   function Is_Predefined (Name : String) return Boolean is
     (Name in "Identity-H" | "Identity-V" or else Find_Predefined (Name) /= 0);

   function Writing_Mode (Item : CMap) return Natural is (Item.WMode);

   function Unicode_Codes (Item : CMap) return Boolean is (Item.Unicode_Coded);

   function Has_Collection (Ordering : String) return Boolean is
     (Ordering in "GB1" | "CNS1" | "Japan1" | "Korea1" and then Find_Map ("Adobe-" & Ordering & "-UCS2") /= 0);

   function Code_Space_Count (Item : CMap) return Natural is (Natural (Item.Spaces.Length));

   function Count_Values (Item : CMap; Ranges : Unit_Range_Array; Limit : Positive) return Natural is
      Total : Natural := 0;
      Read  : Natural := 0;

      --  Codes of an entry whose one unit runs from Low to Low + Span.
      procedure Add (Low : Natural; Span : Natural) is
         High : constant Natural := Natural'Min (Low + Span, 16#FFFF#);
      begin
         for R of Ranges loop
            declare
               First : constant Natural := Natural'Max (Low, Natural (R.First));
               Last  : constant Natural := Natural'Min (High, Natural (R.Last));
            begin
               if First <= Last then
                  Total := Total + (Last - First + 1);
               end if;
            end;
         end loop;
      end Add;
   begin
      for L of Item.Levels loop
         for E of L.BF loop
            exit when Read >= Limit;
            Read := Read + 1;
            if E.Listed then
               declare
                  Codes : constant Natural := Natural (Interfaces.Unsigned_32'Min (E.High - E.Low, 16#FFFF#));
               begin
                  for K in 0 .. Codes loop
                     exit when Read >= Limit or else E.Value + K > Natural (Item.Destinations.Length);
                     Read := Read + 1;
                     declare
                        D : constant Destination := Item.Destinations (E.Value + K);
                     begin
                        if D.Count = 1 then
                           Add (Natural (Item.Units.Element (D.First)), 0);
                        end if;
                     end;
                  end loop;
               end;
            elsif E.Units = 1 and then E.High >= E.Low then
               Add (Natural (Item.Units.Element (E.Value)),
                    Natural (Interfaces.Unsigned_32'Min (E.High - E.Low, 16#FFFF#)));
            end if;
         end loop;
      end loop;
      return Total;
   end Count_Values;

   function Entry_Count (Item : CMap) return Natural is
      N : Ada.Containers.Count_Type := 0;
   begin
      for L of Item.Levels loop
         N := N + L.CIDs.Length + L.Notdefs.Length + L.BF.Length;
      end loop;
      return Natural (N);
   end Entry_Count;

   ---------------------------------------------------------------------------
   --  Lookup

   --  The entry of a sorted, non-overlapping vector holding Code, or 0.
   function Find (List : Range_Vectors.Vector; Code : Interfaces.Unsigned_32; Length : Code_Length)
                  return Natural
   is
      Low  : Integer := 1;
      High : Integer := Integer (List.Length);
   begin
      while Low <= High loop
         declare
            Mid : constant Integer := (Low + High) / 2;
            E   : Range_Entry renames List.Constant_Reference (Mid);
         begin
            if E.Length < Length or else (E.Length = Length and then E.High < Code) then
               Low := Mid + 1;
            elsif E.Length > Length or else E.Low > Code then
               High := Mid - 1;
            else
               return Mid;
            end if;
         end;
      end loop;
      return 0;
   end Find;

   function Lookup_CID
     (Item   : CMap;
      Code   : Interfaces.Unsigned_32;
      Length : Code_Length;
      CID    : out Natural) return Boolean
   is
      K : Natural;
   begin
      CID := 0;
      if Item.Kind = Identity_Map then
         CID := Natural (Code);
         return Length = 2;
      end if;
      for L of Item.Levels loop
         K := Find (L.CIDs, Code, Length);
         if K /= 0 then
            CID := L.CIDs (K).Value + Natural (Code - L.CIDs (K).Low);
            return True;
         end if;
      end loop;
      for L of Item.Levels loop
         K := Find (L.Notdefs, Code, Length);
         if K /= 0 then
            CID := L.Notdefs (K).Value;
            return False;
         end if;
      end loop;
      return False;
   end Lookup_CID;

   procedure Lookup_Unicode
     (Item   : CMap;
      Code   : Interfaces.Unsigned_32;
      Length : Code_Length;
      Units  : out Unit_Array;
      Count  : out Natural)
   is
      K : Natural;
   begin
      Units := [others => 0];
      Count := 0;
      for L of Item.Levels loop
         K := Find (L.BF, Code, Length);
         if K /= 0 then
            declare
               E      : constant Range_Entry := L.BF (K);
               Offset : constant Natural := Natural (Code - E.Low);
            begin
               if E.Listed then
                  declare
                     D : constant Destination := Item.Destinations (E.Value + Offset);
                  begin
                     Count := Natural'Min (D.Count, Max_Units);
                     for U in 1 .. Count loop
                        Units (U) := Item.Units (D.First + U - 1);
                     end loop;
                  end;
               else
                  Count := Natural'Min (E.Units, Max_Units);
                  for U in 1 .. Count loop
                     Units (U) := Item.Units (E.Value + U - 1);
                  end loop;
                  --  bfrange: the last unit grows with the code.
                  if Offset > 0 and then Count > 0 then
                     declare
                        Last : constant Natural := Natural (Units (Count)) + Offset;
                     begin
                        if Last > 16#FFFF# then
                           Count := 0;
                        else
                           Units (Count) := Interfaces.Unsigned_16 (Last);
                        end if;
                     end;
                  end if;
               end if;
               return;
            end;
         end if;
      end loop;
   end Lookup_Unicode;

   procedure Next_Code
     (Item     : CMap;
      Bytes    : Byte_Array;
      Position : in out Natural;
      Code     : out Interfaces.Unsigned_32;
      Length   : out Code_Length;
      Matched  : out Boolean)
   is
      function In_Space (S : Code_Space) return Boolean is
      begin
         if Position + S.Length - 1 > Bytes'Last then
            return False;
         end if;
         for K in 1 .. S.Length loop
            if Bytes (Position + K - 1) < S.Low (K) or else Bytes (Position + K - 1) > S.High (K) then
               return False;
            end if;
         end loop;
         return True;
      end In_Space;

      Fallback : Code_Length := 0;
   begin
      Matched := False;
      Length := 1;
      for L in 1 .. Max_Code_Bytes loop
         for S of Item.Spaces loop
            if S.Length = L then
               if In_Space (S) then
                  Matched := True;
                  Length := L;
                  exit;
               elsif Fallback = 0 and then Bytes (Position) >= S.Low (1) and then Bytes (Position) <= S.High (1) then
                  Fallback := L;
               end if;
            end if;
         end loop;
         exit when Matched;
      end loop;
      if not Matched and then Fallback > 0 then
         Length := Fallback;
      end if;
      Length := Natural'Min (Length, Bytes'Last - Position + 1);
      Code := 0;
      for K in 0 .. Length - 1 loop
         Code := Code * 256 + Interfaces.Unsigned_32 (Bytes (Position + K));
      end loop;
      Position := Position + Length;
   end Next_Code;

   ---------------------------------------------------------------------------
   --  Building

   type Range_Array is array (Positive range <>) of Range_Entry;

   function "<" (L, R : Range_Entry) return Boolean is
     (L.Length < R.Length or else (L.Length = R.Length and then L.Low < R.Low));

   procedure Sort is new Ada.Containers.Generic_Array_Sort (Positive, Range_Entry, Range_Array);

   --  Sorts List; False when two entries overlap.
   function Sort_Checked (List : in out Range_Vectors.Vector) return Boolean is
      Items : Range_Array (1 .. Natural (List.Length));
   begin
      for I in Items'Range loop
         Items (I) := List (I);
      end loop;
      Sort (Items);
      List.Clear;
      for I in Items'Range loop
         if I > 1 and then Items (I).Length = Items (I - 1).Length and then Items (I).Low <= Items (I - 1).High then
            return False;
         end if;
         List.Append (Items (I));
      end loop;
      return True;
   end Sort_Checked;

   procedure Inherit (Item : in out CMap; Parent : CMap) is
      Unit_Base : constant Natural := Natural (Item.Units.Length);
      Dest_Base : constant Natural := Natural (Item.Destinations.Length);
   begin
      if Parent.Kind = Identity_Map then
         declare
            L : Level;
         begin
            L.CIDs.Append (Range_Entry'(Length => 2, Low => 0, High => 16#FFFF#, Value => 0, others => <>));
            Item.Levels.Append (L);
         end;
      end if;
      for P of Parent.Levels loop
         declare
            L : Level := P;
         begin
            for E of L.BF loop
               E.Value := E.Value + (if E.Listed then Dest_Base else Unit_Base);
            end loop;
            Item.Levels.Append (L);
         end;
      end loop;
      for U of Parent.Units loop
         Item.Units.Append (U);
      end loop;
      for D of Parent.Destinations loop
         Item.Destinations.Append (Destination'(First => D.First + Unit_Base, Count => D.Count));
      end loop;
      for S of Parent.Spaces loop
         Item.Spaces.Append (S);
      end loop;
      Item.WMode := Parent.WMode;
   end Inherit;

   ---------------------------------------------------------------------------
   --  Parsing

   procedure Parse
     (Op     : in out Budgets.Operation;
      Data   : Byte_Array;
      Item   : in out CMap;
      Result : out Status;
      Depth  : Natural := 0;
      Text_Map : Boolean := False)
   is
      Copy   : constant Byte_Array_Access := new Byte_Array'(Data);
      Source : aliased Sources.Source;
      Lex    : Lexer.Lexer;
      Token  : Lexer.Token;
      Entries : Natural := Entry_Count (Item);

      --  The last tokens before a keyword (operands), bounded.
      Max_Operands : constant := 8;
      type Operand is record
         Kind    : Lexer.Token_Kind := Lexer.End_Of_Input;
         Integer : Long_Long_Integer := 0;
         Name    : String (1 .. 64) := [others => ' '];
         Size    : Natural := 0;
      end record;
      Operands : array (1 .. Max_Operands) of Operand;
      Count    : Natural := 0;

      procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);

      procedure Fail (Reason : String) is
         pragma Unreferenced (Reason);
      begin
         Op.Fail (Diag.CMap_Invalid, Invalid_Document, Result);
      end Fail;

      procedure Push (T : Lexer.Token) is
         O : Operand;
      begin
         O.Kind := T.Kind;
         O.Integer := T.Integer;
         if T.Kind = Lexer.Name_Token then
            declare
               Text : constant Byte_Array := Lex.Text;
            begin
               O.Size := Natural'Min (Text'Length, O.Name'Length);
               for K in 1 .. O.Size loop
                  O.Name (K) := Character'Val (Text (Text'First + K - 1));
               end loop;
            end;
         end if;
         if Count = Max_Operands then
            Operands (1 .. Max_Operands - 1) := Operands (2 .. Max_Operands);
         else
            Count := Count + 1;
         end if;
         Operands (Count) := O;
      end Push;

      function Name_Of (O : Operand) return String is (O.Name (1 .. O.Size));

      --  Counts entries against CMap_Entries.
      procedure Count_Entry is
      begin
         Entries := Entries + 1;
         if Entries > Natural (Op.Profile.CMap_Entries) then
            Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         else
            Op.Charge (4, Result);
         end if;
      end Count_Entry;

      --  The next token, which must be a hex string of 1 .. 4 bytes.
      procedure Read_Code (Value : out Interfaces.Unsigned_32; Length : out Code_Length; Bytes : out Byte_Bounds) is
      begin
         Value := 0;
         Length := 0;
         Bytes := [others => 0];
         Lex.Next (Token, Result);
         if Result /= Success then
            return;
         end if;
         if Token.Kind /= Lexer.Hex_String_Token then
            Fail ("code expected");
            return;
         end if;
         declare
            Text : constant Byte_Array := Lex.Text;
         begin
            if Text'Length not in 1 .. Max_Code_Bytes then
               Fail ("code length");
               return;
            end if;
            Length := Text'Length;
            for K in Text'Range loop
               Bytes (K - Text'First + 1) := Text (K);
               Value := Value * 256 + Interfaces.Unsigned_32 (Text (K));
            end loop;
         end;
      end Read_Code;

      procedure Read_Integer (Value : out Natural) is
      begin
         Value := 0;
         Lex.Next (Token, Result);
         if Result /= Success then
            return;
         end if;
         if Token.Kind /= Lexer.Integer_Token or else Token.Integer not in 0 .. Long_Long_Integer (Natural'Last) then
            Fail ("integer expected");
            return;
         end if;
         Value := Natural (Token.Integer);
      end Read_Integer;

      --  Stores a bf destination (the hex string just read) in Item.Units.
      procedure Store_Destination (First : out Natural; Units : out Natural) is
         Text : constant Byte_Array := Lex.Text;
      begin
         First := Natural (Item.Units.Length) + 1;
         Units := 0;
         if Text'Length mod 2 /= 0 or else Text'Length > 2 * Max_Units then
            Fail ("destination");
            return;
         end if;
         for K in 0 .. Text'Length / 2 - 1 loop
            Item.Units.Append (Interfaces.Unsigned_16 (Text (Text'First + 2 * K)) * 256
                               + Interfaces.Unsigned_16 (Text (Text'First + 2 * K + 1)));
            Units := Units + 1;
         end loop;
      end Store_Destination;

      function Has_Space (Length : Code_Length) return Boolean is
        (for some S of Item.Spaces => S.Length = Length);

      --  A block of N entries of the given kind, up to its end keyword.
      procedure Block (Kind : String; N : Natural) is
         Own          : Level renames Item.Levels (1);
         Lo, Hi       : Interfaces.Unsigned_32;
         Lo_L, Hi_L   : Code_Length;
         Lo_B, Hi_B   : Byte_Bounds;

         --  Reads the entry's code, or its low and high codes, and checks the range.
         procedure Read_Range is
         begin
            Read_Code (Lo, Lo_L, Lo_B);
            if Result /= Success then
               return;
            end if;
            if Kind in "char" | "notdefchar" | "bfchar" then
               Hi := Lo;
               Hi_L := Lo_L;
               Hi_B := Lo_B;
            else
               Read_Code (Hi, Hi_L, Hi_B);
               if Result /= Success then
                  return;
               end if;
            end if;
            if Hi_L /= Lo_L or else Hi < Lo then
               Fail ("range");
            end if;
         end Read_Range;

         --  A codespacerange entry.
         procedure Space_Entry is
         begin
            for B in 1 .. Lo_L loop
               if Lo_B (B) > Hi_B (B) then
                  Fail ("code space");
                  return;
               end if;
            end loop;
            Item.Spaces.Append (Code_Space'(Length => Lo_L, Low => Lo_B, High => Hi_B));
         end Space_Entry;

         --  The rest of a bfrange entry with an array of destinations, one per code.
         procedure BF_Array is
            Codes : constant Natural := Natural (Hi - Lo) + 1;
            Table : constant Positive := Natural (Item.Destinations.Length) + 1;
         begin
            if Hi - Lo > 255 then
               Fail ("array range");
               return;
            end if;
            for C in 1 .. Codes loop
               Lex.Next (Token, Result);
               exit when Result /= Success;
               if Token.Kind /= Lexer.Hex_String_Token then
                  Fail ("array destination");
                  return;
               end if;
               declare
                  First, Units : Natural;
               begin
                  Store_Destination (First, Units);
                  exit when Result /= Success;
                  Item.Destinations.Append (Destination'(First => First, Count => Units));
               end;
            end loop;
            if Result /= Success then
               return;
            end if;
            Lex.Next (Token, Result);
            if Result /= Success then
               return;
            end if;
            if Token.Kind /= Lexer.Array_Close then
               Fail ("array end");
               return;
            end if;
            Own.BF.Append (Range_Entry'(Length => Lo_L, Low => Lo, High => Hi, Value => Table, Units => 0,
                            Listed => True));
         end BF_Array;

         --  The destination of a bfchar or bfrange entry.
         procedure BF_Entry is
         begin
            Lex.Next (Token, Result);
            if Result /= Success then
               return;
            end if;
            if Token.Kind = Lexer.Hex_String_Token then
               declare
                  First, Units : Natural;
               begin
                  Store_Destination (First, Units);
                  if Result /= Success then
                     return;
                  end if;
                  Own.BF.Append (Range_Entry'(Length => Lo_L, Low => Lo, High => Hi, Value => First, Units => Units,
                                  Listed => False));
               end;
            elsif Token.Kind = Lexer.Array_Open and then Kind = "bfrange" then
               BF_Array;
            else
               Fail ("bf destination");
            end if;
         end BF_Entry;

         --  The CID of a cid or notdef entry.
         procedure CID_Entry is
            Value : Natural;
         begin
            Read_Integer (Value);
            if Result /= Success then
               return;
            end if;
            if not Has_Space (Lo_L) then
               Fail ("code outside the code spaces");
               return;
            end if;
            if Kind in "char" | "range" then
               Own.CIDs.Append (Range_Entry'(Length => Lo_L, Low => Lo, High => Hi, Value => Value, others => <>));
            else
               Own.Notdefs.Append
                 (Range_Entry'(Length => Lo_L, Low => Lo, High => Hi, Value => Value, others => <>));
            end if;
         end CID_Entry;
      begin
         if N > Max_Block then
            Fail ("block too long");
            return;
         end if;
         for K in 1 .. N loop
            Read_Range;
            exit when Result /= Success;
            if Kind = "codespacerange" then
               Space_Entry;
            elsif Kind in "bfchar" | "bfrange" then
               BF_Entry;
            else
               CID_Entry;
            end if;
            exit when Result /= Success;
            Count_Entry;
            exit when Result /= Success;
         end loop;
         if Result /= Success then
            return;
         end if;
         Lex.Next (Token, Result);
         if Result /= Success then
            return;
         end if;
         if Token.Kind /= Lexer.Keyword_Token
           or else not Lex.Is_Keyword (Token, "end" & (if Kind in "char" | "range" then "cid" & Kind else Kind))
         then
            Fail ("count does not match the entries");
         end if;
      end Block;

      procedure Use_Map (Name : String) is
         Parent : CMap;
      begin
         if Depth + 1 > Natural (Op.Profile.CMap_Use_Depth) then
            Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         Load_Predefined (Op, Name, Parent, Result, Depth + 1);
         if Result /= Success then
            return;
         end if;
         Inherit (Item, Parent);
         Entries := Entry_Count (Item);
      end Use_Map;

      subtype Block_Index is Positive range 1 .. 7;

      --  The word after "begin" of each block.
      function Block_Name (B : Block_Index) return String is
        (case B is
            when 1 => "codespacerange", when 2 => "cidrange", when 3 => "cidchar", when 4 => "notdefrange",
            when 5 => "notdefchar", when 6 => "bfchar", when 7 => "bfrange");

      --  The kind Block takes.
      function Kind_Of (B : Block_Index) return String is
        (case B is when 2 => "range", when 3 => "char", when others => Block_Name (B));

      --  A begin...block keyword: its count operand, then the block.
      procedure Block_Keyword (B : Block_Index) is
      begin
         if Count = 0 or else Operands (Count).Kind /= Lexer.Integer_Token
           or else Operands (Count).Integer not in 0 .. Max_Block
         then
            Fail ("block count");
            return;
         end if;
         Block (Kind_Of (B), Natural (Operands (Count).Integer));
      end Block_Keyword;

      --  Whether the current keyword is "def" with the operands /WMode and a value.
      function Is_WMode_Def return Boolean is
        (Lex.Is_Keyword (Token, "def") and then Count >= 2
         and then Operands (Count - 1).Kind = Lexer.Name_Token
         and then Name_Of (Operands (Count - 1)) = "WMode");

      --  The other keywords: usecmap and the /WMode definition; the rest are ignored.
      procedure Other_Keyword is
      begin
         if Lex.Is_Keyword (Token, "usecmap") then
            if Count = 0 or else Operands (Count).Kind /= Lexer.Name_Token then
               Fail ("usecmap operand");
               return;
            end if;
            Use_Map (Name_Of (Operands (Count)));
         elsif Is_WMode_Def then
            if Operands (Count).Kind /= Lexer.Integer_Token or else Operands (Count).Integer not in 0 .. 1
            then
               Fail ("WMode");
               return;
            end if;
            Item.WMode := Natural (Operands (Count).Integer);
         end if;
      end Other_Keyword;

      --  Handles the keyword in Token; Result is not Success when parsing must stop.
      procedure Keyword is
         Handled : Boolean := False;
      begin
         for B in Block_Index loop
            if Lex.Is_Keyword (Token, "begin" & Block_Name (B)) then
               Handled := True;
               Block_Keyword (B);
               exit when Result /= Success;
            end if;
         end loop;
         if Result = Success and then not Handled then
            Other_Keyword;
         end if;
      end Keyword;
   begin
      Result := Success;
      Source.Borrow_Memory (Copy);
      Lex.Initialize (Source'Unchecked_Access, Op'Unchecked_Access, 0, Source.Length);
      Main : loop
         Lex.Next (Token, Result);
         exit Main when Result /= Success or else Token.Kind = Lexer.End_Of_Input;
         if Token.Kind = Lexer.Keyword_Token then
            Keyword;
            exit Main when Result /= Success;
            Count := 0;
         else
            Push (Token);
         end if;
      end loop Main;
      Source.Close;
      declare
         Doomed : Byte_Array_Access := Copy;
      begin
         Free (Doomed);
      end;
      if Result /= Success then
         return;
      end if;
      if Item.Kind = Table and then Item.Spaces.Is_Empty and then not Text_Map then
         Fail ("no code space");
         return;
      end if;
      if not Sort_Checked (Item.Levels (1).CIDs) or else not Sort_Checked (Item.Levels (1).Notdefs)
        or else not Sort_Checked (Item.Levels (1).BF)
      then
         Fail ("overlapping ranges");
      end if;
   end Parse;

   ---------------------------------------------------------------------------
   --  Predefined maps

   function Decode_Base64 (Text : String) return Byte_Array is
      function Value (C : Character) return Natural is
        (case C is
            when 'A' .. 'Z' => Character'Pos (C) - Character'Pos ('A'),
            when 'a' .. 'z' => Character'Pos (C) - Character'Pos ('a') + 26,
            when '0' .. '9' => Character'Pos (C) - Character'Pos ('0') + 52,
            when '+' => 62,
            when '/' => 63,
            when others => 0);
      Groups : constant Natural := Text'Length / 4;
      Pad    : constant Natural :=
        (if Text'Length >= 2 and then Text (Text'Last - 1) = '=' then 2
         elsif Text'Length >= 1 and then Text (Text'Last) = '=' then 1 else 0);
      Result : Byte_Array (1 .. 3 * Groups - Pad);
      N      : Natural := 0;
   begin
      for G in 0 .. Groups - 1 loop
         declare
            P : constant Positive := Text'First + 4 * G;
            V : constant Natural :=
              Value (Text (P)) * 262_144 + Value (Text (P + 1)) * 4_096 + Value (Text (P + 2)) * 64
              + Value (Text (P + 3));
         begin
            for K in 0 .. 2 loop
               if N < Result'Last then
                  N := N + 1;
                  Result (N) := Byte ((V / 256 ** (2 - K)) mod 256);
               end if;
            end loop;
         end;
      end loop;
      return Result;
   end Decode_Base64;

   Flate_Name : constant Byte_Array := [70, 108, 97, 116, 101, 68, 101, 99, 111, 100, 101];   --  "FlateDecode"

   --  Decodes and parses bundled map Index.
   procedure Load_Bundled
     (Op     : in out Budgets.Operation;
      Index  : Positive;
      Item   : in out CMap;
      Result : out Status;
      Depth  : Natural)
   is
   begin
      declare
         Packed  : constant Byte_Array := Decode_Base64 (PCD.Maps (Index).Data.all);
         Encoded : Byte_Buffers.Owned;
         Output  : Byte_Buffers.Owned;
         Builder : Byte_Buffers.Builder;
         Image   : Filters.Image_Stage;
      begin
         Builder.Start (Op'Unchecked_Access, Byte_Count (Packed'Length));
         Builder.Append (Packed, Result);
         if Result = Success then
            Builder.Finish (Encoded, Result);
         end if;
         if Result /= Success then
            return;
         end if;
         Filters.Decode_Bytes (Op, Encoded, Objects.Make_Name (Flate_Name), Objects.Null_Value, False, False,
                               Output, Image, Result);
         if Result /= Success then
            return;
         end if;
         if Output.Length /= PCD.Maps (Index).Length then
            Op.Fail (Diag.Internal_Consistency, Internal_Error, Result);   --  built-in data, not the document
            return;
         end if;
         Parse (Op, Output.Data.all, Item, Result, Depth);
      end;
   end Load_Bundled;

   procedure Load_Predefined
     (Op     : in out Budgets.Operation;
      Name   : String;
      Item   : out CMap;
      Result : out Status;
      Depth  : Natural := 0)
   is
      Index : constant Natural := Find_Predefined (Name);
   begin
      Item := (others => <>);
      if Name = "Identity-H" or else Name = "Identity-V" then
         Item := Identity (Name = "Identity-V");
         Result := Success;
         return;
      elsif Index = 0 then
         Op.Fail (Diag.CMap_Invalid, Unsupported_Feature, Result);
         return;
      end if;
      Load_Bundled (Op, Index, Item, Result, Depth);
      --  The Uni... -UCS2 and -UTF16 maps take UTF-16BE codes.
      Item.Unicode_Coded :=
        Result = Success and then Name'Length > 3 and then Name (Name'First .. Name'First + 2) = "Uni"
        and then (Ada.Strings.Fixed.Index (Name, "-UCS2-") /= 0 or else Ada.Strings.Fixed.Index (Name, "-UTF16-") /= 0);
   end Load_Predefined;

   procedure Load_Collection
     (Op       : in out Budgets.Operation;
      Ordering : String;
      Item     : out CMap;
      Result   : out Status)
   is
   begin
      Item := (others => <>);
      Load_Bundled (Op, Find_Map ("Adobe-" & Ordering & "-UCS2"), Item, Result, 0);
   end Load_Collection;

end Pdflib.Internal.CMaps;
