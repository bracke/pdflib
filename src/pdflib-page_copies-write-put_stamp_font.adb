separate (Pdflib.Page_Copies.Write)
procedure Put_Stamp_Font (Output : in out Writer.Output; Number : Objects.Object_Number) is
   LF : constant Character := ASCII.LF;
   Name : constant String := "/PdflibStampFont";
   Units : constant Long_Float := Long_Float (Textrender.Fonts.Units_Per_Em (Face));

   --  V font units per thousand of the em, rounded.
   function Scaled (V : Integer) return String is
     (Decimal_Image (Long_Long_Integer (Long_Float'Rounding (Long_Float (V) * 1000.0 / Units))));

   function Hex4 (V : Natural) return String is
      Digits_Of : constant String := "0123456789ABCDEF";
   begin
      return [for K in 1 .. 4 => Digits_Of (1 + V / 16 ** (4 - K) mod 16)];
   end Hex4;

   --  A string, as Put_Hex writes it: encrypted in a protected copy.
   procedure Put_String (Text : String) is
   begin
      Output.Put_Hex ([for C of Text => Byte (Character'Pos (C))]);
   end Put_String;

   --  The code point as UTF-16BE in hexadecimal.
   function UTF_16 (Code : Natural) return String is
     (if Code < 16#1_0000# then Hex4 (Code)
      else Hex4 (16#D800# + (Code - 16#1_0000#) / 1024) & Hex4 (16#DC00# + (Code - 16#1_0000#) mod 1024));

   function Map return String is
      Text : Ada.Strings.Unbounded.Unbounded_String;
      In_Block : Natural := 0;
      Left : Natural := Natural (Used.Length);
      use Ada.Strings.Unbounded;
   begin
      Append (Text, "/CIDInit /ProcSet findresource begin" & LF & "12 dict begin" & LF & "begincmap" & LF
              & "/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def" & LF
              & "/CMapName /Adobe-Identity-UCS def" & LF & "/CMapType 2 def" & LF
              & "1 begincodespacerange" & LF & "<0000> <FFFF>" & LF & "endcodespacerange" & LF);
      for C in Used.Iterate loop
         if In_Block = 0 then
            Append (Text, Decimal_Image (Natural'Min (100, Left)) & " beginbfchar" & LF);
         end if;
         Append (Text, "<" & Hex4 (Glyph_Maps.Key (C)) & "> <" & UTF_16 (Glyph_Maps.Element (C)) & ">" & LF);
         In_Block := In_Block + 1;
         Left := Left - 1;
         if In_Block = 100 or else Left = 0 then
            Append (Text, "endbfchar" & LF);
            In_Block := 0;
         end if;
      end loop;
      Append (Text, "endcmap" & LF & "CMapName currentdict /CMap defineresource pop" & LF & "end" & LF & "end" & LF);
      return To_String (Text);
   end Map;
begin
   Output.Put (Decimal_Image (Long_Long_Integer (Number)) & " 0 obj" & LF);
   if Number = Font_Number then
      Output.Put ("<</Type/Font/Subtype/Type0/BaseFont" & Name & "/Encoding/Identity-H/DescendantFonts["
                  & Reference (Head_Number + 1) & "]/ToUnicode " & Reference (Head_Number + 4) & ">>");
   elsif Number = Head_Number + 1 then
      Output.Put ("<</Type/Font/Subtype/CIDFontType2/BaseFont" & Name & "/CIDSystemInfo<</Registry");
      Put_String ("Adobe");
      Output.Put ("/Ordering");
      Put_String ("Identity");
      Output.Put ("/Supplement 0>>/FontDescriptor " & Reference (Head_Number + 2)
                  & "/CIDToGIDMap/Identity/DW 1000/W[");
      for C in Used.Iterate loop
         Output.Put (Decimal_Image (Glyph_Maps.Key (C)) & "["
                     & Scaled (Textrender.Fonts.Advance_Width (Face, Glyph_Maps.Key (C))) & "]");
      end loop;
      Output.Put ("]>>");
   elsif Number = Head_Number + 2 then
      Output.Put ("<</Type/FontDescriptor/FontName" & Name & "/Flags 32/FontBBox[-1000 "
                  & Scaled (Textrender.Fonts.Descent (Face)) & " 2000 " & Scaled (Textrender.Fonts.Ascent (Face))
                  & "]/ItalicAngle 0/Ascent " & Scaled (Textrender.Fonts.Ascent (Face)) & "/Descent "
                  & Scaled (Textrender.Fonts.Descent (Face)) & "/CapHeight "
                  & Scaled (Textrender.Fonts.Ascent (Face)) & "/StemV 80/FontFile2 " & Reference (Head_Number + 3)
                  & ">>");
   elsif Number = Head_Number + 3 then
      Output.Put ("<</Length1 " & Decimal_Image (Natural'(Face_Bytes.Element'Length)));
      Output.Put_Stream_Data (Face_Bytes.Element);
   else
      Output.Put ("<<");
      Output.Put_Stream_Data (Map);
   end if;
   Output.Put (LF & "endobj" & LF);
end Put_Stamp_Font;
