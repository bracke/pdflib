with Ada.Unchecked_Deallocation;
with Interfaces;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.CCITT;
with Pdflib.Internal.Colour_Spaces;
with Pdflib.Internal.DCT;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Functions;
with Pdflib.Limits;

package body Pdflib.Internal.Images is

   use type Objects.Object_Kind;
   use type Filters.Filter_Kind;
   use type Display_Commands.Colour_Space_Kind;
   use type Interfaces.Unsigned_8;

   package DC renames Pdflib.Display_Commands;
   package CS renames Pdflib.Internal.Colour_Spaces;
   use type Pdflib.Internal.Functions.Profile_Id;
   use type CS.Family_Kind;

   procedure Free_Image is new Ada.Unchecked_Deallocation (Image, Image_Access);
   procedure Free_Bytes is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);

   procedure Free (Item : in out Image_Access) is
   begin
      if Item /= null then
         Free_Bytes (Item.Colour);
         Free_Bytes (Item.Alpha);
         Free_Bytes (Item.Mask);
         Free_Image (Item);
      end if;
   end Free;

   function Footprint (Item : Image) return Byte_Count is
     ((if Item.Colour = null then 0 else Byte_Count (Item.Colour'Length))
      + (if Item.Alpha = null then 0 else Byte_Count (Item.Alpha'Length))
      + (if Item.Mask = null then 0 else Byte_Count (Item.Mask'Length)) + 256);

   --  A dictionary entry by full name or, for inline images, abbreviation.
   function Entry_Of (Dict : Objects.Object; Full, Short : String; Inline : Boolean) return Objects.Object is
     (if Objects.Has_Key (Dict, Full) then Objects.Get (Dict, Full)
      elsif Inline and then Short /= "" and then Objects.Has_Key (Dict, Short) then Objects.Get (Dict, Short)
      else Objects.Null_Value);

   --  Validated header of an image dictionary.
   type Header is record
      Width, Height : Positive := 1;
      Stencil       : Boolean := False;
      BPC           : Positive := 8;
      Space         : CS.Space;
      N             : Positive := 1;   --  components per sample
      Decode_Min    : CS.Value_Array := [others => 0.0];
      Decode_Max    : CS.Value_Array := [others => 1.0];
      Interpolate   : Boolean := False;
   end record;

   procedure Read_Header
     (Walk      : in out Resolver.Traversal;
      Dict      : Objects.Object;
      Resources : Objects.Object;
      Inline    : Boolean;
      Tints     : in out Functions.Store;
      Item      : out Header;
      Result    : out Status)
   is
      Op      : constant not null access Budgets.Operation := Walk.Op;
      Profile : constant Limits.Limit_Profile := Op.Profile;
      V       : Objects.Object;

      procedure Bad is
      begin
         Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
      end Bad;

      function Positive_Entry (Full, Short : String; Bound : Long_Long_Integer; Value : out Positive) return Boolean
      is
         E : Objects.Object;
      begin
         Value := 1;
         Walk.Direct (Entry_Of (Dict, Full, Short, Inline), E, Result);
         if Result /= Success then
            return False;
         end if;
         if Objects.Kind (E) /= Objects.Integer_Object or else Objects.Integer_Value (E) < 1 then
            Bad;
            return False;
         end if;
         if Objects.Integer_Value (E) > Bound then
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return False;
         end if;
         Value := Positive (Objects.Integer_Value (E));
         return True;
      end Positive_Entry;
   begin
      Item := (others => <>);
      Result := Success;
      if not Positive_Entry ("Width", "W", Long_Long_Integer (Profile.Image_Width), Item.Width)
        or else not Positive_Entry ("Height", "H", Long_Long_Integer (Profile.Image_Height), Item.Height)
      then
         return;
      end if;
      if Long_Long_Integer (Item.Width) * Long_Long_Integer (Item.Height) > Long_Long_Integer (Profile.Image_Pixels)
      then
         Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      Walk.Direct (Entry_Of (Dict, "ImageMask", "IM", Inline), V, Result);
      if Result /= Success then
         return;
      end if;
      if not Objects.Is_Null (V) then
         if Objects.Kind (V) /= Objects.Boolean_Object then
            Bad;
            return;
         end if;
         Item.Stencil := Objects.Boolean_Value (V);
      end if;
      Walk.Direct (Entry_Of (Dict, "Interpolate", "I", Inline), V, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (V) = Objects.Boolean_Object then
         Item.Interpolate := Objects.Boolean_Value (V);
      elsif not Objects.Is_Null (V) then
         Bad;
         return;
      end if;
      --  BitsPerComponent.
      Walk.Direct (Entry_Of (Dict, "BitsPerComponent", "BPC", Inline), V, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Is_Null (V) then
         if not Item.Stencil then
            Bad;
            return;
         end if;
         Item.BPC := 1;
      elsif Objects.Kind (V) /= Objects.Integer_Object or else Objects.Integer_Value (V) not in 1 | 2 | 4 | 8 | 16
        or else (Item.Stencil and then Objects.Integer_Value (V) /= 1)
      then
         Bad;
         return;
      else
         Item.BPC := Positive (Objects.Integer_Value (V));
      end if;
      --  Colour space.
      if Item.Stencil then
         if not Objects.Is_Null (Entry_Of (Dict, "ColorSpace", "CS", Inline))
           or else Objects.Has_Key (Dict, "Mask") or else Objects.Has_Key (Dict, "SMask")
         then
            Bad;   --  image masks have no colour space and no masks
            return;
         end if;
         Item.N := 1;
      else
         V := Entry_Of (Dict, "ColorSpace", "CS", Inline);
         if Objects.Is_Null (V) then
            Bad;
            return;
         end if;
         CS.Resolve (Walk, V, Resources, Inline, Tints, Item.Space, Result);
         if Result /= Success then
            return;
         end if;
         Item.N := CS.Components (Item.Space);
      end if;
      --  Decode defaults and array.
      for K in 1 .. Item.N loop
         if Item.Space.Indexed and then not Item.Stencil then
            Item.Decode_Min (K) := 0.0;
            Item.Decode_Max (K) := Long_Float (2 ** Item.BPC - 1);
         elsif Item.Stencil then
            Item.Decode_Min (K) := 0.0;
            Item.Decode_Max (K) := 1.0;
         else
            CS.Default_Decode (Item.Space, K, Item.Decode_Min (K), Item.Decode_Max (K));
         end if;
      end loop;
      Walk.Direct (Entry_Of (Dict, "Decode", "D", Inline), V, Result);
      if Result /= Success then
         return;
      end if;
      if not Objects.Is_Null (V) then
         if Objects.Kind (V) /= Objects.Array_Object or else Objects.Length (V) /= 2 * Item.N then
            Bad;
            return;
         end if;
         for K in 1 .. Item.N loop
            declare
               Lo : constant Objects.Object := Objects.Element (V, 2 * K - 1);
               Hi : constant Objects.Object := Objects.Element (V, 2 * K);
            begin
               if not Objects.Is_Number (Lo) or else not Objects.Is_Number (Hi)
                 or else abs Objects.Number_Value (Lo) > 1.0E6 or else abs Objects.Number_Value (Hi) > 1.0E6
               then
                  Bad;
                  return;
               end if;
               Item.Decode_Min (K) := Objects.Number_Value (Lo);
               Item.Decode_Max (K) := Objects.Number_Value (Hi);
            end;
         end loop;
         if Item.Stencil and then not ((Item.Decode_Min (1) = 0.0 and then Item.Decode_Max (1) = 1.0)
                                        or else (Item.Decode_Min (1) = 1.0 and then Item.Decode_Max (1) = 0.0))
         then
            Bad;
            return;
         end if;
      end if;
   end Read_Header;

   function Row_Bytes (H : Header) return Long_Long_Integer is
     ((Long_Long_Integer (H.Width) * Long_Long_Integer (H.N) * Long_Long_Integer (H.BPC) + 7) / 8);

   procedure Inline_Data_Length
     (Walk      : in out Resolver.Traversal;
      Dict      : Objects.Object;
      Resources : Objects.Object;
      Length    : out Natural;
      Known     : out Boolean;
      Result    : out Status)
   is
      H     : Header;
      Tints : Functions.Store;   --  only the header is read
   begin
      Length := 0;
      Known := False;
      Read_Header (Walk, Dict, Resources, True, Tints, H, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Is_Null (Entry_Of (Dict, "Filter", "F", True)) then
         Length := Natural (Row_Bytes (H) * Long_Long_Integer (H.Height));
         Known := True;
      end if;
   end Inline_Data_Length;

   --  Decoded samples of an image: byte filters and the optional codec.
   procedure Samples
     (Walk    : in out Resolver.Traversal;
      Dict    : Objects.Object;
      H       : Header;
      Encoded : in out Byte_Buffers.Owned;
      Inline  : Boolean;
      Output  : in out Byte_Buffers.Owned;
      Result  : out Status)
   is
      Op     : constant not null access Budgets.Operation := Walk.Op;
      Filter : Objects.Object;
      Parms  : Objects.Object;
      Stage  : Filters.Image_Stage;
      Bytes  : Byte_Buffers.Owned;
   begin
      Walk.Direct (Entry_Of (Dict, "Filter", "F", Inline), Filter, Result);
      if Result /= Success then
         return;
      end if;
      Walk.Direct (Entry_Of (Dict, "DecodeParms", "DP", Inline), Parms, Result);
      if Result /= Success then
         return;
      end if;
      Filters.Decode_Bytes (Op.all, Encoded, Filter, Parms, True, Inline, Bytes, Stage, Result);
      if Result /= Success then
         return;
      end if;
      if not Stage.Present then
         Byte_Buffers.Move (Output, Bytes);
      elsif Stage.Kind = Filters.DCT then
         declare
            W, Ht, N : Natural;
         begin
            if Byte_Buffers.Is_Empty (Bytes) then
               Op.Fail (Diagnostics.Filter_Data_Corrupt, Invalid_Document, Result);
               return;
            end if;
            DCT.Decode (Op.all, Byte_Buffers.Data (Bytes).all, Stage.Params, Output, W, Ht, N, Result);
            if Result /= Success then
               return;
            end if;
            if W /= H.Width or else Ht /= H.Height or else N /= H.N or else H.BPC /= 8 or else H.Stencil then
               Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);   --  codec/dictionary mismatch
               return;
            end if;
         end;
      elsif Stage.Kind = Filters.CCITT_Fax then
         declare
            P    : CCITT.Parameters;
            Rows : Natural;
         begin
            CCITT.Read_Parameters (Stage.Params, P, Result);
            if Result /= Success then
               Op.Fail (Diagnostics.Filter_Parameters_Invalid, Invalid_Document, Result);
               return;
            end if;
            if P.Columns /= H.Width or else H.N /= 1 or else H.BPC /= 1
              or else (P.Rows /= 0 and then P.Rows /= H.Height)
            then
               Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
               return;
            end if;
            if P.Rows = 0 then
               P.Rows := H.Height;
            end if;
            CCITT.Decode (Op.all, (if Byte_Buffers.Is_Empty (Bytes) then [1 .. 0 => 0]
                                   else Byte_Buffers.Data (Bytes).all),
                          P, Natural (Op.Profile.Image_Height), Output, Rows, Result);
         end;
      else
         Op.Fail (Diagnostics.Filter_Unsupported, Unsupported_Feature, Result);
      end if;
   end Samples;

   --  Reads sample K (0-based within the row) of BPC bits.
   function Sample (Data : Byte_Array; Row_Start : Natural; K : Natural; BPC : Positive) return Natural is
   begin
      case BPC is
         when 8 =>
            return Natural (Data (Row_Start + K));
         when 16 =>
            return Natural (Data (Row_Start + 2 * K)) * 256 + Natural (Data (Row_Start + 2 * K + 1));
         when others =>
            declare
               Bit_Pos : constant Natural := K * BPC;
               B       : constant Byte := Data (Row_Start + Bit_Pos / 8);
               Shift   : constant Natural := 8 - BPC - Bit_Pos mod 8;
            begin
               return Natural (Interfaces.Shift_Right (B, Shift) and Byte (2 ** BPC - 1));
            end;
      end case;
   end Sample;

   function To_Byte (V : Long_Float) return Byte is
     (Byte (Long_Float'Rounding (Long_Float'Max (0.0, Long_Float'Min (1.0, V)) * 255.0)));

   procedure Load
     (Walk      : in out Resolver.Traversal;
      Dict      : Objects.Object;
      Encoded   : in out Byte_Buffers.Owned;
      Resources : Objects.Object;
      Inline    : Boolean;
      Target    : out Image_Access;
      Result    : out Status)
   is
      Op   : constant not null access Budgets.Operation := Walk.Op;
      H    : Header;
      Data : Byte_Buffers.Owned;
      Item : Image_Access;

      Key_Lo, Key_Hi : array (1 .. CS.Max_Components) of Natural := [others => 0];
      Has_Key_Mask   : Boolean := False;
      Soft           : Image_Access;          --  SMask image (gray in Colour)
      Matte          : CS.Value_Array := [others => 0.0];
      Has_Matte      : Boolean := False;
      Tints          : Functions.Store;       --  the space's tint transform, while converting
   begin
      Target := null;
      Read_Header (Walk, Dict, Resources, Inline, Tints, H, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Has_Key (Dict, "OC") then
         Op.Fail (Diagnostics.Feature_Unsupported, Unsupported_Feature, Result);   --  optional content: phase 12
         return;
      end if;
      if Row_Bytes (H) * Long_Long_Integer (H.Height) > Long_Long_Integer (Op.Profile.Image_Decoded_Bytes) then
         Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      Samples (Walk, Dict, H, Encoded, Inline, Data, Result);
      if Result /= Success then
         return;
      end if;
      if Long_Long_Integer (Byte_Buffers.Length (Data)) /= Row_Bytes (H) * Long_Long_Integer (H.Height) then
         Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);   --  sample count mismatch
         return;
      end if;

      --  Masks (SMask overrides Mask).
      if not H.Stencil and then not Inline then
         declare
            S_Raw, M_Raw : Objects.Object;
         begin
            Walk.Direct (Objects.Get (Dict, "SMask"), S_Raw, Result);
            if Result /= Success then
               return;
            end if;
            if not Objects.Is_Null (S_Raw) then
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
                  if S_Head.Stencil or else S_Head.Space.Family /= CS.Device
                    or else S_Head.Space.Device /= DC.Device_Gray
                    or else CS.Is_Special (S_Head.Space)
                    or else Objects.Has_Key (S_Dict, "SMask") or else Objects.Has_Key (S_Dict, "Mask")
                  then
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
                  end if;
               end;
            else
               Walk.Direct (Objects.Get (Dict, "Mask"), M_Raw, Result);
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (M_Raw) = Objects.Array_Object then
                  if Objects.Length (M_Raw) /= 2 * H.N then
                     Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
                     return;
                  end if;
                  for K in 1 .. H.N loop
                     declare
                        Lo : constant Objects.Object := Objects.Element (M_Raw, 2 * K - 1);
                        Hi : constant Objects.Object := Objects.Element (M_Raw, 2 * K);
                     begin
                        if Objects.Kind (Lo) /= Objects.Integer_Object
                          or else Objects.Kind (Hi) /= Objects.Integer_Object
                          or else Objects.Integer_Value (Lo) not in 0 .. 65_535
                          or else Objects.Integer_Value (Hi) not in 0 .. 65_535
                        then
                           Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
                           return;
                        end if;
                        Key_Lo (K) := Natural (Objects.Integer_Value (Lo));
                        Key_Hi (K) := Natural (Objects.Integer_Value (Hi));
                     end;
                  end loop;
                  Has_Key_Mask := True;
               elsif Objects.Kind (M_Raw) = Objects.Stream_Object then
                  declare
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
                     if Result /= Success then
                        return;
                     end if;
                  end;
               elsif not Objects.Is_Null (M_Raw) then
                  Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
                  return;
               end if;
            end if;
         end;
      end if;

      --  Planes.
      declare
         Pixels  : constant Long_Long_Integer := Long_Long_Integer (H.Width) * Long_Long_Integer (H.Height);
         Planes  : constant Byte_Count :=
           Byte_Count (Pixels) * (if H.Stencil then 1 else 3 + (if Has_Key_Mask then 1 else 0));
         Src     : constant Byte_Array_Access := Byte_Buffers.Data (Data);
         RB      : constant Natural := Natural (Row_Bytes (H));
         Max     : constant Long_Float := Long_Float (2 ** H.BPC - 1);
         Values  : CS.Value_Array := [others => 0.0];
         Raw     : array (1 .. CS.Max_Components) of Natural;
         --  A multilinear tint transform reads 2 ** colorants samples per output.
         Cost    : constant Byte_Count := (if H.Space.Tinted > 1 then 2 ** H.Space.Tinted else 1)
           + (if H.Space.Profile = Functions.No_Profile then 0
              else Byte_Count (Functions.Profile_Cost (Tints, H.Space.Profile)));
      begin
         Op.Reserve_Work (Planes, Result);
         if Result /= Success then
            Free (Soft);
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         Item := new Image'(Width => H.Width, Height => H.Height, Stencil => H.Stencil,
                            Interpolate => H.Interpolate, ICC => H.Space.ICC,
                            No_Marks => H.Space.No_Marks and then not H.Stencil, others => <>);
         if H.Stencil then
            Item.Alpha := new Byte_Array (1 .. Natural (Pixels));
         else
            Item.Colour := new Byte_Array (1 .. Natural (Pixels) * 3);
            if Has_Key_Mask then
               Item.Alpha := new Byte_Array (1 .. Natural (Pixels));
            end if;
         end if;
         for Y in 0 .. H.Height - 1 loop
            Op.Charge (Byte_Count (H.Width) * Cost + 1, Result);
            if Result /= Success then
               Free (Item);
               Free (Soft);
               return;
            end if;
            declare
               Row_Start : constant Natural := Src'First + Y * RB;
            begin
               for X in 0 .. H.Width - 1 loop
                  declare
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
                           declare
                              Masked : Boolean := True;
                           begin
                              for K in 1 .. H.N loop
                                 Masked := Masked and then Raw (K) in Key_Lo (K) .. Key_Hi (K);
                              end loop;
                              Item.Alpha (P + 1) := (if Masked then 0 else 255);
                           end;
                        end if;
                        declare
                           C : DC.Colour;
                        begin
                           if H.Space.Indexed then
                              C := CS.Lookup_Colour
                                (H.Space, Tints, Natural (Long_Float'Max (0.0, Long_Float'Rounding (Values (1)))));
                           else
                              --  Matte: un-premultiply in the image's colour space.
                              if Has_Matte then
                                 declare
                                    A : constant Long_Float := Long_Float (Soft.Colour (P * 3 + 1)) / 255.0;
                                 begin
                                    if A > 0.0 then
                                       for K in 1 .. H.N loop
                                          Values (K) := Matte (K) + (Values (K) - Matte (K)) / A;
                                       end loop;
                                    end if;
                                 end;
                              end if;
                              C := CS.To_Colour (H.Space, Tints, Values);
                           end if;
                           declare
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
                           end;
                        end;
                     end if;
                  end;
               end loop;
            end;
         end loop;
         Op.Release_Work (Planes);
      end;
      --  Attach the mask plane.
      if Soft /= null then
         Item.Mask_Width := Soft.Width;
         Item.Mask_Height := Soft.Height;
         Item.Mask_Interpolate := Soft.Interpolate;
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
      end if;
      Target := Item;
      Result := Success;
   end Load;

   procedure Load_Stream
     (Walk      : in out Resolver.Traversal;
      Stream    : Objects.Object;
      Resources : Objects.Object;
      Target    : out Image_Access;
      Result    : out Status)
   is
      Encoded : Byte_Buffers.Owned;
      Saved   : constant Budgets.Location := Walk.Op.Here;
   begin
      Target := null;
      --  Diagnostics of the decode name the image XObject.
      if Objects."/=" (Objects.Stream_Number (Stream), 0) then
         Walk.Op.Set_Object (Long_Long_Integer (Objects.Stream_Number (Stream)),
                             Long_Long_Integer (Objects.Stream_Generation (Stream)));
      end if;
      Filters.Read_Encoded (Walk.Op.all, Walk.Owner.Source.all, Stream, Encoded, Result);
      if Result = Success then
         Load (Walk, Objects.Stream_Dictionary (Stream), Encoded, Resources, False, Target, Result);
      end if;
      Walk.Op.Set_Location (Saved);
   end Load_Stream;

end Pdflib.Internal.Images;
