with Ada.Task_Attributes;
with Ada.Unchecked_Deallocation;
with Jpeglib;
with Jpeglib.Errors;
with Jpeglib.JBIG2;
with Jpeglib.Results;
with Jpeglib.Streams;
with Pdflib.Diagnostics;
with Pdflib.Limits;

package body Pdflib.Internal.JB2 is

   package J renames Jpeglib.JBIG2;

   use type Jpeglib.Errors.Error_Code;
   use type Jpeglib.Byte;
   use type Jpeglib.Byte_Count;

   procedure Free_Data is new Ada.Unchecked_Deallocation
     (Jpeglib.Streams.Byte_Array, Jpeglib.Streams.Byte_Array_Access);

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

   function Copy (Input : Byte_Array) return Jpeglib.Streams.Byte_Array_Access is
      Data : constant Jpeglib.Streams.Byte_Array_Access :=
        new Jpeglib.Streams.Byte_Array (1 .. Natural'Max (Input'Length, 1));
   begin
      Data.all := [others => 0];
      for K in Input'Range loop
         Data (K - Input'First + 1) := Jpeglib.Byte (Input (K));
      end loop;
      return Data;
   end Copy;

   --  Whether the page dimensions are nonzero and within the profile's image limits.
   function Page_Fits (Info : J.Page_Info; Bounds : Pdflib.Limits.Limit_Profile) return Boolean is
     (not (Info.Width = 0 or else Info.Height = 0
           or else Long_Long_Integer (Info.Width) > Long_Long_Integer (Bounds.Image_Width)
           or else Long_Long_Integer (Info.Height) > Long_Long_Integer (Bounds.Image_Height)
           or else Long_Long_Integer (Info.Width) * Long_Long_Integer (Info.Height)
                   > Long_Long_Integer (Bounds.Image_Pixels)));

   procedure Decode
     (Op      : in out Budgets.Operation;
      Input   : Byte_Array;
      Globals : Byte_Array;
      Output  : in out Byte_Buffers.Owned;
      Width   : out Natural;
      Height  : out Natural;
      Result  : out Status)
   is
      Bounds    : constant Pdflib.Limits.Limit_Profile := Op.Profile;
      Data      : Jpeglib.Streams.Byte_Array_Access := Copy (Input);
      Shared    : Jpeglib.Streams.Byte_Array_Access := Copy (Globals);
      Opts      : J.Options;
      Info      : J.Page_Info;
      R         : Jpeglib.Results.Result;

      procedure Clean is
      begin
         Current.Set_Value ((Op => null, Stopped => Success));
         Free_Data (Data);
         Free_Data (Shared);
      end Clean;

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
         elsif Code in Jpeglib.Errors.Internal_Invariant_Failed | Jpeglib.Errors.Invalid_State then
            Op.Fail (Diagnostics.Internal_Consistency, Internal_Error, Result);
         else
            Op.Fail (Diagnostics.Filter_Data_Corrupt, Invalid_Document, Result);
         end if;
         Clean;
      end Fail_With;

      Pixels : constant Long_Long_Integer := Long_Long_Integer (Bounds.Image_Pixels);
   begin
      Width := 0;
      Height := 0;
      Result := Success;
      if Input'Length = 0 then
         Clean;
         Op.Fail (Diagnostics.Filter_Data_Corrupt, Invalid_Document, Result);
         return;
      end if;
      Opts.Max_Page_Pixels := Jpeglib.Pixel_Count (Pixels);
      Opts.Max_Region_Pixels := Jpeglib.Pixel_Count (Pixels);
      Opts.Max_Working_Bytes := Jpeglib.Byte_Count (Bounds.Operation_Work_Bytes);
      Opts.Continue := Keep_Decoding'Access;
      Current.Set_Value ((Op => Op'Unchecked_Access, Stopped => Success));
      declare
         Page    : Jpeglib.Streams.Byte_Array renames Data (1 .. Input'Length);
         Common  : Jpeglib.Streams.Byte_Array renames Shared (1 .. Globals'Length);
      begin
         J.Read_Page_Info (Page, Common, Opts, Info, R);
         if not Jpeglib.Results.Succeeded (R) then
            Fail_With (R);
            return;
         end if;
         if not Page_Fits (Info, Bounds) then
            Clean;
            Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         declare
            Length  : constant Jpeglib.Byte_Count := J.Required_Length (Info);
            Stride  : constant Natural := Natural (J.Row_Stride (Info));
            Bitmap  : Jpeglib.Streams.Byte_Array_Access;
            Builder : Byte_Buffers.Builder;
            Rows    : Natural;
         begin
            Op.Reserve_Work (Byte_Count (Length), Result);
            if Result /= Success then
               Clean;
               Op.Fail (Diagnostics.Limit_Exceeded, Resource_Limit_Exceeded, Result);
               return;
            end if;
            Bitmap := new Jpeglib.Streams.Byte_Array (1 .. Natural (Length));
            J.Decode (Page, Common, Opts, Info, Bitmap.all, Rows, R);
            if not Jpeglib.Results.Succeeded (R) then
               Free_Data (Bitmap);
               Op.Release_Work (Byte_Count (Length));
               Fail_With (R);
               return;
            end if;
            Clean;
            if Rows = 0 or else Rows > Info.Height then
               Free_Data (Bitmap);
               Op.Release_Work (Byte_Count (Length));
               Op.Fail (Diagnostics.Internal_Consistency, Internal_Error, Result);
               return;
            end if;
            --  PDF: 0 is black.
            Builder.Start (Op'Unchecked_Access, Byte_Count (Stride) * Byte_Count (Rows));
            for K in 1 .. Stride * Rows loop
               Builder.Append (Byte (Bitmap (K) xor 16#FF#), Result);
               exit when Result /= Success;
            end loop;
            Free_Data (Bitmap);
            Op.Release_Work (Byte_Count (Length));
            if Result = Success then
               Builder.Finish (Output, Result);
            end if;
            if Result = Success then
               Width := Info.Width;
               Height := Rows;
            end if;
         end;
      end;
   end Decode;

end Pdflib.Internal.JB2;
