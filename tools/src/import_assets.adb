with Ada.Command_Line;
with Ada.Containers.Generic_Array_Sort;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Streams;
with Ada.Streams.Stream_IO;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with CryptoLib.Hashes;
with Zlib;

--  Generates pdflib's compiled data units from the pinned assets under
--  share/data (see share/ASSETS.md), deterministically:
--
--  * src/pdflib-internal-glyph_list_data.ads from the Adobe Glyph List;
--  * src/pdflib-internal-standard_font_data.ads from the 14 Adobe Core AFMs
--    (widths, font metrics, and the built-in encodings of the text fonts,
--    Symbol and ZapfDingbats);
--  * src/pdflib-internal-predefined_cmap_data.ads from the predefined CJK
--    CMaps (comment lines removed, deflated, Base64 text).
--
--  * src/pdflib-internal-unicode_data.ads from the Unicode Character
--    Database (case folding, canonical decomposition and composition,
--    combining classes, word characters, White_Space).
--
--  Run from the repository root: import_assets [--check]. With --check it
--  writes nothing and fails when a generated unit differs from what it
--  would generate (check_all's deterministic-generator lane). In both modes
--  every file under share/ must be listed in share/ASSETS.md with its
--  SHA-256, and every listed file must exist with that checksum.
procedure Import_Assets is
   use Ada.Strings.Unbounded;

   Check_Only : constant Boolean :=
     Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--check";
   Failed : Boolean := False;

   LF : constant Character := ASCII.LF;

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

   --  Writes Content to Path, or with --check compares it.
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

   --  The lines of Text, without their line ends.
   package Line_Vectors is new Ada.Containers.Vectors (Positive, Unbounded_String);

   function Lines (Text : String) return Line_Vectors.Vector is
      Result : Line_Vectors.Vector;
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

   --  Appends Text as an Ada string expression, wrapped below 120 columns.
   procedure Put_String (Out_Text : in out Unbounded_String; Text : String; Indent : String) is
      Width : constant := 100;
      First : Positive := Text'First;
   begin
      if Text'Length = 0 then
         Append (Out_Text, Indent & """""");
         return;
      end if;
      while First <= Text'Last loop
         declare
            Last : constant Natural := Natural'Min (Text'Last, First + Width - 1);
         begin
            Append (Out_Text, Indent & (if First = Text'First then "  " else "& ") & """"
                    & Text (First .. Last) & """");
            First := Last + 1;
            if First <= Text'Last then
               Append (Out_Text, LF);
            end if;
         end;
      end loop;
   end Put_String;

   Header : constant String :=
     "--  GENERATED by tools/import_assets from pinned assets (share/ASSETS.md). Do not edit." & LF;

   ---------------------------------------------------------------------------
   --  Adobe Glyph List

   type AGL_Entry is record
      Name   : Unbounded_String;
      Values : Unbounded_String;   --  space-separated hex
   end record;

   function "<" (L, R : AGL_Entry) return Boolean is (L.Name < R.Name);

   type AGL_Array is array (Positive range <>) of AGL_Entry;

   procedure Sort is new Ada.Containers.Generic_Array_Sort (Positive, AGL_Entry, AGL_Array);

   procedure Glyph_List is
      Path   : constant String := "share/data/agl/glyphlist.txt";
      Source : constant String := Read (Path);
      All_Lines : constant Line_Vectors.Vector := Lines (Source);
      Count  : Natural := 0;
   begin
      for L of All_Lines loop
         if Length (L) > 0 and then Element (L, 1) /= '#' then
            Count := Count + 1;
         end if;
      end loop;
      declare
         Items  : AGL_Array (1 .. Count);
         K      : Natural := 0;
         Names  : Unbounded_String;
         Values : Unbounded_String;
         Out_Text : Unbounded_String;
         Value_Count : Natural := 0;
         Name_Pos : Positive := 1;
      begin
         for L of All_Lines loop
            if Length (L) > 0 and then Element (L, 1) /= '#' then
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
         Append (Out_Text, Header & "--  Source: " & Path & ", SHA-256 " & Hex_Digest (Source) & LF
                 & "--  Adobe Glyph List 2.0, Copyright 2002, 2010, 2015 Adobe Systems Incorporated," & LF
                 & "--  Apache License 2.0 (share/data/agl/glyphlist.txt carries the notice)." & LF
                 & "--  Names sorted in ASCII order; each names one or more Unicode scalars." & LF & LF
                 & "private package Pdflib.Internal.Glyph_List_Data is" & LF & LF
                 & "   pragma Style_Checks (Off);" & LF & LF
                 & "   --  The glyph names, concatenated." & LF
                 & "   Names : constant String :=" & LF);
         for Item of Items loop
            Append (Names, Item.Name);
         end loop;
         Put_String (Out_Text, To_String (Names), "     ");
         Append (Out_Text, ";" & LF & LF
                 & "   --  One glyph name: Names (Name_First .. Name_Last) and" & LF
                 & "   --  Values (Value_First .. Value_First + Value_Count - 1)." & LF
                 & "   type Name_Entry is record" & LF
                 & "      Name_First, Name_Last : Positive;" & LF
                 & "      Value_First : Positive;" & LF
                 & "      Value_Count : Positive;" & LF
                 & "   end record;" & LF & LF
                 & "   type Value_Array is array (Positive range <>) of Natural;" & LF & LF);
         declare
            Entries : Unbounded_String;
            First_Entry : Boolean := True;
         begin
            for Item of Items loop
               declare
                  V     : constant String := To_String (Item.Values);
                  Start : Positive := V'First;
                  Here  : constant Positive := Value_Count + 1;
                  N     : Natural := 0;
               begin
                  for I in V'Range loop
                     if I = V'Last or else V (I + 1) = ' ' then
                        Append (Values, (if Length (Values) = 0 then "" else ", ") & "16#" & V (Start .. I) & "#");
                        N := N + 1;
                        Value_Count := Value_Count + 1;
                        if Value_Count mod 8 = 0 then
                           Append (Values, LF & "     ");
                        end if;
                        Start := I + 2;
                     end if;
                  end loop;
                  Append (Entries, (if First_Entry then "" else "," & LF & "      ") & "("
                          & Image (Name_Pos) & ", " & Image (Name_Pos + Length (Item.Name) - 1) & ", "
                          & Image (Here) & ", " & Image (N) & ")");
                  First_Entry := False;
                  Name_Pos := Name_Pos + Length (Item.Name);
               end;
            end loop;
            Append (Out_Text, "   Values : constant Value_Array (1 .." & Image (Value_Count) & ") :=" & LF
                    & "     [" & To_String (Values) & "];" & LF & LF
                    & "   type Entry_Array is array (Positive range <>) of Name_Entry;" & LF & LF
                    & "   Entries : constant Entry_Array (1 .." & Image (Count) & ") :=" & LF
                    & "     [" & To_String (Entries) & "];" & LF & LF
                    & "end Pdflib.Internal.Glyph_List_Data;" & LF);
         end;
         Emit ("src/pdflib-internal-glyph_list_data.ads", To_String (Out_Text));
      end;
   end Glyph_List;

   ---------------------------------------------------------------------------
   --  Core 14 AFMs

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
   function Header_Value (L : Line_Vectors.Vector; Key : String) return String is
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

   procedure Standard_Fonts is
      Out_Text  : Unbounded_String;
      Names     : Unbounded_String;
      Metrics   : Unbounded_String;
      Fonts     : Unbounded_String;
      Sums      : Unbounded_String;
      Name_Pos  : Positive := 1;
      Index     : Natural := 0;
   begin
      for F in Core_Fonts'Range loop
         declare
            Path   : constant String := "share/data/core14-afm/" & To_String (Core_Fonts (F)) & ".afm";
            Source : constant String := Read (Path);
            L      : constant Line_Vectors.Vector := Lines (Source);
            Count  : Natural := 0;
            In_Metrics : Boolean := False;
         begin
            Append (Sums, "--    " & To_String (Core_Fonts (F)) & ".afm " & Hex_Digest (Source) & LF);
            for Item of L loop
               declare
                  S : constant String := To_String (Item);
               begin
                  if S'Length >= 16 and then S (S'First .. S'First + 15) = "StartCharMetrics" then
                     In_Metrics := True;
                  elsif S'Length >= 14 and then S (S'First .. S'First + 13) = "EndCharMetrics" then
                     In_Metrics := False;
                  elsif In_Metrics and then S'Length > 2 and then S (S'First .. S'First + 1) = "C " then
                     Count := Count + 1;
                  end if;
               end;
            end loop;
            declare
               Items : Metric_Array (1 .. Count);
               K     : Natural := 0;
               First : constant Positive := Index + 1;
            begin
               In_Metrics := False;
               for Item of L loop
                  declare
                     S : constant String := To_String (Item);
                  begin
                     if S'Length >= 16 and then S (S'First .. S'First + 15) = "StartCharMetrics" then
                        In_Metrics := True;
                     elsif S'Length >= 14 and then S (S'First .. S'First + 13) = "EndCharMetrics" then
                        In_Metrics := False;
                     elsif In_Metrics and then S'Length > 2 and then S (S'First .. S'First + 1) = "C " then
                        K := K + 1;
                        Items (K) := (To_Unbounded_String (Field (S, "N")), Natural'Value (Field (S, "WX")),
                                      Integer'Value (Field (S, "C")));
                     end if;
                  end;
               end loop;
               Sort (Items);
               for Item of Items loop
                  Index := Index + 1;
                  Append (Names, Item.Name);
                  Append (Metrics, (if Index = 1 then "" else "," & LF & "      ") & "("
                          & Image (Name_Pos) & ", " & Image (Name_Pos + Length (Item.Name) - 1) & ", "
                          & Image (Item.Width) & ", " & Image (Item.Code) & ")");
                  Name_Pos := Name_Pos + Length (Item.Name);
               end loop;
               declare
                  BBox  : constant String := Header_Value (L, "FontBBox");
                  Fixed : constant Boolean := Header_Value (L, "IsFixedPitch") = "true";
                  Asc   : constant String := Header_Value (L, "Ascender");
                  Desc  : constant String := Header_Value (L, "Descender");
                  Cap   : constant String := Header_Value (L, "CapHeight");
                  Angle : constant String := Header_Value (L, "ItalicAngle");
                  Box   : String := BBox;
               begin
                  for C of Box loop
                     if C = ' ' then
                        C := ',';
                     end if;
                  end loop;
                  Append (Fonts, (if F = 1 then "" else "," & LF & "      ") & "(" & Image (First) & ", "
                          & Image (Index) & ", [" & Ada.Strings.Fixed.Trim (Box, Ada.Strings.Both) & "], "
                          & (if Asc = "" then "0" else Asc) & ", " & (if Desc = "" then "0" else Desc) & ", "
                          & (if Cap = "" then "0" else Cap) & ", "
                          & Angle & (if Ada.Strings.Fixed.Index (Angle, ".") = 0 then ".0" else "") & ", "
                          & (if Fixed then "True" else "False") & ")");
               end;
            end;
         end;
      end loop;
      Append (Out_Text, Header
              & "--  Source: share/data/core14-afm, Adobe's AFM files for the 14 PDF core fonts" & LF
              & "--  (Copyright 1985-1997 Adobe Systems Incorporated; distributed with readme.txt there)." & LF
              & "--  This unit is DERIVED from those AFM files: it keeps each glyph's name, width and" & LF
              & "--  code and each font's FontBBox, Ascender, Descender, CapHeight, ItalicAngle and" & LF
              & "--  IsFixedPitch, and nothing else. SHA-256 of the sources:" & LF & To_String (Sums) & LF
              & "private package Pdflib.Internal.Standard_Font_Data is" & LF & LF
              & "   pragma Style_Checks (Off);" & LF & LF
              & "   --  The glyph names of all fonts, concatenated." & LF
              & "   Names : constant String :=" & LF);
      Put_String (Out_Text, To_String (Names), "     ");
      Append (Out_Text, ";" & LF & LF
              & "   --  One glyph of a font: its name Names (Name_First .. Name_Last), its width in" & LF
              & "   --  thousandths of text space, and its code in the font's built-in encoding" & LF
              & "   --  (-1: none). Each font's glyphs are sorted by name." & LF
              & "   type Glyph_Metric is record" & LF
              & "      Name_First, Name_Last : Positive;" & LF
              & "      Width : Natural;" & LF
              & "      Code  : Integer;" & LF
              & "   end record;" & LF & LF
              & "   type Metric_Array is array (Positive range <>) of Glyph_Metric;" & LF & LF
              & "   Metrics : constant Metric_Array (1 .." & Image (Index) & ") :=" & LF
              & "     [" & To_String (Metrics) & "];" & LF & LF
              & "   type Box is array (1 .. 4) of Integer;" & LF & LF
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
              & "     [" & To_String (Fonts) & "];" & LF & LF
              & "end Pdflib.Internal.Standard_Font_Data;" & LF);
      Emit ("src/pdflib-internal-standard_font_data.ads", To_String (Out_Text));
   end Standard_Fonts;

   ---------------------------------------------------------------------------
   --  Predefined CMaps

   --  Under share/data: the 24 predefined CMaps, then the four collection-to-Unicode maps.
   Map_Names : constant array (1 .. 28) of Unbounded_String :=
     [To_Unbounded_String ("cmap-resources/Adobe-GB1-5/CMap/UniGB-UCS2-H"),
      To_Unbounded_String ("cmap-resources/Adobe-GB1-5/CMap/UniGB-UCS2-V"),
      To_Unbounded_String ("cmap-resources/Adobe-GB1-5/CMap/UniGB-UTF16-H"),
      To_Unbounded_String ("cmap-resources/Adobe-GB1-5/CMap/UniGB-UTF16-V"),
      To_Unbounded_String ("cmap-resources/Adobe-GB1-5/CMap/GB-EUC-H"),
      To_Unbounded_String ("cmap-resources/Adobe-GB1-5/CMap/GB-EUC-V"),
      To_Unbounded_String ("cmap-resources/Adobe-CNS1-7/CMap/UniCNS-UCS2-H"),
      To_Unbounded_String ("cmap-resources/Adobe-CNS1-7/CMap/UniCNS-UCS2-V"),
      To_Unbounded_String ("cmap-resources/Adobe-CNS1-7/CMap/UniCNS-UTF16-H"),
      To_Unbounded_String ("cmap-resources/Adobe-CNS1-7/CMap/UniCNS-UTF16-V"),
      To_Unbounded_String ("cmap-resources/Adobe-CNS1-7/CMap/B5pc-H"),
      To_Unbounded_String ("cmap-resources/Adobe-CNS1-7/CMap/B5pc-V"),
      To_Unbounded_String ("cmap-resources/Adobe-Japan1-7/CMap/UniJIS-UCS2-H"),
      To_Unbounded_String ("cmap-resources/Adobe-Japan1-7/CMap/UniJIS-UCS2-V"),
      To_Unbounded_String ("cmap-resources/Adobe-Japan1-7/CMap/UniJIS-UTF16-H"),
      To_Unbounded_String ("cmap-resources/Adobe-Japan1-7/CMap/UniJIS-UTF16-V"),
      To_Unbounded_String ("cmap-resources/Adobe-Japan1-7/CMap/90ms-RKSJ-H"),
      To_Unbounded_String ("cmap-resources/Adobe-Japan1-7/CMap/90ms-RKSJ-V"),
      To_Unbounded_String ("cmap-resources/Adobe-Korea1-2/CMap/UniKS-UCS2-H"),
      To_Unbounded_String ("cmap-resources/Adobe-Korea1-2/CMap/UniKS-UCS2-V"),
      To_Unbounded_String ("cmap-resources/Adobe-Korea1-2/CMap/UniKS-UTF16-H"),
      To_Unbounded_String ("cmap-resources/Adobe-Korea1-2/CMap/UniKS-UTF16-V"),
      To_Unbounded_String ("cmap-resources/Adobe-Korea1-2/CMap/KSC-EUC-H"),
      To_Unbounded_String ("cmap-resources/Adobe-Korea1-2/CMap/KSC-EUC-V"),
      To_Unbounded_String ("mapping-resources-pdf/pdf2unicode/Adobe-GB1-UCS2"),
      To_Unbounded_String ("mapping-resources-pdf/pdf2unicode/Adobe-CNS1-UCS2"),
      To_Unbounded_String ("mapping-resources-pdf/pdf2unicode/Adobe-Japan1-UCS2"),
      To_Unbounded_String ("mapping-resources-pdf/pdf2unicode/Adobe-Korea1-UCS2")];

   Alphabet : constant String := "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

   function Base64 (Data : Zlib.Byte_Array) return String is
      Result : Unbounded_String;
      I      : Natural := Data'First;
   begin
      while I <= Data'Last loop
         declare
            B0 : constant Natural := Natural (Data (I));
            B1 : constant Natural := (if I + 1 <= Data'Last then Natural (Data (I + 1)) else 0);
            B2 : constant Natural := (if I + 2 <= Data'Last then Natural (Data (I + 2)) else 0);
            N  : constant Natural := B0 * 65_536 + B1 * 256 + B2;
         begin
            Append (Result, Alphabet (N / 262_144 + 1));
            Append (Result, Alphabet (N / 4_096 mod 64 + 1));
            Append (Result, (if I + 1 <= Data'Last then Alphabet (N / 64 mod 64 + 1) else '='));
            Append (Result, (if I + 2 <= Data'Last then Alphabet (N mod 64 + 1) else '='));
         end;
         I := I + 3;
      end loop;
      return To_String (Result);
   end Base64;

   procedure Predefined_CMaps is
      Out_Text : Unbounded_String;
      Table    : Unbounded_String;
      Sums     : Unbounded_String;
   begin
      Append (Out_Text, Header
              & "--  Sources: share/data/cmap-resources (Adobe cmap-resources) and" & LF
              & "--  share/data/mapping-resources-pdf (Adobe mapping-resources-pdf, the collection-to-Unicode" & LF
              & "--  maps), Copyright 1990-2019 Adobe, BSD 3-Clause (LICENSE.md, LICENSE.txt). Each map is the" & LF
              & "--  file with" & LF
              & "--  its comment lines (those starting with %) removed, zlib-deflated and Base64-encoded;" & LF
              & "--  pdflib parses it at run time with its restricted CMap parser. SHA-256 of the sources:"
              & LF & "@SUMS@" & LF
              & "private package Pdflib.Internal.Predefined_CMap_Data is" & LF & LF
              & "   pragma Style_Checks (Off);" & LF & LF);
      for M in Map_Names'Range loop
         declare
            Spec   : constant String := To_String (Map_Names (M));
            Path   : constant String := "share/data/" & Spec;
            Source : constant String := Read (Path);
            Text   : Unbounded_String;
         begin
            Append (Sums, "--    " & Spec (Ada.Strings.Fixed.Index (Spec, "/", Ada.Strings.Backward) + 1 .. Spec'Last)
                    & " " & Hex_Digest (Source) & LF);
            for L of Lines (Source) loop
               if Length (L) > 0 and then Element (L, 1) /= '%' then
                  Append (Text, L);
                  Append (Text, LF);
               end if;
            end loop;
            declare
               Plain  : constant String := To_String (Text);
               Bytes  : Zlib.Byte_Array (0 .. Plain'Length - 1);
               Status : Zlib.Status_Code;
            begin
               for I in Plain'Range loop
                  Bytes (I - Plain'First) := Character'Pos (Plain (I));
               end loop;
               declare
                  use type Zlib.Status_Code;
                  Packed : constant Zlib.Byte_Array := Zlib.Deflate (Bytes, Zlib.Compression_Level'(9), Status);
               begin
                  if Status /= Zlib.Ok then
                     raise Program_Error with "deflate failed for " & Spec;
                  end if;
                  Append (Out_Text, "   Map_" & Image (M) & " : aliased constant String :=" & LF);
                  Put_String (Out_Text, Base64 (Packed), "     ");
                  Append (Out_Text, ";" & LF & LF);
                  Append (Table, (if M = 1 then "" else "," & LF & "      ") & "(Name_" & Image (M) & "'Access, "
                          & Image (Plain'Length) & ", Map_" & Image (M) & "'Access)");
               end;
            end;
         end;
      end loop;
      for M in Map_Names'Range loop
         declare
            Spec  : constant String := To_String (Map_Names (M));
            Slash : constant Natural := Ada.Strings.Fixed.Index (Spec, "/", Ada.Strings.Backward);
         begin
            Append (Out_Text, "   Name_" & Image (M) & " : aliased constant String := """
                    & Spec (Slash + 1 .. Spec'Last) & """;" & LF);
         end;
      end loop;
      Append (Out_Text, LF
              & "   --  A predefined CMap: its name, the length of its text, and the text deflated" & LF
              & "   --  and Base64-encoded." & LF
              & "   type Map_Entry is record" & LF
              & "      Name   : not null access constant String;" & LF
              & "      Length : Natural;" & LF
              & "      Data   : not null access constant String;" & LF
              & "   end record;" & LF & LF
              & "   type Map_Array is array (Positive range <>) of Map_Entry;" & LF & LF
              & "   Maps : constant Map_Array (1 .." & Image (Map_Names'Length) & ") :=" & LF
              & "     [" & To_String (Table) & "];" & LF & LF
              & "end Pdflib.Internal.Predefined_CMap_Data;" & LF);
      declare
         S   : constant String := To_String (Out_Text);
         Pos : constant Natural := Ada.Strings.Fixed.Index (S, "@SUMS@" & LF);
      begin
         Emit ("src/pdflib-internal-predefined_cmap_data.ads",
               S (S'First .. Pos - 1) & To_String (Sums) & S (Pos + 7 .. S'Last));
      end;
   end Predefined_CMaps;

   --  src/pdflib-internal-unicode_data.ads from the Unicode Character
   --  Database files under share/data/unicode.
   procedure Unicode_Tables is
      Dir : constant String := "share/data/unicode/";
      Max_Code : constant := 16#10FFFF#;

      package Nat_Vectors is new Ada.Containers.Vectors (Positive, Natural);

      --  Per code point, on the heap (the tables are large).
      type Category_Table is array (0 .. Max_Code) of String (1 .. 2);
      type Natural_Table is array (0 .. Max_Code) of Natural;
      type Vector_Table is array (0 .. Max_Code) of Nat_Vectors.Vector;
      type Boolean_Table is array (0 .. Max_Code) of Boolean;
      type Category_Access is access Category_Table;
      type Natural_Access is access Natural_Table;
      type Vector_Access is access Vector_Table;
      type Boolean_Access is access Boolean_Table;
      Category : constant Category_Access := new Category_Table'[others => "Cn"];
      Classes  : constant Natural_Access := new Natural_Table'[others => 0];
      Decomp   : constant Vector_Access := new Vector_Table;   --  canonical, one level
      Excluded : constant Boolean_Access := new Boolean_Table'[others => False];
      Folds    : constant Vector_Access := new Vector_Table;
      White    : constant Boolean_Access := new Boolean_Table'[others => False];

      function Hex (Text : String) return Natural is
         Value : Natural := 0;
      begin
         for C of Text loop
            Value := Value * 16 + (case C is
                                      when '0' .. '9' => Character'Pos (C) - Character'Pos ('0'),
                                      when 'A' .. 'F' => Character'Pos (C) - Character'Pos ('A') + 10,
                                      when 'a' .. 'f' => Character'Pos (C) - Character'Pos ('a') + 10,
                                      when others => raise Constraint_Error with "hex: " & Text);
         end loop;
         return Value;
      end Hex;

      --  The ';'-separated fields of Line, trimmed.
      package Field_Vectors is new Ada.Containers.Vectors (Positive, Unbounded_String);
      function Fields (Line : String) return Field_Vectors.Vector is
         Result : Field_Vectors.Vector;
         Start  : Positive := Line'First;
         Stop   : Natural := Line'Last;
      begin
         for K in Line'Range loop
            if Line (K) = '#' then
               Stop := K - 1;
               exit;
            end if;
         end loop;
         for K in Line'First .. Stop + 1 loop
            if K > Stop or else Line (K) = ';' then
               Result.Append (To_Unbounded_String (Ada.Strings.Fixed.Trim (Line (Start .. K - 1), Ada.Strings.Both)));
               Start := K + 1;
            end if;
         end loop;
         return Result;
      end Fields;

      --  Space-separated hex code points.
      function Codes (Text : String) return Nat_Vectors.Vector is
         Result : Nat_Vectors.Vector;
         Start  : Natural := 0;
      begin
         for K in Text'First .. Text'Last + 1 loop
            if K > Text'Last or else Text (K) = ' ' then
               if Start /= 0 then
                  Result.Append (Hex (Text (Start .. K - 1)));
                  Start := 0;
               end if;
            elsif Start = 0 then
               Start := K;
            end if;
         end loop;
         return Result;
      end Codes;

      --  "First..Last" or "Code".
      procedure Code_Range (Text : String; First, Last : out Natural) is
         Dots : constant Natural := Ada.Strings.Fixed.Index (Text, "..");
      begin
         if Dots = 0 then
            First := Hex (Text);
            Last := First;
         else
            First := Hex (Text (Text'First .. Dots - 1));
            Last := Hex (Text (Dots + 2 .. Text'Last));
         end if;
      end Code_Range;

      Out_Text : Unbounded_String;
      Line_Len : Natural := 0;

      procedure Put_Number (Value : Natural; First : Boolean) is
         Hexed : Unbounded_String;
         V     : Natural := Value;
         Digits_Text : constant String := "0123456789ABCDEF";
      begin
         if V = 0 then
            Hexed := To_Unbounded_String ("0");
         end if;
         while V > 0 loop
            Hexed := Digits_Text (V mod 16 + 1) & Hexed;
            V := V / 16;
         end loop;
         declare
            Token : constant String := "16#" & To_String (Hexed) & "#";
         begin
            if not First then
               Append (Out_Text, ",");
               Line_Len := Line_Len + 1;
            end if;
            if Line_Len + Token'Length + 1 > 110 then
               Append (Out_Text, LF & "      ");
               Line_Len := 6;
            elsif not First then
               Append (Out_Text, " ");
               Line_Len := Line_Len + 1;
            end if;
            Append (Out_Text, Token);
            Line_Len := Line_Len + Token'Length;
         end;
      end Put_Number;

      procedure Put_Array (Name, Comment : String; Values : Nat_Vectors.Vector) is
      begin
         Append (Out_Text, LF & "   --  " & Comment & LF & "   " & Name & " : constant Natural_Array :=" & LF
                 & "     [");
         Line_Len := 6;
         if Values.Is_Empty then
            Append (Out_Text, "1 .. 0 => 0");
         else
            for K in Values.First_Index .. Values.Last_Index loop
               Put_Number (Values (K), K = Values.First_Index);
            end loop;
         end if;
         Append (Out_Text, "];" & LF);
      end Put_Array;

      Unicode_Data_Text : constant String := Read (Dir & "UnicodeData.txt");
      Exclusions_Text   : constant String := Read (Dir & "CompositionExclusions.txt");
      Folding_Text      : constant String := Read (Dir & "CaseFolding.txt");
      Props_Text        : constant String := Read (Dir & "PropList.txt");
      Range_Start       : Natural := 0;
   begin
      for Line of Lines (Unicode_Data_Text) loop
         declare
            F : constant Field_Vectors.Vector := Fields (To_String (Line));
         begin
            if Natural (F.Length) >= 6 then
               declare
                  Code : constant Natural := Hex (To_String (F (1)));
                  Name : constant String := To_String (F (2));
                  GC   : constant String := To_String (F (3));
                  CCC  : constant Natural := Natural'Value (To_String (F (4)));
                  Dec  : constant String := To_String (F (6));
               begin
                  if Name'Length > 7 and then Name (Name'Last - 6 .. Name'Last) = ", Last>" then
                     for C in Range_Start .. Code loop
                        Category (C) := GC;
                        Classes (C) := CCC;
                     end loop;
                  else
                     Category (Code) := GC;
                     Classes (Code) := CCC;
                     if Name'Length > 8 and then Name (Name'Last - 7 .. Name'Last) = ", First>" then
                        Range_Start := Code;
                     end if;
                     if Dec'Length > 0 and then Dec (Dec'First) /= '<' then
                        Decomp (Code) := Codes (Dec);
                     end if;
                  end if;
               end;
            end if;
         end;
      end loop;
      for Line of Lines (Exclusions_Text) loop
         declare
            F : constant Field_Vectors.Vector := Fields (To_String (Line));
            First, Last : Natural;
         begin
            if not F.Is_Empty and then Length (F (1)) > 0 then
               Code_Range (To_String (F (1)), First, Last);
               for C in First .. Last loop
                  Excluded (C) := True;
               end loop;
            end if;
         end;
      end loop;
      --  Full_Composition_Exclusion: listed exclusions, singletons and
      --  non-starter decompositions.
      for C in Decomp'Range loop
         if not Decomp (C).Is_Empty
           and then (Natural (Decomp (C).Length) = 1 or else Classes (C) /= 0
                     or else Classes (Decomp (C).First_Element) /= 0)
         then
            Excluded (C) := True;
         end if;
      end loop;
      for Line of Lines (Folding_Text) loop
         declare
            F : constant Field_Vectors.Vector := Fields (To_String (Line));
         begin
            if Natural (F.Length) >= 3 and then To_String (F (2)) in "C" | "F" then
               Folds (Hex (To_String (F (1)))) := Codes (To_String (F (3)));
            end if;
         end;
      end loop;
      for Line of Lines (Props_Text) loop
         declare
            F : constant Field_Vectors.Vector := Fields (To_String (Line));
            First, Last : Natural;
         begin
            if Natural (F.Length) >= 2 and then To_String (F (2)) = "White_Space" then
               Code_Range (To_String (F (1)), First, Last);
               for C in First .. Last loop
                  White (C) := True;
               end loop;
            end if;
         end;
      end loop;

      Append (Out_Text,
              "--  GENERATED by tools/import_assets from pinned assets (share/ASSETS.md). Do not edit." & LF
              & "--  Source: Unicode Character Database 17.0.0, share/data/unicode:" & LF
              & "--  UnicodeData.txt " & Hex_Digest (Unicode_Data_Text) & LF
              & "--  CompositionExclusions.txt " & Hex_Digest (Exclusions_Text) & LF
              & "--  CaseFolding.txt " & Hex_Digest (Folding_Text) & LF
              & "--  PropList.txt " & Hex_Digest (Props_Text) & LF
              & "--  Copyright Unicode, Inc., Unicode License v3 (share/data/unicode/LICENSE.txt)." & LF
              & LF
              & "private package Pdflib.Internal.Unicode_Data is" & LF & LF
              & "   pragma Style_Checks (Off);" & LF & LF
              & "   Version : constant String := ""17.0.0"";" & LF & LF
              & "   type Natural_Array is array (Positive range <>) of Natural;" & LF);
      declare
         Codes_Out, Offsets, Targets : Nat_Vectors.Vector;
      begin
         for C in Folds'Range loop
            if not Folds (C).Is_Empty then
               Codes_Out.Append (C);
               Offsets.Append (Natural (Targets.Length) + 1);
               Targets.Append_Vector (Folds (C));
            end if;
         end loop;
         Offsets.Append (Natural (Targets.Length) + 1);
         Put_Array ("Fold_Codes", "Full case folding (CaseFolding status C and F): code points, ascending.", Codes_Out);
         Put_Array ("Fold_Offsets", "Fold_Targets (Fold_Offsets (K) .. Fold_Offsets (K + 1) - 1) is the folding.",
                    Offsets);
         Put_Array ("Fold_Targets", "The foldings, concatenated.", Targets);
      end;
      declare
         Codes_Out, Offsets, Targets : Nat_Vectors.Vector;
      begin
         for C in Decomp'Range loop
            if not Decomp (C).Is_Empty then
               Codes_Out.Append (C);
               Offsets.Append (Natural (Targets.Length) + 1);
               Targets.Append_Vector (Decomp (C));
            end if;
         end loop;
         Offsets.Append (Natural (Targets.Length) + 1);
         Put_Array ("Decomposition_Codes", "Canonical decompositions (one level, Hangul syllables excluded).",
                    Codes_Out);
         Put_Array ("Decomposition_Offsets", "As Fold_Offsets, into Decomposition_Targets.", Offsets);
         Put_Array ("Decomposition_Targets", "The decompositions, concatenated.", Targets);
      end;
      declare
         Firsts, Lasts, Values : Nat_Vectors.Vector;
         C : Natural := 0;
      begin
         while C <= Max_Code loop
            if Classes (C) /= 0 then
               declare
                  Start : constant Natural := C;
               begin
                  while C < Max_Code and then Classes (C + 1) = Classes (Start) loop
                     C := C + 1;
                  end loop;
                  Firsts.Append (Start);
                  Lasts.Append (C);
                  Values.Append (Classes (Start));
               end;
            end if;
            C := C + 1;
         end loop;
         Put_Array ("Class_First", "Canonical combining classes other than 0: ranges, ascending.", Firsts);
         Put_Array ("Class_Last", "Last code point of each range.", Lasts);
         Put_Array ("Class_Value", "The class of each range.", Values);
      end;
      declare
         type Pair is record
            First, Second, Composite : Natural;
         end record;
         function "<" (L, R : Pair) return Boolean is
           (L.First < R.First or else (L.First = R.First and then L.Second < R.Second));
         package Pair_Vectors is new Ada.Containers.Vectors (Positive, Pair);
         package Pair_Sort is new Pair_Vectors.Generic_Sorting;
         Pairs : Pair_Vectors.Vector;
         Firsts, Seconds, Composites : Nat_Vectors.Vector;
      begin
         for C in Decomp'Range loop
            if Natural (Decomp (C).Length) = 2 and then not Excluded (C) then
               Pairs.Append (Pair'(Decomp (C) (1), Decomp (C) (2), C));
            end if;
         end loop;
         Pair_Sort.Sort (Pairs);
         for P of Pairs loop
            Firsts.Append (P.First);
            Seconds.Append (P.Second);
            Composites.Append (P.Composite);
         end loop;
         Put_Array ("Compose_First", "Primary composites (not Full_Composition_Exclusion): starters, ascending.",
                    Firsts);
         Put_Array ("Compose_Second", "The second code point (ascending for each starter).", Seconds);
         Put_Array ("Compose_Result", "The composite.", Composites);
      end;
      declare
         Word_First, Word_Last, White_First, White_Last : Nat_Vectors.Vector;
         function Is_Word (C : Natural) return Boolean is
           (Category (C) (1) in 'L' | 'M' | 'N' or else Category (C) = "Pc");
         procedure Ranges (Test : not null access function (C : Natural) return Boolean;
                           Firsts, Lasts : in out Nat_Vectors.Vector) is
            C : Natural := 0;
         begin
            while C <= Max_Code loop
               if Test (C) then
                  Firsts.Append (C);
                  while C < Max_Code and then Test (C + 1) loop
                     C := C + 1;
                  end loop;
                  Lasts.Append (C);
               end if;
               C := C + 1;
            end loop;
         end Ranges;
         function Is_White (C : Natural) return Boolean is (White (C));
      begin
         Ranges (Is_Word'Access, Word_First, Word_Last);
         Ranges (Is_White'Access, White_First, White_Last);
         Put_Array ("Word_First", "Word characters (General_Category L*, M*, N* and Pc): ranges, ascending.",
                    Word_First);
         Put_Array ("Word_Last", "Last code point of each range.", Word_Last);
         Put_Array ("White_First", "White_Space (PropList): ranges, ascending.", White_First);
         Put_Array ("White_Last", "Last code point of each range.", White_Last);
      end;
      Append (Out_Text, LF & "end Pdflib.Internal.Unicode_Data;" & LF);
      Emit ("src/pdflib-internal-unicode_data.ads", To_String (Out_Text));
   end Unicode_Tables;

   --  The checksum table of share/ASSETS.md against the files under share/.
   procedure Verify_Manifest is
      package Name_Vectors is new Ada.Containers.Vectors (Positive, Unbounded_String);
      Listed : Name_Vectors.Vector;

      procedure Walk (Directory, Relative : String) is
         use Ada.Directories;
         Search : Search_Type;
         Item   : Directory_Entry_Type;
      begin
         Start_Search (Search, Directory, "");
         while More_Entries (Search) loop
            Get_Next_Entry (Search, Item);
            declare
               Name : constant String := Simple_Name (Item);
               Path : constant String := (if Relative = "" then Name else Relative & "/" & Name);
            begin
               if Name /= "." and then Name /= ".." then
                  if Kind (Item) = Ada.Directories.Directory then
                     Walk (Full_Name (Item), Path);
                  elsif Path /= "ASSETS.md" and then not Listed.Contains (To_Unbounded_String (Path)) then
                     Ada.Text_IO.Put_Line ("not in share/ASSETS.md: " & Path);
                     Failed := True;
                  end if;
               end if;
            end;
         end loop;
         End_Search (Search);
      end Walk;
   begin
      for Line of Lines (Read ("share/ASSETS.md")) loop
         declare
            Text : constant String := To_String (Line);
            Open_1, Close_1, Open_2 : Natural;
         begin
            if Text'Length > 75 and then Text (Text'First .. Text'First + 2) = "| `" then
               Open_1 := Text'First + 2;
               Close_1 := Ada.Strings.Fixed.Index (Text, "`", Open_1 + 1);
               Open_2 := (if Close_1 = 0 then 0 else Ada.Strings.Fixed.Index (Text, "`", Close_1 + 1));
               if Open_2 /= 0 and then Open_2 + 65 <= Text'Last and then Text (Open_2 + 65) = '`' then
                  declare
                     Path   : constant String := Text (Open_1 + 1 .. Close_1 - 1);
                     Digest : constant String := Text (Open_2 + 1 .. Open_2 + 64);
                  begin
                     Listed.Append (To_Unbounded_String (Path));
                     if not Ada.Directories.Exists ("share/" & Path) then
                        Ada.Text_IO.Put_Line ("missing asset: " & Path);
                        Failed := True;
                     elsif Hex_Digest (Read ("share/" & Path)) /= Digest then
                        Ada.Text_IO.Put_Line ("checksum differs: " & Path);
                        Failed := True;
                     end if;
                  end;
               end if;
            end if;
         end;
      end loop;
      if Listed.Is_Empty then
         Ada.Text_IO.Put_Line ("share/ASSETS.md lists no checksums");
         Failed := True;
      end if;
      Walk ("share", "");
   end Verify_Manifest;

begin
   Verify_Manifest;
   Glyph_List;
   Standard_Fonts;
   Predefined_CMaps;
   Unicode_Tables;
   if Failed then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Import_Assets;
