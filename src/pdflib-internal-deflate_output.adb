with Ada.Containers.Vectors;
with Ada.Streams; use Ada.Streams;
with Ada.Unchecked_Deallocation;
with Interfaces;
with Zlib;

package body Pdflib.Internal.Deflate_Output is

   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte, Interfaces."=");

   procedure Release is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);

   procedure Free (Item : in out Byte_Array_Access) is
   begin
      Release (Item);
   end Free;

   procedure Compress
     (Input : Byte_Array; Output : out Byte_Array_Access; Result : out Status; Best : Boolean := False)
   is
      Filter   : Zlib.Compression_Filter_Type;
      In_Chunk : Stream_Element_Array (1 .. 16_384);
      Out_Data : Stream_Element_Array (1 .. 16_384);
      In_Last  : Stream_Element_Offset;
      Out_Last : Stream_Element_Offset;
      Next     : Natural := Input'First;
      Kept     : Byte_Vectors.Vector;

      procedure Drain is
      begin
         for K in Out_Data'First .. Out_Last loop
            Kept.Append (Byte (Out_Data (K)));
         end loop;
      end Drain;
   begin
      Output := null;
      if Best then
         Zlib.Deflate_Init (Filter, Header => Zlib.Zlib_Header, Level => 9);
      else
         Zlib.Deflate_Init (Filter, Header => Zlib.Zlib_Header, Mode => Zlib.Auto);
      end if;
      loop
         if Next <= Input'Last then
            declare
               Count : constant Natural := Natural'Min (In_Chunk'Length, Input'Last - Next + 1);
            begin
               for K in 1 .. Count loop
                  In_Chunk (Stream_Element_Offset (K)) := Stream_Element (Input (Next + K - 1));
               end loop;
               Zlib.Compress (Filter, In_Chunk (1 .. Stream_Element_Offset (Count)), In_Last, Out_Data, Out_Last);
               Next := Next + Natural (In_Last - In_Chunk'First + 1);
            end;
         else
            Zlib.Compress_Flush (Filter, Out_Data, Out_Last, Zlib.Finish);
         end if;
         Drain;
         exit when Next > Input'Last and then Zlib.Compress_Stream_End (Filter);
      end loop;
      Zlib.Compress_Close (Filter, Ignore_Error => True);
      Output := new Byte_Array (1 .. Natural (Kept.Length));
      for K in Output'Range loop
         Output (K) := Kept (K);
      end loop;
      Result := Success;
   exception
      when Zlib.Zlib_Error | Zlib.Status_Error =>
         Zlib.Compress_Close (Filter, Ignore_Error => True);
         Release (Output);
         Result := Resource_Limit_Exceeded;
   end Compress;

end Pdflib.Internal.Deflate_Output;
