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
   use type J2K.Dimension;
   use type J2K.Precision_Bits;
   use type Jpeglib.Byte_Count;

   procedure Free_Data is new Ada.Unchecked_Deallocation
     (Jpeglib.Streams.Byte_Array, Jpeglib.Streams.Byte_Array_Access);

   --  The decoded samples of the channels used, kept while the tiles arrive
   --  (jpeglib Decode_Tiles): a channel of at most 16 bits as its value
   --  offset by half its range when signed (clamped to 0 .. 2**Precision - 1),
   --  in 2 bytes; a wider channel as the raw sample, in 4.
   type Narrow_Array is array (Natural range <>) of Interfaces.Unsigned_16;
   type Narrow_Access is access Narrow_Array;
   type Wide_Array is array (Natural range <>) of Interfaces.Integer_32;
   type Wide_Access is access Wide_Array;
   procedure Free_Narrow is new Ada.Unchecked_Deallocation (Narrow_Array, Narrow_Access);
   procedure Free_Wide is new Ada.Unchecked_Deallocation (Wide_Array, Wide_Access);

   type Channel_Naturals is array (J2K.Channel_Index range <>) of Natural;
   type Channel_Samples is array (J2K.Channel_Index range <>) of Interfaces.Integer_32;
   type Channel_Flags is array (J2K.Channel_Index range <>) of Boolean;

   --  @field Used The channels stored.
   --  @field Is_Wide Stored in Wide rather than Narrow.
   --  @field Base First index of the channel's samples in its array.
   --  @field Width Samples per row of the channel.
   --  @field Shift Added to a signed narrow channel's samples.
   --  @field Top Largest narrow value, 2**Precision - 1.
   type Plane_Set (Count : J2K.Channel_Count) is limited record
      Narrow  : Narrow_Access;
      Wide    : Wide_Access;
      Used    : Channel_Flags (1 .. Count) := [others => False];
      Is_Wide : Channel_Flags (1 .. Count) := [others => False];
      Base    : Channel_Naturals (1 .. Count) := [others => 0];
      Width   : Channel_Naturals (1 .. Count) := [others => 0];
      Shift   : Channel_Samples (1 .. Count) := [others => 0];
      Top     : Channel_Samples (1 .. Count) := [others => 0];
   end record;
   type Plane_Set_Access is access all Plane_Set;

   --  The operation a task is decoding for, polled through Options.Continue
   --  (a function without arguments, so it is found per task), and the
   --  status its poll answered.
   --  Planes is what the task's Decode_Tiles fills (the sink is a library-level procedure, so its target is
   --  found per task).
   type Decoding_Operation is record
      Op      : access Budgets.Operation := null;
      Stopped : Status := Success;
      Planes  : Plane_Set_Access := null;
   end record;

   package Current is new Ada.Task_Attributes (Decoding_Operation, (Op => null, Stopped => Success, Planes => null));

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

   --  The channels of a tile that the planes describe.
   function Channel_Count_Of (View : J2K.Tile_View; Count : J2K.Channel_Count) return J2K.Channel_Count is
     (J2K.Channel_Count'Min (J2K.Channels (View), Count));

   procedure Store (View : J2K.Tile_View; Continue : out Boolean) is
      P : constant Plane_Set_Access := Current.Value.Planes;
   begin
      Continue := P /= null;
      if P = null then
         return;
      end if;
      for Ch in 1 .. Channel_Count_Of (View, P.Count) loop
         if P.Used (Ch) then
            for Y in J2K.First_Y (View, Ch) .. J2K.Last_Y (View, Ch) - 1 loop
               for X in J2K.First_X (View, Ch) .. J2K.Last_X (View, Ch) - 1 loop
                  declare
                     V     : constant Interfaces.Integer_32 := J2K.Sample (View, Ch, X, Y);
                     Index : constant Natural := P.Base (Ch) + Y * P.Width (Ch) + X;
                  begin
                     if P.Is_Wide (Ch) then
                        P.Wide (Index) := V;
                     else
                        --  Offset in 64 bits: V + Shift cannot overflow there.
                        P.Narrow (Index) := Interfaces.Unsigned_16
                          (Long_Long_Integer'Max
                             (0, Long_Long_Integer'Min
                                (Long_Long_Integer (P.Top (Ch)),
                                 Long_Long_Integer (V) + Long_Long_Integer (P.Shift (Ch)))));
                     end if;
                  end;
               end loop;
            end loop;
         end if;
      end loop;
   end Store;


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

      --  The copy of the compressed data jpeglib reads, counted as operation work.
      Data_Work : Byte_Count := 0;

      procedure Drop_Data is
      begin
         Free_Data (Data);
         if Data_Work > 0 then
            Op.Release_Work (Data_Work);
            Data_Work := 0;
         end if;
      end Drop_Data;

      --  Ends the decoding session: the task polls no operation any more and the compressed copy is freed.
      procedure Abandon is
      begin
         Current.Set_Value ((Op => null, Stopped => Success, Planes => null));
         Drop_Data;
      end Abandon;

      --  Whether the header's image size is nonzero and within the profile's image limits.
      function Fits return Boolean is
        (not (Info.Width = 0 or else Info.Height = 0
              or else Long_Long_Integer (Info.Width) > Long_Long_Integer (Bounds.Image_Width)
              or else Long_Long_Integer (Info.Height) > Long_Long_Integer (Bounds.Image_Height)
              or else Long_Long_Integer (Info.Width) * Long_Long_Integer (Info.Height)
                      > Long_Long_Integer (Bounds.Image_Pixels)));

      --  The main header, before any sample allocation.
      procedure Read_Main_Header is
      begin
         J2K.Read_Header (Data.all, Opts, Info, R);
         if not Jpeglib.Results.Succeeded (R) then
            Fail_With (R);
            Abandon;
            return;
         end if;
         if not Fits then
            Abandon;
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         Item.Full_Width := Natural (Info.Width);
         Item.Full_Height := Natural (Info.Height);
         Item.Reduced := 0;
      end Read_Main_Header;

      --  Resolution reduction: the most levels that still leave the size asked for. The levels are
      --  counted over every tile-part header (Read_Reduced_Header), not the main header alone.
      procedure Reduce_Resolution is
         All_Levels : J2K.Header_Info;
         Levels     : Natural;
         Drop       : Natural := 0;
      begin
         J2K.Read_Reduced_Header (Data.all, Opts, All_Levels, R);
         if not Jpeglib.Results.Succeeded (R) then
            Fail_With (R);
            Abandon;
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
               Abandon;
               return;
            end if;
            if Info.Width = 0 or else Info.Height = 0 then
               Abandon;
               Op.Fail (Diagnostics.Internal_Consistency, Internal_Error, Result);
               return;
            end if;
            Item.Reduced := Drop;
         end if;
      end Reduce_Resolution;

      --  A cdef that numbers every colour channel 1 .. N orders them.
      procedure Order_By_Association is
         By_Association : Boolean := True;
         Seen           : array (1 .. Max_Colours) of Boolean := [others => False];
      begin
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
      end Order_By_Association;

      --  Colour and opacity channels.
      procedure Select_Channels is
         Count : Natural := 0;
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
                     Abandon;
                     Op.Fail (Diagnostics.Filter_Unsupported, Unsupported_Feature, Result);
                     return;
                  end if;
                  Colour (Count) := K;
               end if;
            end;
         end loop;
         N := Count;
         if N = 0 then
            Abandon;
            Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
            return;
         end if;
         Order_By_Association;
      end Select_Channels;

      --  An enumerated colour space.
      procedure Map_Enumerated is
      begin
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
      end Map_Enumerated;

      --  An embedded ICC profile of a plausible length, copied into Item.ICC.
      procedure Copy_ICC is
         Bytes  : Jpeglib.Streams.Byte_Array (1 .. Natural (Info.ICC_Length));
         Length : Jpeglib.Byte_Count;
         B      : Byte_Buffers.Builder;
      begin
         J2K.Copy_ICC_Profile (Data.all, Opts, Bytes, Length, R);
         if not Jpeglib.Results.Succeeded (R) then
            Fail_With (R);
            Abandon;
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
            Abandon;
            return;
         end if;
         Item.Colour := Profile;
      end Copy_ICC;

      --  Colour specification.
      procedure Read_Colour_Specification is
      begin
         Item.Colour := By_Count;
         case Info.Colour is
            when J2K.No_Colour_Specification =>
               Item.Colour := By_Count;
            when J2K.Enumerated =>
               Map_Enumerated;
            when J2K.Restricted_ICC | J2K.Any_ICC =>
               if Info.ICC_Length = 0 or else Long_Long_Integer (Info.ICC_Length) > 16#100_0000# then
                  Item.Colour := Unmanaged;
               else
                  Copy_ICC;
               end if;
            when J2K.Other_Method =>
               Item.Colour := Unmanaged;
         end case;
      end Read_Colour_Specification;

      --  Output precision.
      procedure Choose_Precision is
         Wide : Boolean := False;
      begin
         for K in 1 .. N loop
            Wide := Wide or else Info.Channel (Colour (K)).Precision > 8;
         end loop;
         if Raw_Index then
            if N /= 1 or else Wide or else Info.Channel (Colour (1)).Signed then
               Abandon;
               Op.Fail (Diagnostics.Image_Invalid, Invalid_Document, Result);
               return;
            end if;
         end if;
         Item.BPC := (if Wide and then not YCC then 16 else 8);
      end Choose_Precision;

      --  Samples.
      procedure Decode_Samples is
         Planes  : aliased Plane_Set (Info.Channels);
         Work    : Byte_Count := 0;
         Need    : Jpeglib.Byte_Count := 0;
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
            Index  : constant Natural := Planes.Base (Ch) + Natural (CY * Long_Long_Integer (C.Width) + CX);
            use type Interfaces.Integer_32;
         begin
            if Planes.Is_Wide (Ch) then
               return Planes.Wide (Index);
            else
               return Interfaces.Integer_32 (Planes.Narrow (Index)) - Planes.Shift (Ch);
            end if;
         end Raw;

         procedure Release is
         begin
            Current.Set_Value ((Op => null, Stopped => Success, Planes => null));
            Free_Narrow (Planes.Narrow);
            Free_Wide (Planes.Wide);
            if Work > 0 then
               Op.Release_Work (Work);
               Work := 0;
            end if;
            Drop_Data;
         end Release;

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

         --  The channels used, stored narrow when their precision allows.
         procedure Allocate_Planes is
            Narrow_Count, Wide_Count : Long_Long_Integer := 0;
            procedure Use_Channel (Ch : J2K.Channel_Index) is
               C     : constant J2K.Channel_Info := Info.Channel (Ch);
               Count : constant Long_Long_Integer := Long_Long_Integer (C.Width) * Long_Long_Integer (C.Height);
            begin
               if Planes.Used (Ch) then
                  return;
               end if;
               Planes.Used (Ch) := True;
               Planes.Width (Ch) := Natural (C.Width);
               if Natural (C.Precision) <= 16 then
                  Planes.Base (Ch) := Natural (Long_Long_Integer'Min (Narrow_Count, Long_Long_Integer (Natural'Last)));
                  Narrow_Count := Narrow_Count + Count;
                  Planes.Top (Ch) := Interfaces.Integer_32 (2 ** Natural (C.Precision) - 1);
                  Planes.Shift (Ch) :=
                    (if C.Signed then Interfaces.Integer_32 (2 ** (Natural (C.Precision) - 1)) else 0);
               else
                  Planes.Is_Wide (Ch) := True;
                  Planes.Base (Ch) := Natural (Long_Long_Integer'Min (Wide_Count, Long_Long_Integer (Natural'Last)));
                  Wide_Count := Wide_Count + Count;
               end if;
            end Use_Channel;
         begin
            for K in 1 .. N loop
               Use_Channel (Colour (K));
            end loop;
            if Alpha /= 0 then
               Use_Channel (J2K.Channel_Index (Alpha));
            end if;
            if Narrow_Count > Long_Long_Integer (Natural'Last) or else Wide_Count > Long_Long_Integer (Natural'Last)
            then
               Release;
               Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
               return;
            end if;
            Work := Byte_Count (Narrow_Count) * 2 + Byte_Count (Wide_Count) * 4;
            Op.Reserve_Work (Work, Result);
            if Result /= Success then
               Work := 0;
               Release;
               Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
               return;
            end if;
            Planes.Narrow := new Narrow_Array (0 .. Natural (Narrow_Count) - 1);
            Planes.Wide := new Wide_Array (0 .. Natural (Wide_Count) - 1);
         end Allocate_Planes;

         --  Decodes the tiles into the planes, jpeglib's working memory counted in the operation before it is
         --  used (exact: Working_Bytes_Needed); ends the decoding session.
         procedure Run_Decoder is
         begin
            Opts.Max_Working_Bytes := Jpeglib.Byte_Count (Op.Work_Remaining);
            J2K.Working_Bytes_Needed (Data.all, Opts, Need, R);
            if not Jpeglib.Results.Succeeded (R) then
               Fail_With (R);
               Release;
               return;
            end if;
            Op.Reserve_Work (Byte_Count (Need), Result);
            if Result /= Success then
               Release;
               Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
               return;
            end if;
            Work := Work + Byte_Count (Need);
            Opts.Max_Working_Bytes := Need;
            Current.Reference.Planes := Planes'Unchecked_Access;
            J2K.Decode_Tiles (Data.all, Opts, Info, Store'Access, R);
            Current.Reference.Planes := null;
            if not Jpeglib.Results.Succeeded (R) then
               Fail_With (R);
               Release;
               return;
            end if;
            --  The decoder's memory is free again; the planes stay until converted.
            Op.Release_Work (Byte_Count (Need));
            Work := Work - Byte_Count (Need);
            Current.Set_Value ((Op => null, Stopped => Success, Planes => null));
            Drop_Data;
         end Run_Decoder;

         --  Converts image row Y into Row and, when there is opacity, A_Row.
         procedure Fill_Row (Y : Natural) is
         begin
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
         end Fill_Row;

         --  Frees the planes and, when every row was converted, completes Item.
         procedure Finish is
         begin
            Release;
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
         end Finish;
      begin
         Allocate_Planes;
         if Result /= Success then
            return;
         end if;
         Run_Decoder;
         if Result /= Success then
            return;
         end if;
         Colours.Start (Op'Unchecked_Access, Byte_Count (Row'Length) * Byte_Count (Height));
         if Alpha /= 0 then
            Opacity.Start (Op'Unchecked_Access, Byte_Count (Width) * Byte_Count (Height));
         end if;
         for Y in 0 .. Height - 1 loop
            Op.Charge (Byte_Count (Width) * Byte_Count (N + 1) + 1, Result);
            exit when Result /= Success;
            Fill_Row (Y);
            Colours.Append (Row, Result);
            exit when Result /= Success;
            if Alpha /= 0 then
               Opacity.Append (A_Row, Result);
               exit when Result /= Success;
            end if;
         end loop;
         Finish;
      end Decode_Samples;
   begin
      Result := Success;
      if Input'Length < 2 then
         Op.Fail (Diagnostics.Filter_Data_Corrupt, Invalid_Document, Result);
         return;
      end if;
      Op.Reserve_Work (Byte_Count (Input'Length), Result);
      if Result /= Success then
         Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      Data_Work := Byte_Count (Input'Length);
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
      Current.Set_Value ((Op => Op'Unchecked_Access, Stopped => Success, Planes => null));

      Read_Main_Header;
      if Result /= Success then
         return;
      end if;
      if Min_Width > 0 or else Min_Height > 0 then
         Reduce_Resolution;
         if Result /= Success then
            return;
         end if;
      end if;
      Select_Channels;
      if Result /= Success then
         return;
      end if;
      Read_Colour_Specification;
      if Result /= Success then
         return;
      end if;
      Choose_Precision;
      if Result /= Success then
         return;
      end if;
      Decode_Samples;
   end Decode;

end Pdflib.Internal.JPX;
