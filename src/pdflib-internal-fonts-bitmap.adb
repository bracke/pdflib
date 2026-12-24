separate (Pdflib.Internal.Fonts)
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

   --  A colour glyph: a PNG (CBDT, sbix), JPEG or TIFF (sbix) within the font, decoded here.
   procedure Decode_Colour (Colour : TF.Colour_Bitmap) is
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
   end Decode_Colour;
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
         Decode_Colour (Colour);
         return;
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
