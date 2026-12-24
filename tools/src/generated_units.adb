with Ada.Characters.Handling;
with Ada.Command_Line;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Text_IO;
with CryptoLib.Hashes;

package body Generated_Units is

   --  The most lines of piece declarations in one part, leaving room for the part's own lines.
   Part_Budget : constant := Max_File_Lines - 50;

   --  Characters of a string literal line, and of a line of array components.
   String_Width : constant := 100;
   Array_Width  : constant := 104;

   type Item_Kind is (String_Item, Array_Item);

   function Check_Only return Boolean is
     (Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--check");

   function Read (Path : String) return String is
      use Ada.Streams.Stream_IO;
      File : File_Type;
      Size : constant Natural := Natural (Ada.Directories.Size (Path));
   begin
      return Data : String (1 .. Size) do
         Open (File, In_File, Path);
         String'Read (Stream (File), Data);
         Close (File);
      end return;
   end Read;

   --  Text as stream elements, one per character.
   function To_Bytes (Text : String) return Ada.Streams.Stream_Element_Array is
      Result : Ada.Streams.Stream_Element_Array (1 .. Ada.Streams.Stream_Element_Offset (Text'Length));
   begin
      for I in Text'Range loop
         Result (Ada.Streams.Stream_Element_Offset (I - Text'First + 1)) := Character'Pos (Text (I));
      end loop;
      return Result;
   end To_Bytes;

   function Hex_Digest (Text : String) return String is
      Hex    : constant String := "0123456789abcdef";
      Digest : constant CryptoLib.Hashes.SHA256_Digest := CryptoLib.Hashes.SHA256 (To_Bytes (Text));
      Result : String (1 .. 64);
   begin
      for I in Digest'Range loop
         Result (2 * I - 1) := Hex (Natural (Digest (I)) / 16 + 1);
         Result (2 * I) := Hex (Natural (Digest (I)) mod 16 + 1);
      end loop;
      return Result;
   end Hex_Digest;

   function Image (N : Integer) return String is
      S : constant String := Integer'Image (N);
   begin
      return (if N < 0 then S else S (S'First + 1 .. S'Last));
   end Image;

   function Lines (Text : String) return Text_Vectors.Vector is
      Result : Text_Vectors.Vector;
      Start  : Positive := Text'First;
   begin
      for I in Text'Range loop
         if Text (I) = LF then
            Result.Append (To_Unbounded_String (Text (Start .. (if I > Start and then Text (I - 1) = ASCII.CR
                                                                 then I - 2 else I - 1))));
            Start := I + 1;
         end if;
      end loop;
      if Start <= Text'Last then
         Result.Append (To_Unbounded_String (Text (Start .. Text'Last)));
      end if;
      return Result;
   end Lines;

   procedure Emit (Path : String; Content : String) is
      use Ada.Streams.Stream_IO;
      File : File_Type;
   begin
      if Check_Only then
         if not Ada.Directories.Exists (Path) or else Read (Path) /= Content then
            Ada.Text_IO.Put_Line ("differs: " & Path);
            Failed := True;
         end if;
         return;
      end if;
      Create (File, Out_File, Path);
      String'Write (Stream (File), Content);
      Close (File);
      Ada.Text_IO.Put_Line ("wrote " & Path);
   end Emit;

   --  The source file of the library unit spec Unit under src/.
   function Spec_Path (Unit : String) return String is
      Result : String := Ada.Characters.Handling.To_Lower (Unit);
   begin
      for C of Result loop
         if C = '.' then
            C := '-';
         end if;
      end loop;
      return "src/" & Result & ".ads";
   end Spec_Path;

   --  The name of part K of W.
   function Part_Unit (W : Writer; K : Positive) return String is
     (To_String (W.Parts_Unit) & ".Part_" & Image (K));

   procedure Start (W : in out Writer; Data_Unit, Parts_Unit, Parts_Declarations : String) is
   begin
      W.Data_Unit := To_Unbounded_String (Data_Unit);
      W.Parts_Unit := To_Unbounded_String (Parts_Unit);
      W.Parts_Declarations := To_Unbounded_String (Parts_Declarations);
      W.Parts.Clear;
      W.Use_Types.Clear;
      W.Current := Null_Unbounded_String;
      W.Current_Lines := 0;
   end Start;

   --  Finishes the part being filled.
   procedure Close_Part (W : in out Writer) is
   begin
      W.Parts.Append (W.Current);
      W.Current := Null_Unbounded_String;
      W.Current_Lines := 0;
   end Close_Part;

   --  Text as string literal lines of at most String_Width characters.
   function String_Lines (Text : String) return Text_Vectors.Vector is
      Result : Text_Vectors.Vector;
      First  : Positive := Text'First;
   begin
      while First <= Text'Last loop
         declare
            Last : constant Positive := Natural'Min (Text'Last, First + String_Width - 1);
         begin
            Result.Append (To_Unbounded_String ("""" & Text (First .. Last) & """"));
            First := Last + 1;
         end;
      end loop;
      return Result;
   end String_Lines;

   --  Elements joined by ", " into lines of at most Array_Width characters (an element longer than that
   --  has a line of its own).
   function Array_Lines (Elements : Text_Vectors.Vector) return Text_Vectors.Vector is
      Result : Text_Vectors.Vector;
      Line   : Unbounded_String;
   begin
      for Element of Elements loop
         if Length (Line) > 0 and then Length (Line) + 2 + Length (Element) > Array_Width then
            Result.Append (Line);
            Line := Null_Unbounded_String;
         end if;
         Append (Line, (if Length (Line) = 0 then "" else ", "));
         Append (Line, Element);
      end loop;
      if Length (Line) > 0 then
         Result.Append (Line);
      end if;
      return Result;
   end Array_Lines;

   --  The value of a piece: Content (First .. Last) as a string expression or an array aggregate.
   function Piece_Value (Kind : Item_Kind; Content : Text_Vectors.Vector; First, Last : Positive) return String is
      Result : Unbounded_String := To_Unbounded_String (if Kind = String_Item then "       " else "     [");
   begin
      for K in First .. Last loop
         if K > First then
            Append (Result, (if Kind = String_Item then LF & "     & " else "," & LF & "      "));
         end if;
         Append (Result, Content (K));
      end loop;
      return To_String (Result) & (if Kind = String_Item then "" else "]");
   end Piece_Value;

   --  The declaration in the data unit of the constant Name made of the pieces Pieces.
   function Data_Declaration
     (Kind : Item_Kind; Name, Type_Mark : String; Count : Natural; Is_Aliased : Boolean;
      Pieces : Text_Vectors.Vector) return String
   is
      Object : constant String :=
        "   " & Name & " : " & (if Is_Aliased then "aliased " else "") & "constant " & Type_Mark;
      Result : Unbounded_String;
   begin
      if Pieces.Is_Empty then
         return Object & " := " & (if Kind = String_Item then """""" else "[]") & ";" & LF;
      elsif Natural (Pieces.Length) = 1 then
         return "   " & Name & " : " & Type_Mark & " renames " & To_String (Pieces.First_Element) & ";" & LF;
      end if;
      Append (Result, Object & (if Is_Aliased then "" else " (1 .." & Integer'Image (Count) & ")") & " :=" & LF);
      for K in Pieces.First_Index .. Pieces.Last_Index loop
         Append (Result, (if K = Pieces.First_Index then "     " else "     & ") & Pieces (K)
                 & (if K = Pieces.Last_Index then ";" else "") & LF);
      end loop;
      return To_String (Result);
   end Data_Declaration;

   --  Places the constant Name, whose value lines are Content, in pieces in the parts and appends its
   --  declaration in the data unit to Into. Count is its length.
   procedure Add_Item
     (W : in out Writer; Into : in out Unbounded_String; Kind : Item_Kind; Name, Type_Mark : String;
      Count : Natural; Is_Aliased : Boolean; Content : Text_Vectors.Vector)
   is
      Pieces : Text_Vectors.Vector;
      Next   : Positive := 1;
   begin
      while Next <= Natural (Content.Length) loop
         if W.Current_Lines + 3 > Part_Budget then
            Close_Part (W);
         end if;
         declare
            Room  : constant Positive := Part_Budget - W.Current_Lines - 2;
            Last  : constant Positive := Natural'Min (Natural (Content.Length), Next + Room - 1);
            Piece : constant String := Name & "_" & Image (Natural (Pieces.Length) + 1);
         begin
            Append (W.Current, LF & "   " & Piece & " : " & (if Is_Aliased then "aliased " else "") & "constant "
                    & Type_Mark & " :=" & LF & Piece_Value (Kind, Content, Next, Last) & ";" & LF);
            W.Current_Lines := W.Current_Lines + 2 + (Last - Next + 1);
            Pieces.Append (To_Unbounded_String (Part_Unit (W, Natural (W.Parts.Length) + 1) & "." & Piece));
            Next := Last + 1;
         end;
      end loop;
      if Kind = Array_Item and then Natural (Pieces.Length) > 1 then
         declare
            Clause : constant Unbounded_String :=
              To_Unbounded_String ("   use type " & To_String (W.Parts_Unit) & "." & Type_Mark & ";" & LF);
         begin
            if not W.Use_Types.Contains (Clause) then
               W.Use_Types.Append (Clause);
            end if;
         end;
      end if;
      Append (Into, Data_Declaration (Kind, Name, Type_Mark, Count, Is_Aliased, Pieces));
   end Add_Item;

   procedure Add_String
     (W : in out Writer; Into : in out Unbounded_String; Name, Text : String; Is_Aliased : Boolean := False) is
   begin
      Add_Item (W, Into, String_Item, Name, "String", Text'Length, Is_Aliased, String_Lines (Text));
   end Add_String;

   procedure Add_Array
     (W : in out Writer; Into : in out Unbounded_String; Name, Array_Type : String;
      Elements : Text_Vectors.Vector) is
   begin
      Add_Item (W, Into, Array_Item, Name, Array_Type, Natural (Elements.Length), False, Array_Lines (Elements));
   end Add_Array;

   --  Reports (with --check) or deletes the part files after the last part of W.
   procedure Remove_Stale_Parts (W : Writer) is
      K : Positive := Natural (W.Parts.Length) + 1;
   begin
      while Ada.Directories.Exists (Spec_Path (Part_Unit (W, K))) loop
         if Check_Only then
            Ada.Text_IO.Put_Line ("stale: " & Spec_Path (Part_Unit (W, K)));
            Failed := True;
         else
            Ada.Directories.Delete_File (Spec_Path (Part_Unit (W, K)));
            Ada.Text_IO.Put_Line ("deleted " & Spec_Path (Part_Unit (W, K)));
         end if;
         K := K + 1;
      end loop;
   end Remove_Stale_Parts;

   procedure Finish (W : in out Writer; Prologue, Declarations : String) is
      Data   : constant String := To_String (W.Data_Unit);
      Parts  : constant String := To_String (W.Parts_Unit);
      Withs  : Unbounded_String;
      Uses   : Unbounded_String;
   begin
      for Clause of W.Use_Types loop
         Append (Uses, Clause);
      end loop;
      if W.Current_Lines > 0 then
         Close_Part (W);
      end if;
      Emit (Spec_Path (Parts),
            Header & "--  The types of the parts of " & Data & " (see that unit for the sources)." & LF & LF
            & "private package " & Parts & " is" & LF & LF & "   pragma Style_Checks (Off);" & LF
            & (if Length (W.Parts_Declarations) = 0 then "" else LF & To_String (W.Parts_Declarations))
            & LF & "end " & Parts & ";" & LF);
      for K in 1 .. Natural (W.Parts.Length) loop
         Emit (Spec_Path (Part_Unit (W, K)),
               Header & "--  Part" & Integer'Image (K) & " of " & Data & " (see that unit for the sources)." & LF
               & LF & "package " & Part_Unit (W, K) & " is" & LF & LF & "   pragma Style_Checks (Off);" & LF
               & To_String (W.Parts (K)) & LF & "end " & Part_Unit (W, K) & ";" & LF);
         Append (Withs, "with " & Part_Unit (W, K) & ";" & LF);
      end loop;
      Remove_Stale_Parts (W);
      Emit (Spec_Path (Data),
            Prologue & To_String (Withs) & LF & "--  The constants generated from the sources named above." & LF
            & "private package " & Data & " is" & LF & LF
            & "   pragma Style_Checks (Off);" & LF & (if Length (Uses) = 0 then "" else LF & To_String (Uses))
            & Declarations & LF & "end " & Data & ";" & LF);
   end Finish;

end Generated_Units;
