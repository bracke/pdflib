separate (Pdflib.Internal.Images)
procedure Load
  (Walk      : in out Resolver.Traversal;
   Dict      : Objects.Object;
   Encoded   : in out Byte_Buffers.Owned;
   Resources : Objects.Object;
   Inline    : Boolean;
   Target    : out Image_Access;
   Result    : out Status;
   Intent    : ICC.Intent := ICC.Relative_Colorimetric;
   Want_Width  : Natural := 0;
   Want_Height : Natural := 0;
   Keep_Partial : Boolean := False;
   Output_Intent : access constant ICC.Profile := null;
   Keep_Tints  : Boolean := False)
is
   Op   : constant not null access Budgets.Operation := Walk.Op;
   Truncated : Boolean := False;
   H    : Header;
   Data : Byte_Buffers.Owned;
   Item : Image_Access;

   Key_Lo, Key_Hi : array (1 .. CS.Max_Components) of Natural := [others => 0];
   Has_Key_Mask   : Boolean := False;
   Soft           : Image_Access;          --  SMask image (gray in Colour)
   Full_Width, Full_Height : Positive := 1;   --  the image's own size
   Matte          : CS.Value_Array := [others => 0.0];
   Has_Matte      : Boolean := False;
   Tints          : Functions.Store;       --  the space's tint transform, while converting
   Opacity        : Byte_Buffers.Owned;    --  JPX opacity channel (SMaskInData)
   Premult        : Boolean := False;

   --  The image's own rendering intent, else the graphics state's (ISO 32000-2 §8.9.5, Table 87).
   function Own_Intent return ICC.Intent is
      Own : constant Objects.Object := Objects.Get (Dict, "Intent");
   begin
      return (if Objects.Kind (Own) = Objects.Name_Object then ICC.Intent_Of (Objects.Name_Text (Own)) else Intent);
   end Own_Intent;

   --  Whether the image's Mask or SMask (Key) needs its own grid: a colour key, compared with its samples, or
   --  a /Matte, taken out pixel by pixel. So does one that cannot be read: Read_Masks says what is wrong.
   function Mask_Forbids (Key : String) return Boolean is
      Before : constant Diagnostics.Diagnostic_List := Op.Messages.all;
      Mask   : Objects.Object;
      Read   : Status;
   begin
      Walk.Direct (Objects.Get (Dict, Key), Mask, Read);
      if Read /= Success then
         Op.Messages.all := Before;
         return True;
      end if;
      return not Objects.Is_Null (Mask)
        and then (Objects.Kind (Mask) /= Objects.Stream_Object
                  or else Objects.Has_Key (Objects.Stream_Dictionary (Mask), "Matte"));
   end Mask_Forbids;

   --  Whether reduced decoding applies: to a JPX image XObject without masks, and to a DCT one whose samples
   --  may be averaged (not indices, nor compared with a colour key) and whose masks need not be on its grid.
   function May_Reduce return Boolean is
     (not Inline and then (Want_Width > 0 or else Want_Height > 0)
      and then
        (if H.JPX then not Objects.Has_Key (Dict, "SMask") and then not Objects.Has_Key (Dict, "Mask")
         else H.DCT and then H.N in 1 | 3 and then not H.Space.Indexed
              and then not Mask_Forbids ("Mask") and then not Mask_Forbids ("SMask")));

   --  Whether the samples a non-JPX header describes exceed the decoded-bytes limit.
   function Too_Many_Bytes return Boolean is
     (not H.JPX
      and then Row_Bytes (H) * Long_Long_Integer (H.Height) > Long_Long_Integer (Op.Profile.Image_Decoded_Bytes));

   --  The header's rendering intent, the /OC restriction, reduced decoding and the decoded-bytes limit.
   procedure Prepare is
   begin
      H.Space.Intent := Own_Intent;
      --  An image XObject's /OC is evaluated where it is painted (Do): a visible one is decoded here.
      --  An inline image has no /OC entry of its own.
      if Inline and then Objects.Has_Key (Dict, "OC") then
         Op.Fail (Diagnostics.Feature_Unsupported, Unsupported_Feature, Result);
         return;
      end if;
      if May_Reduce then
         H.Want_Width := Want_Width;
         H.Want_Height := Want_Height;
      end if;
      if Too_Many_Bytes then
         Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
      end if;
   end Prepare;

   --  Whether /SMask and /Mask apply (SMask overrides Mask; a JPX /SMaskInData overrides both).
   function Takes_Masks return Boolean is
     (not H.Stencil and then not Inline and then H.SMask_In_Data = 0);

   --  DeviceCMYK colour (also as a base, an alternate or the data's own space) through the
   --  document's OutputIntent profile (SPECIFICATION D30), copied into the store only when used.
   procedure Apply_Output_Intent is
      Id : Functions.Profile_Id;
   begin
      if Output_Intent /= null and then not H.Stencil and then CS.Takes_Output_Intent (H.Space) then
         Functions.Add_Profile (Tints, Output_Intent.all, (0, 0), Id);
         Functions.Set_Device_CMYK (Tints, Id);
         CS.Use_Output_Intent (Tints, H.Space);
      end if;
   end Apply_Output_Intent;

   --  JPX /SMaskInData: the opacity channel is the soft mask (SPECIFICATION D19).
   procedure Opacity_Mask is
      Plane : constant Byte_Array_Access := Byte_Buffers.Data (Opacity);
      Count : constant Natural := Byte_Buffers.Length (Opacity);
   begin
      if Count /= H.Width * H.Height then
         Op.Fail (Diagnostics.Internal_Consistency, Internal_Error, Result);
         return;
      end if;
      Soft := new Image'(Width => H.Width, Height => H.Height, Stencil => False,
                         Interpolate => H.Interpolate, others => <>);
      Soft.Colour := new Byte_Array (1 .. Count * 3);
      for K in 1 .. Count loop
         Soft.Colour (K * 3 - 2 .. K * 3) := [others => Plane (Plane'First + K - 1)];
      end loop;
      --  SMaskInData 2 declares the colour premultiplied, as does a cdef premultiplied channel.
      if (Premult or else H.SMask_In_Data = 2) and then not H.Space.Indexed then
         Has_Matte := True;   --  un-premultiply against black
      end if;
   end Opacity_Mask;

   --  Truncated Flate or LZW samples (Best_Effort, SPECIFICATION D28): the missing rows are zero.
   procedure Pad_Truncated is
      Padded : Byte_Buffers.Owned;
      Kept   : constant Natural := Byte_Buffers.Length (Data);
   begin
      Padded.Allocate (Op.all'Unchecked_Access, Natural (Row_Bytes (H) * Long_Long_Integer (H.Height)), Result);
      if Result /= Success then
         Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      if Kept > 0 then
         Byte_Buffers.Data (Padded) (1 .. Kept) := Byte_Buffers.Data (Data).all;
      end if;
      Byte_Buffers.Move (Data, Padded);
   end Pad_Truncated;

   --  Whether the samples are short of what the header describes after a truncated non-JPX decode.
   function Short_Samples return Boolean is
     (Truncated and then not H.JPX
      and then Long_Long_Integer (Byte_Buffers.Length (Data)) < Row_Bytes (H) * Long_Long_Integer (H.Height));

   --  Whether an SMask header is unusable: not a plain DeviceGray image, or one with masks of its own.
   function Bad_Soft_Mask (S_Head : Header; S_Dict : Objects.Object) return Boolean is
     (S_Head.Stencil or else S_Head.Space.Family /= CS.Device
      or else S_Head.Space.Device /= DC.Device_Gray
      or else CS.Is_Special (S_Head.Space)
      or else Objects.Has_Key (S_Dict, "SMask") or else Objects.Has_Key (S_Dict, "Mask"));

   --  A present SMask /Matte Mt: one number per component, on the image's grid.
   procedure Read_Matte (Mt : Objects.Object) is
   begin
      if Objects.Kind (Mt) /= Objects.Array_Object or else Objects.Length (Mt) /= H.N
        or else H.Space.Indexed or else Soft.Width /= H.Width or else Soft.Height /= H.Height
      then
         Free (Soft);
         Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
         return;
      end if;
      for K in 1 .. H.N loop
         if not Objects.Is_Number (Objects.Element (Mt, K)) then
            Free (Soft);
            Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
            return;
         end if;
         Matte (K) := Objects.Number_Value (Objects.Element (Mt, K));
      end loop;
      Has_Matte := True;
   end Read_Matte;

   --  /SMask S_Raw (not null): a gray image, decoded into Soft, with its optional /Matte.
   procedure Read_Soft_Mask (S_Raw : Objects.Object) is
   begin
      if Objects.Kind (S_Raw) /= Objects.Stream_Object then
         Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
         return;
      end if;
      declare
         S_Dict : constant Objects.Object := Objects.Stream_Dictionary (S_Raw);
         S_Head  : Header;
         S_Tints : Functions.Store;
         Mt      : Objects.Object;
      begin
         Read_Header (Walk, S_Dict, Resources, False, S_Tints, S_Head, Result);
         if Result /= Success then
            return;
         end if;
         if Bad_Soft_Mask (S_Head, S_Dict) then
            Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
            return;
         end if;
         Load_Stream (Walk, S_Raw, Resources, Soft, Result);
         if Result /= Success then
            return;
         end if;
         Walk.Direct (Objects.Get (S_Dict, "Matte"), Mt, Result);
         if Result /= Success then
            Free (Soft);
            return;
         end if;
         if not Objects.Is_Null (Mt) then
            Read_Matte (Mt);
         end if;
      end;
   end Read_Soft_Mask;

   --  Whether a colour key range entry is not an integer in 0 .. 65535.
   function Bad_Key (Lo, Hi : Objects.Object) return Boolean is
     (Objects.Kind (Lo) /= Objects.Integer_Object
      or else Objects.Kind (Hi) /= Objects.Integer_Object
      or else Objects.Integer_Value (Lo) not in 0 .. 65_535
      or else Objects.Integer_Value (Hi) not in 0 .. 65_535);

   --  An array /Mask: colour key ranges, one pair per component.
   procedure Read_Colour_Key (M_Raw : Objects.Object) is
   begin
      if Objects.Length (M_Raw) /= 2 * H.N then
         Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
         return;
      end if;
      for K in 1 .. H.N loop
         declare
            Lo : constant Objects.Object := Objects.Element (M_Raw, 2 * K - 1);
            Hi : constant Objects.Object := Objects.Element (M_Raw, 2 * K);
         begin
            if Bad_Key (Lo, Hi) then
               Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
               return;
            end if;
            Key_Lo (K) := Natural (Objects.Integer_Value (Lo));
            Key_Hi (K) := Natural (Objects.Integer_Value (Hi));
         end;
      end loop;
      Has_Key_Mask := True;
   end Read_Colour_Key;

   --  A stream /Mask: an image mask, decoded into Soft.
   procedure Read_Stencil_Mask (M_Raw : Objects.Object) is
      M_Head  : Header;
      M_Tints : Functions.Store;
   begin
      Read_Header (Walk, Objects.Stream_Dictionary (M_Raw), Resources, False, M_Tints, M_Head, Result);
      if Result /= Success then
         return;
      end if;
      if not M_Head.Stencil then
         Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
         return;
      end if;
      Load_Stream (Walk, M_Raw, Resources, Soft, Result);
   end Read_Stencil_Mask;

   --  Masks (SMask overrides Mask; a JPX /SMaskInData overrides both).
   procedure Read_Masks is
      S_Raw, M_Raw : Objects.Object;
   begin
      Walk.Direct (Objects.Get (Dict, "SMask"), S_Raw, Result);
      if Result /= Success then
         return;
      end if;
      if not Objects.Is_Null (S_Raw) then
         Read_Soft_Mask (S_Raw);
         return;
      end if;
      Walk.Direct (Objects.Get (Dict, "Mask"), M_Raw, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (M_Raw) = Objects.Array_Object then
         Read_Colour_Key (M_Raw);
      elsif Objects.Kind (M_Raw) = Objects.Stream_Object then
         Read_Stencil_Mask (M_Raw);
      elsif not Objects.Is_Null (M_Raw) then
         Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
      end if;
   end Read_Masks;

   --  Whether the image's components mark known plates (SPECIFICATION D33).
   function Marks_Plates return Boolean is
      Plates : CS.Plates.Channel_Plates;
      Known  : Boolean;
   begin
      if H.Stencil or else H.Space.No_Marks then
         return False;
      end if;
      CS.Plates.Find_Plates (H.Space, Plates, Known);
      return Known;
   end Marks_Plates;

   Plated : Boolean := False;   --  Marks_Plates, once the space is final

   --  The plate each component of Item marks: spots by name, with their appearances when the tint plane is kept.
   procedure Record_Colorants is
   begin
      Item.Plated := True;
      Item.Tint_Count := CS.Value_Components (H.Space);
      for K in 1 .. Item.Tint_Count loop
         declare
            Code     : constant CS.Colorant_Code :=
              (if H.Space.Tinted > 0 then H.Space.Colorants (K) else CS.Colorant_Code (K));
            Colorant : Image_Colorant renames Item.Colorants (K);
         begin
            if Code in CS.First_Spot .. CS.Last_Spot then
               declare
                  Plate : constant Positive := Natural (Code - CS.First_Spot) + 1;   --  in the image's own store
               begin
                  Colorant.Code := CS.First_Spot;
                  Colorant.Name := Ada.Strings.Unbounded.To_Unbounded_String (Functions.Spot_Name (Tints, Plate));
                  if Keep_Tints and then Functions.Has_Appearance (Tints, Plate) then
                     Colorant.Look := new Functions.Spot_Appearance'(Functions.Appearance (Tints, Plate));
                  end if;
               end;
            else
               Colorant.Code := Code;
            end if;
         end;
      end loop;
      if Keep_Tints then
         Item.Tints := new Byte_Array (1 .. H.Width * H.Height * Item.Tint_Count);
      end if;
   end Record_Colorants;

   --  Planes.
   procedure Convert is
      Pixels  : constant Long_Long_Integer := Long_Long_Integer (H.Width) * Long_Long_Integer (H.Height);
      Tint_Planes : constant Byte_Count :=
        (if Plated and then Keep_Tints
         then Byte_Count (Pixels) * Byte_Count (CS.Value_Components (H.Space)) + CS.Max_Components * Look_Bytes
         else 0);
      Planes  : constant Byte_Count :=
        Byte_Count (Pixels) * (if H.Stencil then 1 else 3 + (if Has_Key_Mask then 1 else 0)) + Tint_Planes;
      Src     : constant Byte_Array_Access := Byte_Buffers.Data (Data);
      RB      : constant Natural := Natural (Row_Bytes (H));
      Max     : constant Long_Float := Long_Float (2 ** H.BPC - 1);
      Values  : CS.Value_Array := [others => 0.0];
      Raw     : array (1 .. CS.Max_Components) of Natural;
      --  A multilinear tint transform reads 2 ** colorants samples per output.
      Cost    : constant Byte_Count := (if H.Space.Tinted > 1 then 2 ** H.Space.Tinted else 1)
        + (if H.Space.Profile = Functions.No_Profile then 0
           else Byte_Count (Functions.Profile_Cost (Tints, H.Space.Profile)))
        + (if H.Space.Tinted = 0 then 0 else Functions.Extra_Cost (Tints, H.Space.Tint));

      --  The colour-key alpha of the current raw samples.
      function Key_Alpha return Byte is
         Masked : Boolean := True;
      begin
         for K in 1 .. H.N loop
            Masked := Masked and then Raw (K) in Key_Lo (K) .. Key_Hi (K);
         end loop;
         return (if Masked then 0 else 255);
      end Key_Alpha;

      --  Matte: un-premultiply Values in the image's colour space against pixel P's mask.
      procedure Unpremultiply (P : Natural) is
         A : constant Long_Float := Long_Float (Soft.Colour (P * 3 + 1)) / 255.0;
      begin
         if A > 0.0 then
            for K in 1 .. H.N loop
               Values (K) := Matte (K) + (Values (K) - Matte (K)) / A;
            end loop;
         end if;
      end Unpremultiply;

      --  Stores colour C as the RGB of pixel P.
      procedure Store_RGB (P : Natural; C : DC.Colour) is
         R, G, B : Long_Float;
      begin
         case C.Space is
            when DC.Device_Gray =>
               R := C.Components (1);
               G := R;
               B := R;
            when DC.Device_RGB =>
               R := C.Components (1);
               G := C.Components (2);
               B := C.Components (3);
            when DC.Device_CMYK =>
               R := (1.0 - C.Components (1)) * (1.0 - C.Components (4));
               G := (1.0 - C.Components (2)) * (1.0 - C.Components (4));
               B := (1.0 - C.Components (3)) * (1.0 - C.Components (4));
               Item.Approximate := True;
         end case;
         Item.Colour (P * 3 + 1) := To_Byte (R);
         Item.Colour (P * 3 + 2) := To_Byte (G);
         Item.Colour (P * 3 + 3) := To_Byte (B);
      end Store_RGB;

      --  The colour of the current Values of pixel P.
      function Colour_Of (P : Natural) return DC.Colour is
      begin
         if H.Space.Indexed then
            return CS.Lookup_Colour (H.Space, Tints, Natural (Long_Float'Max (0.0, Long_Float'Rounding (Values (1)))));
         end if;
         --  Matte: un-premultiply in the image's colour space.
         if Has_Matte then
            Unpremultiply (P);
         end if;
         return CS.To_Colour (H.Space, Tints, Values);
      end Colour_Of;

      --  Colours converted before, by their raw samples: the pixels of a picture repeat them, and a colour
      --  through a profile or a tint transform takes far longer to convert than to look up. Not with a Matte,
      --  where a pixel's colour depends on its mask too.
      Remembers : constant Boolean := H.N <= 4 and then H.BPC <= 8 and then not H.Stencil and then not Has_Matte;

      type Known_Colour is record
         Samples : Interfaces.Unsigned_32 := 0;
         Known   : Boolean := False;
         R, G, B : Byte := 0;
      end record;

      type Known_Colours is array (Interfaces.Unsigned_32 range 0 .. 4_095) of Known_Colour;

      Colours : Known_Colours;

      --  Stores pixel P's colour, the current raw samples and Values converted.
      procedure Store_Colour (P : Natural) is
         use type Interfaces.Unsigned_32;
         Samples : Interfaces.Unsigned_32 := 0;
      begin
         if not Remembers then
            Store_RGB (P, Colour_Of (P));
            return;
         end if;
         for K in 1 .. H.N loop
            Samples := Interfaces.Shift_Left (Samples, 8) or Interfaces.Unsigned_32 (Raw (K));
         end loop;
         declare
            Item_Known : Known_Colour renames Colours (Interfaces.Shift_Right (Samples * 2_654_435_761, 20));
         begin
            if Item_Known.Known and then Item_Known.Samples = Samples then
               Item.Colour (P * 3 + 1) := Item_Known.R;
               Item.Colour (P * 3 + 2) := Item_Known.G;
               Item.Colour (P * 3 + 3) := Item_Known.B;
            else
               Store_RGB (P, Colour_Of (P));
               Item_Known := (Samples => Samples, Known => True, R => Item.Colour (P * 3 + 1),
                              G => Item.Colour (P * 3 + 2), B => Item.Colour (P * 3 + 3));
            end if;
         end;
      end Store_Colour;

      --  Stores the component values of pixel P (after Decode, the Indexed lookup and Matte) as tints.
      procedure Store_Tints (P : Natural) is
         V : constant CS.Value_Array :=
           (if H.Space.Indexed
            then CS.Index_Values (H.Space, Natural (Long_Float'Max (0.0, Long_Float'Rounding (Values (1)))))
            else Values);
      begin
         for K in 1 .. Item.Tint_Count loop
            Item.Tints (P * Item.Tint_Count + K) := To_Byte (V (K));
         end loop;
      end Store_Tints;

      --  Converts pixel X of row Y (whose samples start at Row_Start).
      procedure Convert_Pixel (Row_Start, Y, X : Natural) is
         P : constant Natural := Y * H.Width + X;
      begin
         for K in 1 .. H.N loop
            Raw (K) := Sample (Src.all, Row_Start, X * H.N + K - 1, H.BPC);
            Values (K) := H.Decode_Min (K)
              + Long_Float (Raw (K)) * (H.Decode_Max (K) - H.Decode_Min (K)) / Max;
         end loop;
         if H.Stencil then
            --  Decode [0 1]: sample 0 paints; [1 0]: sample 1 paints.
            Item.Alpha (P + 1) := (if Values (1) < 0.5 then 255 else 0);
         else
            if Has_Key_Mask then
               Item.Alpha (P + 1) := Key_Alpha;
            end if;
            Store_Colour (P);
            if Item.Tints /= null then
               Store_Tints (P);
            end if;
         end if;
      end Convert_Pixel;
   begin
      Op.Reserve_Work (Planes, Result);
      if Result /= Success then
         Free (Soft);
         Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      Item := new Image'(Width => H.Width, Height => H.Height, Stencil => H.Stencil,
                         Reduced => H.Width /= Full_Width or else H.Height /= Full_Height,
                         Interpolate => H.Interpolate, ICC => H.Space.ICC,
                         No_Marks => H.Space.No_Marks and then not H.Stencil, others => <>);
      if H.Stencil then
         Item.Alpha := new Byte_Array (1 .. Natural (Pixels));
      else
         Item.Colour := new Byte_Array (1 .. Natural (Pixels) * 3);
         if Has_Key_Mask then
            Item.Alpha := new Byte_Array (1 .. Natural (Pixels));
         end if;
         if Plated then
            Record_Colorants;
         end if;
      end if;
      for Y in 0 .. H.Height - 1 loop
         Op.Charge (Byte_Count (H.Width) * Cost + 1, Result);
         if Result /= Success then
            Free (Item);
            Free (Soft);
            return;
         end if;
         for X in 0 .. H.Width - 1 loop
            Convert_Pixel (Src'First + Y * RB, Y, X);
         end loop;
      end loop;
      Op.Release_Work (Planes);
   end Convert;

   --  Attach the mask plane.
   procedure Attach_Mask is
   begin
      Item.Mask_Width := Soft.Width;
      Item.Mask_Height := Soft.Height;
      Item.Mask_Interpolate := Soft.Interpolate;
      Item.Soft_Mask := not Soft.Stencil;
      if Soft.Stencil then
         Item.Mask := Soft.Alpha;
         Soft.Alpha := null;
      else
         Item.Mask := new Byte_Array (1 .. Soft.Width * Soft.Height);
         for K in Item.Mask'Range loop
            Item.Mask (K) := Soft.Colour ((K - 1) * 3 + 1);
         end loop;
      end if;
      Free (Soft);
   end Attach_Mask;
begin
   Target := null;
   Read_Header (Walk, Dict, Resources, Inline, Tints, H, Result);
   if Result /= Success then
      return;
   end if;
   Prepare;
   if Result /= Success then
      return;
   end if;
   Full_Width := H.Width;
   Full_Height := H.Height;
   Samples (Walk, Dict, H, Encoded, Inline, Tints, Data, Opacity, Premult, Result, Keep_Partial, Truncated);
   if Result /= Success then
      return;
   end if;
   Apply_Output_Intent;
   Plated := Marks_Plates;
   if not Byte_Buffers.Is_Empty (Opacity) then
      Opacity_Mask;
      if Result /= Success then
         return;
      end if;
   end if;
   if Short_Samples then
      Pad_Truncated;
      if Result /= Success then
         return;
      end if;
   end if;
   if Long_Long_Integer (Byte_Buffers.Length (Data)) /= Row_Bytes (H) * Long_Long_Integer (H.Height) then
      Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);   --  sample count mismatch
      return;
   end if;
   if Takes_Masks then
      Read_Masks;
      if Result /= Success then
         return;
      end if;
   end if;
   Convert;
   if Result /= Success then
      return;
   end if;
   if Soft /= null then
      Attach_Mask;
   end if;
   Target := Item;
   Result := Success;
end Load;
