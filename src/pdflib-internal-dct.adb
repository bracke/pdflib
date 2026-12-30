with Ada.Task_Attributes;
with Ada.Unchecked_Deallocation;
with Jpeglib;
with Jpeglib.Decoding;
with Jpeglib.Errors;
with Jpeglib.Images;
with Jpeglib.Limits;
with Jpeglib.Results;
with Jpeglib.Streams;
with Pdflib.Diagnostics;
with Pdflib.Limits;

package body Pdflib.Internal.DCT is

   use type Objects.Object_Kind;
   use type Jpeglib.Component_Count;
   use type Jpeglib.Sample_Precision;
   use type Interfaces.Unsigned_8;

   procedure Free_Jpeg is new Ada.Unchecked_Deallocation
     (Jpeglib.Streams.Byte_Array, Jpeglib.Streams.Byte_Array_Access);

   --  The operation a task is decoding for, polled by jpeglib through
   --  Options.Continue (a function without arguments, so it is found per
   --  task), and the status its poll answered.
   type Decoding_Operation is record
      Op      : access Budgets.Operation := null;
      Stopped : Status := Success;
   end record;

   package Current is new Ada.Task_Attributes (Decoding_Operation, (Op => null, Stopped => Success));

   function Keep_Decoding return Boolean is
      Item : constant Current.Attribute_Handle := Current.Reference;
   begin
      if Item.Op = null then
         return True;
      end if;
      if Item.Stopped = Success then
         Item.Stopped := Item.Op.Poll;
      end if;
      return Item.Stopped = Success;
   end Keep_Decoding;

   --  The Adobe APP14 transform byte: -1 when there is no Adobe marker.
   function Adobe_Transform (Input : Byte_Array) return Integer is
      Pos : Natural := Input'First + 2;   --  after SOI
   begin
      while Pos + 3 <= Input'Last loop
         exit when Input (Pos) /= 16#FF#;
         declare
            Marker : constant Byte := Input (Pos + 1);
            Length : constant Natural := Natural (Input (Pos + 2)) * 256 + Natural (Input (Pos + 3));
         begin
            exit when Marker = 16#DA# or else Marker = 16#D9#;   --  SOS / EOI: no more headers
            if Marker = 16#EE# and then Length >= 12 and then Pos + 1 + Length <= Input'Last
              and then Input (Pos + 4 .. Pos + 8) = [Character'Pos ('A'), Character'Pos ('d'), Character'Pos ('o'),
                                                    Character'Pos ('b'), Character'Pos ('e')]
            then
               return Integer (Input (Pos + 15));
            end if;
            exit when Length < 2;
            Pos := Pos + 2 + Length;
         end;
      end loop;
      return -1;
   end Adobe_Transform;

   --  Whether the header describes an 8-bit, 1-, 3- or 4-component image of known height.
   function Supported (Info : Jpeglib.Decoding.Image_Info) return Boolean is
     (not (Info.Precision /= 8 or else Info.Components not in 1 | 3 | 4 or else not Info.Height_Defined));

   --  Whether the image dimensions are within the profile's image limits.
   function Fits (Info : Jpeglib.Decoding.Image_Info; Profile : Pdflib.Limits.Limit_Profile) return Boolean is
     (not (Long_Long_Integer (Info.Width) > Long_Long_Integer (Profile.Image_Width)
           or else Long_Long_Integer (Info.Height) > Long_Long_Integer (Profile.Image_Height)
           or else Long_Long_Integer (Info.Width) * Long_Long_Integer (Info.Height)
                   > Long_Long_Integer (Profile.Image_Pixels)));

   --  Whether the decode parameters carry a /ColorTransform entry.
   function Has_Transform (Params : Objects.Object) return Boolean is
     (Objects.Kind (Params) = Objects.Dictionary_Object and then Objects.Has_Key (Params, "ColorTransform"));

   --  Whether the /ColorTransform entry is the integer 0 or 1.
   function Valid_Transform (Params : Objects.Object) return Boolean is
     (not (Objects.Kind (Objects.Get (Params, "ColorTransform")) /= Objects.Integer_Object
           or else Objects.Integer_Value (Objects.Get (Params, "ColorTransform")) not in 0 .. 1));

   --  Chooses jpeglib's colour model and output format for the component count and colour transform.
   procedure Set_Model
     (Components : Natural;
      Transform  : Integer;
      Options    : in out Jpeglib.Decoding.Options) is
   begin
      case Components is
         when 1 =>
            Options.Color_Model := Jpeglib.Grayscale;
            Options.Output_Format := Jpeglib.Images.Gray_8;
         when 3 =>
            Options.Color_Model := (if Transform = 0 then Jpeglib.RGB else Jpeglib.YCbCr);
            Options.Output_Format := Jpeglib.Images.RGB_24;
         when others =>
            Options.Color_Model := (if Transform in 1 | 2 then Jpeglib.YCCK else Jpeglib.CMYK);
            Options.Output_Format := Jpeglib.Images.CMYK_32;
      end case;
   end Set_Model;

   function Largest_Reduction (Width, Height : Positive; Want_Width, Want_Height : Natural) return Reduction is
      Result : Reduction := 1;
   begin
      if Want_Width > 0 and then Want_Height > 0 then
         for By in Reduction loop
            if Reduced (Width, By) >= Want_Width and then Reduced (Height, By) >= Want_Height then
               Result := By;
            end if;
         end loop;
      end if;
      return Result;
   end Largest_Reduction;

   procedure Decode
     (Op         : in out Budgets.Operation;
      Input      : Byte_Array;
      Params     : Objects.Object;
      Output     : in out Byte_Buffers.Owned;
      Width      : out Natural;
      Height     : out Natural;
      Components : out Natural;
      Result     : out Status;
      By         : Reduction := 1)
   is
      Profile   : constant Pdflib.Limits.Limit_Profile := Op.Profile;
      Data      : Jpeglib.Streams.Byte_Array_Access := new Jpeglib.Streams.Byte_Array (1 .. Input'Length);
      Source    : aliased Jpeglib.Streams.Memory_Source;
      Decoder   : Jpeglib.Decoding.Decoder;
      Info      : Jpeglib.Decoding.Image_Info;
      R         : Jpeglib.Results.Result;
      Options   : Jpeglib.Decoding.Options;
      Bounds    : Jpeglib.Limits.Limit_Set := Jpeglib.Limits.Default_Limits;
      Transform : Integer := -1;

      procedure Clean is
      begin
         Jpeglib.Decoding.Finalize (Decoder);
         Free_Jpeg (Data);
      end Clean;

      --  Fails by jpeglib's first error: a limit, a feature it does not decode, or damaged data.
      procedure Corrupt (Item : Jpeglib.Results.Result) is
         use type Jpeglib.Errors.Error_Code;
         Code : constant Jpeglib.Errors.Error_Code := Item.First_Error.Code;
      begin
         Clean;
         if Code in Jpeglib.Errors.Pixel_Count_Exceeded | Jpeglib.Errors.Output_Limit_Exceeded
           | Jpeglib.Errors.Metadata_Limit_Exceeded
         then
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         elsif Code = Jpeglib.Errors.Unsupported_Feature then
            Op.Fail (Diagnostics.Filter_Unsupported, Unsupported_Feature, Result);
         elsif Code = Jpeglib.Errors.Internal_Invariant_Failed then
            Op.Fail (Diagnostics.Internal_Consistency, Internal_Error, Result);
         else
            Op.Fail (Diagnostics.Filter_Data_Corrupt, Invalid_Document, Result);
         end if;
      end Corrupt;
   begin
      Width := 0;
      Height := 0;
      Components := 0;
      if Input'Length < 4 then
         Free_Jpeg (Data);
         Op.Fail (Diagnostics.Filter_Data_Corrupt, Invalid_Document, Result);
         return;
      end if;
      for K in Input'Range loop
         Data (K - Input'First + 1) := Jpeglib.Byte (Input (K));
      end loop;
      Bounds.Max_Width := Jpeglib.Image_Width (Profile.Image_Width);
      Bounds.Max_Height := Jpeglib.Image_Height (Profile.Image_Height);
      Bounds.Max_Pixels := Jpeglib.Pixel_Count (Profile.Image_Pixels);
      Bounds.Max_Output_Bytes := Jpeglib.Byte_Count (Profile.Image_Decoded_Bytes);
      Bounds.Max_Allocation_Bytes := Jpeglib.Byte_Count (Profile.Operation_Work_Bytes);
      Bounds.Max_Coefficient_Bytes := Jpeglib.Byte_Count (Profile.Operation_Work_Bytes);

      --  Pass 1: header only.
      Jpeglib.Streams.Open (Source, Jpeglib.Streams.Const_Byte_Array_Access (Data));
      Jpeglib.Decoding.Initialize (Decoder, Source'Access, Options, Bounds);
      R := Jpeglib.Decoding.Read_Header (Decoder);
      if not Jpeglib.Results.Succeeded (R) then
         Corrupt (R);
         return;
      end if;
      Info := Jpeglib.Decoding.Header (Decoder);
      Jpeglib.Decoding.Finalize (Decoder);
      if not Supported (Info) then
         Free_Jpeg (Data);
         Op.Fail (Diagnostics.Image_Invalid, Unsupported_Feature, Result);
         return;
      end if;
      if not Fits (Info, Profile) then
         Free_Jpeg (Data);
         Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      Width := Natural (Info.Width);
      Height := Natural (Info.Height);
      Components := Natural (Info.Components);

      --  Colour transform per the DCTDecode rules.
      if Has_Transform (Params) then
         if not Valid_Transform (Params) then
            Free_Jpeg (Data);
            Op.Fail (Diagnostics.Filter_Parameters_Invalid, Invalid_Document, Result);
            return;
         end if;
         Transform := Integer (Objects.Integer_Value (Objects.Get (Params, "ColorTransform")));
      else
         Transform := Adobe_Transform (Input);
      end if;
      Set_Model (Components, Transform, Options);
      Options.IDCT_Scaling :=
        (case By is
            when 1 => Jpeglib.Decoding.Full_Size,
            when 2 => Jpeglib.Decoding.Half_Size,
            when 4 => Jpeglib.Decoding.Quarter_Size,
            when 8 => Jpeglib.Decoding.Eighth_Size);

      declare
         Columns : constant Positive := Reduced (Width, By);
         Rows    : constant Positive := Reduced (Height, By);
         Bytes   : constant Byte_Count := Byte_Count (Columns) * Byte_Count (Rows) * Byte_Count (Components);
         Pixels  : aliased Jpeglib.Streams.Byte_Array_Access;
         View    : Jpeglib.Images.Mutable_Image_View;
         Builder : Byte_Buffers.Builder;
      begin
         Op.Reserve_Work (Bytes, Result);
         if Result /= Success then
            Free_Jpeg (Data);
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         Pixels := new Jpeglib.Streams.Byte_Array (1 .. Natural (Bytes));
         View := (Descriptor => (Width            => Jpeglib.Image_Width (Columns),
                                 Height           => Jpeglib.Image_Height (Rows),
                                 Format           => Options.Output_Format,
                                 Stride           => Jpeglib.Row_Stride (Columns * Components),
                                 Accessible_Bytes => Jpeglib.Byte_Count (Bytes)),
                  Storage    => Pixels);
         --  Pass 2: the pixels, polling cancellation and the deadline as
         --  jpeglib decodes (each 4,096 input bytes and reconstruction row).
         Options.Continue := Keep_Decoding'Access;
         Current.Set_Value ((Op => Op'Unchecked_Access, Stopped => Success));
         Jpeglib.Streams.Open (Source, Jpeglib.Streams.Const_Byte_Array_Access (Data));
         Jpeglib.Decoding.Initialize (Decoder, Source'Access, Options, Bounds);
         R := Jpeglib.Decoding.Read_Header (Decoder);
         if Jpeglib.Results.Succeeded (R) then
            R := Jpeglib.Decoding.Decode_Image (Decoder, View);
         end if;
         declare
            Stopped : constant Status := Current.Value.Stopped;
         begin
            Current.Set_Value ((Op => null, Stopped => Success));
            if Stopped /= Success then
               Free_Jpeg (Pixels);
               Op.Release_Work (Bytes);
               Clean;
               Result := Stopped;
               return;
            end if;
         end;
         if not Jpeglib.Results.Succeeded (R) then
            Free_Jpeg (Pixels);
            Op.Release_Work (Bytes);
            Corrupt (R);
            return;
         end if;
         Builder.Start (Op'Unchecked_Access, Bytes);
         for K in Pixels'Range loop
            Builder.Append (Byte (Pixels (K)), Result);
            exit when Result /= Success;
         end loop;
         Free_Jpeg (Pixels);
         Op.Release_Work (Bytes);
         if Result = Success then
            Builder.Finish (Output, Result);
         end if;
         Clean;
      end;
   end Decode;

end Pdflib.Internal.DCT;
