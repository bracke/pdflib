private with Ada.Finalization;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Sources;

--  @summary
--  Growable output buffers with reservation before growth.
--
--  @description
--  A Builder grows in steps, reserving each new capacity as operation work
--  bytes before allocating, and enforces a per-buffer ceiling (for example
--  Decoded_Stream_Bytes). Finish moves the bytes into an exact-size Owned
--  buffer; Owned buffers keep their reservation until Free or finalization.
package Pdflib.Internal.Byte_Buffers is

   --  An owned, reserved buffer.
   type Owned is tagged limited private;

   function Is_Empty (Item : Owned) return Boolean;
   function Length (Item : Owned) return Natural;
   function Data (Item : Owned) return Byte_Array_Access
   with Pre => not Item.Is_Empty;

   --  Releases the buffer and its reservation. Idempotent.
   procedure Free (Item : in out Owned);

   --  Moves the buffer into an adopting source (for lexing decoded data);
   --  the reservation stays with Item until it is freed or finalized.
   procedure Give_To_Source (Item : in out Owned; Target : in out Sources.Source'Class);

   --  Moves Source into Target (Target is freed first).
   procedure Move (Target : in out Owned; Source : in out Owned);

   --  Replaces Item with Size zero bytes reserved against Op.
   --  @param Result Success or Resource_Limit_Exceeded (Item is then empty).
   procedure Allocate
     (Item : in out Owned; Op : not null access Budgets.Operation; Size : Natural; Result : out Status);

   --  Keeps the first Size bytes of Item (reallocated to that length).
   --  @param Result Success or Resource_Limit_Exceeded (Item is then empty).
   procedure Shorten (Item : in out Owned; Size : Natural; Result : out Status)
   with Pre => Size <= Item.Length;

   type Builder is tagged limited private;

   --  Starts an empty builder.
   --  @param Op Operation charged for capacity.
   --  @param Ceiling Largest permitted length; exceeding it fails with
   --  Resource_Limit_Exceeded.
   procedure Start (Item : in out Builder; Op : not null access Budgets.Operation; Ceiling : Byte_Count);

   procedure Append (Item : in out Builder; Value : Byte; Result : out Status);
   procedure Append (Item : in out Builder; Values : Byte_Array; Result : out Status);

   function Length (Item : Builder) return Natural;

   --  Byte at a 1-based position already appended.
   function Element (Item : Builder; Index : Positive) return Byte
   with Pre => Index <= Item.Length;

   --  Produces the owned result; the builder becomes empty.
   procedure Finish (Item : in out Builder; Result_Buffer : in out Owned'Class; Result : out Status);

private

   type Owned is new Ada.Finalization.Limited_Controlled with record
      Op       : access Budgets.Operation;
      Buffer   : Byte_Array_Access;
      Reserved : Byte_Count := 0;
      Size     : Natural := 0;
   end record;

   overriding procedure Finalize (Item : in out Owned);

   type Builder is new Ada.Finalization.Limited_Controlled with record
      Op       : access Budgets.Operation;
      Ceiling  : Byte_Count := 0;
      Buffer   : Byte_Array_Access;
      Size     : Natural := 0;
      Reserved : Byte_Count := 0;
   end record;

   overriding procedure Finalize (Item : in out Builder);

end Pdflib.Internal.Byte_Buffers;
