separate (Pdflib.Internal.Fonts.Load)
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

   --  The descriptor's /Flags, when it is an integer.
   procedure Read_Flags is
   begin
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
   end Read_Flags;

   --  A Type 3 font's /FontMatrix: six bounded numbers, invertible on its axes.
   procedure Load_Type3_Matrix is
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
   end Load_Type3_Matrix;

   --  A Type 3 font: glyphs are content streams, run by the content compiler.
   procedure Load_Type3 is
   begin
      Item.Kind := Type3_Program;
      Embedded := True;
      Load_Type3_Matrix;
      if Result /= Success then
         return;
      end if;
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
   end Load_Type3;

   --  The descriptor's embedded program; one that cannot be drawn leaves a standard font to its
   --  substitute and any other font without a program.
   procedure Load_Embedded_Program is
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
   end Load_Embedded_Program;

   --  The substitute of a font without an embedded program.
   procedure Load_Fallback is
   begin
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
   end Load_Fallback;

   --  The base encoding named by /Encoding (a name, or a dictionary's /BaseEncoding), and a dictionary's
   --  /Differences in Diffs.
   procedure Read_Encoding (Enc : Objects.Object; Diffs : in out Objects.Object) is
   begin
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
         end;
      elsif not Objects.Is_Null (Enc) then
         Fail (Diag.Font_Invalid);
      end if;
   end Read_Encoding;

   --  The font's own encoding: a CFF program's built-in one; a
   --  substitute's standard one (Symbol and ZapfDingbats their
   --  own); StandardEncoding for a nonsymbolic TrueType font.
   procedure Default_Base is
   begin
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
   end Default_Base;

   --  The glyph names of /Differences.
   procedure Apply_Differences (Diffs : Objects.Object) is
   begin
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
      end if;
   end Apply_Differences;

   --  The encoding: the glyph name of each code.
   procedure Load_Code_Names is
      Enc : constant Objects.Object := Get (Dictionary, "Encoding");
      Diffs : Objects.Object := Objects.Null_Value;
   begin
      if Result /= Success then
         return;
      end if;
      Read_Encoding (Enc, Diffs);
      if Result /= Success then
         return;
      end if;
      if not Has_Base then
         Default_Base;
      end if;
      if Has_Base then
         for C in Byte loop
            Set_Name (C, Encodings.Glyph_Name (Base, C));
         end loop;
      end if;
      Apply_Differences (Diffs);
   end Load_Code_Names;

   --  Glyph selection: each code's glyph, text and whether it is drawn.
   procedure Select_Glyphs is
      Face   : TF.Font renames Item.Program.Face;
      Sfnt   : constant Boolean := Item.Kind in TrueType_Program | Bitmap_Program;
      Win    : constant Natural := (if Sfnt then Find_Subtable (Face, 3, 1) else 0);
      Mac    : constant Natural := (if Sfnt then Find_Subtable (Face, 1, 0) else 0);
      Sym    : constant Natural := (if Sfnt then Find_Subtable (Face, 3, 0) else 0);
      Uni    : constant Natural := (if Item.Kind = CFF_Program and then not TF.Is_Bare_CFF (Face)
                                    then Find_Subtable (Face, 3, 1) else 0);
      Procs  : constant Objects.Object :=
        (if Item.Kind = Type3_Program then Get (Dictionary, "CharProcs") else Objects.Null_Value);

      --  The glyph of a CFF or Type 1 program for code C, named N (scalar U).
      procedure Outline_Glyph (C : Byte; N : String; U : Integer; G : in out Natural) is
      begin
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
      end Outline_Glyph;

      --  The glyph of a named code of a nonsymbolic sfnt font, by the Unicode cmap or the Mac Roman one.
      function Named_Sfnt_Glyph (N : String; U : Integer) return Natural is
      begin
         if Win /= 0 and then U >= 0 then
            return Cmap_Lookup (Face, Win, U);
         elsif Mac /= 0 then
            declare
               Mac_Code : Byte;
            begin
               if Encodings.Mac_OS_Roman_Code (N, Mac_Code) then
                  return Cmap_Lookup (Face, Mac, Natural (Mac_Code));
               end if;
            end;
         end if;
         return 0;
      end Named_Sfnt_Glyph;

      --  The glyph of code C in the (3,0) cmap, at the code or in a private-use page.
      function Symbol_Glyph (C : Byte) return Natural is
         G : Natural := 0;
      begin
         for Prefix of Symbol_Prefixes loop
            G := Cmap_Lookup (Face, Sym, Prefix + Natural (C));
            exit when G /= 0;
         end loop;
         return G;
      end Symbol_Glyph;

      --  The glyph of a TrueType or bitmap program for code C, named N (scalar U).
      procedure Sfnt_Glyph (C : Byte; N : String; U : Integer; G : in out Natural) is
      begin
         if not Symbolic and then N'Length > 0 then
            G := Named_Sfnt_Glyph (N, U);
         end if;
         if G = 0 and then Sym /= 0 then
            G := Symbol_Glyph (C);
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
      end Sfnt_Glyph;

      --  The code's glyph is the procedure its name N selects in /CharProcs.
      procedure Type3_Procedure (C : Byte; N : String) is
      begin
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
      end Type3_Procedure;

      --  Whether code C, of glyph G, is drawn.
      function Is_Mapped (C : Byte; G : Natural) return Boolean is
        (case Item.Kind is
            when Type3_Program => not Objects.Is_Null (Item.Procedures (C)),
            when No_Program => False,
            when TrueType_Program | CFF_Program | Type1_Program | Bitmap_Program =>
               G /= 0 and then G < TF.Num_Glyphs (Face));

      --  Code C's glyph, text and whether it is drawn.
      procedure Select_Glyph (C : Byte) is
         G : Natural := 0;
         N : constant String := Code_Name (C);
         U : constant Integer := (if N'Length > 0 then Glyph_Names.Single_Scalar (N) else -1);
      begin
         if N'Length > 0 then
            Glyph_Names.To_Unicode (N, Item.Names (C).Values, Item.Names (C).Count);
         end if;
         case Item.Kind is
            when CFF_Program | Type1_Program => Outline_Glyph (C, N, U, G);
            when TrueType_Program | Bitmap_Program => Sfnt_Glyph (C, N, U, G);
            when Type3_Program => Type3_Procedure (C, N);
            when No_Program => null;
         end case;
         if Result /= Success then
            return;
         end if;
         Item.Glyphs (C) := G;
         Item.Mapped (C) := Is_Mapped (C, G);
         if Item.Kind = Type3_Program then
            Item.Glyphs (C) := Natural (C);   --  the glyph is named by its code
         end if;
      end Select_Glyph;
   begin
      if Result /= Success then
         return;
      elsif Item.Kind = Type3_Program and then Objects.Kind (Procs) /= Objects.Dictionary_Object then
         Fail (Diag.Font_Invalid);   --  /CharProcs is required
         return;
      end if;
      for C in Byte loop
         Select_Glyph (C);
         exit when Result /= Success;
      end loop;
   end Select_Glyphs;

   --  The width of code C without /Widths: a standard font's metric, else the program's advance.
   procedure Default_Width (C : Byte) is
   begin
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
   end Default_Width;

   --  The /Widths array from /FirstChar.
   procedure Explicit_Widths (Widths, First : Objects.Object) is
   begin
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
   end Explicit_Widths;

   --  The extent of a Type 3 font from /FontBBox, in glyph space.
   procedure Type3_Extent is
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
   end Type3_Extent;

   --  Widths, and a Type 3 font's extent.
   procedure Load_Widths is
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
            Default_Width (C);
         end if;
      end loop;
      if Objects.Kind (Widths) = Objects.Array_Object then
         Explicit_Widths (Widths, First);
         if Result /= Success then
            return;
         end if;
      end if;
      if Type3 then
         Type3_Extent;
      end if;
   end Load_Widths;

   --  The program's cmap gives text only to codes without a name.
   procedure Load_Text_Fallback is
   begin
      if not Item.Has_To_Unicode
        and then (for some C in Byte => Item.Mapped (C) and then Item.Names (C).Count = 0)
      then
         Load_Inverse;
      end if;
   end Load_Text_Fallback;
begin
   if Result /= Success then
      return;
   end if;
   Read_Flags;
   if Result /= Success then
      return;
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
      Load_Type3;
   else
      Load_Embedded_Program;
   end if;
   if Result /= Success then
      return;
   end if;
   if not Embedded then
      Load_Fallback;
      if Result /= Success then
         return;
      end if;
   end if;
   Load_Code_Names;
   if Result /= Success then
      return;
   end if;
   Select_Glyphs;
   if Result /= Success then
      return;
   end if;
   Load_Widths;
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
   Item.Loaded := True;
   Result := Success;
end Load_Simple;
