separate (Pdflib.Internal.Fonts)
procedure Load
  (Walk           : in out Resolver.Traversal;
   Dictionary     : Objects.Object;
   Substitutes    : Font_Substitutes.Settings;
   Item           : in out Font;
   Result         : out Status)
is
   Font_Directory : constant String := Font_Substitutes.Directory (Substitutes);
   Op : constant not null access Budgets.Operation := Walk.Op;

   procedure Fail (Id : Diag.Code; Value : Status := Invalid_Document) is
   begin
      Op.Fail (Id, Value, Result);
   end Fail;

   --  Dict's Key, resolved; null, and Result unchanged, after an earlier failure (which a later
   --  successful resolution must not mask).
   function Get (Dict : Objects.Object; Key : String) return Objects.Object is
      Value : Objects.Object;
   begin
      if Result /= Success then
         return Objects.Null_Value;
      elsif Objects.Kind (Dict) not in Objects.Dictionary_Object | Objects.Stream_Object
        or else not Objects.Has_Key (Dict, Key)
      then
         return Objects.Null_Value;
      end if;
      Walk.Direct (Objects.Get (Dict, Key), Value, Result);
      return (if Result = Success then Value else Objects.Null_Value);
   end Get;

   function Number (Value : Objects.Object; Default : Long_Float) return Long_Float is
     (if Objects.Is_Number (Value) then Objects.Number_Value (Value) else Default);

   --  The font has no drawable program after an Unsupported_Feature
   --  failure since Before: its error is withdrawn and kept as Reason.
   procedure Without_Program (Before : Diag.Diagnostic_List) is
   begin
      Item.Reason := Op.Messages.Primary_Failure.Id;
      Op.Messages.all := Before;
      Item.Kind := No_Program;
      Item.Substitute := False;
      Result := Success;
   end Without_Program;

   --  The FontDescriptor's /Ascent and /Descent, when sensible.
   procedure Load_Extent (Descriptor : Objects.Object) is
   begin
      if Objects.Kind (Descriptor) /= Objects.Dictionary_Object then
         return;
      end if;
      declare
         A : constant Long_Float := Number (Get (Descriptor, "Ascent"), 0.0);
         D : constant Long_Float := Number (Get (Descriptor, "Descent"), 0.0);
      begin
         if Result = Success and then A > 0.0 and then A <= 3_000.0 and then D <= 0.0 and then D >= -3_000.0 then
            Item.Ascent_Value := A;
            Item.Descent_Value := D;
         end if;
      end;
   end Load_Extent;

   --  /ToUnicode: a map that cannot be read is ignored with a warning
   --  (text then falls back to the verified sources); limits propagate.
   procedure Load_To_Unicode is
      Map    : constant Objects.Object := Get (Dictionary, "ToUnicode");
      Before : constant Diag.Diagnostic_List := Op.Messages.all;
      Data   : Byte_Buffers.Owned;
   begin
      if Result /= Success or else Objects.Is_Null (Map) then
         return;
      end if;
      if Objects.Kind (Map) /= Objects.Stream_Object then
         Op.Note (Diag.CMap_Invalid, Diag.Warning);
         return;
      end if;
      Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Map, Data, Result);
      if Result = Success and then not Data.Is_Empty then
         CMaps.Parse (Op.all, Data.Data.all, Item.To_Unicode, Result, Text_Map => True);
      end if;
      if Result = Success and then not Data.Is_Empty then
         Item.Has_To_Unicode := True;
      elsif Result in Success | Invalid_Document | Unsupported_Feature then
         Op.Messages.all := Before;
         Op.Note (Diag.CMap_Invalid, Diag.Warning);
         declare
            Empty : CMaps.CMap;
         begin
            Item.To_Unicode := Empty;
         end;
         Result := Success;
      end if;
   end Load_To_Unicode;

   --  Inverts the program's Unicode cmap when nothing else maps text.
   procedure Load_Inverse is
      Face : TF.Font renames Item.Program.Face;
      Sub  : Natural;
   begin
      if Item.Kind not in TrueType_Program | CFF_Program | Bitmap_Program or else Item.No_Cmap
        or else Item.Has_To_Unicode
      then
         return;
      end if;
      Sub := Find_Subtable (Face, 3, 10);
      if Sub = 0 then
         Sub := Find_Subtable (Face, 3, 1);
      end if;
      if Sub = 0 then
         return;
      end if;
      Op.Charge (Byte_Count (TF.Num_Glyphs (Face)) + 1, Result);
      if Result /= Success then
         return;
      end if;
      Item.Has_Inverse := Invert (Face, Sub, Natural (Op.Profile.CMap_Entries), Item.Inverse);
   end Load_Inverse;

   --  Loads font program bytes into Item.Program.
   procedure Load_Sfnt (Data : Byte_Array; Bare_CFF : Boolean; Face : Natural := 0);

   procedure Load_Program (Data : Byte_Array; Bare_CFF : Boolean; Face : Natural := 0) is
   begin
      if not Bare_CFF and then Lacks_Cmap (Data) then
         if Byte_Count (Data'Length) + 128 > Op.Profile.Font_Bytes then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
         end if;
         Item.No_Cmap := True;
         Load_Sfnt (With_Empty_Cmap (Data), Bare_CFF, Face);
      else
         Load_Sfnt (Data, Bare_CFF, Face);
      end if;
   end Load_Program;

   procedure Load_Sfnt (Data : Byte_Array; Bare_CFF : Boolean; Face : Natural := 0) is
      pragma Compile_Time_Error
        (Ada.Streams.Stream_Element'Size /= Byte'Size, "a stream element is not a byte");
      --  textrender copies the bytes it loads, so it reads them in place: a byte and a stream element have the
      --  same representation.
      View    : constant Ada.Streams.Stream_Element_Array (1 .. Ada.Streams.Stream_Element_Offset (Data'Length))
        with Import, Address => Data'Address;
      Outcome : TF.Load_Result;
   begin
      if Byte_Count (Data'Length) > Op.Profile.Font_Bytes then
         Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
         return;
      end if;
      --  textrender keeps its own copy of the bytes.
      Op.Reserve_Work (Byte_Count (Data'Length), Result);
      if Result /= Success then
         Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
         return;
      end if;
      --  The font is finalized before the operation ends (see Load).
      Item.Program.Op := Op.all'Unchecked_Access;
      Item.Program.Reserved := Byte_Count (Data'Length);
      Outcome := (if Bare_CFF then TF.Load_CFF (Item.Program.Face, View)
                  else TF.Load_From_Memory (Item.Program.Face, View, Face));
      if Outcome /= TF.Loaded then
         Fail (Diag.Font_Invalid);
         return;
      end if;
      case TF.Outlines (Item.Program.Face) is
         when TF.TrueType_Outlines => Item.Kind := TrueType_Program;
         when TF.CFF_Outlines | TF.CFF2_Outlines =>
            --  CFF2: drawn at a variable font's default instance; it has no
            --  glyph names, so glyphs come through the font's (3,1) cmap.
            Item.Kind := CFF_Program;
         when TF.No_Outlines =>
            if Bare_CFF or else not TF.Is_Bitmap_Only (Item.Program.Face) then
               Fail (Diag.Font_Invalid);
               return;
            end if;
            Item.Kind := Bitmap_Program;   --  glyphs through the cmap, drawn as images
         when others =>
            Fail (Diag.Font_Unsupported, Unsupported_Feature);
            return;
      end case;
      declare
         M : constant TF.Outline_Matrix := TF.Font_Matrix (Item.Program.Face);
      begin
         Item.Matrix := (M.A, M.B, M.C, M.D, M.E, M.F);
      end;
      Result := Success;
   end Load_Sfnt;

   --  Decodes and loads an embedded Type 1 program (FontFile). textrender
   --  rebuilds it, decrypted, with tables of at most 16 bytes a glyph and
   --  8 a subroutine, each taking at least 8 bytes of the program: four
   --  times the program and 512 bytes are reserved.
   procedure Load_Type1 (Stream : Objects.Object) is
      Data    : Byte_Buffers.Owned;
      Clear   : Objects.Object;
      Outcome : TF.Load_Result;
   begin
      if Objects.Kind (Stream) /= Objects.Stream_Object then
         Fail (Diag.Font_Invalid);
         return;
      end if;
      Clear := Get (Objects.Stream_Dictionary (Stream), "Length1");
      if Result /= Success then
         return;
      end if;
      Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Stream, Data, Result);
      if Result /= Success then
         return;
      end if;
      if Data.Is_Empty then
         Fail (Diag.Font_Invalid);
         return;
      end if;
      declare
         Program : Byte_Array renames Data.Data.all;
         Copy    : Ada.Streams.Stream_Element_Array (1 .. Ada.Streams.Stream_Element_Offset (Program'Length));
         Length1 : constant Natural :=
           (if Objects.Kind (Clear) = Objects.Integer_Object
              and then Objects.Integer_Value (Clear) in 1 .. Long_Long_Integer (Program'Length)
            then Natural (Objects.Integer_Value (Clear)) else 0);
      begin
         if Byte_Count (Program'Length) > Op.Profile.Font_Bytes then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
         end if;
         Op.Reserve_Work (4 * Byte_Count (Program'Length) + 512, Result);
         if Result /= Success then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
         end if;
         --  The font is finalized before the operation ends (see Load).
         Item.Program.Op := Op.all'Unchecked_Access;
         Item.Program.Reserved := 4 * Byte_Count (Program'Length) + 512;
         for I in Program'Range loop
            Copy (Ada.Streams.Stream_Element_Offset (I - Program'First + 1)) :=
              Ada.Streams.Stream_Element (Program (I));
         end loop;
         Outcome := TF.Load_Type1 (Item.Program.Face, Copy, Length1);
      end;
      if Outcome /= TF.Loaded then
         Fail (Diag.Font_Invalid);
         return;
      end if;
      Item.Kind := Type1_Program;
      declare
         M : constant TF.Outline_Matrix := TF.Font_Matrix (Item.Program.Face);
      begin
         Item.Matrix := (M.A, M.B, M.C, M.D, M.E, M.F);
      end;
      Result := Success;
   end Load_Type1;

   --  Decodes and loads an embedded program stream.
   procedure Load_Embedded (Stream : Objects.Object; Bare_CFF : Boolean) is
      Data : Byte_Buffers.Owned;
   begin
      if Objects.Kind (Stream) /= Objects.Stream_Object then
         Fail (Diag.Font_Invalid);
         return;
      end if;
      Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Stream, Data, Result);
      if Result /= Success then
         return;
      end if;
      if Data.Is_Empty then
         Fail (Diag.Font_Invalid);
         return;
      end if;
      Load_Program (Data.Data.all, Bare_CFF);
   end Load_Embedded;

   --  Reads substitute Index from the caller's directory.
   procedure Load_Substitute_Program (Index : Positive);

   --  A substitute, or no program when none can be read.
   procedure Load_Substitute (Index : Positive) is
      Before : constant Diag.Diagnostic_List := Op.Messages.all;
   begin
      Load_Substitute_Program (Index);
      if Result = Unsupported_Feature then
         Without_Program (Before);
      end if;
   end Load_Substitute;

   --  Reads a caller-named font file into Data (reserved against the
   --  operation). A file that cannot be opened or read is Unsupported_Feature
   --  with Font_Unsupported; one larger than Font_Bytes Resource_Limit_Exceeded.
   procedure Read_Font_File (Path : String; Data : in out Byte_Buffers.Owned) is
      File   : Sources.Source;
      Length : Byte_Count;
   begin
      File.Open_File (Path, Op.Profile.Font_Bytes, Result);
      if Result = Resource_Limit_Exceeded then
         Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
         return;
      elsif Result /= Success then
         Fail (Diag.Font_Unsupported, Unsupported_Feature);
         return;
      end if;
      Length := File.Length;
      if Length = 0 then
         File.Close;
         Fail (Diag.Font_Unsupported, Unsupported_Feature);
         return;
      end if;
      Byte_Buffers.Allocate (Data, Op.all'Unchecked_Access, Natural (Length), Result);
      if Result /= Success then
         File.Close;
         Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
         return;
      end if;
      declare
         Bytes  : Byte_Array renames Data.Data.all;
         Offset : Byte_Count := 0;
      begin
         while Offset < Length loop
            declare
               Chunk : constant Byte_Count := Byte_Count'Min (Length - Offset, Sources.Max_Read);
            begin
               File.Read_At (Offset, Bytes (Natural (Offset) + 1 .. Natural (Offset + Chunk)), Result);
               if Result /= Success then
                  File.Close;
                  Fail (Diag.Font_Unsupported, Unsupported_Feature);
                  return;
               end if;
               Offset := Offset + Chunk;
            end;
         end loop;
      end;
      File.Close;
   end Read_Font_File;

   procedure Load_Substitute_Program (Index : Positive) is
      Data : Byte_Buffers.Owned;
   begin
      if Font_Directory'Length = 0 then
         Fail (Diag.Font_Unsupported, Unsupported_Feature);
         return;
      end if;
      Read_Font_File (Font_Directory & "/" & Substitute_File (Index), Data);
      if Result /= Success then
         return;
      end if;
      Load_Program (Data.Data.all, Bare_CFF => False);
      if Result = Success then
         Item.Substitute := True;
         Op.Note (Diag.Font_Substituted_Note, Diag.Warning);
         Op.Messages.Flag (Diag.Font_Substituted);
      end if;
   end Load_Substitute_Program;

   --  Loads the descriptor's embedded program, if any. Embedded is False
   --  when the font has none.
   procedure Load_Descriptor_Program (Descriptor : Objects.Object; Composite : Boolean; Embedded : out Boolean)
   is
      File : Objects.Object;
   begin
      Embedded := False;
      Result := Success;
      if Objects.Kind (Descriptor) /= Objects.Dictionary_Object then
         return;
      end if;
      File := Get (Descriptor, "FontFile2");
      if Result /= Success then
         return;
      elsif not Objects.Is_Null (File) then
         Embedded := True;
         Load_Embedded (File, Bare_CFF => False);
         return;
      end if;
      File := Get (Descriptor, "FontFile3");
      if Result /= Success then
         return;
      elsif not Objects.Is_Null (File) then
         Embedded := True;
         if Objects.Kind (File) /= Objects.Stream_Object then
            Fail (Diag.Font_Invalid);
            return;
         end if;
         declare
            Sub : constant Objects.Object := Get (Objects.Stream_Dictionary (File), "Subtype");
         begin
            if Result /= Success then
               return;
            elsif Objects.Is_Name (Sub, "OpenType") then
               Load_Embedded (File, Bare_CFF => False);
            elsif Objects.Is_Name (Sub, (if Composite then "CIDFontType0C" else "Type1C")) then
               Load_Embedded (File, Bare_CFF => True);
            else
               Fail (Diag.Font_Unsupported, Unsupported_Feature);
            end if;
         end;
         return;
      end if;
      File := Get (Descriptor, "FontFile");
      if Result /= Success then
         return;
      elsif not Objects.Is_Null (File) then
         Embedded := True;
         if Composite then
            --  A Type 1 program is not a CIDFont's (ISO 32000-2 Table 120).
            Fail (Diag.Font_Unsupported, Unsupported_Feature);
         else
            Load_Type1 (File);
         end if;
      end if;
   end Load_Descriptor_Program;

   ------------------------------------------------------------------
   --  Simple fonts

   procedure Load_Simple (Type3 : Boolean) is separate;

   ------------------------------------------------------------------
   --  Composite fonts

   procedure Load_Encoding (Enc : Objects.Object) is
   begin
      if Objects.Kind (Enc) = Objects.Name_Object then
         CMaps.Load_Predefined (Op.all, Objects.Name_Text (Enc), Item.Encoding, Result);
      elsif Objects.Kind (Enc) = Objects.Stream_Object then
         declare
            Data : Byte_Buffers.Owned;
            Use_Map : constant Objects.Object := Get (Objects.Stream_Dictionary (Enc), "UseCMap");
         begin
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Use_Map) = Objects.Name_Object then
               declare
                  Parent : CMaps.CMap;
               begin
                  CMaps.Load_Predefined (Op.all, Objects.Name_Text (Use_Map), Parent, Result, 1);
                  if Result /= Success then
                     return;
                  end if;
                  CMaps.Inherit (Item.Encoding, Parent);
               end;
            elsif not Objects.Is_Null (Use_Map) then
               Fail (Diag.CMap_Invalid, Unsupported_Feature);   --  an embedded parent map
               return;
            end if;
            Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Enc, Data, Result);
            if Result /= Success then
               return;
            end if;
            if Data.Is_Empty then
               Fail (Diag.CMap_Invalid);
               return;
            end if;
            CMaps.Parse (Op.all, Data.Data.all, Item.Encoding, Result);
         end;
      else
         Fail (Diag.CMap_Invalid);
      end if;
   end Load_Encoding;

   --  Reads /W (Vertical False) or /W2 into Item.
   procedure Load_Metrics (Value : Objects.Object; Vertical_Metrics : Boolean) is
      K       : Positive := 1;
      Entries : Natural := 0;
      Group   : constant Positive := (if Vertical_Metrics then 3 else 1);

      function Element (Index : Positive) return Objects.Object is
         E : Objects.Object;
      begin
         Walk.Direct (Objects.Element (Value, Index), E, Result);
         return E;
      end Element;

      function Valid_CID (E : Objects.Object) return Boolean is
        (Objects.Kind (E) = Objects.Integer_Object and then Objects.Integer_Value (E) in 0 .. 16#FFFF_FFF#);

      procedure Count_Entry is
      begin
         Entries := Entries + 1;
         if Entries > Natural (Op.Profile.CMap_Entries) then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
         else
            Op.Charge (4, Result);
         end if;
      end Count_Entry;

      procedure Add (First, Last : Natural; N : DC.Component_Array) is
      begin
         if Vertical_Metrics then
            Item.W2.Append (Vertical_Range'(First, Last, N (1), N (2), N (3)));
         else
            Item.W.Append (Width_Range'(First, Last, N (1)));
         end if;
         Count_Entry;
      end Add;
   begin
      if Result /= Success or else Objects.Is_Null (Value) then
         return;   --  after a failure Value is null: the failure to read it stands
      elsif Objects.Kind (Value) /= Objects.Array_Object then
         Fail (Diag.Font_Invalid);
         return;
      end if;
      while K <= Objects.Length (Value) loop
         declare
            First_Obj : constant Objects.Object := Element (K);
            Next_Obj  : Objects.Object;
            N         : DC.Component_Array := [others => 0.0];
         begin
            exit when Result /= Success;
            if not Valid_CID (First_Obj) or else K + 1 > Objects.Length (Value) then
               Fail (Diag.Font_Invalid);
               return;
            end if;
            Next_Obj := Element (K + 1);
            exit when Result /= Success;
            if Objects.Kind (Next_Obj) = Objects.Array_Object then
               --  c [w ...]: consecutive CIDs from c.
               if Objects.Length (Next_Obj) mod Group /= 0 then
                  Fail (Diag.Font_Invalid);
                  return;
               end if;
               for J in 0 .. Objects.Length (Next_Obj) / Group - 1 loop
                  for P in 1 .. Group loop
                     declare
                        E : Objects.Object;
                     begin
                        Walk.Direct (Objects.Element (Next_Obj, J * Group + P), E, Result);
                        if Result /= Success then
                           return;
                        end if;
                        if not Objects.Is_Number (E) then
                           Fail (Diag.Font_Invalid);
                           return;
                        end if;
                        N (P) := Objects.Number_Value (E);
                     end;
                  end loop;
                  declare
                     CID : constant Natural := Natural (Objects.Integer_Value (First_Obj)) + J;
                  begin
                     Add (CID, CID, N);
                     if Result /= Success then
                        return;
                     end if;
                  end;
               end loop;
               K := K + 2;
            elsif Valid_CID (Next_Obj) and then K + 1 + Group <= Objects.Length (Value) then
               --  c_first c_last w ...
               for P in 1 .. Group loop
                  declare
                     E : constant Objects.Object := Element (K + 1 + P);
                  begin
                     if Result /= Success then
                        return;
                     end if;
                     if not Objects.Is_Number (E) then
                        Fail (Diag.Font_Invalid);
                        return;
                     end if;
                     N (P) := Objects.Number_Value (E);
                  end;
               end loop;
               if Objects.Integer_Value (Next_Obj) < Objects.Integer_Value (First_Obj) then
                  Fail (Diag.Font_Invalid);
                  return;
               end if;
               Add (Natural (Objects.Integer_Value (First_Obj)), Natural (Objects.Integer_Value (Next_Obj)), N);
               if Result /= Success then
                  return;
               end if;
               K := K + 2 + Group;
            else
               Fail (Diag.Font_Invalid);
               return;
            end if;
         end;
      end loop;
   end Load_Metrics;

   --  Draws a CID font without a program with the caller's CJK font
   --  (SPECIFICATION D31): its collection's (an Adobe ordering; for other
   --  orderings with /ToUnicode, Choose_Collection's) font
   --  of its style (Serif by flag 2 or name, falling back to Sans). Without
   --  such a font, or when the file cannot be read as a font, the font
   --  stays without a program (a warning names an unreadable file).
   procedure Load_CJK_Substitute (CID_Font, Descriptor : Objects.Object) is
      package FS renames Font_Substitutes;
      use type Ada.Strings.Unbounded.Unbounded_String;
      use type FS.Collection;
      Base_Font : constant Objects.Object := Get (CID_Font, "BaseFont");
      Flags     : constant Objects.Object := Get (Descriptor, "Flags");
      Name      : constant String :=
        (if Objects.Kind (Base_Font) = Objects.Name_Object then Without_Subset (Objects.Name_Text (Base_Font))
         else "");
      Serif     : constant Boolean :=
        (Objects.Kind (Flags) = Objects.Integer_Object and then (Objects.Integer_Value (Flags) / 2) mod 2 = 1)
        or else FS.Name_Serif (Name);
      Chosen    : FS.Collection := FS.Japan1;
      Found     : Boolean := True;
      Language_Decides : Boolean := False;
      Before    : constant Diag.Diagnostic_List := Op.Messages.all;
      Data      : Byte_Buffers.Owned;

      function Has (C : FS.Collection) return Boolean is
        (Substitutes.CJK (C, FS.Sans).Path /= Ada.Strings.Unbounded.Null_Unbounded_String
         or else Substitutes.CJK (C, FS.Serif).Path /= Ada.Strings.Unbounded.Null_Unbounded_String);
      --  The collection of a font of another ordering, by the first of
      --  these that names one with a font set (SPECIFICATION D31): its
      --  names' family hints; the script of its /ToUnicode values (more
      --  Hangul than kana: Korea1; kana: Japan1); the document's /Lang;
      --  else the first collection with a font in the order Japan1, GB1,
      --  CNS1, Korea1.
      procedure Choose_Collection (Choice : out FS.Collection; Decided : out Boolean) is
         Hint : FS.Collection;
         Hit  : Boolean;

         procedure Try (Candidate : FS.Collection) is
         begin
            if not Decided and then Has (Candidate) then
               Choice := Candidate;
               Decided := True;
            end if;
         end Try;

         procedure Try_Name (Value : Objects.Object) is
         begin
            if not Decided and then Objects.Kind (Value) = Objects.Name_Object then
               FS.Name_Collection (Without_Subset (Objects.Name_Text (Value)), Hit, Hint);
               if Hit then
                  Try (Hint);
               end if;
            end if;
         end Try_Name;

      begin
         Choice := FS.Japan1;
         Decided := False;
         Try_Name (Base_Font);
         Try_Name (Get (Descriptor, "FontName"));
         if Result /= Success then
            return;
         end if;
         Try_Name (Get (Dictionary, "BaseFont"));
         if Result /= Success then
            return;
         end if;
         if not Decided then
            declare
               Hangul : constant Natural := CMaps.Count_Values
                 (Item.To_Unicode, [(16#1100#, 16#11FF#), (16#3130#, 16#318F#), (16#A960#, 16#A97F#),
                                    (16#AC00#, 16#D7AF#), (16#FFA0#, 16#FFDC#)], Script_Entries);
               Kana   : constant Natural := CMaps.Count_Values
                 (Item.To_Unicode, [(16#3041#, 16#3096#), (16#309D#, 16#309F#), (16#30A1#, 16#30FA#),
                                    (16#30FD#, 16#30FF#), (16#31F0#, 16#31FF#), (16#FF66#, 16#FF6F#),
                                    (16#FF71#, 16#FF9D#)], Script_Entries);
            begin
               if Hangul > 0 and then Hangul > Kana then
                  Try (FS.Korea1);
               elsif Kana > 0 then
                  Try (FS.Japan1);
               end if;
            end;
         end if;
         if not Decided then
            Language_Decides := True;   --  rules 3 and 4: another language may choose otherwise
         end if;
         if not Decided and then Substitutes.Language.Found then
            Try (Substitutes.Language.Item);
         end if;
         for C in FS.Collection loop
            Try (C);
         end loop;
      end Choose_Collection;
   begin
      if Result /= Success then
         return;
      end if;
      case Item.Ordering_Name is
         when Japan1 => Chosen := FS.Japan1;
         when GB1 => Chosen := FS.GB1;
         when CNS1 => Chosen := FS.CNS1;
         when Korea1 => Chosen := FS.Korea1;
         when No_Ordering =>
            Found := False;
            if Item.Has_To_Unicode then
               Choose_Collection (Chosen, Found);
               if Result /= Success then
                  return;
               end if;
            end if;
      end case;
      --  What another language could change (SPECIFICATION D31): the
      --  collection, else for CNS1 in vertical writing the language
      --  system of the vertical forms (ZHT or ZHH).
      Item.Language_Use :=
        (if Language_Decides then By_Language
         elsif Found and then Chosen = FS.CNS1 and then Vertical (Item) then By_Region
         else Independent);
      Item.Vertical_Language := FS.OpenType_Language
        (Chosen, Substitutes.Language.Found and then Substitutes.Language.Item = FS.CNS1
                 and then Substitutes.Language.Hong_Kong);
      if not Found or else not Has (Chosen) then
         return;
      end if;
      declare
         Role : constant FS.Role :=
           (if Serif and then Substitutes.CJK (Chosen, FS.Serif).Path /= Ada.Strings.Unbounded.Null_Unbounded_String
            then Substitutes.CJK (Chosen, FS.Serif) else Substitutes.CJK (Chosen, FS.Sans));
      begin
         if Role.Path = Ada.Strings.Unbounded.Null_Unbounded_String then
            return;   --  only a Serif font, and this font is not serif
         end if;
         Read_Font_File (Ada.Strings.Unbounded.To_String (Role.Path), Data);
         if Result = Success then
            Load_Program (Data.Data.all, Bare_CFF => False, Face => Role.Face);
         end if;
      end;
      Data.Free;
      if Result in Invalid_Document | Unsupported_Feature then
         --  Not a usable font: drawn as without a substitute.
         Op.Messages.all := Before;
         Op.Note (Diag.Font_Unsupported, Diag.Warning);
         Item.Kind := No_Program;
         Item.Reason := Diag.Font_Unsupported;
         Item.No_Cmap := False;
         Result := Success;
         return;
      elsif Result /= Success then
         return;
      end if;
      if Item.Ordering_Name /= No_Ordering and then not Item.Has_Collection then
         CMaps.Load_Collection (Op.all, Ordering_Text (Item.Ordering_Name), Item.Collection, Result);
         if Result /= Success then
            return;
         end if;
         Item.Collection_Glyphs := True;
      end if;
      if Vertical (Item) then
         TF.Prepare_Vertical_Forms (Item.Program.Face, Item.Vertical_Language);
      end if;
      Item.CJK_Substitute := True;
      Item.Substitute := True;
      Op.Note (Diag.Font_Substituted_Note, Diag.Warning);
      Op.Messages.Flag (Diag.Font_Substituted);
   end Load_CJK_Substitute;

   procedure Load_Composite is
      Descendants : constant Objects.Object := Get (Dictionary, "DescendantFonts");
      CID_Font    : Objects.Object;
      Descriptor  : Objects.Object;
      Embedded    : Boolean := True;
   begin
      if Result /= Success then
         return;
      end if;
      Item.Composite := True;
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
         return;
      end if;
      Load_Encoding (Get (Dictionary, "Encoding"));
      if Result /= Success then
         return;
      end if;
      declare
         Sub : constant Objects.Object := Get (CID_Font, "Subtype");
      begin
         if Result /= Success then
            return;
         elsif not Objects.Is_Name (Sub, "CIDFontType0") and then not Objects.Is_Name (Sub, "CIDFontType2") then
            Fail (Diag.Font_Invalid);
            return;
         end if;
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
         --  The collection, for text without /ToUnicode.
         declare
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
         end;
         Item.CID_Keyed := Item.Kind = CFF_Program and then TF.Is_CID_Keyed (Item.Program.Face);
         if Objects.Is_Name (Sub, "CIDFontType2") then
            declare
               Map : constant Objects.Object := Get (CID_Font, "CIDToGIDMap");
            begin
               if Result /= Success then
                  return;
               elsif Objects.Kind (Map) = Objects.Stream_Object then
                  declare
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
                  end;
               elsif not Objects.Is_Null (Map) and then not Objects.Is_Name (Map, "Identity") then
                  Fail (Diag.Font_Invalid);
                  return;
               end if;
            end;
         end if;
      end;
      Item.Default_Width := Number (Get (CID_Font, "DW"), 1000.0);
      if Result /= Success then
         return;
      end if;
      Load_Metrics (Get (CID_Font, "W"), Vertical_Metrics => False);
      if Result /= Success then
         return;
      end if;
      declare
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
      end;
      Load_Metrics (Get (CID_Font, "W2"), Vertical_Metrics => True);
      if Result /= Success then
         return;
      end if;
      Load_To_Unicode;
      if Result /= Success then
         return;
      end if;
      if not Item.Has_To_Unicode and then not CMaps.Unicode_Codes (Item.Encoding) then
         if Item.Ordering_Name /= No_Ordering then
            CMaps.Load_Collection (Op.all, Ordering_Text (Item.Ordering_Name), Item.Collection, Result);
            if Result /= Success then
               return;
            end if;
            Item.Has_Collection := True;
         else
            Load_Inverse;
            if Result /= Success then
               return;
            end if;
         end if;
      end if;
      if not Embedded then
         Load_CJK_Substitute (CID_Font, Descriptor);
         if Result /= Success then
            return;
         end if;
      end if;
      Item.Loaded := True;
   end Load_Composite;

   Sub : Objects.Object;
begin
   Result := Success;
   --  The profile's charstring bounds (Glyph_Subroutine_Depth is at most
   --  Maximum_Profile's, below textrender's Max_Allowed_Nesting).
   Item.Bounds :=
     (Max_Operators => Positive (Op.Profile.Glyph_Operations),
      Max_Nesting   => Natural'Min (Natural (Op.Profile.Glyph_Subroutine_Depth), TF.Max_Allowed_Nesting));
   if Objects.Kind (Dictionary) /= Objects.Dictionary_Object then
      Fail (Diag.Font_Invalid);
      return;
   end if;
   Sub := Get (Dictionary, "Subtype");
   if Result /= Success then
      return;
   end if;
   if Objects.Is_Name (Sub, "Type1") or else Objects.Is_Name (Sub, "MMType1")
     or else Objects.Is_Name (Sub, "TrueType")
   then
      Load_Simple (Type3 => False);
   elsif Objects.Is_Name (Sub, "Type0") then
      Load_Composite;
   elsif Objects.Is_Name (Sub, "Type3") then
      Load_Simple (Type3 => True);
   else
      Fail (Diag.Font_Invalid);
   end if;
end Load;
