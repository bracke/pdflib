separate (Pdflib.Testing.Font_Builder)
function PNG
  (Width, Height, Colour_Type, Depth : Natural; Samples : Sample_Array; Palette : String := "";
   Transparency : String := ""; Interlaced : Boolean := False; Filter : Natural := 0;
   Extra : String := "") return String
is
   type Pass is record
      X0, Y0, DX, DY : Natural;
   end record;
   Adam7 : constant array (1 .. 7) of Pass :=
     [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)];
   Channels : constant Natural :=
     (case Colour_Type is when 0 | 3 => 1, when 2 => 3, when 4 => 2, when others => 4);
   Step : constant Natural := Natural'Max (1, Channels * Depth / 8);
   Raw  : Unbounded_String;
   Row_Count : Natural := 0;

   procedure Encode (P : Pass) is
      Columns : constant Natural := (if Width <= P.X0 then 0 else (Width - P.X0 + P.DX - 1) / P.DX);
      Rows    : constant Natural := (if Height <= P.Y0 then 0 else (Height - P.Y0 + P.DY - 1) / P.DY);
      Length  : constant Natural := (Columns * Channels * Depth + 7) / 8;
      Above   : String (1 .. Length) := [others => Character'Val (0)];

      --  Packs the samples of the pass's row Y into Line, Depth bits each.
      procedure Pack (Y : Natural; Line : in out String) is
         Bit : Natural := 0;
      begin
         for X in 0 .. Columns - 1 loop
            for C in 1 .. Channels loop
               declare
                  V : constant Natural :=
                    Samples (((P.Y0 + Y * P.DY) * Width + P.X0 + X * P.DX) * Channels + C);
               begin
                  if Depth = 16 then
                     Line (Bit / 8 + 1) := Character'Val (V / 256);
                     Line (Bit / 8 + 2) := Character'Val (V mod 256);
                  elsif 8 mod Depth = 0 then
                     Line (Bit / 8 + 1) := Character'Val
                       (Character'Pos (Line (Bit / 8 + 1)) + V * 2 ** (8 - Depth - Bit mod 8));
                  end if;   --  other depths are invalid: their rows stay zero
                  Bit := Bit + Depth;
               end;
            end loop;
         end loop;
      end Pack;

      --  Out_Line is Line filtered with PNG filter type Kind against the row Above.
      procedure Apply_Filter (Line : String; Kind : Natural; Out_Line : out String) is
      begin
         for I in 1 .. Length loop
            declare
               L  : constant Natural := (if I > Step then Character'Pos (Line (I - Step)) else 0);
               U  : constant Natural := Character'Pos (Above (I));
               UL : constant Natural := (if I > Step then Character'Pos (Above (I - Step)) else 0);
               E  : constant Integer := L + U - UL;
               PL : constant Natural := abs (E - L);
               PU : constant Natural := abs (E - U);
               PC : constant Natural := abs (E - UL);
               Predicted : constant Natural :=
                 (case Kind is
                     when 1 => L,
                     when 2 => U,
                     when 3 => (L + U) / 2,
                     when 4 => (if PL <= PU and then PL <= PC then L elsif PU <= PC then U else UL),
                     when others => 0);
            begin
               Out_Line (I) := Character'Val ((Character'Pos (Line (I)) - Predicted + 256) mod 256);
            end;
         end loop;
      end Apply_Filter;
   begin
      if Columns = 0 then
         return;
      end if;
      for Y in 0 .. Rows - 1 loop
         declare
            Line : String (1 .. Length) := [others => Character'Val (0)];
            Kind : constant Natural := (if Filter = 5 then Row_Count mod 5 else Filter);
            Out_Line : String (1 .. Length);
         begin
            Pack (Y, Line);
            Apply_Filter (Line, Kind, Out_Line);
            Append (Raw, U8 (Kind) & Out_Line);
            Above := Line;
            Row_Count := Row_Count + 1;
         end;
      end loop;
   end Encode;
begin
   if Interlaced then
      for P of Adam7 loop
         Encode (P);
      end loop;
   else
      Encode ((0, 0, 1, 1));
   end if;
   declare
      Data : constant String := Zlib_Stored (To_String (Raw));
      Half : constant Natural := Data'First + Data'Length / 2;
   begin
      return U8 (137) & "PNG" & U8 (13) & U8 (10) & U8 (26) & U8 (10)
        & Chunk ("IHDR", U32 (Width) & U32 (Height) & U8 (Depth) & U8 (Colour_Type) & U8 (0) & U8 (0)
                 & U8 (if Interlaced then 1 else 0))
        & Extra
        & (if Palette'Length > 0 then Chunk ("PLTE", Palette) else "")
        & (if Transparency'Length > 0 then Chunk ("tRNS", Transparency) else "")
        & Chunk ("IDAT", Data (Data'First .. Half - 1)) & Chunk ("IDAT", Data (Half .. Data'Last))
        & Chunk ("IEND", "");
   end;
end PNG;
