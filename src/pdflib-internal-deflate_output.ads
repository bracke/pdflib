--  @summary
--  FlateDecode data for streams pdflib writes (SPECIFICATION D55).
--
--  @description
--  Compresses bytes into one zlib stream through zlib's streaming compressor,
--  a piece at a time, so no copy of the whole input is made on the stack.
package Pdflib.Internal.Deflate_Output is

   --  The zlib stream of Input.
   --  @param Input The bytes to compress.
   --  @param Output The compressed bytes on the heap, for the caller to free; null on failure.
   --  @param Result Success, or Resource_Limit_Exceeded when the compressor fails.
   --  @param Best Whether to use zlib's best (slowest) level instead of its usual one.
   procedure Compress
     (Input : Byte_Array; Output : out Byte_Array_Access; Result : out Status; Best : Boolean := False);

   --  Frees what Compress gave.
   --  @param Item The bytes; null afterwards.
   procedure Free (Item : in out Byte_Array_Access);

end Pdflib.Internal.Deflate_Output;
