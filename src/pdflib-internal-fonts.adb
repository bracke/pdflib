with Ada.Characters.Handling;
with Ada.Strings.Unbounded;
with Ada.Streams;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Encodings;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Images;
with Pdflib.Internal.Glyph_Pictures;
with Pdflib.Internal.PNG;
with Pdflib.Internal.Sources;
with Pdflib.Internal.Standard_Font_Data;

package body Pdflib.Internal.Fonts is

   --  How many /ToUnicode entries the script of a font of another ordering
   --  is judged from (SPECIFICATION D31).
   Script_Entries : constant := 4_096;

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

   function Language_Key
     (Item : Font; Language : Font_Substitutes.Language_Choice) return Font_Substitutes.Language_Choice
   is
      use type Font_Substitutes.Collection;
      Hong_Kong : constant Boolean :=
        Language.Found and then Language.Item = Font_Substitutes.CNS1 and then Language.Hong_Kong;
   begin
      case Item.Language_Use is
         when Independent =>
            return Font_Substitutes.No_Language;
         when By_Region =>
            return (Found => False, Item => Font_Substitutes.Japan1, Hong_Kong => Hong_Kong);
         when By_Language =>
            return (if Language.Found
                    then (Found => True, Item => Language.Item, Hong_Kong => Hong_Kong and then Vertical (Item))
                    else Font_Substitutes.No_Language);
      end case;
   end Language_Key;

   function Is_Composite (Item : Font) return Boolean is (Item.Composite);

   function Has_Program (Item : Font) return Boolean is (Item.Kind /= No_Program);

   function Missing_Program (Item : Font) return Diag.Code is (Item.Reason);

   function Is_Type3 (Item : Font) return Boolean is (Item.Kind = Type3_Program);

   function Is_Bitmap (Item : Font) return Boolean is (Item.Kind = Bitmap_Program);

   function Procedure_Of (Item : Font; Code : Natural) return Objects.Object is (Item.Procedures (Byte (Code)));

   function Type3_Resources (Item : Font) return Objects.Object is (Item.Resources);

   function Font_Matrix (Item : Font) return Geometry.Matrix is (Item.Matrix);

   function Ascent (Item : Font) return Long_Float is (Item.Ascent_Value);

   function Descent (Item : Font) return Long_Float is (Item.Descent_Value);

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

   --  Inverts the Unicode cmap subtable Sub of F: Inverse (G) becomes the
   --  one scalar mapping to glyph G, -1 when none does and -2 when several
   --  do. At most Limit codes are read; False when the subtable is larger
   --  or malformed (Inverse is then empty).
   function Invert (F : TF.Font; Sub : Natural; Limit : Natural; Inverse : out Integer_Vectors.Vector)
                    return Boolean
   is
      Glyph_Count : constant Natural := TF.Num_Glyphs (F);
      Read        : Natural := 0;
      Format      : constant Natural := TF.U16 (F, Sub);

      function Note (Code, G : Natural) return Boolean is
      begin
         Read := Read + 1;
         if Read > Limit then
            return False;
         end if;
         if G /= 0 and then G < Glyph_Count and then Code not in 16#D800# .. 16#DFFF# and then Code <= 16#10FFFF# then
            declare
               Old : constant Integer := Inverse (G);
            begin
               Inverse (G) := (if Old = -1 or else Old = Code then Code else -2);
            end;
         end if;
         return True;
      end Note;
   begin
      Inverse := Integer_Vectors.To_Vector (-1, Ada.Containers.Count_Type (Glyph_Count));
      case Format is
         when 4 =>
            if not TF.Has_Bytes (F, Sub, 14) then
               Inverse.Clear;
               return False;
            end if;
            declare
               Seg_X2 : constant Natural := TF.U16 (F, Sub + 6);
               Ends   : constant Natural := Sub + 14;
               Starts : constant Natural := Ends + Seg_X2 + 2;
               Deltas : constant Natural := Starts + Seg_X2;
               Ranges : constant Natural := Deltas + Seg_X2;
            begin
               if Seg_X2 mod 2 /= 0 or else not TF.Has_Bytes (F, Ends, 4 * Seg_X2 + 2) then
                  Inverse.Clear;
                  return False;
               end if;
               for S in 0 .. Seg_X2 / 2 - 1 loop
                  declare
                     First       : constant Natural := TF.U16 (F, Starts + 2 * S);
                     Last        : constant Natural := TF.U16 (F, Ends + 2 * S);
                     Delta_Value : constant Natural := TF.U16 (F, Deltas + 2 * S);
                     Offset      : constant Natural := TF.U16 (F, Ranges + 2 * S);
                     G           : Natural;
                  begin
                     for Code in First .. Natural'Min (Last, 16#FFFE#) loop
                        if Offset = 0 then
                           G := (Code + Delta_Value) mod 65_536;
                        else
                           declare
                              Address : constant Natural := Ranges + 2 * S + Offset + 2 * (Code - First);
                           begin
                              G := (if TF.Has_Bytes (F, Address, 2) then TF.U16 (F, Address) else 0);
                              G := (if G = 0 then 0 else (G + Delta_Value) mod 65_536);
                           end;
                        end if;
                        if not Note (Code, G) then
                           Inverse.Clear;
                           return False;
                        end if;
                     end loop;
                  end;
               end loop;
            end;
         when 12 =>
            if not TF.Has_Bytes (F, Sub, 16) or else TF.U16 (F, Sub + 12) /= 0 then
               Inverse.Clear;
               return False;
            end if;
            for Group in 0 .. TF.U16 (F, Sub + 14) - 1 loop
               declare
                  Rec : constant Natural := Sub + 16 + 12 * Group;
               begin
                  if not TF.Has_Bytes (F, Rec, 12) or else TF.U16 (F, Rec) >= 32_768
                    or else TF.U16 (F, Rec + 4) >= 32_768 or else TF.U16 (F, Rec + 8) >= 32_768
                    or else U32 (F, Rec + 4) < U32 (F, Rec)
                    or else U32 (F, Rec + 4) - U32 (F, Rec) >= Limit
                  then
                     Inverse.Clear;
                     return False;
                  end if;
                  for Code in U32 (F, Rec) .. U32 (F, Rec + 4) loop
                     if not Note (Code, U32 (F, Rec + 8) + (Code - U32 (F, Rec))) then
                        Inverse.Clear;
                        return False;
                     end if;
                  end loop;
               end;
            end loop;
         when others =>
            Inverse.Clear;
            return False;
      end case;
      return True;
   end Invert;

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

      procedure Load_Simple (Type3 : Boolean) is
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
         Load_Extent (Descriptor);
         if Result /= Success then
            return;
         end if;
         if Standard /= 0 then
            Item.Ascent_Value := Long_Float (SFD.Fonts (Standard).Ascent);
            Item.Descent_Value := Long_Float (SFD.Fonts (Standard).Descent);
         end if;
         if Type3 then
            --  Glyphs are content streams, run by the content compiler.
            Item.Kind := Type3_Program;
            Embedded := True;
            declare
               M : constant Objects.Object := Get (Dictionary, "FontMatrix");
               V : array (1 .. 6) of Long_Float;
            begin
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (M) /= Objects.Array_Object or else Objects.Length (M) /= 6 then
                  Fail (Diag.Font_Invalid);
                  return;
               end if;
               for K in 1 .. 6 loop
                  declare
                     E : Objects.Object;
                  begin
                     Walk.Direct (Objects.Element (M, K), E, Result);
                     if Result /= Success then
                        return;
                     end if;
                     if not Objects.Is_Number (E) or else abs Objects.Number_Value (E) > 1.0E6 then
                        Fail (Diag.Font_Invalid);
                        return;
                     end if;
                     V (K) := Objects.Number_Value (E);
                  end;
               end loop;
               if V (1) = 0.0 or else V (4) = 0.0 then
                  Fail (Diag.Font_Invalid);
                  return;
               end if;
               Item.Matrix := (V (1), V (2), V (3), V (4), V (5), V (6));
            end;
            declare
               R : constant Objects.Object := Get (Dictionary, "Resources");
            begin
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (R) = Objects.Dictionary_Object then
                  Item.Resources := R;
               elsif not Objects.Is_Null (R) then
                  Fail (Diag.Font_Invalid);
                  return;
               end if;
            end;
         else
            declare
               Before : constant Diag.Diagnostic_List := Op.Messages.all;
            begin
               Load_Descriptor_Program (Descriptor, Composite => False, Embedded => Embedded);
               if Result = Unsupported_Feature and then Embedded and then Standard /= 0 then
                  --  An embedded program that cannot be drawn, of a standard font: its substitute.
                  Op.Messages.all := Before;
                  Op.Note (Diag.Font_Unsupported, Diag.Warning);
                  Result := Success;
                  Embedded := False;
               elsif Result = Unsupported_Feature then
                  Without_Program (Before);
               end if;
            end;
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
                  Op.Note (Diag.Font_Invalid, Diag.Warning);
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
               if Type3 then
                  null;   --  only Differences name glyphs
               elsif Item.Substitute or else Item.Kind = No_Program then
                  Base := (if Standard = 13 then Encodings.Symbol_Builtin
                           elsif Standard = 14 then Encodings.Zapf_Dingbats_Builtin else Encodings.Standard);
                  Has_Base := True;
               elsif Item.Kind in CFF_Program | Type1_Program
                 and then TF.CFF_Encoding (Item.Program.Face) /= TF.No_Encoding
               then
                  Builtin := True;   --  a CFF or Type 1 program's built-in encoding
               elsif Item.Kind in TrueType_Program | Bitmap_Program and then not Symbolic then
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
            Sfnt   : constant Boolean := Item.Kind in TrueType_Program | Bitmap_Program;
            Win    : constant Natural := (if Sfnt then Find_Subtable (Face, 3, 1) else 0);
            Mac    : constant Natural := (if Sfnt then Find_Subtable (Face, 1, 0) else 0);
            Sym    : constant Natural := (if Sfnt then Find_Subtable (Face, 3, 0) else 0);
            Uni    : constant Natural := (if Item.Kind = CFF_Program and then not TF.Is_Bare_CFF (Face)
                                          then Find_Subtable (Face, 3, 1) else 0);
            Procs  : constant Objects.Object :=
              (if Item.Kind = Type3_Program then Get (Dictionary, "CharProcs") else Objects.Null_Value);
            G      : Natural;
         begin
            if Result /= Success then
               return;
            elsif Item.Kind = Type3_Program and then Objects.Kind (Procs) /= Objects.Dictionary_Object then
               Fail (Diag.Font_Invalid);   --  /CharProcs is required
               return;
            end if;
            for C in Byte loop
               G := 0;
               declare
                  N : constant String := Code_Name (C);
                  U : constant Integer := (if N'Length > 0 then Glyph_Names.Single_Scalar (N) else -1);
               begin
                  if N'Length > 0 then
                     Glyph_Names.To_Unicode (N, Item.Names (C).Values, Item.Names (C).Count);
                  end if;
                  case Item.Kind is
                     when CFF_Program | Type1_Program =>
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
                           elsif G /= 0 then
                              --  The text of a built-in code: its charset name.
                              Glyph_Names.To_Unicode (TF.Glyph_Name (Face, G), Item.Names (C).Values,
                                                      Item.Names (C).Count);
                           end if;
                        end if;
                     when TrueType_Program | Bitmap_Program =>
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
                     when Type3_Program =>
                        --  The code's glyph is the procedure its name selects in /CharProcs.
                        if N'Length > 0 and then Objects.Kind (Procs) = Objects.Dictionary_Object
                          and then Objects.Has_Key (Procs, N)
                        then
                           declare
                              Raw : constant Objects.Object := Objects.Get (Procs, N);
                           begin
                              if Objects.Kind (Raw) /= Objects.Reference_Object then
                                 Fail (Diag.Font_Invalid);   --  a procedure is a stream, so indirect
                                 return;
                              end if;
                              Item.Procedures (C) := Raw;
                           end;
                        end if;
                     when No_Program =>
                        null;
                  end case;
               end;
               Item.Glyphs (C) := G;
               Item.Mapped (C) :=
                 (case Item.Kind is
                     when Type3_Program => not Objects.Is_Null (Item.Procedures (C)),
                     when No_Program => False,
                     when TrueType_Program | CFF_Program | Type1_Program | Bitmap_Program =>
                        G /= 0 and then G < TF.Num_Glyphs (Face));
               if Item.Kind = Type3_Program then
                  Item.Glyphs (C) := Natural (C);   --  the glyph is named by its code
               end if;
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
                  elsif Item.Mapped (C) and then Item.Kind in TrueType_Program | CFF_Program | Bitmap_Program then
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
                     if not Objects.Is_Number (W) or else abs Objects.Number_Value (W) > 1.0E9 then
                        Fail (Diag.Font_Invalid);
                        return;
                     end if;
                     --  Type3 widths are in glyph space.
                     Item.Widths (Byte (Code)) :=
                       (if Type3 then Objects.Number_Value (W) * Item.Matrix.A * 1000.0 else Objects.Number_Value (W));
                  end;
               end loop;
            end if;
         end;
         if Type3 then
            --  The extent from /FontBBox, in glyph space.
            declare
               Box : constant Objects.Object := Get (Dictionary, "FontBBox");
            begin
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (Box) = Objects.Array_Object and then Objects.Length (Box) = 4
                 and then Objects.Is_Number (Objects.Element (Box, 2))
                 and then Objects.Is_Number (Objects.Element (Box, 4))
               then
                  declare
                     Scale : constant Long_Float := Item.Matrix.D * 1000.0;
                     Low   : constant Long_Float := Objects.Number_Value (Objects.Element (Box, 2)) * Scale;
                     High  : constant Long_Float := Objects.Number_Value (Objects.Element (Box, 4)) * Scale;
                  begin
                     if Long_Float'Max (Low, High) > 0.0 and then Long_Float'Max (Low, High) <= 3_000.0
                       and then Long_Float'Min (Low, High) <= 0.0 and then Long_Float'Min (Low, High) >= -3_000.0
                     then
                        Item.Ascent_Value := Long_Float'Max (Low, High);
                        Item.Descent_Value := Long_Float'Min (Low, High);
                     end if;
                  end;
               end if;
            end;
         end if;
         Load_To_Unicode;
         if Result /= Success then
            return;
         end if;
         --  The program's cmap gives text only to codes without a name.
         if not Item.Has_To_Unicode
           and then (for some C in Byte => Item.Mapped (C) and then Item.Names (C).Count = 0)
         then
            Load_Inverse;
            if Result /= Success then
               return;
            end if;
         end if;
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
         Lower     : constant String := Ada.Characters.Handling.To_Lower (Name);
         Serif     : constant Boolean :=
           (Objects.Kind (Flags) = Objects.Integer_Object and then (Objects.Integer_Value (Flags) / 2) mod 2 = 1)
           or else Contains (Lower, "mincho") or else Contains (Lower, "ming") or else Contains (Lower, "song")
           or else Contains (Lower, "sung") or else Contains (Lower, "batang") or else Contains (Lower, "myungjo")
           or else Contains (Lower, "myeongjo") or else Contains (Lower, "serif") or else Contains (Lower, "simsun")
           or else Contains (Lower, "ryumin") or else Contains (Name, "Min");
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

   --  A CJK substitute's glyph for a code and its CID (SPECIFICATION D31):
   --  the substitute's cmap at the CID's Unicode value from the collection
   --  map, else at the code's /ToUnicode value, else at the code of a
   --  Uni... encoding; only a value of one scalar is looked up. 0 for none.
   function CJK_Glyph (Item : Font; Code : Interfaces.Unsigned_32; Length : CMaps.Code_Length; CID : Natural)
                       return Natural
   is
      use type Interfaces.Unsigned_32;

      --  The glyph of the one scalar in Units (1 .. Count), or 0.
      function Glyph_Of (Units : CMaps.Unit_Array; Count : Natural) return Natural is
         Scalar : Natural;
         G      : Natural;
      begin
         if Count = 1 and then Units (1) not in 16#D800# .. 16#DFFF# then
            Scalar := Natural (Units (1));
         elsif Count = 2 and then Units (1) in 16#D800# .. 16#DBFF# and then Units (2) in 16#DC00# .. 16#DFFF# then
            Scalar := 16#1_0000# + (Natural (Units (1)) - 16#D800#) * 1_024 + (Natural (Units (2)) - 16#DC00#);
         else
            return 0;
         end if;
         if TF.Glyph_Index_Of (Item.Program.Face, Scalar, G) and then G < TF.Num_Glyphs (Item.Program.Face) then
            return G;
         end if;
         return 0;
      end Glyph_Of;

      Units : CMaps.Unit_Array;
      Count : Natural;
      G     : Natural := 0;
   begin
      if (Item.Has_Collection or else Item.Collection_Glyphs) and then CID <= 16#FFFF# then
         CMaps.Lookup_Unicode (Item.Collection, Interfaces.Unsigned_32 (CID), 2, Units, Count);
         G := Glyph_Of (Units, Count);
      end if;
      if G = 0 and then Item.Has_To_Unicode then
         CMaps.Lookup_Unicode (Item.To_Unicode, Code, Length, Units, Count);
         G := Glyph_Of (Units, Count);
      end if;
      if G = 0 and then CMaps.Unicode_Codes (Item.Encoding) and then Length in 2 | 4 then
         Units := [others => 0];
         if Length = 2 then
            Units (1) := Interfaces.Unsigned_16 (Code);
         else
            Units (1) := Interfaces.Unsigned_16 (Interfaces.Shift_Right (Code, 16));
            Units (2) := Interfaces.Unsigned_16 (Code and 16#FFFF#);
         end if;
         G := Glyph_Of (Units, Length / 2);
      end if;
      return G;
   end CJK_Glyph;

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
         if Item.Kind = No_Program then
            G := 0;
         elsif Item.CJK_Substitute then
            G := (if Matched then CJK_Glyph (Item, Glyph.Code, Glyph.Length, CID) else 0);
            --  Vertical writing: the substitute's vertical form (GSUB vrt2 or vert).
            if G /= 0 and then Vertical (Item) then
               G := TF.Vertical_Glyph (Item.Program.Face, G, Item.Vertical_Language);
            end if;
         elsif Item.CID_Keyed then
            if not TF.Glyph_Of_CID (Item.Program.Face, CID, G) then
               G := 0;
            end if;
         elsif Item.Kind in TrueType_Program | Bitmap_Program and then not Item.Identity_GID then
            G := (if CID < Natural (Item.CID_To_GID.Length) then Item.CID_To_GID (CID) else 0);
         else
            G := CID;
         end if;
         Glyph.Glyph := G;
         Glyph.CID := CID;
         Glyph.Found := Found and then Item.Kind /= No_Program and then G /= 0
           and then G < TF.Num_Glyphs (Item.Program.Face);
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
         if Item.CJK_Substitute and then Glyph.Found and then Glyph.Width > 0.0 then
            --  The substitute's advance in thousandths of text space.
            declare
               Advance : constant Long_Float :=
                 Long_Float (TF.Advance_Width (Item.Program.Face, G)) * Item.Matrix.A * 1000.0;
            begin
               if Advance > 0.0 then
                  Glyph.Stretch := Glyph.Width / Advance;
               end if;
            end;
         end if;
      end;
   end Next;

   procedure Map_Text (Item : Font; Glyph : Glyph_Code; Mapping : out Text_Mapping) is
      use type Interfaces.Unsigned_32;

      --  UTF-16 units to scalars; an unpaired surrogate makes the text invalid.
      procedure From_Units (Units : CMaps.Unit_Array; Count : Natural; Source : Text_Source) is
         K : Positive := 1;
      begin
         Mapping := (Source => Source, others => <>);
         while K <= Count loop
            declare
               U : constant Natural := Natural (Units (K));
            begin
               if U in 16#D800# .. 16#DBFF# and then K < Count and then Natural (Units (K + 1)) in 16#DC00# .. 16#DFFF#
               then
                  Mapping.Count := Mapping.Count + 1;
                  Mapping.Scalars (Mapping.Count) :=
                    16#1_0000# + (U - 16#D800#) * 1_024 + (Natural (Units (K + 1)) - 16#DC00#);
                  K := K + 2;
               elsif U in 16#D800# .. 16#DFFF# then
                  Mapping := (Source => Invalid_Text, others => <>);
                  return;
               else
                  Mapping.Count := Mapping.Count + 1;
                  Mapping.Scalars (Mapping.Count) := U;
                  K := K + 1;
               end if;
            end;
         end loop;
      end From_Units;

      Units : CMaps.Unit_Array;
      Count : Natural;
   begin
      Mapping := (others => <>);
      if Item.Has_To_Unicode then
         CMaps.Lookup_Unicode (Item.To_Unicode, Glyph.Code, Glyph.Length, Units, Count);
         if Count > 0 then
            From_Units (Units, Count, From_To_Unicode);
            return;
         end if;
      end if;
      if Item.Composite then
         if CMaps.Unicode_Codes (Item.Encoding) and then Glyph.Length in 2 | 4 then
            Units := [others => 0];
            if Glyph.Length = 2 then
               Units (1) := Interfaces.Unsigned_16 (Glyph.Code);
            else
               Units (1) := Interfaces.Unsigned_16 (Interfaces.Shift_Right (Glyph.Code, 16));
               Units (2) := Interfaces.Unsigned_16 (Glyph.Code and 16#FFFF#);
            end if;
            From_Units (Units, Glyph.Length / 2, From_Unicode_Encoding);
            if Mapping.Source = Invalid_Text or else Mapping.Count /= 1 then
               Mapping := (Source => Invalid_Text, others => <>);   --  a code is one character
            end if;
            return;
         end if;
         if Item.Has_Collection and then Glyph.CID <= 16#FFFF# then
            CMaps.Lookup_Unicode (Item.Collection, Interfaces.Unsigned_32 (Glyph.CID), 2, Units, Count);
            if Count > 0 then
               From_Units (Units, Count, From_Collection);
               return;
            end if;
         end if;
      elsif Item.Names (Byte (Glyph.Code)).Count > 0 then
         declare
            N : Name_Text renames Item.Names (Byte (Glyph.Code));
         begin
            Mapping := (Source => From_Glyph_Name, Count => N.Count, others => <>);
            for K in 1 .. N.Count loop
               Mapping.Scalars (K) := N.Values (K);
            end loop;
         end;
         return;
      end if;
      if Item.Has_Inverse and then Glyph.Found and then Glyph.Glyph < Natural (Item.Inverse.Length)
        and then Item.Inverse (Glyph.Glyph) >= 0
      then
         Mapping := (Source => From_Font_Cmap, Count => 1, others => <>);
         Mapping.Scalars (1) := Item.Inverse (Glyph.Glyph);
      end if;
   end Map_Text;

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
      if Item.Kind not in TrueType_Program | CFF_Program | Type1_Program then
         Outcome := Missing;   --  no outlines: no program, or Type3 procedures
         return;
      end if;
      TF.Glyph_Outline (Item.Program.Face, Glyph, Budget, Step'Access, Status, Item.Bounds,
                        (M.A, M.B, M.C, M.D, M.E, M.F));
      Outcome := (case Status is
                     when TF.Outline_Complete => Complete,
                     when TF.Outline_No_Such_Glyph => Missing,
                     when TF.Outline_Budget_Exhausted => Budget_Exhausted,
                     when TF.Outline_Limit_Exceeded => Limit_Exceeded,
                     when TF.Outline_Malformed => Malformed);
   end Outline;

   procedure Bitmap
     (Item        : in out Font;
      Glyph       : Natural;
      Glyph_Image : out Bitmap_Glyph;
      Outcome     : out Outline_Result;
      Result      : out Status)
   is
      Face    : TF.Font renames Item.Program.Face;
      Op      : constant not null access Budgets.Operation := Item.Program.Op;
      Largest : constant Positive := 65_535;   --  asks for the largest strike holding the glyph
      Found   : Bitmap_Entry;
      None    : Diagnostics.Diagnostic_List;

      use type TF.Colour_Image_Format;
      use type TF.Colour_Bitmap_Source;

      --  Keeps Found for Glyph, and answers with it.
      procedure Keep is
      begin
         Item.Bitmaps.Include (Glyph, Found);
         Glyph_Image := Found.Glyph;
         Outcome := Found.Outcome;
         Result := Success;
      end Keep;
   begin
      Glyph_Image := (others => <>);
      Outcome := Missing;
      Result := Success;
      if Item.Bitmaps.Contains (Glyph) then
         Found := Item.Bitmaps.Element (Glyph);
         Glyph_Image := Found.Glyph;
         Outcome := Found.Outcome;
         return;
      end if;
      declare
         Colour : constant TF.Colour_Bitmap :=
           (if TF.Has_Colour_Bitmaps (Face) then TF.Colour_Bitmap_For (Face, Glyph, Largest, Any_Format => True)
            else (others => <>));
      begin
         if Colour.Format /= TF.No_Colour_Image then
            --  A colour glyph: a PNG (CBDT, sbix), JPEG or TIFF (sbix) within the font, decoded here.
            declare
               Data     : Byte_Array (1 .. Colour.Data_Length);
               Image    : Images.Image_Access;
               Reserved : Byte_Count;
               Before   : constant Diagnostics.Diagnostic_List := Op.Messages.all;
               Ppem     : constant Long_Float := Long_Float (Colour.Ppem);
            begin
               for I in Data'Range loop
                  Data (I) := Byte (TF.Byte_At (Face, Colour.Data_Offset + I - 1));
               end loop;
               case Colour.Format is
                  when TF.Jpeg_Colour_Image =>
                     Glyph_Pictures.Decode (Op.all, Glyph_Pictures.Jpeg_Picture, Data, Image, Reserved, Result);
                  when TF.Tiff_Colour_Image =>
                     Glyph_Pictures.Decode (Op.all, Glyph_Pictures.Tiff_Picture, Data, Image, Reserved, Result);
                  when others =>
                     PNG.Decode (Op.all, Data, Image, Reserved, Result);
               end case;
               if Result = Invalid_Document then
                  Op.Messages.all := Before;   --  reported by the caller as the font's
                  Found.Outcome := Malformed;
                  Keep;
                  return;
               elsif Result = Unsupported_Feature then
                  Op.Messages.all := Before;   --  a picture feature its decoder does not read
                  Result := Success;
                  Found.Outcome := Missing;
                  Keep;
                  return;
               elsif Result /= Success then
                  return;
               end if;
               Item.Program.Reserved := Item.Program.Reserved + Reserved;
               --  The decoded picture's size: a TIFF turned a quarter by its Orientation
               --  tag has its stored width and height (which the font reader reports) swapped.
               Found.Glyph.Width := Long_Float (Image.Width) / Ppem;
               Found.Glyph.Height := Long_Float (Image.Height) / Ppem;
               Found.Glyph.Left := Long_Float (Colour.Bearing_X) / Ppem;
               --  CBDT gives the top edge, sbix the bottom.
               Found.Glyph.Bottom :=
                 (if Colour.Source = TF.Sbix_Source then Long_Float (Colour.Bearing_Y) / Ppem
                  else Long_Float (Colour.Bearing_Y) / Ppem - Found.Glyph.Height);
               Found.Glyph.Image := Image_Cache.Create (Image, None);
               Found.Outcome := Complete;
               Keep;
               return;
            end;
         end if;
      end;
      declare
         Bitmap : constant TF.Coverage_Bitmap :=
           (if TF.Has_Coverage_Bitmaps (Face) then TF.Coverage_Bitmap_For (Face, Glyph, Largest)
            else (others => <>));
      begin
         if not Bitmap.Found then
            Found.Outcome := Missing;
            Keep;
            return;
         end if;
         declare
            Pixels : TF.Coverage_Buffer (0 .. Bitmap.Width * Bitmap.Height - 1);
            Size   : constant Byte_Count := Byte_Count (Pixels'Length);
            Image  : Images.Image_Access;
         begin
            Op.Reserve_Work (Size, Result);
            if Result /= Success then
               Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
               return;
            end if;
            Item.Program.Reserved := Item.Program.Reserved + Size;
            Op.Charge (Size, Result);
            if Result /= Success then
               return;
            end if;
            if not TF.Read_Coverage (Face, Glyph, Bitmap, Pixels) then
               Found.Outcome := Malformed;
               Keep;
               return;
            end if;
            Image := new Images.Image'(Width => Bitmap.Width, Height => Bitmap.Height, Stencil => True,
                                       Interpolate => True, others => <>);
            Image.Alpha := new Byte_Array (1 .. Pixels'Length);
            for I in Pixels'Range loop
               Image.Alpha (I + 1) := Byte (Pixels (I));
            end loop;
            Found.Glyph.Width := Long_Float (Bitmap.Width) / Long_Float (Bitmap.Ppem_X);
            Found.Glyph.Height := Long_Float (Bitmap.Height) / Long_Float (Bitmap.Ppem);
            Found.Glyph.Left := Long_Float (Bitmap.Bearing_X) / Long_Float (Bitmap.Ppem_X);
            Found.Glyph.Bottom := Long_Float (Bitmap.Bearing_Y) / Long_Float (Bitmap.Ppem) - Found.Glyph.Height;
            Found.Glyph.Image := Image_Cache.Create (Image, None);
            Found.Outcome := Complete;
            Keep;
         end;
      end;
   end Bitmap;

end Pdflib.Internal.Fonts;
