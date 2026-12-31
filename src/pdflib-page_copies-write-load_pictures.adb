with Ada.Streams;
with Ada.Unchecked_Deallocation;
with Imagelib;
separate (Pdflib.Page_Copies.Write)
procedure Load_Pictures is
   use type Imagelib.Outcome;
   use type Byte;
   type Stream_Access is access Ada.Streams.Stream_Element_Array;
   procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Internal.Byte_Array_Access);
   procedure Free is new Ada.Unchecked_Deallocation
     (Ada.Streams.Stream_Element_Array, Stream_Access);
begin
   for K in Prepared'Range loop
      exit when Result /= Success;
      declare
         Data : constant String := Ada.Strings.Unbounded.To_String (Stamp.Pictures (K).Data);
         Bytes : Stream_Access := new Ada.Streams.Stream_Element_Array (1 .. Data'Length);
         Decoded : Imagelib.Image;
         Outcome : Imagelib.Outcome;
         Colour, Alpha : Internal.Byte_Array_Access;
         Opaque : Boolean := True;
      begin
         for I in Data'Range loop
            Bytes (Ada.Streams.Stream_Element_Offset (I - Data'First + 1)) :=
              Ada.Streams.Stream_Element (Character'Pos (Data (I)));
         end loop;
         --  At its own size, turned upright as it says, a larger one scaled down to Max_Picture_Side.
         Imagelib.Decode (Bytes.all, Decoded, Outcome, Max_Side => Max_Picture_Side, Orient => True);
         Free (Bytes);
         if Outcome /= Imagelib.Decoded or else Decoded.Width = 0 or else Decoded.Height = 0
           or else Natural (Decoded.Pixels.Length) /= 4 * Decoded.Width * Decoded.Height
         then
            Result := (if Outcome = Imagelib.Out_Of_Memory then Resource_Limit_Exceeded else Invalid_Argument);
            return;
         end if;
         Colour := new Byte_Array (1 .. 3 * Decoded.Width * Decoded.Height);
         Alpha := new Byte_Array (1 .. Decoded.Width * Decoded.Height);
         for P in 0 .. Decoded.Width * Decoded.Height - 1 loop
            for I in 0 .. 2 loop
               Colour (3 * P + 1 + I) := Byte (Decoded.Pixels.Element (4 * P + I));
            end loop;
            Alpha (P + 1) := Byte (Decoded.Pixels.Element (4 * P + 3));
            Opaque := Opaque and then Alpha (P + 1) = Byte'Last;
         end loop;
         Decoded.Pixels.Clear;
         Prepared (K).Width := Decoded.Width;
         Prepared (K).Height := Decoded.Height;
         Internal.Deflate_Output.Compress (Colour.all, Prepared (K).Colour, Result);
         if Result = Success and then not Opaque then
            Internal.Deflate_Output.Compress (Alpha.all, Prepared (K).Alpha, Result);
         end if;
         Free (Colour);
         Free (Alpha);
      end;
   end loop;
end Load_Pictures;
