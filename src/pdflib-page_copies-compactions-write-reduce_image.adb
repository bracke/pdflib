with Jpeglib.Encoding;
with Jpeglib.Images;
with Jpeglib.Results;
with Jpeglib.Streams;
with Ada.Unchecked_Deallocation;
with Interfaces;
with Pdflib.Internal.Images;

separate (Pdflib.Page_Copies.Compactions.Write)
procedure Reduce_Image (Item : Drawn) is
   package Pictures renames Internal.Images;
   use type Pictures.Image_Access;
   use type Interfaces.Unsigned_8;

   procedure Release is new Ada.Unchecked_Deallocation (Jpeglib.Streams.Byte_Array, Jpeglib.Streams.Byte_Array_Access);

   Op      : aliased Internal.Budgets.Operation;
   Image   : Objects.Object;
   Picture : Pictures.Image_Access;
   Scale   : constant Long_Float := Long_Float (Settings.Resolution) / Item.Coarsest;

   --  Whether the image's dictionary is one this copy can write again: 8-bit samples of a device,
   --  calibrated or ICC colour space with no stencil or colour-key mask, from filters it decodes in
   --  full, with a soft mask that has no /Matte.
   function Suitable (Walk : in out Internal.Resolver.Traversal; Dict : Objects.Object) return Boolean is
      Space : constant Objects.Object := Objects.Get (Dict, "ColorSpace");
      Bits  : constant Objects.Object := Objects.Get (Dict, "BitsPerComponent");
      Mask  : constant Objects.Object := Objects.Get (Dict, "SMask");
      Soft  : Objects.Object;
      R     : Status;
      Kind_Of_Space : constant String :=
        (if Objects.Kind (Space) = Objects.Name_Object then Objects.Name_Text (Space)
         elsif Objects.Kind (Space) = Objects.Array_Object and then Objects.Length (Space) > 0
           and then Objects.Kind (Objects.Element (Space, 1)) = Objects.Name_Object
         then Objects.Name_Text (Objects.Element (Space, 1)) else "");
   begin
      if not Objects.Is_Name (Objects.Get (Dict, "Subtype"), "Image")
        or else Objects.Has_Key (Dict, "ImageMask") or else Objects.Has_Key (Dict, "Mask")
        or else Objects.Kind (Bits) /= Objects.Integer_Object or else Objects.Integer_Value (Bits) /= 8
        or else Kind_Of_Space not in "DeviceGray" | "DeviceRGB" | "CalGray" | "CalRGB" | "ICCBased"
        or else not Filters_Among
          (Dict, " FlateDecode LZWDecode RunLengthDecode ASCIIHexDecode ASCII85Decode DCTDecode ")
      then
         return False;
      elsif Objects.Kind (Mask) /= Objects.Null_Object then
         if Objects.Kind (Mask) /= Objects.Reference_Object then
            return False;
         end if;
         Walk.Resolve (Objects.Reference_Value (Mask), Soft, R);
         return R = Success and then Objects.Kind (Soft) = Objects.Stream_Object
           and then not Objects.Has_Key (Objects.Stream_Dictionary (Soft), "Matte");
      end if;
      return True;
   end Suitable;

   --  Picture's colours scaled down to W by H by averaging, one sample a pixel when Gray, else three.
   function Scaled (W, H : Positive; Gray : Boolean) return Internal.Byte_Array_Access is
      Old_W : constant Positive := Picture.Width;
      Old_H : constant Positive := Picture.Height;
      N     : constant Positive := (if Gray then 1 else 3);
      Out_Data : constant Internal.Byte_Array_Access := new Byte_Array (1 .. W * H * N);
   begin
      for Y in 0 .. H - 1 loop
         declare
            Y0 : constant Natural := Y * Old_H / H;
            Y1 : constant Natural := Natural'Max (Y0 + 1, (Y + 1) * Old_H / H);
         begin
            for X in 0 .. W - 1 loop
               declare
                  X0 : constant Natural := X * Old_W / W;
                  X1 : constant Natural := Natural'Max (X0 + 1, (X + 1) * Old_W / W);
                  Count : constant Positive := (X1 - X0) * (Y1 - Y0);
               begin
                  for K in 0 .. N - 1 loop
                     declare
                        Sum : Long_Long_Integer := 0;
                     begin
                        for SY in Y0 .. Y1 - 1 loop
                           for SX in X0 .. X1 - 1 loop
                              Sum := Sum + Long_Long_Integer
                                (Picture.Colour (Picture.Colour'First + 3 * (SY * Old_W + SX) + K));
                           end loop;
                        end loop;
                        Out_Data (1 + (Y * W + X) * N + K) := Byte ((Sum + Long_Long_Integer (Count) / 2)
                                                                    / Long_Long_Integer (Count));
                     end;
                  end loop;
               end;
            end loop;
         end;
      end loop;
      return Out_Data;
   end Scaled;

   --  Samples, W by H, as JPEG at Settings.Quality; null when the encoder fails or the JPEG would
   --  not be smaller than the samples.
   function JPEG (Samples : Byte_Array; W, H : Positive; Gray : Boolean) return Internal.Byte_Array_Access is
      Input   : Jpeglib.Streams.Byte_Array_Access := new Jpeglib.Streams.Byte_Array (1 .. Samples'Length);
      Storage : Jpeglib.Streams.Byte_Array_Access := new Jpeglib.Streams.Byte_Array (1 .. Samples'Length);
      Target  : aliased Jpeglib.Streams.Fixed_Buffer_Destination;
      Coder   : Jpeglib.Encoding.Encoder;
      Outcome : Jpeglib.Results.Result;
      Made    : Internal.Byte_Array_Access;
      N       : constant Positive := (if Gray then 1 else 3);
   begin
      for K in Samples'Range loop
         Input (K - Samples'First + 1) := Jpeglib.Byte (Samples (K));
      end loop;
      Jpeglib.Streams.Open (Target, Storage);
      Jpeglib.Encoding.Initialize
        (Coder, Target'Access, (Quality => Settings.Quality, Optimize_Huffman => True, others => <>));
      Outcome := Jpeglib.Encoding.Encode_Image
        (Coder, (Descriptor => (Width => Jpeglib.Image_Width (W), Height => Jpeglib.Image_Height (H),
                                Format => (if Gray then Jpeglib.Images.Gray_8 else Jpeglib.Images.RGB_24),
                                Stride => Jpeglib.Row_Stride (W * N),
                                Accessible_Bytes => Jpeglib.Byte_Count (Samples'Length)),
                 Storage => Jpeglib.Streams.Const_Byte_Array_Access (Input)));
      if Jpeglib.Results.Succeeded (Outcome) then
         Made := new Byte_Array (1 .. Natural (Jpeglib.Streams.Offset (Target)));
         for K in Made'Range loop
            Made (K) := Byte (Storage (K));
         end loop;
      end if;
      Release (Input);
      Release (Storage);
      return Made;
   exception
      when others =>  --  AQ: audited exception boundary. The encoder refusing an image keeps the image as it was.
         Release (Input);
         Release (Storage);
         return null;
   end JPEG;

   --  Puts Data in place of the image, W by H, written with Filter in Space.
   procedure Replace (Data : Byte_Array; W, H : Positive; Filter, Space : String) is
      Builder : Objects.Dictionary_Builder;
      Added   : Objects.Object;
      Fresh   : Boolean;
   begin
      Builder.Insert ("Width", Objects.Make_Integer (Long_Long_Integer (W)), Fresh);
      Builder.Insert ("Height", Objects.Make_Integer (Long_Long_Integer (H)), Fresh);
      Builder.Insert ("ColorSpace", Objects.Make_Name (To_Bytes (Space)), Fresh);
      Builder.Insert ("BitsPerComponent", Objects.Make_Integer (8), Fresh);
      Builder.Insert ("Filter", Objects.Make_Name (To_Bytes (Filter)), Fresh);
      Builder.Finish (Added);
      Replacing.Include
        (Item.Ref.Number,
         (Value     => Rebuilt (Objects.Stream_Dictionary (Image),
                                " Width Height ColorSpace BitsPerComponent Filter DecodeParms Decode Length DL ",
                                Added),
          Is_Stream => True,
          Data      => Byte_Holders.To_Holder (Data)));
      Done.Images := Done.Images + 1;
   end Replace;
begin
   if Scale > 1.0 / 1.5 then
      return;
   end if;
   Internal.Document_State.Begin_Query (State, Op, Cancel, Result);
   if Result /= Success then
      return;
   end if;
   declare
      Walk : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
   begin
      Walk.Resolve (Item.Ref, Image, Result);
      if Result /= Success or else Objects.Kind (Image) /= Objects.Stream_Object
        or else not Suitable (Walk, Objects.Stream_Dictionary (Image))
      then
         Result := (if Result = Cancelled then Result else Success);
         return;
      end if;
      Pictures.Load_Stream (Walk, Image, Objects.Null_Value, Picture, Result);
   end;
   if Result /= Success or else Picture = null or else Picture.Stencil or else Picture.Colour = null
     or else Picture.Approximate or else Picture.ICC
     or else (Picture.Alpha /= null and then not Objects.Has_Key (Objects.Stream_Dictionary (Image), "SMask"))
   then
      Pictures.Free (Picture);
      Result := (if Result = Cancelled then Result else Success);
      return;
   end if;
   declare
      W      : constant Positive := Positive'Max (1, Natural (Long_Float (Picture.Width) * Scale));
      H      : constant Positive := Positive'Max (1, Natural (Long_Float (Picture.Height) * Scale));
      Gray   : constant Boolean :=
        (for all K in 0 .. Picture.Width * Picture.Height - 1 =>
           Picture.Colour (Picture.Colour'First + 3 * K) = Picture.Colour (Picture.Colour'First + 3 * K + 1)
           and then Picture.Colour (Picture.Colour'First + 3 * K) = Picture.Colour (Picture.Colour'First + 3 * K + 2));
      Space  : constant String := (if Gray then "DeviceGray" else "DeviceRGB");
      Was_JPEG : constant Boolean := not Filters_Among
        (Objects.Stream_Dictionary (Image), " FlateDecode LZWDecode RunLengthDecode ASCIIHexDecode ASCII85Decode ");
      Old_Size : constant Natural := Natural (Objects.Stream_Length (Image));
      Samples  : Internal.Byte_Array_Access := Scaled (W, H, Gray);
      Packed   : Internal.Byte_Array_Access;
      Lossy    : Internal.Byte_Array_Access;
   begin
      Pictures.Free (Picture);
      Internal.Deflate_Output.Compress (Samples.all, Packed, Result, Best => True);
      if Result = Success then
         Lossy := JPEG (Samples.all, W, H, Gray);
         if Lossy /= null and then (Was_JPEG or else 2 * Lossy'Length < Packed'Length)
           and then Lossy'Length < Old_Size
         then
            Replace (Lossy.all, W, H, "DCTDecode", Space);
         elsif Packed'Length < Old_Size then
            Replace (Packed.all, W, H, "FlateDecode", Space);
         end if;
      end if;
      Internal.Deflate_Output.Free (Samples);
      Internal.Deflate_Output.Free (Packed);
      Internal.Deflate_Output.Free (Lossy);
   end;
end Reduce_Image;
