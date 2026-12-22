with Ada.Streams;
with Pdflib.Diagnostics;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Encodings;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Glyph_Names;
with Pdflib.Internal.Sources;
with Pdflib.Internal.Standard_Font_Data;

package body Pdflib.Internal.Fonts is

   package Diag renames Pdflib.Diagnostics;
   package DC renames Pdflib.Display_Commands;
   package SFD renames Pdflib.Internal.Standard_Font_Data;
   package TF renames Textrender.Fonts;

   use type Objects.Object_Kind;
   use type TF.Load_Result;
   use type TF.Outline_Format;
   use type TF.Segment_Kind;
   use type TF.Builtin_Encoding;

   overriding procedure Finalize (Item : in out Holder) is
   begin
      TF.Reset (Item.Face);
      if Item.Op /= null and then Item.Reserved > 0 then
         Item.Op.Release_Work (Item.Reserved);
      end if;
      Item.Reserved := 0;
      Item.Op := null;
   end Finalize;

   function Substituted (Item : Font) return Boolean is (Item.Substitute);

   function Vertical (Item : Font) return Boolean is
     (Item.Composite and then CMaps.Writing_Mode (Item.Encoding) = 1);

   function Is_Composite (Item : Font) return Boolean is (Item.Composite);

   ---------------------------------------------------------------------------
   --  Standard 14 fonts

   function Standard_Name (Index : Positive) return String is
     (case Index is
         when 1 => "Courier", when 2 => "Courier-Bold", when 3 => "Courier-Oblique",
         when 4 => "Courier-BoldOblique", when 5 => "Helvetica", when 6 => "Helvetica-Bold",
         when 7 => "Helvetica-Oblique", when 8 => "Helvetica-BoldOblique", when 9 => "Times-Roman",
         when 10 => "Times-Bold", when 11 => "Times-Italic", when 12 => "Times-BoldItalic",
         when 13 => "Symbol", when others => "ZapfDingbats");

   function Substitute_File (Index : Positive) return String is
     (case Index is
         when 1 => "NimbusMonoPS-Regular.otf", when 2 => "NimbusMonoPS-Bold.otf",
         when 3 => "NimbusMonoPS-Italic.otf", when 4 => "NimbusMonoPS-BoldItalic.otf",
         when 5 => "NimbusSans-Regular.otf", when 6 => "NimbusSans-Bold.otf",
         when 7 => "NimbusSans-Italic.otf", when 8 => "NimbusSans-BoldItalic.otf",
         when 9 => "NimbusRoman-Regular.otf", when 10 => "NimbusRoman-Bold.otf",
         when 11 => "NimbusRoman-Italic.otf", when 12 => "NimbusRoman-BoldItalic.otf",
         when 13 => "StandardSymbolsPS.otf", when others => "D050000L.otf");

   --  The family (0 Courier, 1 Helvetica, 2 Times) and style (0 regular,
   --  1 bold, 2 italic, 3 bold italic) of a standard font.
   function Standard_Of (Family, Style : Natural) return Positive is
     (case Family is
         when 0 => 1 + Style,
         when 1 => 5 + Style,
         when others => 9 + Style);

   function Contains (Text, Part : String) return Boolean is
   begin
      if Part'Length > Text'Length then
         return False;
      end if;
      for I in Text'First .. Text'Last - Part'Length + 1 loop
         if Text (I .. I + Part'Length - 1) = Part then
            return True;
         end if;
      end loop;
      return False;
   end Contains;

   --  The name without a six-uppercase-letter subset prefix "ABCDEF+".
   function Without_Subset (Name : String) return String is
   begin
      if Name'Length > 7 and then Name (Name'First + 6) = '+'
        and then (for all I in Name'First .. Name'First + 5 => Name (I) in 'A' .. 'Z')
      then
         return Name (Name'First + 7 .. Name'Last);
      end if;
      return Name;
   end Without_Subset;

   function Standard_Index (Base_Font : String) return Natural is
      Name : constant String := Without_Subset (Base_Font);

      function Style return Natural is
        ((if Contains (Name, "Bold") then 1 else 0)
         + (if Contains (Name, "Italic") or else Contains (Name, "Oblique") then 2 else 0));
   begin
      for I in 1 .. 14 loop
         if Name = Standard_Name (I) then
            return I;
         end if;
      end loop;
      --  The aliases of ISO 32000-1 Annex H and common Windows names.
      if Name = "Times"
        or else (Name'Length >= 12 and then Name (Name'First .. Name'First + 11) = "TimesNewRoma")
      then
         return Standard_Of (2, Style);
      elsif Name in "Arial" | "ArialMT" | "Helvetica,Bold" | "Helvetica,Italic" | "Helvetica,BoldItalic"
        or else (Name'Length >= 6 and then Name (Name'First .. Name'First + 5) = "Arial,")
        or else (Name'Length >= 6 and then Name (Name'First .. Name'First + 5) = "Arial-")
      then
         return Standard_Of (1, Style);
      elsif (Name'Length >= 9 and then Name (Name'First .. Name'First + 8) = "CourierNe")
        or else Name in "Courier,Bold" | "Courier,Italic" | "Courier,BoldItalic"
      then
         return Standard_Of (0, Style);
      elsif Name in "Times,Bold" | "Times,Italic" | "Times,BoldItalic" | "Times-Roman,Bold"
        | "Times-Roman,Italic" | "Times-Roman,BoldItalic"
      then
         return Standard_Of (2, Style);
      elsif Name in "Symbol,Bold" | "Symbol,Italic" | "Symbol,BoldItalic" | "SymbolMT" then
         return 13;
      end if;
      return 0;
   end Standard_Index;

   --  The AFM width of a glyph name in standard font Index, or -1.
   function Standard_Width (Index : Positive; Name : String) return Long_Float is
      F : SFD.Font_Metric renames SFD.Fonts (Index);
   begin
      for I in F.First .. F.Last loop
         if SFD.Names (SFD.Metrics (I).Name_First .. SFD.Metrics (I).Name_Last) = Name then
            return Long_Float (SFD.Metrics (I).Width);
         end if;
      end loop;
      return -1.0;
   end Standard_Width;

   ---------------------------------------------------------------------------
   --  TrueType cmap subtables, read through textrender's bounded accessors

   function U32 (F : TF.Font; Offset : Natural) return Natural is
     (TF.U16 (F, Offset) * 65_536 + TF.U16 (F, Offset + 2))
   with Pre => TF.U16 (F, Offset) < 32_768;

   --  The offset of the (Platform, Encoding) subtable, or 0.
   function Find_Subtable (F : TF.Font; Platform, Encoding : Natural) return Natural is
      Base  : constant Natural := TF.Table_Offset (F, "cmap");
      Count : Natural;
   begin
      if Base = 0 or else not TF.Has_Bytes (F, Base, 4) then
         return 0;
      end if;
      Count := TF.U16 (F, Base + 2);
      for I in 0 .. Count - 1 loop
         declare
            Rec : constant Natural := Base + 4 + 8 * I;
         begin
            exit when not TF.Has_Bytes (F, Rec, 8);
            if TF.U16 (F, Rec) = Platform and then TF.U16 (F, Rec + 2) = Encoding
              and then TF.U16 (F, Rec + 4) < 32_768
            then
               declare
                  Sub : constant Natural := Base + U32 (F, Rec + 4);
               begin
                  if TF.Has_Bytes (F, Sub, 4) then
                     return Sub;
                  end if;
               end;
            end if;
         end;
      end loop;
      return 0;
   end Find_Subtable;

   --  The glyph a cmap subtable gives Code, or 0.
   function Cmap_Lookup (F : TF.Font; Sub : Natural; Code : Natural) return Natural is
      Format : constant Natural := TF.U16 (F, Sub);
   begin
      case Format is
         when 0 =>
            if Code <= 255 and then TF.Has_Bytes (F, Sub + 6 + Code, 1) then
               return TF.Byte_At (F, Sub + 6 + Code);
            end if;
         when 4 =>
            if Code > 16#FFFF# or else not TF.Has_Bytes (F, Sub, 14) then
               return 0;
            end if;
            declare
               Seg_X2 : constant Natural := TF.U16 (F, Sub + 6);
               Ends   : constant Natural := Sub + 14;
               Starts : constant Natural := Ends + Seg_X2 + 2;
               Deltas : constant Natural := Starts + Seg_X2;
               Ranges : constant Natural := Deltas + Seg_X2;
            begin
               if Seg_X2 mod 2 /= 0 or else not TF.Has_Bytes (F, Ends, 4 * Seg_X2 + 2) then
                  return 0;
               end if;
               for S in 0 .. Seg_X2 / 2 - 1 loop
                  if Code <= TF.U16 (F, Ends + 2 * S) then
                     declare
                        First  : constant Natural := TF.U16 (F, Starts + 2 * S);
                        Delta_Value : constant Natural := TF.U16 (F, Deltas + 2 * S);
                        Offset : constant Natural := TF.U16 (F, Ranges + 2 * S);
                        G      : Natural;
                     begin
                        if Code < First then
                           return 0;
                        elsif Offset = 0 then
                           return (Code + Delta_Value) mod 65_536;
                        end if;
                        declare
                           Address : constant Natural := Ranges + 2 * S + Offset + 2 * (Code - First);
                        begin
                           if not TF.Has_Bytes (F, Address, 2) then
                              return 0;
                           end if;
                           G := TF.U16 (F, Address);
                           return (if G = 0 then 0 else (G + Delta_Value) mod 65_536);
                        end;
                     end;
                  end if;
               end loop;
            end;
         when 6 =>
            if not TF.Has_Bytes (F, Sub, 10) then
               return 0;
            end if;
            declare
               First : constant Natural := TF.U16 (F, Sub + 6);
               Count : constant Natural := TF.U16 (F, Sub + 8);
            begin
               if Code >= First and then Code - First < Count
                 and then TF.Has_Bytes (F, Sub + 10 + 2 * (Code - First), 2)
               then
                  return TF.U16 (F, Sub + 10 + 2 * (Code - First));
               end if;
            end;
         when 12 =>
            if not TF.Has_Bytes (F, Sub, 16) or else TF.U16 (F, Sub + 12) /= 0 then
               return 0;
            end if;
            declare
               Groups : constant Natural := TF.U16 (F, Sub + 14);
            begin
               for G in 0 .. Groups - 1 loop
                  declare
                     Rec : constant Natural := Sub + 16 + 12 * G;
                  begin
                     exit when not TF.Has_Bytes (F, Rec, 12) or else TF.U16 (F, Rec) >= 32_768
                       or else TF.U16 (F, Rec + 4) >= 32_768 or else TF.U16 (F, Rec + 8) >= 32_768;
                     if Code >= U32 (F, Rec) and then Code <= U32 (F, Rec + 4) then
                        return U32 (F, Rec + 8) + (Code - U32 (F, Rec));
                     end if;
                  end;
               end loop;
            end;
         when others =>
            null;
      end case;
      return 0;
   end Cmap_Lookup;

   ---------------------------------------------------------------------------
   --  Programs without a cmap

   function Get_U16 (Data : Byte_Array; At_Index : Positive) return Natural is
     (Natural (Data (At_Index)) * 256 + Natural (Data (At_Index + 1)));

   function Get_U32 (Data : Byte_Array; At_Index : Positive) return Long_Long_Integer is
     (Long_Long_Integer (Get_U16 (Data, At_Index)) * 65_536 + Long_Long_Integer (Get_U16 (Data, At_Index + 2)));

   --  Whether Data is a single sfnt (TrueType or OpenType) lacking a cmap
   --  table; textrender needs one, and a CIDFontType2 program may omit it.
   function Lacks_Cmap (Data : Byte_Array) return Boolean is
      Count : Natural;
   begin
      if Data'Length < 12 then
         return False;
      end if;
      declare
         Version : constant Long_Long_Integer := Get_U32 (Data, Data'First);
      begin
         --  0x00010000, "true" or "OTTO"; collections ("ttcf") are left alone.
         if Version not in 16#0001_0000# | 16#7472_7565# | 16#4F54_544F# then
            return False;
         end if;
      end;
      Count := Get_U16 (Data, Data'First + 4);
      if Count > 512 or else Data'Length < 12 + 16 * Count then
         return False;
      end if;
      for I in 0 .. Count - 1 loop
         if Get_U32 (Data, Data'First + 12 + 16 * I) = 16#636D_6170# then   --  "cmap"
            return False;
         end if;
      end loop;
      return True;
   end Lacks_Cmap;

   --  An empty (3,1) cmap: a format 4 subtable with the final segment only.
   Empty_Cmap : constant Byte_Array :=
     [0, 0, 0, 1, 0, 3, 0, 1, 0, 0, 0, 12,
      0, 4, 0, 24, 0, 0, 0, 2, 0, 2, 0, 0, 0, 0, 16#FF#, 16#FF#, 0, 0, 16#FF#, 16#FF#, 0, 1, 0, 0];

   --  Data with Empty_Cmap appended and a directory record for it.
   function With_Empty_Cmap (Data : Byte_Array) return Byte_Array is
      Count   : constant Natural := Get_U16 (Data, Data'First + 4);
      Dir_End : constant Natural := 12 + 16 * Count;
      Padding : constant Natural := (4 - (Data'Length + 16) mod 4) mod 4;
      Result  : Byte_Array (1 .. Data'Length + 16 + Padding + Empty_Cmap'Length) := [others => 0];
      Table_At : constant Natural := Data'Length + 16 + Padding;

      procedure Put_U32 (At_Index : Positive; Value : Long_Long_Integer) is
      begin
         for K in 0 .. 3 loop
            Result (At_Index + K) := Byte ((Value / 256 ** (3 - K)) mod 256);
         end loop;
      end Put_U32;
   begin
      Result (1 .. Dir_End) := Data (Data'First .. Data'First + Dir_End - 1);
      Result (5) := Byte ((Count + 1) / 256);
      Result (6) := Byte ((Count + 1) mod 256);
      for I in 0 .. Count - 1 loop
         --  Every table moves 16 bytes on.
         Put_U32 (12 + 16 * I + 9, Get_U32 (Result, 12 + 16 * I + 9) + 16);
      end loop;
      Result (Dir_End + 1 .. Dir_End + 4) := [16#63#, 16#6D#, 16#61#, 16#70#];
      Put_U32 (Dir_End + 9, Long_Long_Integer (Table_At));
      Put_U32 (Dir_End + 13, Long_Long_Integer (Empty_Cmap'Length));
      Result (Dir_End + 17 .. Data'Length + 16) := Data (Data'First + Dir_End .. Data'Last);
      Result (Table_At + 1 .. Result'Last) := Empty_Cmap;
      return Result;
   end With_Empty_Cmap;

   ---------------------------------------------------------------------------
   --  Loading

   --  A symbolic font's (3,0) cmap is tried at the code and in these
   --  private-use pages (ISO 32000-2 §9.6.5.4).
   type Prefix_Array is array (1 .. 4) of Natural;
   Symbol_Prefixes : constant Prefix_Array := [0, 16#F000#, 16#F100#, 16#F200#];

   procedure Load
     (Walk           : in out Resolver.Traversal;
      Dictionary     : Objects.Object;
      Font_Directory : String;
      Item           : in out Font;
      Result         : out Status)
   is
      Op : constant not null access Budgets.Operation := Walk.Op;

      procedure Fail (Id : Diag.Code; Value : Status := Invalid_Document) is
      begin
         Op.Fail (Id, Value, Result);
      end Fail;

      --  Dict's Key, resolved.
      function Get (Dict : Objects.Object; Key : String) return Objects.Object is
         Value : Objects.Object;
      begin
         if Objects.Kind (Dict) not in Objects.Dictionary_Object | Objects.Stream_Object
           or else not Objects.Has_Key (Dict, Key)
         then
            return Objects.Null_Value;
         end if;
         Walk.Direct (Objects.Get (Dict, Key), Value, Result);
         return (if Result = Success then Value else Objects.Null_Value);
      end Get;

      function Number (Value : Objects.Object; Default : Long_Float) return Long_Float is
        (if Objects.Is_Number (Value) then Objects.Number_Value (Value) else Default);

      --  Loads font program bytes into Item.Program.
      procedure Load_Sfnt (Data : Byte_Array; Bare_CFF : Boolean);

      procedure Load_Program (Data : Byte_Array; Bare_CFF : Boolean) is
      begin
         if not Bare_CFF and then Lacks_Cmap (Data) then
            if Byte_Count (Data'Length) + 128 > Op.Profile.Font_Bytes then
               Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
               return;
            end if;
            Item.No_Cmap := True;
            Load_Sfnt (With_Empty_Cmap (Data), Bare_CFF);
         else
            Load_Sfnt (Data, Bare_CFF);
         end if;
      end Load_Program;

      procedure Load_Sfnt (Data : Byte_Array; Bare_CFF : Boolean) is
         Copy : Ada.Streams.Stream_Element_Array (1 .. Ada.Streams.Stream_Element_Offset (Data'Length));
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
         for I in Data'Range loop
            Copy (Ada.Streams.Stream_Element_Offset (I - Data'First + 1)) := Ada.Streams.Stream_Element (Data (I));
         end loop;
         Outcome := (if Bare_CFF then TF.Load_CFF (Item.Program.Face, Copy)
                     else TF.Load_From_Memory (Item.Program.Face, Copy));
         if Outcome /= TF.Loaded then
            Fail (Diag.Font_Invalid);
            return;
         end if;
         case TF.Outlines (Item.Program.Face) is
            when TF.TrueType_Outlines => Item.Kind := TrueType_Program;
            when TF.CFF_Outlines => Item.Kind := CFF_Program;
            when others =>
               Fail (Diag.Font_Unsupported, Unsupported_Feature);   --  CFF2 or bitmap-only
               return;
         end case;
         declare
            M : constant TF.Outline_Matrix := TF.Font_Matrix (Item.Program.Face);
         begin
            Item.Matrix := (M.A, M.B, M.C, M.D, M.E, M.F);
         end;
         Result := Success;
      end Load_Sfnt;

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
      procedure Load_Substitute (Index : Positive) is
         File   : Sources.Source;
         Length : Byte_Count;
      begin
         if Font_Directory'Length = 0 then
            Fail (Diag.Font_Unsupported, Unsupported_Feature);
            return;
         end if;
         File.Open_File (Font_Directory & "/" & Substitute_File (Index), Op.Profile.Font_Bytes, Result);
         if Result = Resource_Limit_Exceeded then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
         elsif Result /= Success then
            Fail (Diag.Font_Unsupported, Unsupported_Feature);
            return;
         end if;
         Length := File.Length;
         declare
            Data   : Byte_Array (1 .. Natural (Length));
            Offset : Byte_Count := 0;
         begin
            while Offset < Length loop
               declare
                  Chunk : constant Byte_Count := Byte_Count'Min (Length - Offset, Sources.Max_Read);
               begin
                  File.Read_At (Offset, Data (Natural (Offset) + 1 .. Natural (Offset + Chunk)), Result);
                  if Result /= Success then
                     File.Close;
                     Fail (Diag.Font_Unsupported, Unsupported_Feature);
                     return;
                  end if;
                  Offset := Offset + Chunk;
               end;
            end loop;
            File.Close;
            Load_Program (Data, Bare_CFF => False);
         end;
         if Result = Success then
            Item.Substitute := True;
            Op.Messages.Add (Diag.Font_Substituted_Note, Diag.Warning);
            Op.Messages.Flag (Diag.Font_Substituted);
         end if;
      end Load_Substitute;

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
            --  An embedded Type 1 (PFA/PFB) program: not interpreted.
            Embedded := True;
            Fail (Diag.Font_Unsupported, Unsupported_Feature);
         end if;
      end Load_Descriptor_Program;

      ------------------------------------------------------------------
      --  Simple fonts

      procedure Load_Simple is
         Base_Font  : constant Objects.Object := Get (Dictionary, "BaseFont");
         Descriptor : constant Objects.Object := Get (Dictionary, "FontDescriptor");
         Name       : constant String :=
           (if Objects.Kind (Base_Font) = Objects.Name_Object then Without_Subset (Objects.Name_Text (Base_Font))
            else "");
         Standard   : constant Natural := Standard_Index (Name);
         Flags      : Long_Long_Integer := 0;
         Embedded   : Boolean;
         type Name_Text_Array is array (Byte) of String (1 .. 64);
         Code_Names : Name_Text_Array := [others => [others => ' ']];
         Name_Sizes : array (Byte) of Natural := [others => 0];
         Base       : Encodings.Base_Encoding := Encodings.Standard;
         Has_Base   : Boolean := False;   --  an encoding (base or Differences) names glyphs
         Builtin    : Boolean := False;   --  the program's built-in encoding is the base

         function Code_Name (C : Byte) return String is (Code_Names (C) (1 .. Name_Sizes (C)));

         procedure Set_Name (C : Byte; Text : String) is
            N : constant Natural := Natural'Min (Text'Length, 64);
         begin
            Code_Names (C) (1 .. N) := Text (Text'First .. Text'First + N - 1);
            Name_Sizes (C) := N;
         end Set_Name;

         Symbolic : Boolean;
      begin
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Descriptor) = Objects.Dictionary_Object then
            declare
               F : constant Objects.Object := Get (Descriptor, "Flags");
            begin
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (F) = Objects.Integer_Object then
                  Flags := Objects.Integer_Value (F);
               end if;
            end;
         end if;
         Symbolic := (Flags / 4) mod 2 = 1;
         Load_Descriptor_Program (Descriptor, Composite => False, Embedded => Embedded);
         if Result = Unsupported_Feature and then Embedded and then Standard /= 0 then
            --  An embedded Type 1 program of a standard font: its substitute.
            Op.Messages.Add (Diag.Font_Unsupported, Diag.Warning);
            Result := Success;
            Embedded := False;
         end if;
         if Result /= Success then
            return;
         end if;
         if not Embedded then
            if Standard /= 0 then
               Load_Substitute (Standard);
            else
               --  A deterministic substitute from the descriptor: fixed pitch
               --  (flag 1) Courier, serif (flag 2) Times, else Helvetica;
               --  bold by name or weight, italic by flag 7 or name.
               declare
                  Weight : constant Objects.Object := Get (Descriptor, "FontWeight");
                  Bold   : constant Boolean :=
                    Contains (Name, "Bold") or else Contains (Name, "Black") or else Contains (Name, "Heavy")
                    or else Number (Weight, 400.0) >= 600.0 or else (Flags / 262_144) mod 2 = 1;
                  Italic : constant Boolean :=
                    (Flags / 64) mod 2 = 1 or else Contains (Name, "Italic") or else Contains (Name, "Oblique");
                  Family : constant Natural :=
                    (if Flags mod 2 = 1 then 0 elsif (Flags / 2) mod 2 = 1 then 2 else 1);
               begin
                  if Result /= Success then
                     return;
                  end if;
                  Load_Substitute (Standard_Of (Family, (if Bold then 1 else 0) + (if Italic then 2 else 0)));
               end;
            end if;
            if Result /= Success then
               return;
            end if;
         end if;
         --  The encoding.
         declare
            Enc : constant Objects.Object := Get (Dictionary, "Encoding");
            Diffs : Objects.Object := Objects.Null_Value;
         begin
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Enc) = Objects.Name_Object then
               Has_Base := Encodings.From_Name (Objects.Name_Text (Enc), Base);
               if not Has_Base then
                  Op.Messages.Add (Diag.Font_Invalid, Diag.Warning);
               end if;
            elsif Objects.Kind (Enc) = Objects.Dictionary_Object then
               declare
                  B : constant Objects.Object := Get (Enc, "BaseEncoding");
               begin
                  if Result /= Success then
                     return;
                  end if;
                  if Objects.Kind (B) = Objects.Name_Object then
                     Has_Base := Encodings.From_Name (Objects.Name_Text (B), Base);
                  end if;
                  Diffs := Get (Enc, "Differences");
                  if Result /= Success then
                     return;
                  end if;
               end;
            elsif not Objects.Is_Null (Enc) then
               Fail (Diag.Font_Invalid);
               return;
            end if;
            if not Has_Base then
               --  The font's own encoding: a CFF program's built-in one; a
               --  substitute's standard one (Symbol and ZapfDingbats their
               --  own); StandardEncoding for a nonsymbolic TrueType font.
               if Item.Substitute or else Item.Kind = No_Program then
                  Base := (if Standard = 13 then Encodings.Symbol_Builtin
                           elsif Standard = 14 then Encodings.Zapf_Dingbats_Builtin else Encodings.Standard);
                  Has_Base := True;
               elsif Item.Kind = CFF_Program and then TF.CFF_Encoding (Item.Program.Face) /= TF.No_Encoding then
                  Builtin := True;
               elsif Item.Kind = TrueType_Program and then not Symbolic then
                  Base := Encodings.Standard;
                  Has_Base := True;
               end if;
            end if;
            if Has_Base then
               for C in Byte loop
                  Set_Name (C, Encodings.Glyph_Name (Base, C));
               end loop;
            end if;
            if Objects.Kind (Diffs) = Objects.Array_Object then
               declare
                  Code : Long_Long_Integer := -1;
               begin
                  for K in 1 .. Objects.Length (Diffs) loop
                     declare
                        E : constant Objects.Object := Objects.Element (Diffs, K);
                     begin
                        if Objects.Kind (E) = Objects.Integer_Object then
                           Code := Objects.Integer_Value (E);
                        elsif Objects.Kind (E) = Objects.Name_Object and then Code in 0 .. 255 then
                           Set_Name (Byte (Code), Objects.Name_Text (E));
                           Code := Code + 1;
                        else
                           Fail (Diag.Font_Invalid);
                           return;
                        end if;
                     end;
                  end loop;
               end;
            elsif not Objects.Is_Null (Diffs) then
               Fail (Diag.Font_Invalid);
               return;
            end if;
         end;
         --  Glyph selection.
         declare
            Face   : TF.Font renames Item.Program.Face;
            Win    : constant Natural := (if Item.Kind = TrueType_Program then Find_Subtable (Face, 3, 1) else 0);
            Mac    : constant Natural := (if Item.Kind = TrueType_Program then Find_Subtable (Face, 1, 0) else 0);
            Sym    : constant Natural := (if Item.Kind = TrueType_Program then Find_Subtable (Face, 3, 0) else 0);
            Uni    : constant Natural := (if Item.Kind = CFF_Program and then not TF.Is_Bare_CFF (Face)
                                          then Find_Subtable (Face, 3, 1) else 0);
            G      : Natural;
         begin
            for C in Byte loop
               G := 0;
               declare
                  N : constant String := Code_Name (C);
                  U : constant Integer := (if N'Length > 0 then Glyph_Names.Single_Scalar (N) else -1);
               begin
                  Item.Unicode (C) := U;
                  case Item.Kind is
                     when CFF_Program =>
                        if N'Length > 0 then
                           if not TF.Glyph_Of_Name (Face, N, G) then
                              G := 0;
                              if Uni /= 0 and then U >= 0 then
                                 G := Cmap_Lookup (Face, Uni, U);
                              end if;
                           end if;
                        elsif Builtin then
                           if not TF.Glyph_Of_Code (Face, Natural (C), G) then
                              G := 0;
                           end if;
                        end if;
                     when TrueType_Program =>
                        if not Symbolic and then Win /= 0 and then N'Length > 0 and then U >= 0 then
                           G := Cmap_Lookup (Face, Win, U);
                        elsif not Symbolic and then Mac /= 0 and then N'Length > 0 then
                           declare
                              Mac_Code : Byte;
                           begin
                              if Encodings.Mac_OS_Roman_Code (N, Mac_Code) then
                                 G := Cmap_Lookup (Face, Mac, Natural (Mac_Code));
                              end if;
                           end;
                        end if;
                        if G = 0 and then Sym /= 0 then
                           for Prefix of Symbol_Prefixes loop
                              G := Cmap_Lookup (Face, Sym, Prefix + Natural (C));
                              exit when G /= 0;
                           end loop;
                        end if;
                        if G = 0 and then Mac /= 0 and then (Symbolic or else N'Length = 0) then
                           G := Cmap_Lookup (Face, Mac, Natural (C));
                        end if;
                        if G = 0 and then Win /= 0 and then Symbolic and then N'Length > 0 and then U >= 0 then
                           G := Cmap_Lookup (Face, Win, U);
                        end if;
                        if Item.No_Cmap then
                           G := Natural (C);   --  no cmap: the code is the glyph
                        end if;
                     when No_Program =>
                        null;
                  end case;
               end;
               Item.Glyphs (C) := G;
               Item.Mapped (C) := G /= 0 and then G < TF.Num_Glyphs (Face);
            end loop;
         end;
         --  Widths.
         declare
            Widths  : constant Objects.Object := Get (Dictionary, "Widths");
            First   : constant Objects.Object := Get (Dictionary, "FirstChar");
            Missing : constant Long_Float :=
              Number ((if Objects.Kind (Descriptor) = Objects.Dictionary_Object then Get (Descriptor, "MissingWidth")
                       else Objects.Null_Value), 0.0);
         begin
            if Result /= Success then
               return;
            end if;
            for C in Byte loop
               Item.Widths (C) := Missing;
               if Objects.Kind (Widths) /= Objects.Array_Object then
                  if Standard /= 0 and then Name_Sizes (C) > 0 then
                     declare
                        W : constant Long_Float := Standard_Width (Standard, Code_Name (C));
                     begin
                        if W >= 0.0 then
                           Item.Widths (C) := W;
                        end if;
                     end;
                  elsif Item.Mapped (C) then
                     Item.Widths (C) :=
                       Long_Float (TF.Advance_Width (Item.Program.Face, Item.Glyphs (C))) * 1000.0
                       / Long_Float (TF.Units_Per_Em (Item.Program.Face));
                  end if;
               end if;
            end loop;
            if Objects.Kind (Widths) = Objects.Array_Object then
               if Objects.Kind (First) /= Objects.Integer_Object or else Objects.Integer_Value (First) not in 0 .. 255
               then
                  Fail (Diag.Font_Invalid);
                  return;
               end if;
               for K in 1 .. Objects.Length (Widths) loop
                  declare
                     Code : constant Long_Long_Integer := Objects.Integer_Value (First) + Long_Long_Integer (K) - 1;
                     W    : Objects.Object;
                  begin
                     exit when Code > 255;
                     Walk.Direct (Objects.Element (Widths, K), W, Result);
                     if Result /= Success then
                        return;
                     end if;
                     if not Objects.Is_Number (W) then
                        Fail (Diag.Font_Invalid);
                        return;
                     end if;
                     Item.Widths (Byte (Code)) := Objects.Number_Value (W);
                  end;
               end loop;
            end if;
         end;
         Item.Loaded := True;
         Result := Success;
      end Load_Simple;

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
         Result := Success;
         if Objects.Is_Null (Value) then
            return;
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

      procedure Load_Composite is
         Descendants : constant Objects.Object := Get (Dictionary, "DescendantFonts");
         CID_Font    : Objects.Object;
         Descriptor  : Objects.Object;
         Embedded    : Boolean;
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
            Load_Descriptor_Program (Descriptor, Composite => True, Embedded => Embedded);
            if Result /= Success then
               return;
            elsif not Embedded then
               --  No CID-keyed substitutes are bundled.
               Fail (Diag.Font_Unsupported, Unsupported_Feature);
               return;
            end if;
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
         Load_Simple;
      elsif Objects.Is_Name (Sub, "Type0") then
         Load_Composite;
      elsif Objects.Is_Name (Sub, "Type3") then
         Fail (Diag.Font_Unsupported, Unsupported_Feature);
      else
         Fail (Diag.Font_Invalid);
      end if;
   end Load;

   ---------------------------------------------------------------------------
   --  Codes and glyphs

   function Find_Width (List : Width_Vectors.Vector; CID : Natural) return Natural is
   begin
      --  The last range holding CID wins (a later W entry overrides).
      for K in reverse 1 .. Natural (List.Length) loop
         if CID in List (K).First .. List (K).Last then
            return K;
         end if;
      end loop;
      return 0;
   end Find_Width;

   function Find_Vertical (List : Vertical_Vectors.Vector; CID : Natural) return Natural is
   begin
      for K in reverse 1 .. Natural (List.Length) loop
         if CID in List (K).First .. List (K).Last then
            return K;
         end if;
      end loop;
      return 0;
   end Find_Vertical;

   procedure Next
     (Item     : Font;
      Bytes    : Byte_Array;
      Position : in out Natural;
      Glyph    : out Glyph_Code)
   is
   begin
      Glyph := (others => <>);
      if not Item.Composite then
         declare
            C : constant Byte := Bytes (Position);
         begin
            Position := Position + 1;
            Glyph.Code := Interfaces.Unsigned_32 (C);
            Glyph.Length := 1;
            Glyph.Glyph := Item.Glyphs (C);
            Glyph.Found := Item.Mapped (C);
            Glyph.Width := Item.Widths (C);
            Glyph.Unicode := Item.Unicode (C);
         end;
         return;
      end if;
      declare
         Matched : Boolean;
         CID     : Natural;
         G       : Natural := 0;
         Found   : Boolean;
      begin
         CMaps.Next_Code (Item.Encoding, Bytes, Position, Glyph.Code, Glyph.Length, Matched);
         Found := Matched and then CMaps.Lookup_CID (Item.Encoding, Glyph.Code, Glyph.Length, CID);
         if not Matched then
            CID := 0;
         end if;
         if Item.CID_Keyed then
            if not TF.Glyph_Of_CID (Item.Program.Face, CID, G) then
               G := 0;
            end if;
         elsif Item.Kind = TrueType_Program and then not Item.Identity_GID then
            G := (if CID < Natural (Item.CID_To_GID.Length) then Item.CID_To_GID (CID) else 0);
         else
            G := CID;
         end if;
         Glyph.Glyph := G;
         Glyph.Found := Found and then G /= 0 and then G < TF.Num_Glyphs (Item.Program.Face);
         declare
            K : constant Natural := Find_Width (Item.W, CID);
            V : constant Natural := Find_Vertical (Item.W2, CID);
         begin
            Glyph.Width := (if K /= 0 then Item.W (K).Width else Item.Default_Width);
            if V /= 0 then
               Glyph.Vertical_Advance := Item.W2 (V).W1;
               Glyph.Origin_X := Item.W2 (V).Vx;
               Glyph.Origin_Y := Item.W2 (V).Vy;
            else
               Glyph.Vertical_Advance := Item.DW2_W1;
               Glyph.Origin_X := Glyph.Width / 2.0;
               Glyph.Origin_Y := Item.DW2_Vy;
            end if;
         end;
      end;
   end Next;

   procedure Outline
     (Item      : Font;
      Glyph     : Natural;
      Placement : Geometry.Matrix;
      Budget    : in out Natural;
      Emit      : not null access procedure (Segment : Display_Commands.Segment);
      Outcome   : out Outline_Result)
   is
      M       : constant Geometry.Matrix := Geometry.Multiply (Item.Matrix, Placement);
      Last    : Geometry.Point := (0.0, 0.0);
      Status  : TF.Outline_Status;

      function P (Value : TF.Outline_Point) return Geometry.Point is ((Value.X, Value.Y));

      procedure Step (Segment : TF.Outline_Segment) is
      begin
         case Segment.Kind is
            when TF.Move_To =>
               Emit ((Kind => DC.Move_To, P1 => P (Segment.To), others => <>));
            when TF.Line_To =>
               Emit ((Kind => DC.Line_To, P1 => P (Segment.To), others => <>));
            when TF.Quadratic_To =>
               --  The cubic with the same curve: controls 2/3 of the way to the quadratic's.
               declare
                  Q  : constant Geometry.Point := P (Segment.Control_1);
                  E  : constant Geometry.Point := P (Segment.To);
               begin
                  Emit ((Kind => DC.Curve_To,
                         P1 => (Last.X + 2.0 / 3.0 * (Q.X - Last.X), Last.Y + 2.0 / 3.0 * (Q.Y - Last.Y)),
                         P2 => (E.X + 2.0 / 3.0 * (Q.X - E.X), E.Y + 2.0 / 3.0 * (Q.Y - E.Y)),
                         P3 => E));
               end;
            when TF.Cubic_To =>
               Emit ((Kind => DC.Curve_To, P1 => P (Segment.Control_1), P2 => P (Segment.Control_2),
                      P3 => P (Segment.To)));
            when TF.Close_Path =>
               Emit ((Kind => DC.Close_Path, others => <>));
         end case;
         if Segment.Kind /= TF.Close_Path then
            Last := P (Segment.To);
         end if;
      end Step;
   begin
      TF.Glyph_Outline (Item.Program.Face, Glyph, Budget, Step'Access, Status, Item.Bounds,
                        (M.A, M.B, M.C, M.D, M.E, M.F));
      Outcome := (case Status is
                     when TF.Outline_Complete => Complete,
                     when TF.Outline_No_Such_Glyph => Missing,
                     when TF.Outline_Budget_Exhausted => Budget_Exhausted,
                     when TF.Outline_Limit_Exceeded => Limit_Exceeded,
                     when TF.Outline_Malformed => Malformed);
   end Outline;

end Pdflib.Internal.Fonts;
