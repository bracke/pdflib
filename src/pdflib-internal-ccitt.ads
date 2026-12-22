with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Objects;

--  @summary
--  CCITTFaxDecode: ITU-T T.4 (Group 3, 1-D and 2-D) and T.6 (Group 4).
--
--  @description
--  Decodes into packed 1-bit rows, most significant bit first, each row
--  padded to a byte. With BlackIs1 false (the default) black pixels are 0
--  bits, as the filter's output convention requires. Every row must decode
--  to exactly Columns pixels; any invalid code, run past the row end,
--  out-of-order changing element or premature end of data is an error.
--  DamagedRowsBeforeError is accepted but no damaged row is tolerated (a
--  strict reader never synthesizes pixels). Data after the last row may
--  only be EOL/RTC/EOFB codes and zero fill. Bit consumption, run lengths
--  and the row count are bounded by the data size and the profile's image
--  limits.
package Pdflib.Internal.CCITT is

   --  Decoding parameters (DecodeParms of the filter).
   type Parameters is record
      K                 : Integer := 0;
      End_Of_Line       : Boolean := False;
      Encoded_Byte_Align : Boolean := False;
      Columns           : Positive := 1728;
      Rows              : Natural := 0;
      End_Of_Block      : Boolean := True;
      Black_Is_1        : Boolean := False;
   end record;

   --  Reads Parameters from a DecodeParms dictionary (or Null_Value).
   --  @param Params The dictionary.
   --  @param Item The parameters.
   --  @param Result Success or Invalid_Document for a wrong type or domain.
   procedure Read_Parameters (Params : Objects.Object; Item : out Parameters; Result : out Status);

   --  @param Op Accounting; output bytes and work are charged.
   --  @param Input Encoded bytes.
   --  @param Item Parameters.
   --  @param Max_Rows Largest row count accepted (image height limit).
   --  @param Output Packed rows.
   --  @param Rows Decoded row count.
   --  @param Result Success, Invalid_Document or a limit status.
   procedure Decode
     (Op       : in out Budgets.Operation;
      Input    : Byte_Array;
      Item     : Parameters;
      Max_Rows : Positive;
      Output   : in out Byte_Buffers.Owned;
      Rows     : out Natural;
      Result   : out Status);

   --  Whether the code tables are prefix-free (self test of the tables).
   function Tables_Are_Prefix_Free return Boolean;

end Pdflib.Internal.CCITT;
