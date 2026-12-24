with Ada.Containers.Generic_Array_Sort;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Generated_Units; use Generated_Units;

separate (Import_Assets)
procedure Standard_Fonts is

   Core_Fonts : constant array (1 .. 14) of Unbounded_String :=
     [To_Unbounded_String ("Courier"), To_Unbounded_String ("Courier-Bold"),
      To_Unbounded_String ("Courier-Oblique"), To_Unbounded_String ("Courier-BoldOblique"),
      To_Unbounded_String ("Helvetica"), To_Unbounded_String ("Helvetica-Bold"),
      To_Unbounded_String ("Helvetica-Oblique"), To_Unbounded_String ("Helvetica-BoldOblique"),
      To_Unbounded_String ("Times-Roman"), To_Unbounded_String ("Times-Bold"),
      To_Unbounded_String ("Times-Italic"), To_Unbounded_String ("Times-BoldItalic"),
      To_Unbounded_String ("Symbol"), To_Unbounded_String ("ZapfDingbats")];

   type Metric is record
      Name  : Unbounded_String;
      Width : Natural := 0;
      Code  : Integer := -1;
   end record;

   function "<" (L, R : Metric) return Boolean is (L.Name < R.Name);

   type Metric_Array is array (Positive range <>) of Metric;

   procedure Sort is new Ada.Containers.Generic_Array_Sort (Positive, Metric, Metric_Array);

   --  True when S starts with Prefix.
   function Starts_With (S, Prefix : String) return Boolean is
     (S'Length >= Prefix'Length and then S (S'First .. S'First + Prefix'Length - 1) = Prefix);

   --  The value of field Key in an AFM line "C 32 ; WX 278 ; N space ; B ...".
   function Field (Line, Key : String) return String is
      Parts : Natural := Line'First;
   begin
      while Parts <= Line'Last loop
         declare
            Stop : constant Natural := Ada.Strings.Fixed.Index (Line (Parts .. Line'Last), ";");
            Last : constant Natural := (if Stop = 0 then Line'Last else Stop - 1);
            Part : constant String := Ada.Strings.Fixed.Trim (Line (Parts .. Last), Ada.Strings.Both);
         begin
            if Part'Length > Key'Length and then Part (Part'First .. Part'First + Key'Length - 1) = Key
              and then Part (Part'First + Key'Length) = ' '
            then
               return Ada.Strings.Fixed.Trim (Part (Part'First + Key'Length + 1 .. Part'Last), Ada.Strings.Both);
            end if;
            exit when Stop = 0;
            Parts := Stop + 1;
         end;
      end loop;
      return "";
   end Field;

   --  The value after "Key " on a header line, or "".
   function Header_Value (L : Text_Vectors.Vector; Key : String) return String is
   begin
      for Item of L loop
         declare
            S : constant String := To_String (Item);
         begin
            if S'Length > Key'Length and then S (S'First .. S'First + Key'Length - 1) = Key
              and then S (S'First + Key'Length) = ' '
            then
               return Ada.Strings.Fixed.Trim (S (S'First + Key'Length + 1 .. S'Last), Ada.Strings.Both);
            end if;
         end;
      end loop;
      return "";
   end Header_Value;

   --  Calls Process for each "C ..." line between StartCharMetrics and EndCharMetrics in L.
   procedure For_Each_Metric (L : Text_Vectors.Vector; Process : not null access procedure (S : String)) is
      In_Metrics : Boolean := False;
   begin
      for Item of L loop
         declare
            S : constant String := To_String (Item);
         begin
            if Starts_With (S, "StartCharMetrics") then
               In_Metrics := True;
            elsif Starts_With (S, "EndCharMetrics") then
               In_Metrics := False;
            elsif In_Metrics and then S'Length > 2 and then Starts_With (S, "C ") then
               Process (S);
            end if;
         end;
      end loop;
   end For_Each_Metric;

   --  The character metrics of an AFM file's lines L, sorted by glyph name.
   function Parse_Metrics (L : Text_Vectors.Vector) return Metric_Array is
      Count : Natural := 0;

      --  Counts one metric line.
      procedure Count_Line (S : String) is
         pragma Unreferenced (S);
      begin
         Count := Count + 1;
      end Count_Line;
   begin
      For_Each_Metric (L, Count_Line'Access);
      declare
         Items : Metric_Array (1 .. Count);
         K     : Natural := 0;

         --  Records one metric line.
         procedure Add_Line (S : String) is
         begin
            K := K + 1;
            Items (K) := (To_Unbounded_String (Field (S, "N")), Natural'Value (Field (S, "WX")),
                          Integer'Value (Field (S, "C")));
         end Add_Line;
      begin
         For_Each_Metric (L, Add_Line'Access);
         Sort (Items);
         return Items;
      end;
   end Parse_Metrics;

   --  Value, or "0" when it is empty.
   function Or_Zero (Value : String) return String is (if Value = "" then "0" else Value);

   --  The aggregate of the Font_Metric of an AFM file's lines L, whose glyphs are Metrics (First .. Last).
   function Font_Aggregate (L : Text_Vectors.Vector; First, Last : Positive) return String is
      Fixed : constant Boolean := Header_Value (L, "IsFixedPitch") = "true";
      Angle : constant String := Header_Value (L, "ItalicAngle");
      Box   : String := Header_Value (L, "FontBBox");
   begin
      for C of Box loop
         if C = ' ' then
            C := ',';
         end if;
      end loop;
      return "(" & Image (First) & ", " & Image (Last) & ", [" & Ada.Strings.Fixed.Trim (Box, Ada.Strings.Both)
        & "], " & Or_Zero (Header_Value (L, "Ascender")) & ", " & Or_Zero (Header_Value (L, "Descender")) & ", "
        & Or_Zero (Header_Value (L, "CapHeight")) & ", "
        & Angle & (if Ada.Strings.Fixed.Index (Angle, ".") = 0 then ".0" else "") & ", "
        & (if Fixed then "True" else "False") & ")";
   end Font_Aggregate;

   Names    : Unbounded_String;
   Metrics  : Text_Vectors.Vector;
   Fonts    : Unbounded_String;
   Sums     : Unbounded_String;
   Name_Pos : Positive := 1;

   --  Adds the glyphs and the header values of the AFM file of core font F.
   procedure Add_Font (F : Positive) is
      Path   : constant String := "share/data/core14-afm/" & To_String (Core_Fonts (F)) & ".afm";
      Source : constant String := Read (Path);
      L      : constant Text_Vectors.Vector := Lines (Source);
      First  : constant Positive := Natural (Metrics.Length) + 1;
   begin
      Append (Sums, "--    " & To_String (Core_Fonts (F)) & ".afm " & Hex_Digest (Source) & LF);
      for Item of Parse_Metrics (L) loop
         Append (Names, Item.Name);
         Metrics.Append (To_Unbounded_String
                           ("(" & Image (Name_Pos) & ", " & Image (Name_Pos + Length (Item.Name) - 1) & ", "
                            & Image (Item.Width) & ", " & Image (Item.Code) & ")"));
         Name_Pos := Name_Pos + Length (Item.Name);
      end loop;
      Append (Fonts, (if F = 1 then "" else "," & LF & "      ")
              & Font_Aggregate (L, First, Natural (Metrics.Length)));
   end Add_Font;

   W     : Writer;
   Decls : Unbounded_String;
begin
   for F in Core_Fonts'Range loop
      Add_Font (F);
   end loop;
   Start (W, "Pdflib.Internal.Standard_Font_Data", "Pdflib.Internal.Standard_Font_Parts",
          "   --  One glyph of a font: its name Names (Name_First .. Name_Last), its width in" & LF
          & "   --  thousandths of text space, and its code in the font's built-in encoding" & LF
          & "   --  (-1: none). Each font's glyphs are sorted by name." & LF
          & "   type Glyph_Metric is record" & LF
          & "      Name_First, Name_Last : Positive;" & LF
          & "      Width : Natural;" & LF
          & "      Code  : Integer;" & LF
          & "   end record;" & LF & LF
          & "   type Metric_Array is array (Positive range <>) of Glyph_Metric;" & LF);
   Append (Decls, LF & "   --  The glyph names of all fonts, concatenated." & LF);
   Add_String (W, Decls, "Names", To_String (Names));
   Append (Decls, LF & "   --  One glyph of a font: its name Names (Name_First .. Name_Last), its width in" & LF
           & "   --  thousandths of text space, and its code in the font's built-in encoding" & LF
           & "   --  (-1: none). Each font's glyphs are sorted by name." & LF
           & "   subtype Glyph_Metric is Pdflib.Internal.Standard_Font_Parts.Glyph_Metric;" & LF & LF
           & "   subtype Metric_Array is Pdflib.Internal.Standard_Font_Parts.Metric_Array;" & LF & LF);
   Add_Array (W, Decls, "Metrics", "Metric_Array", Metrics);
   Append (Decls, LF & "   type Box is array (1 .. 4) of Integer;" & LF & LF
           & "   --  A font: Metrics (First .. Last) and its header values." & LF
           & "   type Font_Metric is record" & LF
           & "      First, Last  : Positive;" & LF
           & "      Bounding_Box : Box;" & LF
           & "      Ascent, Descent, Cap_Height : Integer;" & LF
           & "      Italic_Angle : Long_Float;" & LF
           & "      Fixed_Pitch  : Boolean;" & LF
           & "   end record;" & LF & LF
           & "   type Font_Array is array (Positive range <>) of Font_Metric;" & LF & LF
           & "   --  In the order Courier, Courier-Bold, Courier-Oblique, Courier-BoldOblique," & LF
           & "   --  Helvetica (same four), Times-Roman, Times-Bold, Times-Italic, Times-BoldItalic," & LF
           & "   --  Symbol, ZapfDingbats." & LF
           & "   Fonts : constant Font_Array (1 .. 14) :=" & LF
           & "     [" & To_String (Fonts) & "];" & LF);
   Finish (W,
           Header
           & "--  Source: share/data/core14-afm, Adobe's AFM files for the 14 PDF core fonts" & LF
           & "--  (Copyright 1985-1997 Adobe Systems Incorporated; distributed with readme.txt there)." & LF
           & "--  This unit is DERIVED from those AFM files: it keeps each glyph's name, width and" & LF
           & "--  code and each font's FontBBox, Ascender, Descender, CapHeight, ItalicAngle and" & LF
           & "--  IsFixedPitch, and nothing else. SHA-256 of the sources:" & LF & To_String (Sums) & LF,
           To_String (Decls));
end Standard_Fonts;
