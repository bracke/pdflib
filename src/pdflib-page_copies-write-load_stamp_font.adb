with Ada.Streams;
with Ada.Unchecked_Deallocation;
with Pdflib.Internal.Sources;

separate (Pdflib.Page_Copies.Write)
procedure Load_Stamp_Font is
   use type Textrender.Fonts.Load_Result;
   use type Textrender.Fonts.Outline_Format;
   type Stream_Access is access Ada.Streams.Stream_Element_Array;
   procedure Free is new Ada.Unchecked_Deallocation (Ada.Streams.Stream_Element_Array, Stream_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Internal.Byte_Array_Access);

   File : Internal.Sources.Source;
   Code : Status;
   Length : Byte_Count;
   Bytes : Internal.Byte_Array_Access;
   Elements : Stream_Access;
   Loaded : Textrender.Fonts.Load_Result := Textrender.Fonts.Load_Failed;

   --  Takes the glyph for C; False when the font has none.
   function Take (C : Wide_Wide_Character) return Boolean is
      Index : constant Natural := Glyph_Of (C);
   begin
      if Index = 0 then
         return False;
      end if;
      Used.Include (Index, Wide_Wide_Character'Pos (C));
      return True;
   end Take;

   --  Takes the glyphs of Text, its placeholders left out: they become digits.
   function Take_All (Text : Wide_Wide_String) return Boolean is
      I : Positive := Text'First;
      function At_Here (Word : Wide_Wide_String) return Boolean is
        (I + Word'Length - 1 <= Text'Last and then Text (I .. I + Word'Length - 1) = Word);
   begin
      while I <= Text'Last loop
         if At_Here ("{pages}") or else At_Here ("{bates}") then
            I := I + 7;
         elsif At_Here ("{page}") then
            I := I + 6;
         elsif not Take (Text (I)) then
            return False;
         else
            I := I + 1;
         end if;
      end loop;
      return True;
   end Take_All;
begin
   Result := Unsupported_Feature;
   File.Open_File (Ada.Strings.Unbounded.To_String (Stamp.Font_File), Max_Stamp_Font, Code);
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
      Loaded := Textrender.Fonts.Load_From_Memory (Face, Elements.all);
      Free (Elements);
   end if;
   if Code = Success and then Loaded = Textrender.Fonts.Loaded
     and then Textrender.Fonts.Outlines (Face) = Textrender.Fonts.TrueType_Outlines
   then
      Face_Bytes := Byte_Holders.To_Holder (Bytes.all);
   end if;
   Free (Bytes);
   if Face_Bytes.Is_Empty then
      return;
   end if;
   for D in Wide_Wide_Character'('0') .. '9' loop
      if not Take (D) then
         return;
      end if;
   end loop;
   for S of Stamp.Stamps loop
      if not Take_All (Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String (S.Text)) then
         return;
      end if;
   end loop;
   Result := Success;
end Load_Stamp_Font;
