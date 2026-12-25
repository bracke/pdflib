with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Containers.Indefinite_Vectors;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Strings.Hash;
with Ada.Text_IO;

--  src/pdflib-internal-dictionary_data.ads and its parts from the ICU word lists under share/data/icu.
--
--  Each list is read as ICU's gendict reads it (comments from '#', trailing spaces and the byte order
--  mark removed, empty lines skipped, a line holding one word) and every word is transformed as gendict
--  --bytes --transform offset-<base> does: U+200D becomes 16#FF#, U+200C 16#FE#, any other character its
--  distance from the base, which must be 0 .. 16#FD#. The words of each list become a minimal acyclic
--  automaton (the trie with equal subtrees shared), stored as arcs: one arc packs its byte (bits 0 .. 7),
--  whether a word ends with it (bit 8), whether it is the last arc of its state (bit 9) and the index of
--  the first arc of its target state, 0 when the target has no arcs (bits 10 ..). The arcs of one state
--  are contiguous and in ascending byte order. All four lists share one arc array; each arc is written
--  as five base-92 digits (characters '#' .. '~', most significant first) in string pieces of
--  Arcs_Per_Piece arcs, one piece per part, so that the data takes five bytes per arc and is not copied.
separate (Import_Assets.Word_Breaks)
procedure Dictionaries is
   Icu_Dir : constant String := "share/data/icu/";
   Arcs_Per_Piece : constant := 18_000;
   Arcs_Per_Line  : constant := 20;
   Base           : constant := 92;

   package Word_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, String);
   package Word_Sorting is new Word_Vectors.Generic_Sorting;
   package Nat_Vectors is new Ada.Containers.Vectors (Positive, Natural);

   --  A trie arc while building: its byte, whether a word ends with it, and its child node (0 for none).
   type Build_Arc is record
      Label : Natural;
      Final : Boolean;
      Child : Natural;
   end record;
   package Build_Arc_Vectors is new Ada.Containers.Vectors (Positive, Build_Arc);
   use type Build_Arc_Vectors.Vector;
   package Node_Vectors is new Ada.Containers.Vectors (Positive, Build_Arc_Vectors.Vector);

   package State_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (String, Positive, Ada.Strings.Hash, "=");

   Arcs : Nat_Vectors.Vector;   --  the packed arcs of all lists, without the base-92 encoding

   --  The code points of the UTF-8 text Text.
   function Decode (Text : String) return Nat_Vectors.Vector is
      Result : Nat_Vectors.Vector;
      K      : Positive := Text'First;
   begin
      while K <= Text'Last loop
         declare
            B      : constant Natural := Character'Pos (Text (K));
            Length : constant Positive := (if B < 16#80# then 1 elsif B < 16#E0# then 2 elsif B < 16#F0# then 3
                                           else 4);
            Code   : Natural := (if Length = 1 then B elsif Length = 2 then B mod 32 elsif Length = 3 then B mod 16
                                 else B mod 8);
         begin
            for J in K + 1 .. K + Length - 1 loop
               Code := Code * 64 + Character'Pos (Text (J)) mod 64;
            end loop;
            Result.Append (Code);
            K := K + Length;
         end;
      end loop;
      return Result;
   end Decode;

   --  ICU's u_isspace: White_Space separators other than no-break spaces, and the C0 separators.
   function Is_Space (C : Natural) return Boolean is
     (C in 16#09# .. 16#0D# | 16#1C# .. 16#20# | 16#1680# | 16#2000# .. 16#2006# | 16#2008# .. 16#200A#
         | 16#2028# | 16#2029# | 16#205F# | 16#3000#);

   --  The word of the decoded line Line transformed with Offset, or "" for an empty or comment line.
   function Word_Of (Line : Nat_Vectors.Vector; Offset : Natural; Name : String) return String is
      Stop : Natural := 0;
   begin
      for K in 1 .. Natural (Line.Length) loop
         exit when Line (K) = Character'Pos ('#');
         Stop := K;
      end loop;
      while Stop > 0 and then Is_Space (Line (Stop)) loop
         Stop := Stop - 1;
      end loop;
      return Result : String (1 .. Stop) do
         for K in 1 .. Stop loop
            if Is_Space (Line (K)) then
               raise Constraint_Error with Name & ": a line holds more than a word";
            elsif Line (K) = 16#200D# then
               Result (K) := Character'Val (16#FF#);
            elsif Line (K) = 16#200C# then
               Result (K) := Character'Val (16#FE#);
            elsif Line (K) not in Offset .. Offset + 16#FD# then
               raise Constraint_Error with Name & ": a character outside the transform";
            else
               Result (K) := Character'Val (Line (K) - Offset);
            end if;
         end loop;
      end return;
   end Word_Of;

   --  The transformed words of the list Text, sorted.
   function Words_Of (Text : String; Offset : Natural; Name : String) return Word_Vectors.Vector is
      Result : Word_Vectors.Vector;
      First  : Boolean := True;
   begin
      for Line of Lines (Text) loop
         declare
            Codes : Nat_Vectors.Vector := Decode (To_String (Line));
         begin
            if First and then not Codes.Is_Empty and then Codes.First_Element = 16#FEFF# then
               Codes.Delete_First;
            end if;
            First := False;
            declare
               Word : constant String := Word_Of (Codes, Offset, Name);
            begin
               if Word'Length > 0 then
                  Result.Append (Word);
               end if;
            end;
         end;
      end loop;
      Word_Sorting.Sort (Result);
      for K in 2 .. Natural (Result.Length) loop
         if Result (K) = Result (K - 1) then
            raise Constraint_Error with Name & ": a word is listed twice";
         end if;
      end loop;
      return Result;
   end Words_Of;

   --  Adds the sorted Words to a trie whose root is node 1 of Nodes.
   procedure Build (Words : Word_Vectors.Vector; Nodes : in out Node_Vectors.Vector) is
   begin
      Nodes.Append (Build_Arc_Vectors.Empty_Vector);
      for Word of Words loop
         declare
            Node : Positive := 1;
         begin
            for K in Word'Range loop
               declare
                  Label : constant Natural := Character'Pos (Word (K));
                  Final : constant Boolean := K = Word'Last;
               begin
                  --  Sorted words: a matching arc, if any, is the node's last one.
                  if Nodes (Node).Is_Empty or else Nodes (Node).Last_Element.Label /= Label then
                     Nodes (Node).Append (Build_Arc'(Label, Final, 0));
                  elsif Final then
                     Nodes (Node).Reference (Nodes (Node).Last_Index).Final := True;
                  end if;
                  if not Final then
                     if Nodes (Node).Last_Element.Child = 0 then
                        Nodes.Append (Build_Arc_Vectors.Empty_Vector);
                        Nodes (Node).Reference (Nodes (Node).Last_Index).Child := Natural (Nodes.Length);
                     end if;
                     Node := Nodes (Node).Last_Element.Child;
                  end if;
               end;
            end loop;
         end;
      end loop;
   end Build;

   --  Lays out the minimal automaton of Nodes and returns the index of the first arc of the root state.
   function Lay_Out (Nodes : Node_Vectors.Vector) return Positive is
      States : State_Maps.Map;   --  a state's arcs, as text, to the index of its first arc

      --  The index of the first arc of the state of node Node, 0 when it has no arcs; the state's arcs
      --  are appended to Arcs unless an equal state was.
      function Place (Node : Positive) return Natural is
         Targets   : Nat_Vectors.Vector;
         Signature : Unbounded_String;
      begin
         if Nodes (Node).Is_Empty then
            return 0;
         end if;
         for A of Nodes (Node) loop
            Targets.Append ((if A.Child = 0 then 0 else Place (A.Child)));
            Append (Signature, Image (A.Label) & (if A.Final then "F" else "N") & Image (Targets.Last_Element) & ",");
         end loop;
         if States.Contains (To_String (Signature)) then
            return States (To_String (Signature));
         end if;
         States.Insert (To_String (Signature), Natural (Arcs.Length) + 1);
         for K in 1 .. Natural (Nodes (Node).Length) loop
            Arcs.Append (Nodes (Node) (K).Label + (if Nodes (Node) (K).Final then 256 else 0)
                         + (if K = Natural (Nodes (Node).Length) then 512 else 0) + 1024 * Targets (K));
         end loop;
         return States (To_String (Signature));
      end Place;
   begin
      return Place (1);
   end Lay_Out;

   Decls  : Unbounded_String;
   Prolog : Unbounded_String;

   --  Builds and lays out the list Name (share/data/icu/Name.txt) with transform base Offset; declares
   --  Prefix_Root and Prefix_Offset.
   procedure Add_List (Name, Prefix : String; Offset : Natural) is
      Text  : constant String := Read (Icu_Dir & Name & ".txt");
      Words : constant Word_Vectors.Vector := Words_Of (Text, Offset, Name);
      Nodes : Node_Vectors.Vector;
      Before : constant Natural := Natural (Arcs.Length);
      Root  : Positive;
   begin
      Build (Words, Nodes);
      Root := Lay_Out (Nodes);
      Append (Prolog, "--    " & Name & ".txt " & Hex_Digest (Text) & ": " & Image (Natural (Words.Length))
              & " words, " & Image (Natural (Arcs.Length) - Before) & " arcs" & LF);
      Append (Decls, LF & "   --  " & Name & ": the first arc of the start state, and the transform base." & LF
              & "   " & Prefix & "_Root : constant := " & Image (Root) & ";" & LF
              & "   " & Prefix & "_Offset : constant := " & Hex_Token (Offset) & ";" & LF);
   end Add_List;

   --  The five base-92 digits of Arc.
   function Encode (Arc : Natural) return String is
      Result : String (1 .. 5);
      V      : Long_Long_Integer := Long_Long_Integer (Arc);
   begin
      for K in reverse Result'Range loop
         Result (K) := Character'Val (Character'Pos ('#') + Integer (V mod Base));
         V := V / Base;
      end loop;
      return Result;
   end Encode;

   Parts_Unit : constant String := "Pdflib.Internal.Dictionary_Parts";
   Data_Unit  : constant String := "Pdflib.Internal.Dictionary_Data";

   function Part_Path (K : Positive) return String is
     ("src/pdflib-internal-dictionary_parts-part_" & Image (K) & ".ads");

   --  Emits part K, holding arcs First .. Last.
   procedure Emit_Part (K : Positive; First, Last : Positive) is
      Body_Text : Unbounded_String;
      Line      : Unbounded_String;
   begin
      for A in First .. Last loop
         Append (Line, Encode (Arcs (A)));
         if (A - First + 1) mod Arcs_Per_Line = 0 or else A = Last then
            Append (Body_Text, (if A <= First + Arcs_Per_Line - 1 then "       """ else LF & "     & """)
                    & To_String (Line) & """");
            Line := Null_Unbounded_String;
         end if;
      end loop;
      Emit (Part_Path (K),
            Header & "--  Part" & Integer'Image (K) & " of " & Data_Unit & " (see that unit for the sources)." & LF
            & LF & "package " & Parts_Unit & ".Part_" & Image (K) & " is" & LF & LF & "   pragma Style_Checks (Off);"
            & LF & LF & "   Arcs_" & Image (K) & " : aliased constant String :=" & LF & To_String (Body_Text) & ";"
            & LF & LF & "end " & Parts_Unit & ".Part_" & Image (K) & ";" & LF);
   end Emit_Part;

   Withs  : Unbounded_String;
   Table  : Unbounded_String;
   Pieces : Natural := 0;
begin
   Add_List ("thaidict", "Thai", 16#0E00#);
   Add_List ("laodict", "Lao", 16#0E80#);
   Add_List ("khmerdict", "Khmer", 16#1780#);
   Add_List ("burmesedict", "Burmese", 16#1000#);
   if Natural (Arcs.Length) >= 2 ** 21 then
      raise Constraint_Error with "dictionaries: too many arcs";
   end if;
   while Pieces * Arcs_Per_Piece < Natural (Arcs.Length) loop
      Pieces := Pieces + 1;
      Emit_Part (Pieces, (Pieces - 1) * Arcs_Per_Piece + 1,
                 Natural'Min (Pieces * Arcs_Per_Piece, Natural (Arcs.Length)));
      Append (Withs, "with " & Parts_Unit & ".Part_" & Image (Pieces) & ";" & LF);
      Append (Table, (if Pieces = 1 then "     [" else "," & LF & "      ") & Parts_Unit & ".Part_" & Image (Pieces)
              & ".Arcs_" & Image (Pieces) & "'Access");
   end loop;
   declare
      K : Positive := Pieces + 1;
   begin
      while Ada.Directories.Exists (Part_Path (K)) loop
         if Check_Only then
            Ada.Text_IO.Put_Line ("stale: " & Part_Path (K));
            Failed := True;
         else
            Ada.Directories.Delete_File (Part_Path (K));
            Ada.Text_IO.Put_Line ("deleted " & Part_Path (K));
         end if;
         K := K + 1;
      end loop;
   end;
   Emit ("src/pdflib-internal-dictionary_parts.ads",
         Header & "--  The parent of the parts of " & Data_Unit & " (see that unit for the sources)." & LF & LF
         & "private package " & Parts_Unit & " is" & LF & LF & "   pragma Style_Checks (Off);" & LF & LF
         & "end " & Parts_Unit & ";" & LF);
   Emit ("src/pdflib-internal-dictionary_data.ads",
         Header
         & "--  Sources: the ICU release-79.1 word lists under share/data/icu (thaidict.txt, laodict.txt," & LF
         & "--  khmerdict.txt, burmesedict.txt), Copyright Unicode, Inc. and others, Unicode License v3" & LF
         & "--  and the notices in each list (share/data/icu/LICENSE). SHA-256 and sizes:" & LF
         & To_String (Prolog)
         & "--  Each list is the minimal automaton of its words after ICU's gendict byte transform (U+200D" & LF
         & "--  16#FF#, U+200C 16#FE#, otherwise the distance from the list's base). Arc K is the five" & LF
         & "--  characters Pieces ((K - 1) / Arcs_Per_Piece + 1) at ((K - 1) mod Arcs_Per_Piece) * 5 + 1:" & LF
         & "--  base-92 digits, '#' for 0, most significant first. Its value packs the byte (bits 0 .. 7)," & LF
         & "--  word end (bit 8), last arc of its state (bit 9) and the first arc of its target (from bit 10," & LF
         & "--  0 for none). The arcs of a state are contiguous, by ascending byte." & LF & LF
         & To_String (Withs) & LF & "--  The constants generated from the sources named above." & LF
         & "private package " & Data_Unit & " is" & LF & LF & "   pragma Style_Checks (Off);" & LF & LF
         & "   --  Characters per arc, arcs per piece, and the number of arcs." & LF
         & "   Arc_Width : constant := 5;" & LF
         & "   Arcs_Per_Piece : constant :=" & Integer'Image (Arcs_Per_Piece) & ";" & LF
         & "   Arc_Count : constant :=" & Integer'Image (Natural (Arcs.Length)) & ";" & LF
         & To_String (Decls) & LF
         & "   --  A piece of the arcs." & LF
         & "   type Piece_Access is not null access constant String;" & LF & LF
         & "   --  The pieces of the arcs, in order." & LF
         & "   type Piece_Table is array (Positive range <>) of Piece_Access;" & LF & LF
         & "   --  The arcs." & LF
         & "   Pieces : constant Piece_Table :=" & LF & To_String (Table) & "];" & LF & LF
         & "end " & Data_Unit & ";" & LF);
end Dictionaries;
