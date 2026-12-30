with Ada.Containers.Indefinite_Holders;
with Ada.Containers.Ordered_Maps;
with Ada.Streams;
with Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Pdflib.Internal.Sources;
with Textrender.Fonts;

package body Pdflib.Internal.Embedded_Fonts
  with SPARK_Mode => Off
is

   use type Textrender.Fonts.Load_Result;
   use type Textrender.Fonts.Outline_Format;

   LF : constant Character := ASCII.LF;
   Name : constant String := "/PdflibEmbeddedFont";

   package Byte_Holders is new Ada.Containers.Indefinite_Holders (Byte_Array);
   --  Glyph number to the character it was taken for.
   package Glyph_Maps is new Ada.Containers.Ordered_Maps (Natural, Natural);

   type State is record
      Font : Textrender.Fonts.Font;
      Bytes : Byte_Holders.Holder;
      Used : Glyph_Maps.Map;
   end record;

   procedure Free is new Ada.Unchecked_Deallocation (State, State_Access);

   overriding procedure Initialize (Item : in out Face) is
   begin
      Item.Data := new State;
   end Initialize;

   overriding procedure Finalize (Item : in out Face) is
   begin
      if Item.Data /= null then
         Textrender.Fonts.Reset (Item.Data.Font);
         Free (Item.Data);
      end if;
   end Finalize;

   function Is_Loaded (Item : Face) return Boolean is (not Item.Data.Bytes.Is_Empty);

   procedure Load (Item : in out Face; Path : String; Limit : Positive; Result : out Status) is
      type Stream_Access is access Ada.Streams.Stream_Element_Array;
      procedure Free is new Ada.Unchecked_Deallocation (Ada.Streams.Stream_Element_Array, Stream_Access);
      procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Internal.Byte_Array_Access);
      File : Internal.Sources.Source;
      Code : Status;
      Length : Byte_Count;
      Bytes : Internal.Byte_Array_Access;
      Elements : Stream_Access;
      Loaded : Textrender.Fonts.Load_Result := Textrender.Fonts.Load_Failed;
   begin
      Textrender.Fonts.Reset (Item.Data.Font);
      Item.Data.Bytes.Clear;
      Item.Data.Used.Clear;
      Result := Unsupported_Feature;
      File.Open_File (Path, Byte_Count (Limit), Code);
      if Code /= Success then
         return;
      end if;
      Length := File.Length;
      if Length = 0 then
         File.Close;
         return;
      end if;
      Bytes := new Byte_Array (1 .. Natural (Length));
      declare
         Offset : Byte_Count := 0;
      begin
         while Offset < Length loop
            declare
               Chunk : constant Byte_Count := Byte_Count'Min (Length - Offset, Internal.Sources.Max_Read);
            begin
               File.Read_At (Offset, Bytes (Natural (Offset) + 1 .. Natural (Offset + Chunk)), Code);
               exit when Code /= Success;
               Offset := Offset + Chunk;
            end;
         end loop;
      end;
      File.Close;
      if Code = Success then
         Elements := new Ada.Streams.Stream_Element_Array (1 .. Ada.Streams.Stream_Element_Offset (Length));
         for I in Bytes'Range loop
            Elements (Ada.Streams.Stream_Element_Offset (I)) := Ada.Streams.Stream_Element (Bytes (I));
         end loop;
         Loaded := Textrender.Fonts.Load_From_Memory (Item.Data.Font, Elements.all);
         Free (Elements);
      end if;
      if Code = Success and then Loaded = Textrender.Fonts.Loaded
        and then Textrender.Fonts.Outlines (Item.Data.Font) = Textrender.Fonts.TrueType_Outlines
      then
         Item.Data.Bytes := Byte_Holders.To_Holder (Bytes.all);
         Result := Success;
      else
         Textrender.Fonts.Reset (Item.Data.Font);
      end if;
      Free (Bytes);
   end Load;

   function Glyph (Item : Face; C : Wide_Wide_Character) return Natural is
      Index : Natural := 0;
   begin
      if Wide_Wide_Character'Pos (C) <= Textrender.Fonts.Codepoint'Last
        and then Textrender.Fonts.Glyph_Index_Of (Item.Data.Font, Wide_Wide_Character'Pos (C), Index)
      then
         return Index;
      end if;
      return 0;
   end Glyph;

   procedure Take (Item : Face; C : Wide_Wide_Character; Found : out Boolean) is
      Index : constant Natural := Glyph (Item, C);
   begin
      Found := Index /= 0;
      if Found then
         Item.Data.Used.Include (Index, Wide_Wide_Character'Pos (C));
      end if;
   end Take;

   function Draws (Item : Face; Text : Wide_Wide_String) return Boolean is
     (for all C of Text => Glyph (Item, C) /= 0);

   function Width (Item : Face; Text : Wide_Wide_String) return Long_Float is
      Units : constant Long_Float := Long_Float (Textrender.Fonts.Units_Per_Em (Item.Data.Font));
      Total : Long_Float := 0.0;
      Found : Boolean;
   begin
      for C of Text loop
         Take (Item, C, Found);
         if Found then
            Total := Total + Long_Float (Textrender.Fonts.Advance_Width (Item.Data.Font, Glyph (Item, C))) / Units;
         end if;
      end loop;
      return Total;
   end Width;

   function Hex4 (V : Natural) return String is
      Digits_Of : constant String := "0123456789ABCDEF";
   begin
      return [for K in 1 .. 4 => Digits_Of (1 + V / 16 ** (4 - K) mod 16)];
   end Hex4;

   function Shown (Item : Face; Text : Wide_Wide_String) return String is
      Coded : Ada.Strings.Unbounded.Unbounded_String := Ada.Strings.Unbounded.To_Unbounded_String ("<");
      Found : Boolean;
   begin
      for C of Text loop
         Take (Item, C, Found);
         if Found then
            Ada.Strings.Unbounded.Append (Coded, Hex4 (Glyph (Item, C)));
         end if;
      end loop;
      Ada.Strings.Unbounded.Append (Coded, ">");
      return Ada.Strings.Unbounded.To_String (Coded);
   end Shown;

   procedure Put_Object
     (Item : Face; Output : in out Object_Writer.Output; Number : Numbers; Part : Positive)
   is
      Face_Data : State renames Item.Data.all;
      Units : constant Long_Float := Long_Float (Textrender.Fonts.Units_Per_Em (Face_Data.Font));

      function Image (V : Long_Long_Integer) return String is
         Text : constant String := V'Image;
      begin
         return (if Text (Text'First) = ' ' then Text (Text'First + 1 .. Text'Last) else Text);
      end Image;

      function Reference (K : Positive) return String is (Image (Long_Long_Integer (Number (K))) & " 0 R");

      --  V font units per thousand of the em, rounded.
      function Scaled (V : Integer) return String is
        (Image (Long_Long_Integer (Long_Float'Rounding (Long_Float (V) * 1000.0 / Units))));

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
         use Ada.Strings.Unbounded;
         Text : Unbounded_String;
         In_Block : Natural := 0;
         Left : Natural := Natural (Face_Data.Used.Length);
      begin
         Append (Text, "/CIDInit /ProcSet findresource begin" & LF & "12 dict begin" & LF & "begincmap" & LF
                 & "/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def" & LF
                 & "/CMapName /Adobe-Identity-UCS def" & LF & "/CMapType 2 def" & LF
                 & "1 begincodespacerange" & LF & "<0000> <FFFF>" & LF & "endcodespacerange" & LF);
         for C in Face_Data.Used.Iterate loop
            if In_Block = 0 then
               Append (Text, Image (Long_Long_Integer (Natural'Min (100, Left))) & " beginbfchar" & LF);
            end if;
            Append (Text, "<" & Hex4 (Glyph_Maps.Key (C)) & "> <" & UTF_16 (Glyph_Maps.Element (C)) & ">" & LF);
            In_Block := In_Block + 1;
            Left := Left - 1;
            if In_Block = 100 or else Left = 0 then
               Append (Text, "endbfchar" & LF);
               In_Block := 0;
            end if;
         end loop;
         Append (Text, "endcmap" & LF & "CMapName currentdict /CMap defineresource pop" & LF & "end" & LF & "end"
                 & LF);
         return To_String (Text);
      end Map;
   begin
      case Part is
         when 1 =>
            Output.Put ("<</Type/Font/Subtype/Type0/BaseFont" & Name & "/Encoding/Identity-H/DescendantFonts["
                        & Reference (2) & "]/ToUnicode " & Reference (5) & ">>");
         when 2 =>
            Output.Put ("<</Type/Font/Subtype/CIDFontType2/BaseFont" & Name & "/CIDSystemInfo<</Registry");
            Put_String ("Adobe");
            Output.Put ("/Ordering");
            Put_String ("Identity");
            Output.Put ("/Supplement 0>>/FontDescriptor " & Reference (3) & "/CIDToGIDMap/Identity/DW 1000/W[");
            for C in Face_Data.Used.Iterate loop
               Output.Put (Image (Long_Long_Integer (Glyph_Maps.Key (C))) & "["
                           & Scaled (Textrender.Fonts.Advance_Width (Face_Data.Font, Glyph_Maps.Key (C))) & "]");
            end loop;
            Output.Put ("]>>");
         when 3 =>
            Output.Put ("<</Type/FontDescriptor/FontName" & Name & "/Flags 32/FontBBox[-1000 "
                        & Scaled (Textrender.Fonts.Descent (Face_Data.Font)) & " 2000 "
                        & Scaled (Textrender.Fonts.Ascent (Face_Data.Font)) & "]/ItalicAngle 0/Ascent "
                        & Scaled (Textrender.Fonts.Ascent (Face_Data.Font)) & "/Descent "
                        & Scaled (Textrender.Fonts.Descent (Face_Data.Font)) & "/CapHeight "
                        & Scaled (Textrender.Fonts.Ascent (Face_Data.Font)) & "/StemV 80/FontFile2 "
                        & Reference (4) & ">>");
         when 4 =>
            Output.Put ("<</Length1 " & Image (Long_Long_Integer (Face_Data.Bytes.Element'Length)));
            Output.Put_Stream_Data (Face_Data.Bytes.Element);
         when others =>
            Output.Put ("<<");
            Output.Put_Stream_Data (Map);
      end case;
   end Put_Object;

end Pdflib.Internal.Embedded_Fonts;
