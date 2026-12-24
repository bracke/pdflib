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
      Result         : out Status) is separate;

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
