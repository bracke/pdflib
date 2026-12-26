with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Security;

--  @summary
--  PDF syntax for objects, for appended revisions (SPECIFICATION D41).
--
--  @description
--  An Output appends to a builder and remembers the first failure; later
--  calls then do nothing, so a caller checks Result once at the end. Names
--  escape every byte outside the regular characters as #xx, and strings are
--  always written in hexadecimal, so no byte of an object needs quoting.
package Pdflib.Internal.Object_Writer is

   --  Where the syntax goes, and the first failure. With Guard, strings and stream data written
   --  while Number is not 0 are encrypted for object Number Generation (SPECIFICATION D52).
   --  @field Into The builder written to.
   --  @field Result Success until a write fails.
   --  @field Guard The document's security handler, or null to write in the clear.
   --  @field Work The operation encryption is charged to; not null with Guard.
   --  @field Number The object being written, or 0 outside objects, such as in a trailer.
   --  @field Generation Its generation.
   type Output (Into : not null access Byte_Buffers.Builder) is tagged limited record
      Result : Status := Success;
      Guard : access constant Security.Handler := null;
      Work : access Budgets.Operation := null;
      Number : Objects.Object_Number := 0;
      Generation : Objects.Generation_Number := 0;
   end record;

   --  Appends Text as Latin-1 bytes.
   --  @param Item The output.
   --  @param Text Bytes to write.
   procedure Put (Item : in out Output; Text : String);

   --  Appends raw bytes.
   --  @param Item The output.
   --  @param Data Bytes to write.
   procedure Put (Item : in out Output; Data : Byte_Array);

   --  Appends an integer in decimal.
   --  @param Item The output.
   --  @param Value The integer.
   procedure Put_Integer (Item : in out Output; Value : Long_Long_Integer);

   --  Appends a real in fixed notation with at most five decimals; a value whose
   --  magnitude is 1.0E12 or more, or that is not finite, fails with Invalid_Argument.
   --  @param Item The output.
   --  @param Value The number.
   procedure Put_Real (Item : in out Output; Value : Long_Float);

   --  Appends /Name with irregular bytes escaped.
   --  @param Item The output.
   --  @param Name Raw name bytes as Latin-1 text.
   procedure Put_Name (Item : in out Output; Name : String);

   --  Appends a hexadecimal string.
   --  @param Item The output.
   --  @param Data String bytes.
   procedure Put_Hex (Item : in out Output; Data : Byte_Array);

   --  Appends a direct object. A stream, or nesting deeper than 64 levels, fails
   --  with Invalid_Document.
   --  @param Item The output.
   --  @param Value The object.
   --  @param Depth Current nesting, for the bound.
   procedure Put_Object (Item : in out Output; Value : Objects.Object; Depth : Natural := 0);

   --  Appends "/Length n>>", then Data between stream and endstream, encrypted with the handler's
   --  stream method when the output encrypts.
   --  @param Item The output.
   --  @param Data The stream's data.
   procedure Put_Stream_Data (Item : in out Output; Data : Byte_Array);

   --  Put_Stream_Data for Text as Latin-1 bytes.
   --  @param Item The output.
   --  @param Text The stream's data.
   procedure Put_Stream_Data (Item : in out Output; Text : String);

end Pdflib.Internal.Object_Writer;
