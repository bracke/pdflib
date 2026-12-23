with Ada.Task_Attributes;
with Ada.Unchecked_Deallocation;
with Interfaces;
with Jpeglib;
with Jpeglib.Errors;
with Jpeglib.JPEG2000;
with Jpeglib.Results;
with Jpeglib.Streams;
with Pdflib.Diagnostics;
with Pdflib.Limits;

package body Pdflib.Internal.JPX is

   package J2K renames Jpeglib.JPEG2000;

   use type Interfaces.Unsigned_32;
   use type Jpeglib.Errors.Error_Code;
   use type J2K.Channel_Type;
   use type J2K.Colour_Method;
   use type J2K.Sample_Count;
   use type J2K.Dimension;
   use type J2K.Precision_Bits;
   use type Jpeglib.Byte_Count;

   type Sample_Array_Access is access J2K.Sample_Array;

   procedure Free_Data is new Ada.Unchecked_Deallocation
     (Jpeglib.Streams.Byte_Array, Jpeglib.Streams.Byte_Array_Access);
   procedure Free_Samples is new Ada.Unchecked_Deallocation (J2K.Sample_Array, Sample_Array_Access);

   --  The operation a task is decoding for, polled through Options.Continue
   --  (a function without arguments, so it is found per task), and the
   --  status its poll answered.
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

   Max_Colours : constant := 8;
   type Channel_List is array (1 .. Max_Colours) of J2K.Channel_Index;

   procedure Decode
     (Op         : in out Budgets.Operation;
      Input      : Byte_Array;
      Want_Alpha : Boolean;
      Raw_Index  : Boolean;
      Item       : in out Decoded;
      Result     : out Status;
      Min_Width  : Natural := 0;
      Min_Height : Natural := 0)
   is
      Bounds  : constant Pdflib.Limits.Limit_Profile := Op.Profile;
      Data    : Jpeglib.Streams.Byte_Array_Access;
      Opts    : J2K.Options;
      Info    : J2K.Header_Info;
      R       : Jpeglib.Results.Result;
      Colour  : Channel_List := [others => 1];
      N       : Natural := 0;
      Alpha   : Natural := 0;   --  the opacity channel, 0 when none is used
      Premult : Boolean := False;
      YCC     : Boolean := False;

      --  Maps a failed jpeglib result to the pipeline's status.
      procedure Fail_With (Item : Jpeglib.Results.Result) is
         Code : constant Jpeglib.Errors.Error_Code := Item.First_Error.Code;
      begin
         if Current.Value.Stopped /= Success then
            Result := Current.Value.Stopped;
         elsif Code = Jpeglib.Errors.Operation_Cancelled then
            Result := Op.Poll;
            if Result = Success then
               Op.Fail (Diagnostics.Internal_Consistency, Internal_Error, Result);
            end if;
         elsif Code = Jpeglib.Errors.Unsupported_Feature then
            Op.Fail (Diagnostics.Filter_Unsupported, Unsupported_Feature, Result);
         elsif Code in Jpeglib.Errors.Pixel_Count_Exceeded | Jpeglib.Errors.Output_Limit_Exceeded
           | Jpeglib.Errors.Metadata_Limit_Exceeded
         then
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         elsif Code = Jpeglib.Errors.Internal_Invariant_Failed then
            Op.Fail (Diagnostics.Internal_Consistency, Internal_Error, Result);
         else
            Op.Fail (Diagnostics.Filter_Data_Corrupt, Invalid_Document, Result);
         end if;
      end Fail_With;

      function Limit (Value : Long_Long_Integer; Ceiling : Long_Long_Integer) return Long_Long_Integer is
        (Long_Long_Integer'Min (Value, Ceiling));
   begin
      Result := Success;
      if Input'Length < 2 then
         Op.Fail (Diagnostics.Filter_Data_Corrupt, Invalid_Document, Result);
         return;
      end if;
      Data := new Jpeglib.Streams.Byte_Array (1 .. Input'Length);
      for K in Input'Range loop
         Data (K - Input'First + 1) := Jpeglib.Byte (Input (K));
      end loop;
      Opts.Max_Samples :=
        J2K.Sample_Count (Limit (Long_Long_Integer (Bounds.Image_Decoded_Bytes), 2 ** 40));
      Opts.Max_Working_Bytes :=
        Jpeglib.Byte_Count (Limit (Long_Long_Integer (Bounds.Operation_Work_Bytes),
                                   Long_Long_Integer (Jpeglib.Byte_Count'Last)));
      Opts.Continue := Keep_Decoding'Access;
      Current.Set_Value ((Op => Op'Unchecked_Access, Stopped => Success));

      --  Header, before any sample allocation.
      J2K.Read_Header (Data.all, Opts, Info, R);
      if not Jpeglib.Results.Succeeded (R) then
         Fail_With (R);
         Current.Set_Value ((Op => null, Stopped => Success));
         Free_Data (Data);
         return;
      end if;
      if Info.Width = 0 or else Info.Height = 0
        or else Long_Long_Integer (Info.Width) > Long_Long_Integer (Bounds.Image_Width)
        or else Long_Long_Integer (Info.Height) > Long_Long_Integer (Bounds.Image_Height)
        or else Long_Long_Integer (Info.Width) * Long_Long_Integer (Info.Height)
                > Long_Long_Integer (Bounds.Image_Pixels)
      then
         Current.Set_Value ((Op => null, Stopped => Success));
         Free_Data (Data);
         Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      Item.Full_Width := Natural (Info.Width);
      Item.Full_Height := Natural (Info.Height);
      Item.Reduced := 0;

      --  Resolution reduction: the most levels that still leave the size asked for. The levels are
      --  counted over every tile-part header (Read_Reduced_Header), not the main header alone.
      if Min_Width > 0 or else Min_Height > 0 then
         declare
            All_Levels : J2K.Header_Info;
            Levels     : Natural;
            Drop       : Natural := 0;
         begin
            J2K.Read_Reduced_Header (Data.all, Opts, All_Levels, R);
            if not Jpeglib.Results.Succeeded (R) then
               Fail_With (R);
               Current.Set_Value ((Op => null, Stopped => Success));
               Free_Data (Data);
               return;
            end if;
            Levels := All_Levels.Levels;
            while Drop < Levels and then Drop < 30
              and then Long_Float (Info.Width) / 2.0 ** (Drop + 1) >= Long_Float (Min_Width)
              and then Long_Float (Info.Height) / 2.0 ** (Drop + 1) >= Long_Float (Min_Height)
            loop
               Drop := Drop + 1;
            end loop;
            if Drop > 0 then
               Opts.Reduce := Drop;
               J2K.Read_Reduced_Header (Data.all, Opts, Info, R);
               if not Jpeglib.Results.Succeeded (R) then
                  Fail_With (R);
                  Current.Set_Value ((Op => null, Stopped => Success));
                  Free_Data (Data);
                  return;
               end if;
               if Info.Width = 0 or else Info.Height = 0 then
                  Current.Set_Value ((Op => null, Stopped => Success));
                  Free_Data (Data);
                  Op.Fail (Diagnostics.Internal_Consistency, Internal_Error, Result);
                  return;
               end if;
               Item.Reduced := Drop;
            end if;
         end;
      end if;

      --  Colour and opacity channels.
      declare
         By_Association : Boolean := True;
         Seen           : array (1 .. Max_Colours) of Boolean := [others => False];
         Count          : Natural := 0;
      begin
         for K in 1 .. Info.Channels loop
            declare
               C : constant J2K.Channel_Info := Info.Channel (K);
            begin
               if C.Kind in J2K.Opacity_Channel | J2K.Premultiplied_Opacity_Channel then
                  if Want_Alpha and then Alpha = 0 and then C.Association in J2K.Association_Whole_Image
                    | J2K.Association_None
                  then
                     Alpha := Natural (K);
                     Premult := C.Kind = J2K.Premultiplied_Opacity_Channel;
                  end if;
               else
                  Count := Count + 1;
                  if Count > Max_Colours then
                     Current.Set_Value ((Op => null, Stopped => Success));
                     Free_Data (Data);
                     Op.Fail (Diagnostics.Filter_Unsupported, Unsupported_Feature, Result);
                     return;
                  end if;
                  Colour (Count) := K;
               end if;
            end;
         end loop;
         N := Count;
         if N = 0 then
            Current.Set_Value ((Op => null, Stopped => Success));
            Free_Data (Data);
            Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
            return;
         end if;
         --  A cdef that numbers every colour channel 1 .. N orders them.
         for K in 1 .. N loop
            declare
               A : constant Natural := Info.Channel (Colour (K)).Association;
            begin
               if A not in 1 .. N or else Seen (A) then
                  By_Association := False;
               else
                  Seen (A) := True;
               end if;
            end;
         end loop;
         if By_Association then
            declare
               Ordered : Channel_List := Colour;
            begin
               for K in 1 .. N loop
                  Ordered (Info.Channel (Colour (K)).Association) := Colour (K);
               end loop;
               Colour := Ordered;
            end;
         end if;
      end;

      --  Colour specification.
      Item.Colour := By_Count;
      case Info.Colour is
         when J2K.No_Colour_Specification =>
            Item.Colour := By_Count;
         when J2K.Enumerated =>
            if Info.Colour_Space = J2K.Colour_Space_SRGB then
               Item.Colour := RGB;
            elsif Info.Colour_Space = J2K.Colour_Space_Greyscale then
               Item.Colour := Gray;
            elsif Info.Colour_Space = J2K.Colour_Space_CMYK then
               Item.Colour := CMYK;
            elsif Info.Colour_Space = J2K.Colour_Space_SYCC and then N = 3 then
               Item.Colour := RGB;
               YCC := True;
            else
               Item.Colour := Unmanaged;
            end if;
         when J2K.Restricted_ICC | J2K.Any_ICC =>
            if Info.ICC_Length = 0 or else Long_Long_Integer (Info.ICC_Length) > 16#100_0000# then
               Item.Colour := Unmanaged;
            else
               declare
                  Bytes  : Jpeglib.Streams.Byte_Array (1 .. Natural (Info.ICC_Length));
                  Length : Jpeglib.Byte_Count;
                  B      : Byte_Buffers.Builder;
               begin
                  J2K.Copy_ICC_Profile (Data.all, Opts, Bytes, Length, R);
                  if not Jpeglib.Results.Succeeded (R) then
                     Fail_With (R);
                     Current.Set_Value ((Op => null, Stopped => Success));
                     Free_Data (Data);
                     return;
                  end if;
                  B.Start (Op'Unchecked_Access, Byte_Count (Length));
                  for K in 1 .. Natural (Length) loop
                     B.Append (Byte (Bytes (K)), Result);
                     exit when Result /= Success;
                  end loop;
                  if Result = Success then
                     B.Finish (Item.ICC, Result);
                  end if;
                  if Result /= Success then
                     Current.Set_Value ((Op => null, Stopped => Success));
                     Free_Data (Data);
                     return;
                  end if;
                  Item.Colour := Profile;
               end;
            end if;
         when J2K.Other_Method =>
            Item.Colour := Unmanaged;
      end case;

      --  Output precision.
      declare
         Wide : Boolean := False;
      begin
         for K in 1 .. N loop
            Wide := Wide or else Info.Channel (Colour (K)).Precision > 8;
         end loop;
         if Raw_Index then
            if N /= 1 or else Wide or else Info.Channel (Colour (1)).Signed then
               Current.Set_Value ((Op => null, Stopped => Success));
               Free_Data (Data);
               Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
               return;
            end if;
         end if;
         Item.BPC := (if Wide and then not YCC then 16 else 8);
      end;

      --  Samples.
      declare
         Needed  : constant J2K.Sample_Count := J2K.Required_Length (Info);
         Work    : Byte_Count;
         Samples : Sample_Array_Access;
         Width   : constant Natural := Natural (Info.Width);
         Height  : constant Natural := Natural (Info.Height);
         Out_Max : constant Long_Float := Long_Float (2 ** Item.BPC - 1);

         --  Sample of channel Ch at image position (X, Y): a sub-sampled
         --  channel repeats each sample over its grid cell.
         function Raw (Ch : J2K.Channel_Index; X, Y : Natural) return Interfaces.Integer_32 is
            C      : constant J2K.Channel_Info := Info.Channel (Ch);
            XR     : constant Long_Long_Integer := Long_Long_Integer (C.X_Subsampling);
            YR     : constant Long_Long_Integer := Long_Long_Integer (C.Y_Subsampling);
            X0     : constant Long_Long_Integer := Long_Long_Integer (Info.X_Offset);
            Y0     : constant Long_Long_Integer := Long_Long_Integer (Info.Y_Offset);
            CX     : constant Long_Long_Integer :=
              Long_Long_Integer'Max (0, Long_Long_Integer'Min
                (Long_Long_Integer (C.Width) - 1, (X0 + Long_Long_Integer (X)) / XR - (X0 + XR - 1) / XR));
            CY     : constant Long_Long_Integer :=
              Long_Long_Integer'Max (0, Long_Long_Integer'Min
                (Long_Long_Integer (C.Height) - 1, (Y0 + Long_Long_Integer (Y)) / YR - (Y0 + YR - 1) / YR));
            Base   : constant J2K.Sample_Count := J2K.Channel_Offset (Info, Ch);
            Index  : constant J2K.Sample_Index :=
              Samples'First + Base + J2K.Sample_Count (CY * Long_Long_Integer (C.Width) + CX);
         begin
            return Samples (Index);
         end Raw;

         --  Raw normalised to 0 .. 1.
         function Value (Ch : J2K.Channel_Index; X, Y : Natural) return Long_Float is
            C         : constant J2K.Channel_Info := Info.Channel (Ch);
            Range_Max : constant Long_Float := 2.0 ** Natural (C.Precision) - 1.0;
            V         : Long_Float := Long_Float (Raw (Ch, X, Y));
         begin
            if C.Signed then
               V := V + 2.0 ** (Natural (C.Precision) - 1);
            end if;
            return Long_Float'Max (0.0, Long_Float'Min (1.0, V / Range_Max));
         end Value;

         function Quantise (V : Long_Float) return Natural is
           (Natural (Long_Float'Rounding (V * Out_Max)));

         Colours  : Byte_Buffers.Builder;
         Opacity  : Byte_Buffers.Builder;
         Row      : Byte_Array (1 .. Width * N * (Item.BPC / 8));
         A_Row    : Byte_Array (1 .. Width);
      begin
         if Needed > J2K.Sample_Count (Integer'Last / 4) then
            Current.Set_Value ((Op => null, Stopped => Success));
            Free_Data (Data);
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         Work := Byte_Count (Needed) * 4;
         Op.Reserve_Work (Work, Result);
         if Result /= Success then
            Current.Set_Value ((Op => null, Stopped => Success));
            Free_Data (Data);
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         Samples := new J2K.Sample_Array (1 .. Needed);
         J2K.Decode (Data.all, Opts, Samples.all, Info, R);
         if not Jpeglib.Results.Succeeded (R) then
            Fail_With (R);
            Current.Set_Value ((Op => null, Stopped => Success));
            Free_Samples (Samples);
            Op.Release_Work (Work);
            Free_Data (Data);
            return;
         end if;
         Current.Set_Value ((Op => null, Stopped => Success));
         Free_Data (Data);
         Colours.Start (Op'Unchecked_Access, Byte_Count (Row'Length) * Byte_Count (Height));
         if Alpha /= 0 then
            Opacity.Start (Op'Unchecked_Access, Byte_Count (Width) * Byte_Count (Height));
         end if;
         for Y in 0 .. Height - 1 loop
            Op.Charge (Byte_Count (Width) * Byte_Count (N + 1) + 1, Result);
            exit when Result /= Success;
            for X in 0 .. Width - 1 loop
               if Raw_Index then
                  Row (X + 1) := Byte (Interfaces.Integer_32'Max
                                         (0, Interfaces.Integer_32'Min (255, Raw (Colour (1), X, Y))));
               elsif YCC then
                  declare
                     L  : constant Long_Float := Value (Colour (1), X, Y);
                     Cb : constant Long_Float := Value (Colour (2), X, Y) - 0.5;
                     Cr : constant Long_Float := Value (Colour (3), X, Y) - 0.5;
                     function Clip (V : Long_Float) return Long_Float is
                       (Long_Float'Max (0.0, Long_Float'Min (1.0, V)));
                  begin
                     Row (X * 3 + 1) := Byte (Quantise (Clip (L + 1.402 * Cr)));
                     Row (X * 3 + 2) := Byte (Quantise (Clip (L - 0.344_136 * Cb - 0.714_136 * Cr)));
                     Row (X * 3 + 3) := Byte (Quantise (Clip (L + 1.772 * Cb)));
                  end;
               else
                  for K in 1 .. N loop
                     declare
                        Q : constant Natural := Quantise (Value (Colour (K), X, Y));
                     begin
                        if Item.BPC = 16 then
                           Row ((X * N + K - 1) * 2 + 1) := Byte (Q / 256);
                           Row ((X * N + K - 1) * 2 + 2) := Byte (Q mod 256);
                        else
                           Row (X * N + K) := Byte (Q);
                        end if;
                     end;
                  end loop;
               end if;
               if Alpha /= 0 then
                  A_Row (X + 1) :=
                    Byte (Long_Float'Rounding (Value (J2K.Channel_Index (Alpha), X, Y) * 255.0));
               end if;
            end loop;
            Colours.Append (Row, Result);
            exit when Result /= Success;
            if Alpha /= 0 then
               Opacity.Append (A_Row, Result);
               exit when Result /= Success;
            end if;
         end loop;
         Free_Samples (Samples);
         Op.Release_Work (Work);
         if Result = Success then
            Colours.Finish (Item.Samples, Result);
         end if;
         if Result = Success and then Alpha /= 0 then
            Opacity.Finish (Item.Alpha, Result);
         end if;
         if Result /= Success then
            return;
         end if;
         Item.Width := Width;
         Item.Height := Height;
         Item.Colours := (if YCC then 3 else N);
         Item.Premultiplied := Premult and then Alpha /= 0;
      end;
   end Decode;

end Pdflib.Internal.JPX;
