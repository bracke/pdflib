with Ada.Unchecked_Deallocation;
with Interfaces;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.CCITT;
with Pdflib.Internal.Colour_Spaces.Plates;
with Pdflib.Internal.DCT;
with Pdflib.Internal.Filters;
with Pdflib.Internal.JB2;
with Pdflib.Internal.JPX;
with Pdflib.Internal.Sources;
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
   use type CS.Colorant_Code;
   use type JPX.Colour_Source;

   procedure Free_Image is new Ada.Unchecked_Deallocation (Image, Image_Access);
   procedure Free_Bytes is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);
   procedure Free_Look is new Ada.Unchecked_Deallocation (Functions.Spot_Appearance, Appearance_Access);

   procedure Free (Item : in out Image_Access) is
   begin
      if Item /= null then
         Free_Bytes (Item.Colour);
         Free_Bytes (Item.Alpha);
         Free_Bytes (Item.Mask);
         Free_Bytes (Item.Tints);
         for C of Item.Colorants loop
            Free_Look (C.Look);
         end loop;
         Free_Image (Item);
      end if;
   end Free;

   --  Bytes accounted for a spot appearance.
   Look_Bytes : constant := 4_096;

   --  The spot appearances Item keeps.
   function Looks (Item : Image) return Natural is
      Count : Natural := 0;
   begin
      for C of Item.Colorants loop
         if C.Look /= null then
            Count := Count + 1;
         end if;
      end loop;
      return Count;
   end Looks;

   function Footprint (Item : Image) return Byte_Count is
     ((if Item.Colour = null then 0 else Byte_Count (Item.Colour'Length))
      + (if Item.Alpha = null then 0 else Byte_Count (Item.Alpha'Length))
      + (if Item.Mask = null then 0 else Byte_Count (Item.Mask'Length))
      + (if Item.Tints = null then 0 else Byte_Count (Item.Tints'Length))
      + Byte_Count (Looks (Item)) * Look_Bytes
      + 256);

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
      JPX           : Boolean := False;   --  the last filter is JPXDecode (SPECIFICATION D19)
      DCT           : Boolean := False;   --  the last filter is DCTDecode
      From_Data     : Boolean := False;   --  JPX without /ColorSpace: the space comes from the data
      SMask_In_Data : Natural := 0;       --  JPX /SMaskInData: 0, 1 or 2 (premultiplied)
      Want_Width    : Natural := 0;       --  JPX, DCT: samples enough for drawing (0: decode in full)
      Want_Height   : Natural := 0;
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

      --  /ImageMask and /Interpolate.
      procedure Read_Flags is
      begin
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
         end if;
      end Read_Flags;

      --  Whether the last filter is JPXDecode, and then /SMaskInData.
      procedure Read_Codec is
      begin
         Walk.Direct (Entry_Of (Dict, "Filter", "F", Inline), V, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (V) = Objects.Array_Object and then Objects.Length (V) > 0 then
            Walk.Direct (Objects.Element (V, Objects.Length (V)), V, Result);
            if Result /= Success then
               return;
            end if;
         end if;
         Item.JPX := Objects.Is_Name (V, "JPXDecode");
         Item.DCT := Objects.Is_Name (V, "DCTDecode");
         if Item.JPX then
            if Inline then
               Bad;   --  JPXDecode is not allowed in inline images
               return;
            end if;
            Walk.Direct (Objects.Get (Dict, "SMaskInData"), V, Result);
            if Result /= Success then
               return;
            end if;
            if not Objects.Is_Null (V) then
               if Objects.Kind (V) /= Objects.Integer_Object or else Objects.Integer_Value (V) not in 0 .. 2 then
                  Bad;
                  return;
               end if;
               Item.SMask_In_Data := Natural (Objects.Integer_Value (V));
            end if;
         end if;
      end Read_Codec;

      --  BitsPerComponent (optional and ignored for JPXDecode, which carries its own).
      procedure Read_BPC is
      begin
         Walk.Direct (Entry_Of (Dict, "BitsPerComponent", "BPC", Inline), V, Result);
         if Result /= Success then
            return;
         end if;
         if Item.JPX and then not Item.Stencil then
            V := Objects.Null_Value;
            Item.BPC := 8;
         elsif Objects.Is_Null (V) then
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
      end Read_BPC;

      --  Colour space; From_Data (Done) when a JPX image without one takes the data's.
      procedure Read_Space (Done : out Boolean) is
      begin
         Done := False;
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
            if Objects.Is_Null (V) and then Item.JPX then
               Item.From_Data := True;   --  set from the decoded data (JPX.Decode)
               Done := True;
               return;
            end if;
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
      end Read_Space;

      --  Decode defaults.
      procedure Default_Decodes is
      begin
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
      end Default_Decodes;

      --  Whether a stencil's decode array is [0 1] or [1 0].
      function Stencil_Decode return Boolean is
        ((Item.Decode_Min (1) = 0.0 and then Item.Decode_Max (1) = 1.0)
         or else (Item.Decode_Min (1) = 1.0 and then Item.Decode_Max (1) = 0.0));

      --  A present /Decode array V: 2 * N bounded numbers.
      procedure Read_Decode_Array is
      begin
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
         if Item.Stencil and then not Stencil_Decode then
            Bad;
         end if;
      end Read_Decode_Array;

      Done : Boolean;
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
      Read_Flags;
      if Result /= Success then
         return;
      end if;
      Read_Codec;
      if Result /= Success then
         return;
      end if;
      Read_BPC;
      if Result /= Success then
         return;
      end if;
      Read_Space (Done);
      if Result /= Success or else Done then
         return;
      end if;
      if Item.JPX and then not Item.Stencil then
         return;   --  the decode array is ignored; defaults are set once the precision is known
      end if;
      --  Decode defaults and array.
      Default_Decodes;
      Walk.Direct (Entry_Of (Dict, "Decode", "D", Inline), V, Result);
      if Result /= Success then
         return;
      end if;
      if not Objects.Is_Null (V) then
         Read_Decode_Array;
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

   --  JPXDecode: the samples, and the header fields the data supplies.
   procedure JPX_Samples
     (Walk    : in out Resolver.Traversal;
      H       : in out Header;
      Bytes   : in out Byte_Buffers.Owned;
      Tints   : in out Functions.Store;
      Output  : in out Byte_Buffers.Owned;
      Opacity : in out Byte_Buffers.Owned;
      Premult : out Boolean;
      Result  : out Status)
   is
      Op : constant not null access Budgets.Operation := Walk.Op;
      D  : JPX.Decoded;

      function Device_Of (Count : Natural) return DC.Colour_Space_Kind is
        (case Count is when 1 => DC.Device_Gray, when 3 => DC.Device_RGB, when others => DC.Device_CMYK);

      --  The component count of an enumerated JPX colour space.
      function Enumerated_Colours return Natural is
        (case D.Colour is when JPX.Gray => 1, when JPX.RGB => 3, when others => 4);

      --  The embedded ICC profile, added to the store when usable.
      procedure Use_Profile is
         Profile : ICC.Profile;
         Outcome : ICC.Outcome;
         Id      : Functions.Profile_Id;
      begin
         ICC.Parse (Byte_Buffers.Data (D.ICC) (1 .. Byte_Buffers.Length (D.ICC)), D.Colours,
                    Natural (Op.Profile.Function_Samples), Profile, Outcome);
         case Outcome is
            when ICC.Usable =>
               Functions.Add_Profile (Tints, Profile, (0, 0), Id);
               H.Space.Profile := Id;
            when ICC.Too_Large =>
               Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            when ICC.Unsupported =>
               Op.Note (Diagnostics.Colour_Space_Unsupported, Diagnostics.Warning);
               H.Space.ICC := True;
            when ICC.Malformed | ICC.Mismatch =>
               Op.Note (Diagnostics.Resource_Invalid, Diagnostics.Warning);
               H.Space.ICC := True;
         end case;
      end Use_Profile;

      --  Without /ColorSpace: the space the data declares.
      procedure Space_From_Data is
      begin
         H.Space := (others => <>);
         case D.Colour is
            when JPX.By_Count | JPX.Unmanaged =>
               if D.Colours not in 1 | 3 | 4 then
                  Op.Fail (Diagnostics.Colour_Space_Unsupported, Unsupported_Feature, Result);
                  return;
               end if;
               H.Space.Device := Device_Of (D.Colours);
               H.Space.ICC := D.Colour = JPX.Unmanaged;   --  not converted: flagged
            when JPX.Gray | JPX.RGB | JPX.CMYK =>
               if D.Colours /= Enumerated_Colours then
                  Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
                  return;
               end if;
               H.Space.Device := Device_Of (D.Colours);
            when JPX.Profile =>
               if D.Colours not in 1 | 3 | 4 then
                  Op.Fail (Diagnostics.Colour_Space_Unsupported, Unsupported_Feature, Result);
                  return;
               end if;
               H.Space.Device := Device_Of (D.Colours);
               Use_Profile;
               if Result /= Success then
                  return;
               end if;
         end case;
         H.N := D.Colours;
      end Space_From_Data;

      --  Decode defaults for the data's precision.
      procedure Default_Decodes is
      begin
         for K in 1 .. H.N loop
            if H.Space.Indexed then
               H.Decode_Min (K) := 0.0;
               H.Decode_Max (K) := Long_Float (2 ** H.BPC - 1);
            else
               CS.Default_Decode (H.Space, K, H.Decode_Min (K), H.Decode_Max (K));
            end if;
         end loop;
      end Default_Decodes;
   begin
      Premult := False;
      if Byte_Buffers.Is_Empty (Bytes) then
         Op.Fail (Diagnostics.Filter_Data_Corrupt, Invalid_Document, Result);
         return;
      end if;
      JPX.Decode (Op.all, Byte_Buffers.Data (Bytes) (1 .. Byte_Buffers.Length (Bytes)),
                  Want_Alpha => H.SMask_In_Data /= 0 and then not H.Stencil,
                  Raw_Index  => not H.Stencil and then not H.From_Data and then H.Space.Indexed,
                  Item       => D, Result => Result,
                  Min_Width  => H.Want_Width, Min_Height => H.Want_Height);
      if Result /= Success then
         return;
      end if;
      if D.Full_Width /= H.Width or else D.Full_Height /= H.Height then
         Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);   --  codec/dictionary mismatch
         return;
      end if;
      --  A reduced decode: the image is the smaller grid from here on.
      H.Width := D.Width;
      H.Height := D.Height;
      if H.Stencil then
         if D.Colours /= 1 then
            Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
            return;
         end if;
      elsif H.From_Data then
         Space_From_Data;
         if Result /= Success then
            return;
         end if;
      elsif D.Colours /= CS.Components (H.Space) then
         Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);   --  /ColorSpace and data disagree
         return;
      end if;
      H.BPC := D.BPC;
      if not H.Stencil then
         Default_Decodes;
      end if;
      Byte_Buffers.Move (Output, D.Samples);
      Byte_Buffers.Move (Opacity, D.Alpha);
      Premult := D.Premultiplied;
      Result := Success;
   end JPX_Samples;

   --  JBIG2Decode: the page of the embedded stream, with /JBIG2Globals (SPECIFICATION D19).
   procedure JBIG2_Samples
     (Walk   : in out Resolver.Traversal;
      H      : Header;
      Params : Objects.Object;
      Bytes  : in out Byte_Buffers.Owned;
      Output : in out Byte_Buffers.Owned;
      Result : out Status)
   is
      Op      : constant not null access Budgets.Operation := Walk.Op;
      Globals : Byte_Buffers.Owned;
      Shared  : Objects.Object := Objects.Null_Value;
      W, Ht   : Natural;
   begin
      if H.N /= 1 or else H.BPC /= 1 then
         Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);   --  JBIG2 is one bit per sample
         return;
      end if;
      if Byte_Buffers.Is_Empty (Bytes) then
         Op.Fail (Diagnostics.Filter_Data_Corrupt, Invalid_Document, Result);
         return;
      end if;
      if Objects.Kind (Params) = Objects.Dictionary_Object then
         Walk.Direct (Objects.Get (Params, "JBIG2Globals"), Shared, Result);
         if Result /= Success then
            return;
         end if;
      end if;
      if not Objects.Is_Null (Shared) then
         if Objects.Kind (Shared) /= Objects.Stream_Object then
            Op.Fail (Diagnostics.Filter_Parameters_Invalid, Invalid_Document, Result);
            return;
         end if;
         Filters.Decode_Stream (Op.all, Walk.Owner.Source.all, Shared, Globals, Result);
         if Result /= Success then
            return;
         end if;
      end if;
      if Byte_Buffers.Is_Empty (Globals) then
         declare
            None : constant Byte_Array (1 .. 0) := [others => 0];
         begin
            JB2.Decode (Op.all, Byte_Buffers.Data (Bytes) (1 .. Byte_Buffers.Length (Bytes)), None, Output, W, Ht,
                        Result);
         end;
      else
         JB2.Decode (Op.all, Byte_Buffers.Data (Bytes) (1 .. Byte_Buffers.Length (Bytes)),
                     Byte_Buffers.Data (Globals) (1 .. Byte_Buffers.Length (Globals)), Output, W, Ht, Result);
      end if;
      if Result /= Success then
         return;
      end if;
      if W /= H.Width or else Ht /= H.Height then
         Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);   --  codec/dictionary mismatch
         return;
      end if;
      Result := Success;
   end JBIG2_Samples;

   --  DCTDecode: the samples, which must match the image dictionary; of a reduced decode, H is the smaller
   --  grid from here on.
   procedure DCT_Samples
     (Walk   : in out Resolver.Traversal;
      H      : in out Header;
      Params : Objects.Object;
      Bytes  : in out Byte_Buffers.Owned;
      Output : in out Byte_Buffers.Owned;
      Result : out Status)
   is
      Op       : constant not null access Budgets.Operation := Walk.Op;
      W, Ht, N : Natural;
      By       : constant DCT.Reduction := DCT.Largest_Reduction (H.Width, H.Height, H.Want_Width, H.Want_Height);
   begin
      if Byte_Buffers.Is_Empty (Bytes) then
         Op.Fail (Diagnostics.Filter_Data_Corrupt, Invalid_Document, Result);
         return;
      end if;
      DCT.Decode (Op.all, Byte_Buffers.Data (Bytes).all, Params, Output, W, Ht, N, Result, By);
      if Result /= Success then
         return;
      end if;
      if W /= H.Width or else Ht /= H.Height or else N /= H.N or else H.BPC /= 8 or else H.Stencil then
         Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);   --  codec/dictionary mismatch
         return;
      end if;
      H.Width := DCT.Reduced (H.Width, By);
      H.Height := DCT.Reduced (H.Height, By);
   end DCT_Samples;

   --  CCITTFaxDecode: one bit per sample, as many columns (and rows, when given) as the image.
   procedure CCITT_Samples
     (Walk   : in out Resolver.Traversal;
      H      : Header;
      Params : Objects.Object;
      Bytes  : in out Byte_Buffers.Owned;
      Output : in out Byte_Buffers.Owned;
      Result : out Status)
   is
      Op   : constant not null access Budgets.Operation := Walk.Op;
      P    : CCITT.Parameters;
      Rows : Natural;
   begin
      CCITT.Read_Parameters (Params, P, Result);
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
   end CCITT_Samples;

   --  Decoded samples of an image: byte filters and the optional codec.
   procedure Samples
     (Walk    : in out Resolver.Traversal;
      Dict    : Objects.Object;
      H       : in out Header;
      Encoded : in out Byte_Buffers.Owned;
      Inline  : Boolean;
      Tints   : in out Functions.Store;
      Output  : in out Byte_Buffers.Owned;
      Opacity : in out Byte_Buffers.Owned;
      Premult : out Boolean;
      Result  : out Status;
      Keep_Partial : Boolean;
      Truncated    : out Boolean)
   is
      Op     : constant not null access Budgets.Operation := Walk.Op;
      Filter : Objects.Object;
      Parms  : Objects.Object;
      Stage  : Filters.Image_Stage;
      Bytes  : Byte_Buffers.Owned;
      Crypt  : Boolean;
   begin
      Premult := False;
      Truncated := False;
      Walk.Direct (Entry_Of (Dict, "Filter", "F", Inline), Filter, Result);
      if Result /= Success then
         return;
      end if;
      Walk.Direct (Entry_Of (Dict, "DecodeParms", "DP", Inline), Parms, Result);
      if Result /= Success then
         return;
      end if;
      Truncated := False;
      Crypt := not Inline and then Sources.Security (Walk.Owner.Source).Active;
      if Keep_Partial then
         Filters.Decode_Bytes_Partial
           (Op.all, Encoded, Filter, Parms, True, Inline, Bytes, Stage, Truncated, Result, Crypt_Applied => Crypt);
      else
         Filters.Decode_Bytes (Op.all, Encoded, Filter, Parms, True, Inline, Bytes, Stage, Result,
                               Crypt_Applied => Crypt);
      end if;
      if Result /= Success then
         return;
      end if;
      if not Stage.Present then
         Byte_Buffers.Move (Output, Bytes);
      elsif Stage.Kind = Filters.DCT then
         DCT_Samples (Walk, H, Stage.Params, Bytes, Output, Result);
      elsif Stage.Kind = Filters.JPX then
         JPX_Samples (Walk, H, Bytes, Tints, Output, Opacity, Premult, Result);
      elsif Stage.Kind = Filters.JBIG2 then
         JBIG2_Samples (Walk, H, Stage.Params, Bytes, Output, Result);
      elsif Stage.Kind = Filters.CCITT_Fax then
         CCITT_Samples (Walk, H, Stage.Params, Bytes, Output, Result);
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
      Result    : out Status;
      Intent    : ICC.Intent := ICC.Relative_Colorimetric;
      Want_Width  : Natural := 0;
      Want_Height : Natural := 0;
      Keep_Partial : Boolean := False;
      Output_Intent : access constant ICC.Profile := null;
      Keep_Tints  : Boolean := False) is separate;

   procedure Load_Stream
     (Walk      : in out Resolver.Traversal;
      Stream    : Objects.Object;
      Resources : Objects.Object;
      Target    : out Image_Access;
      Result    : out Status;
      Intent    : ICC.Intent := ICC.Relative_Colorimetric;
      Want_Width  : Natural := 0;
      Want_Height : Natural := 0;
      Keep_Partial : Boolean := False;
      Output_Intent : access constant ICC.Profile := null;
      Keep_Tints  : Boolean := False)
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
         Load (Walk, Objects.Stream_Dictionary (Stream), Encoded, Resources, False, Target, Result, Intent,
               Want_Width, Want_Height, Keep_Partial, Output_Intent, Keep_Tints);
      end if;
      Walk.Op.Set_Location (Saved);
   end Load_Stream;

end Pdflib.Internal.Images;
