separate (Pdflib.Internal.Fonts.Load)
procedure Load_Composite is
   Descendants : constant Objects.Object := Get (Dictionary, "DescendantFonts");
   CID_Font    : Objects.Object;
   Descriptor  : Objects.Object;
   Embedded    : Boolean := True;

   --  The one descendant CIDFont dictionary.
   procedure Read_Descendant is
   begin
      if Objects.Kind (Descendants) /= Objects.Array_Object or else Objects.Length (Descendants) /= 1 then
         Fail (Diag.Font_Invalid);
         return;
      end if;
      Walk.Direct (Objects.Element (Descendants, 1), CID_Font, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (CID_Font) /= Objects.Dictionary_Object then
         Fail (Diag.Font_Invalid);
      end if;
   end Read_Descendant;

   --  The descriptor's extent and embedded program; without one, perhaps the caller's CJK font later.
   procedure Load_CID_Program is
   begin
      Descriptor := Get (CID_Font, "FontDescriptor");
      if Result /= Success then
         return;
      end if;
      Load_Extent (Descriptor);
      if Result /= Success then
         return;
      end if;
      declare
         Before : constant Diag.Diagnostic_List := Op.Messages.all;
      begin
         Load_Descriptor_Program (Descriptor, Composite => True, Embedded => Embedded);
         if Result = Unsupported_Feature then
            Without_Program (Before);
         elsif Result /= Success then
            return;
         elsif not Embedded then
            --  Perhaps the caller's CJK font, once the text maps are loaded.
            Item.Kind := No_Program;
            Item.Reason := Diag.Font_Unsupported;
         end if;
      end;
   end Load_CID_Program;

   --  The collection, for text without /ToUnicode.
   procedure Read_Ordering is
      Info : constant Objects.Object := Get (CID_Font, "CIDSystemInfo");
      Registry, Ordering : Objects.Object;
      function Text (Value : Objects.Object) return String is
        (if Objects.Kind (Value) = Objects.String_Object and then Objects.Bytes (Value)'Length <= 32
         then [for B of Objects.Bytes (Value) => Character'Val (B)] else "");
   begin
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Info) = Objects.Dictionary_Object then
         Registry := Get (Info, "Registry");
         Ordering := Get (Info, "Ordering");
         if Result /= Success then
            return;
         end if;
         Item.Ordering_Name := To_Ordering (Text (Registry), Text (Ordering));
      end if;
   end Read_Ordering;

   --  A /CIDToGIDMap stream's glyph indexes.
   procedure Read_CID_To_GID_Stream (Map : Objects.Object) is
      Data : Byte_Buffers.Owned;
   begin
      Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Map, Data, Result);
      if Result /= Success then
         return;
      end if;
      if Data.Length mod 2 /= 0 then
         Fail (Diag.Font_Invalid);
         return;
      end if;
      if not Data.Is_Empty then
         declare
            Bytes : Byte_Array renames Data.Data.all;
         begin
            for K in 0 .. Bytes'Length / 2 - 1 loop
               Item.CID_To_GID.Append (Natural (Bytes (Bytes'First + 2 * K)) * 256
                                       + Natural (Bytes (Bytes'First + 2 * K + 1)));
            end loop;
         end;
      end if;
      Item.Identity_GID := False;
   end Read_CID_To_GID_Stream;

   --  A CIDFontType2 font's /CIDToGIDMap: a stream, Identity or absent.
   procedure Load_CID_To_GID is
      Map : constant Objects.Object := Get (CID_Font, "CIDToGIDMap");
   begin
      if Result /= Success then
         return;
      elsif Objects.Kind (Map) = Objects.Stream_Object then
         Read_CID_To_GID_Stream (Map);
      elsif not Objects.Is_Null (Map) and then not Objects.Is_Name (Map, "Identity") then
         Fail (Diag.Font_Invalid);
      end if;
   end Load_CID_To_GID;

   --  The CIDFont's subtype, program, collection and glyph map.
   procedure Load_Descendant is
      Sub : constant Objects.Object := Get (CID_Font, "Subtype");
   begin
      if Result /= Success then
         return;
      elsif not Objects.Is_Name (Sub, "CIDFontType0") and then not Objects.Is_Name (Sub, "CIDFontType2") then
         Fail (Diag.Font_Invalid);
         return;
      end if;
      Load_CID_Program;
      if Result /= Success then
         return;
      end if;
      Read_Ordering;
      if Result /= Success then
         return;
      end if;
      Item.CID_Keyed := Item.Kind = CFF_Program and then TF.Is_CID_Keyed (Item.Program.Face);
      if Objects.Is_Name (Sub, "CIDFontType2") then
         Load_CID_To_GID;
      end if;
   end Load_Descendant;

   --  /DW2: the default vertical position and advance.
   procedure Load_DW2 is
      DW2 : constant Objects.Object := Get (CID_Font, "DW2");
   begin
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (DW2) = Objects.Array_Object then
         if Objects.Length (DW2) /= 2 or else not Objects.Is_Number (Objects.Element (DW2, 1))
           or else not Objects.Is_Number (Objects.Element (DW2, 2))
         then
            Fail (Diag.Font_Invalid);
            return;
         end if;
         Item.DW2_Vy := Objects.Number_Value (Objects.Element (DW2, 1));
         Item.DW2_W1 := Objects.Number_Value (Objects.Element (DW2, 2));
      end if;
   end Load_DW2;

   --  Without /ToUnicode and Unicode codes, text comes from the collection or the program's cmap.
   procedure Load_Text_Fallback is
   begin
      if not Item.Has_To_Unicode and then not CMaps.Unicode_Codes (Item.Encoding) then
         if Item.Ordering_Name /= No_Ordering then
            CMaps.Load_Collection (Op.all, Ordering_Text (Item.Ordering_Name), Item.Collection, Result);
            if Result /= Success then
               return;
            end if;
            Item.Has_Collection := True;
         else
            Load_Inverse;
         end if;
      end if;
   end Load_Text_Fallback;
begin
   if Result /= Success then
      return;
   end if;
   Item.Composite := True;
   Read_Descendant;
   if Result /= Success then
      return;
   end if;
   Load_Encoding (Get (Dictionary, "Encoding"));
   if Result /= Success then
      return;
   end if;
   Load_Descendant;
   if Result /= Success then
      return;
   end if;
   Item.Default_Width := Number (Get (CID_Font, "DW"), 1000.0);
   if Result /= Success then
      return;
   end if;
   Load_Metrics (Get (CID_Font, "W"), Vertical_Metrics => False);
   if Result /= Success then
      return;
   end if;
   Load_DW2;
   if Result /= Success then
      return;
   end if;
   Load_Metrics (Get (CID_Font, "W2"), Vertical_Metrics => True);
   if Result /= Success then
      return;
   end if;
   Load_To_Unicode;
   if Result /= Success then
      return;
   end if;
   Load_Text_Fallback;
   if Result /= Success then
      return;
   end if;
   if not Embedded then
      Load_CJK_Substitute (CID_Font, Descriptor);
      if Result /= Success then
         return;
      end if;
   end if;
   Item.Loaded := True;
end Load_Composite;
