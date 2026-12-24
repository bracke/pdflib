with Pdflib.Inputs;
private with Ada.Finalization;
private with Ada.Streams.Stream_IO;
private with Ada.Strings.Unbounded;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Security;

--  @summary
--  Random-access byte sources: caller-authorized files and owned memory.
--
--  @description
--  A Source has a fixed Length and a bounds-checked Read_At. File sources
--  read in bounded chunks through one handle whose seek+read pairs are
--  serialized by a semaphore (the only lock held across I/O; it guards a
--  single bounded read). The file length is recorded at open and checked on
--  every read, so a known length change or short read is an IO_Error. External
--  mutation of same-length content is not supported. Memory sources own a
--  copy of the caller's bytes, reserved against a pool before allocation.
--  A Source never resolves a path that came from a document.
package Pdflib.Internal.Sources is

   --  Largest single read; callers read in chunks no larger than this.
   Max_Read : constant := 65_536;

   type Source is tagged limited private;

   --  Opens a caller-supplied path (UTF-8) for reading.
   --  @param Item A closed source.
   --  @param Path File name supplied by the caller, never by a document.
   --  @param Max_Bytes Input_File_Bytes limit.
   --  @param Result Success, IO_Error, or Resource_Limit_Exceeded when the
   --  file is larger than Max_Bytes.
   procedure Open_File (Item : in out Source; Path : String; Max_Bytes : Byte_Count; Result : out Status)
   with Pre => not Item.Is_Open;

   --  Borrow one checked source without taking ownership.
   procedure Attach
     (Item : in out Source; Input : not null Inputs.Reader_Access; Max_Bytes : Byte_Count; Result : out Status)
   with Pre => not Item.Is_Open;

   --  Whether version checks are defined.
   function Tracked (Item : Source) return Boolean;

   --  False for closed, untracked or stale inputs.
   function Current (Item : Source) return Boolean;

   --  Copies Data into an owned buffer, reserving its size in Account first.
   --  @param Item A closed source.
   --  @param Data Caller bytes; copied.
   --  @param Account Pool charged for the copy (document live bytes).
   --  @param Max_Bytes Memory_Source_Bytes limit.
   --  @param Result Success or Resource_Limit_Exceeded.
   procedure Open_Memory
     (Item      : in out Source;
      Data      : Byte_Array;
      Account   : in out Budgets.Pool;
      Max_Bytes : Byte_Count;
      Result    : out Status)
   with Pre => not Item.Is_Open and then Account.Is_Bound;

   --  Takes ownership of an already-reserved decoded buffer (for example a
   --  decoded object or content stream). The caller has charged its size.
   --  @param Item A closed source.
   --  @param Data Buffer whose ownership moves to Item; set to null.
   procedure Adopt_Memory (Item : in out Source; Data : in out Byte_Array_Access)
   with Pre => not Item.Is_Open and then Data /= null;

   --  Reads from immutable shared bytes without owning them (for example a
   --  cached decoded object stream). The caller guarantees Data outlives the
   --  source and is never modified; Close does not free it.
   procedure Borrow_Memory (Item : in out Source; Data : not null Byte_Array_Access)
   with Pre => not Item.Is_Open;

   --  Whether the source is open.
   function Is_Open (Item : Source) return Boolean;

   --  Total length in bytes.
   function Length (Item : Source) return Byte_Count
   with Pre => Item.Is_Open;

   --  Reads Buffer'Length bytes (at most Max_Read) starting at Offset.
   --  @param Item An open source.
   --  @param Offset Zero-based byte offset.
   --  @param Buffer Destination; filled completely on Success.
   --  @param Result Success, Invalid_Argument when [Offset, Offset + Length)
   --  is not within the source, or IO_Error on a short read or length change.
   procedure Read_At
     (Item   : in out Source;
      Offset : Byte_Count;
      Buffer : out Byte_Array;
      Result : out Status)
   with Pre => Item.Is_Open and then Buffer'Length <= Max_Read;

   --  Releases the file handle or owned buffer. Idempotent.
   procedure Close (Item : in out Source);

   --  Number of Read_At calls served, for tests of bounded chunk I/O.
   function Read_Count (Item : Source) return Natural;

   --  The document's security handler: inactive unless the document is
   --  encrypted and a password opened it. Set up once while the document
   --  opens, read-only afterwards.
   --  @param Item A source.
   --  @return Its handler.
   function Security (Item : not null access Source) return not null access Internal.Security.Handler;

private

   protected type Semaphore is
      entry Seize;
      procedure Release;
      procedure Record_Read;
      procedure Reset_Count;
      function Count return Natural;
   private
      Busy : Boolean := False;
      Reads : Natural := 0;
   end Semaphore;

   type Source_Kind is (Closed, File_Kind, Memory_Kind, Borrowed_Kind, Reader_Kind);

   type Source is new Ada.Finalization.Limited_Controlled with record
      Kind     : Source_Kind := Closed;
      Input    : Inputs.Reader_Access;
      File     : Ada.Streams.Stream_IO.File_Type;
      Lock     : Semaphore;
      Path     : Ada.Strings.Unbounded.Unbounded_String;  --  caller's path, for the length check
      Data     : Byte_Array_Access;
      Size     : Byte_Count := 0;
      Guard    : aliased Internal.Security.Handler;
   end record;

   overriding procedure Finalize (Item : in out Source);

end Pdflib.Internal.Sources;
