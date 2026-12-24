with Ada.Containers.Generic_Array_Sort;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Generated_Units; use Generated_Units;

separate (Import_Assets)
procedure Glyph_List is
   Path      : constant String := "share/data/agl/glyphlist.txt";
   Source    : constant String := Read (Path);
   All_Lines : constant Text_Vectors.Vector := Lines (Source);

   type AGL_Entry is record
      Name   : Unbounded_String;
      Values : Unbounded_String;   --  space-separated hex
   end record;

   function "<" (L, R : AGL_Entry) return Boolean is (L.Name < R.Name);

   type AGL_Array is array (Positive range <>) of AGL_Entry;

   procedure Sort is new Ada.Containers.Generic_Array_Sort (Positive, AGL_Entry, AGL_Array);

   --  True for a line that is not empty and not a comment.
   function Is_Data (L : Unbounded_String) return Boolean is (Length (L) > 0 and then Element (L, 1) /= '#');

   --  The number of data lines.
   function Count return Natural is
      Result : Natural := 0;
   begin
      for L of All_Lines loop
         if Is_Data (L) then
            Result := Result + 1;
         end if;
      end loop;
      return Result;
   end Count;

   --  The entries "name;hex hex ...", sorted by name.
   function Parse return AGL_Array is
      Items : AGL_Array (1 .. Count);
      K     : Natural := 0;
   begin
      for L of All_Lines loop
         if Is_Data (L) then
            declare
               S    : constant String := To_String (L);
               Semi : constant Natural := Ada.Strings.Fixed.Index (S, ";");
            begin
               K := K + 1;
               Items (K) := (To_Unbounded_String (S (S'First .. Semi - 1)),
                             To_Unbounded_String (S (Semi + 1 .. S'Last)));
            end;
         end if;
      end loop;
      Sort (Items);
      return Items;
   end Parse;

   Items    : constant AGL_Array := Parse;
   Names    : Unbounded_String;
   Values   : Text_Vectors.Vector;
   Entries  : Text_Vectors.Vector;
   Name_Pos : Positive := 1;

   --  Appends the space-separated hex values V as "16#...#" components to Values; N is their number.
   procedure Add_Values (V : String; N : out Natural) is
      Start : Positive := V'First;
   begin
      N := 0;
      for I in V'Range loop
         if I = V'Last or else V (I + 1) = ' ' then
            Values.Append (To_Unbounded_String ("16#" & V (Start .. I) & "#"));
            N := N + 1;
            Start := I + 2;
         end if;
      end loop;
   end Add_Values;

   W     : Writer;
   Decls : Unbounded_String;
begin
   for Item of Items loop
      declare
         Here : constant Positive := Natural (Values.Length) + 1;
         N    : Natural;
      begin
         Append (Names, Item.Name);
         Add_Values (To_String (Item.Values), N);
         Entries.Append (To_Unbounded_String
                           ("(" & Image (Name_Pos) & ", " & Image (Name_Pos + Length (Item.Name) - 1) & ", "
                            & Image (Here) & ", " & Image (N) & ")"));
         Name_Pos := Name_Pos + Length (Item.Name);
      end;
   end loop;
   Start (W, "Pdflib.Internal.Glyph_List_Data", "Pdflib.Internal.Glyph_List_Parts",
          "   --  One glyph name: Names (Name_First .. Name_Last) and" & LF
          & "   --  Values (Value_First .. Value_First + Value_Count - 1)." & LF
          & "   type Name_Entry is record" & LF
          & "      Name_First, Name_Last : Positive;" & LF
          & "      Value_First : Positive;" & LF
          & "      Value_Count : Positive;" & LF
          & "   end record;" & LF & LF
          & "   type Value_Array is array (Positive range <>) of Natural;" & LF & LF
          & "   type Entry_Array is array (Positive range <>) of Name_Entry;" & LF);
   Append (Decls, LF & "   --  The glyph names, concatenated." & LF);
   Add_String (W, Decls, "Names", To_String (Names));
   Append (Decls, LF & "   --  One glyph name: Names (Name_First .. Name_Last) and" & LF
           & "   --  Values (Value_First .. Value_First + Value_Count - 1)." & LF
           & "   subtype Name_Entry is Pdflib.Internal.Glyph_List_Parts.Name_Entry;" & LF & LF
           & "   subtype Value_Array is Pdflib.Internal.Glyph_List_Parts.Value_Array;" & LF & LF);
   Add_Array (W, Decls, "Values", "Value_Array", Values);
   Append (Decls, LF & "   subtype Entry_Array is Pdflib.Internal.Glyph_List_Parts.Entry_Array;" & LF & LF);
   Add_Array (W, Decls, "Entries", "Entry_Array", Entries);
   Finish (W,
           Header & "--  Source: " & Path & ", SHA-256 " & Hex_Digest (Source) & LF
           & "--  Adobe Glyph List 2.0, Copyright 2002, 2010, 2015 Adobe Systems Incorporated," & LF
           & "--  Apache License 2.0 (share/data/agl/glyphlist.txt carries the notice)." & LF
           & "--  Names sorted in ASCII order; each names one or more Unicode scalars." & LF & LF,
           To_String (Decls));
end Glyph_List;
