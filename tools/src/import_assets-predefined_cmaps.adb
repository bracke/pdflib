with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Generated_Units; use Generated_Units;
with Zlib;

separate (Import_Assets)
procedure Predefined_CMaps is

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

   --  Data in Base64, padded with '='.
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

   --  The simple name of the map Spec (its text after the last '/').
   function Simple_Name (Spec : String) return String is
     (Spec (Ada.Strings.Fixed.Index (Spec, "/", Ada.Strings.Backward) + 1 .. Spec'Last));

   --  Source without its empty lines and its comment lines (those starting with '%'), each line ended
   --  with LF.
   function Without_Comments (Source : String) return String is
      Text : Unbounded_String;
   begin
      for L of Lines (Source) loop
         if Length (L) > 0 and then Element (L, 1) /= '%' then
            Append (Text, L);
            Append (Text, LF);
         end if;
      end loop;
      return To_String (Text);
   end Without_Comments;

   --  Plain, zlib-deflated at level 9 and Base64-encoded; Spec names the map in an error.
   function Packed_Text (Plain, Spec : String) return String is
      use type Zlib.Status_Code;
      Bytes  : Zlib.Byte_Array (0 .. Plain'Length - 1);
      Status : Zlib.Status_Code;
   begin
      for I in Plain'Range loop
         Bytes (I - Plain'First) := Character'Pos (Plain (I));
      end loop;
      declare
         Packed : constant Zlib.Byte_Array := Zlib.Deflate (Bytes, Zlib.Compression_Level'(9), Status);
      begin
         if Status /= Zlib.Ok then
            raise Program_Error with "deflate failed for " & Spec;
         end if;
         return Base64 (Packed);
      end;
   end Packed_Text;

   W     : Writer;
   Decls : Unbounded_String;
   Table : Unbounded_String;
   Sums  : Unbounded_String;
begin
   Start (W, "Pdflib.Internal.Predefined_CMap_Data", "Pdflib.Internal.Predefined_CMap_Parts", "");
   for M in Map_Names'Range loop
      declare
         Spec   : constant String := To_String (Map_Names (M));
         Source : constant String := Read ("share/data/" & Spec);
         Plain  : constant String := Without_Comments (Source);
      begin
         Append (Sums, "--    " & Simple_Name (Spec) & " " & Hex_Digest (Source) & LF);
         Append (Decls, LF);
         Add_String (W, Decls, "Map_" & Image (M), Packed_Text (Plain, Spec), Is_Aliased => True);
         Append (Table, (if M = 1 then "" else "," & LF & "      ") & "(Name_" & Image (M) & "'Access, "
                 & Image (Plain'Length) & ", Map_" & Image (M) & "'Access)");
      end;
   end loop;
   Append (Decls, LF);
   for M in Map_Names'Range loop
      Append (Decls, "   Name_" & Image (M) & " : aliased constant String := """
              & Simple_Name (To_String (Map_Names (M))) & """;" & LF);
   end loop;
   Append (Decls, LF
           & "   --  A predefined CMap: its name, the length of its text, and the text deflated" & LF
           & "   --  and Base64-encoded." & LF
           & "   type Map_Entry is record" & LF
           & "      Name   : not null access constant String;" & LF
           & "      Length : Natural;" & LF
           & "      Data   : not null access constant String;" & LF
           & "   end record;" & LF & LF
           & "   type Map_Array is array (Positive range <>) of Map_Entry;" & LF & LF
           & "   Maps : constant Map_Array (1 .." & Integer'Image (Map_Names'Length) & ") :=" & LF
           & "     [" & To_String (Table) & "];" & LF);
   Finish (W,
           Header
           & "--  Sources: share/data/cmap-resources (Adobe cmap-resources) and" & LF
           & "--  share/data/mapping-resources-pdf (Adobe mapping-resources-pdf, the collection-to-Unicode" & LF
           & "--  maps), Copyright 1990-2019 Adobe, BSD 3-Clause (LICENSE.md, LICENSE.txt). Each map is the" & LF
           & "--  file with" & LF
           & "--  its comment lines (those starting with %) removed, zlib-deflated and Base64-encoded;" & LF
           & "--  pdflib parses it at run time with its restricted CMap parser. SHA-256 of the sources:" & LF
           & To_String (Sums),
           To_String (Decls));
end Predefined_CMaps;
