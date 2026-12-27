with Pdflib.Internal.Images;

separate (Pdflib.Page_Copies.Redactions)
procedure Redact_Image
  (Walk      : in out Internal.Resolver.Traversal;
   Hit       : Log.Hit;
   Resources : Objects.Object;
   Boxes     : Box_Vectors.Vector;
   Next_New  : in out Objects.Object_Number;
   Replacing : in out Replacement_Maps.Map;
   Number    : out Objects.Object_Number;
   Done      : out Boolean;
   Result    : out Status)
is
   package Images renames Internal.Images;
   use type Images.Image_Access;

   Stream  : Objects.Object;
   Picture : Images.Image_Access;

   --  Whether the centre of sample (Column, Row) of a W by H plane, top row first, falls in Boxes.
   function Covered (Column, Row, W, H : Natural) return Boolean is
     (Inside_Any
        (Geometry.Apply
           (Hit.Placement,
            ((Long_Float (Column) + 0.5) / Long_Float (W), 1.0 - (Long_Float (Row) + 0.5) / Long_Float (H))),
         Boxes));

   --  A new image object of Samples, W by H, in Space; Mask is the number of its soft mask, or 0.
   procedure Put_Image
     (Samples : Byte_Array; W, H : Positive; Space : String; Mask : Objects.Object_Number;
      Made : out Objects.Object_Number)
   is
      Packed  : Internal.Byte_Array_Access;
      Builder : Objects.Dictionary_Builder;
      Dict    : Objects.Object;
      Fresh   : Boolean;
   begin
      Made := 0;
      if Next_New <= Objects.Object_Number (Internal.Resolver.Index (Walk.Owner).Count) + 1 then
         Result := Resource_Limit_Exceeded;
         return;
      end if;
      Internal.Deflate_Output.Compress (Samples, Packed, Result);
      if Result /= Success then
         return;
      end if;
      Builder.Insert ("Type", Objects.Make_Name (To_Bytes ("XObject")), Fresh);
      Builder.Insert ("Subtype", Objects.Make_Name (To_Bytes ("Image")), Fresh);
      Builder.Insert ("Width", Objects.Make_Integer (Long_Long_Integer (W)), Fresh);
      Builder.Insert ("Height", Objects.Make_Integer (Long_Long_Integer (H)), Fresh);
      Builder.Insert ("ColorSpace", Objects.Make_Name (To_Bytes (Space)), Fresh);
      Builder.Insert ("BitsPerComponent", Objects.Make_Integer (8), Fresh);
      Builder.Insert ("Filter", Objects.Make_Name (To_Bytes ("FlateDecode")), Fresh);
      if Mask /= 0 then
         Builder.Insert ("SMask", Objects.Make_Reference ((Mask, 0)), Fresh);
      end if;
      Builder.Finish (Dict);
      Made := Next_New;
      Next_New := Next_New - 1;
      Replacing.Insert (Made, (Value => Dict, Is_Stream => True, Data => Byte_Holders.To_Holder (Packed.all)));
      Internal.Deflate_Output.Free (Packed);
   end Put_Image;

   Mask_Number : Objects.Object_Number := 0;
begin
   Number := 0;
   Done := False;
   Walk.Resolve (Hit.Ref, Stream, Result);
   if Result /= Success or else Objects.Kind (Stream) /= Objects.Stream_Object then
      Result := Success;
      return;
   end if;
   Images.Load_Stream (Walk, Stream, Resources, Picture, Result);
   if Result /= Success or else Picture = null or else Picture.Stencil or else Picture.Colour = null then
      Images.Free (Picture);
      Result := (if Result in Cancelled | Resource_Limit_Exceeded then Result else Success);
      return;
   end if;
   declare
      W : constant Positive := Picture.Width;
      H : constant Positive := Picture.Height;
   begin
      for Row in 0 .. H - 1 loop
         for Column in 0 .. W - 1 loop
            if Covered (Column, Row, W, H) then
               Picture.Colour (Picture.Colour'First + 3 * (Row * W + Column) .. Picture.Colour'First
                               + 3 * (Row * W + Column) + 2) := [others => 0];
               if Picture.Alpha /= null then
                  Picture.Alpha (Picture.Alpha'First + Row * W + Column) := 255;
               end if;
            end if;
         end loop;
      end loop;
      if Picture.Mask /= null and then Picture.Mask_Width > 0 and then Picture.Mask_Height > 0 then
         for Row in 0 .. Picture.Mask_Height - 1 loop
            for Column in 0 .. Picture.Mask_Width - 1 loop
               if Covered (Column, Row, Picture.Mask_Width, Picture.Mask_Height) then
                  Picture.Mask (Picture.Mask'First + Row * Picture.Mask_Width + Column) := 255;
               end if;
            end loop;
         end loop;
         Put_Image (Picture.Mask.all, Picture.Mask_Width, Picture.Mask_Height, "DeviceGray", 0, Mask_Number);
      elsif Picture.Alpha /= null then
         Put_Image (Picture.Alpha.all, W, H, "DeviceGray", 0, Mask_Number);
      end if;
      if Result = Success then
         Put_Image (Picture.Colour.all, W, H, "DeviceRGB", Mask_Number, Number);
      end if;
   end;
   Images.Free (Picture);
   Done := Result = Success and then Number /= 0;
end Redact_Image;
