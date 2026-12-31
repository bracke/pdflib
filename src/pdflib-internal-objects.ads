private with Ada.Containers.Indefinite_Ordered_Maps;
private with Ada.Containers.Vectors;
private with Ada.Finalization;

--  @summary
--  Immutable typed PDF objects (ISO 32000-1 §7.3).
--
--  @description
--  An Object is a small value: scalars are stored inline; names, strings,
--  arrays, dictionaries and streams share an immutable reference-counted
--  node, so copies are cheap and task-safe. Names and strings keep their raw
--  bytes. Integers are exact 64-bit values and never pass through floating
--  point; reals are finite Long_Float. A dictionary distinguishes a missing
--  key from an explicit null. Objects are built only by the parser (through
--  the Builder subprograms below) and never mutated after construction.
package Pdflib.Internal.Objects is

   type Object_Kind is
     (Null_Object,
      Boolean_Object,
      Integer_Object,
      Real_Object,
      Name_Object,
      String_Object,
      Array_Object,
      Dictionary_Object,
      Reference_Object,
      Stream_Object);

   --  Largest object number pdflib represents; profiles may lower it.
   Max_Object_Number : constant := 8_388_607;

   type Object_Number is range 0 .. Max_Object_Number;
   type Generation_Number is range 0 .. 65_535;

   --  An indirect reference "N G R".
   type Reference is record
      Number     : Object_Number := 0;
      Generation : Generation_Number := 0;
   end record;

   type Object is private;

   Null_Value : constant Object;

   function Kind (Item : Object) return Object_Kind;

   function Is_Null (Item : Object) return Boolean is (Kind (Item) = Null_Object);

   --  Scalar constructors.
   function Make_Boolean (Value : Boolean) return Object;
   function Make_Integer (Value : Long_Long_Integer) return Object;
   function Make_Real (Value : Long_Float) return Object
   with Pre => Value'Valid;
   function Make_Reference (Value : Reference) return Object;
   function Make_Name (Bytes : Byte_Array) return Object;
   function Make_String (Bytes : Byte_Array; Hex : Boolean := False) return Object;

   --  Accessors. Each requires the matching kind.
   function Boolean_Value (Item : Object) return Boolean
   with Pre => Kind (Item) = Boolean_Object;
   function Integer_Value (Item : Object) return Long_Long_Integer
   with Pre => Kind (Item) = Integer_Object;
   function Real_Value (Item : Object) return Long_Float
   with Pre => Kind (Item) = Real_Object;

   --  Numeric value of an integer or real object.
   function Number_Value (Item : Object) return Long_Float
   with Pre => Kind (Item) in Integer_Object | Real_Object;

   function Is_Number (Item : Object) return Boolean is (Kind (Item) in Integer_Object | Real_Object);

   function Reference_Value (Item : Object) return Reference
   with Pre => Kind (Item) = Reference_Object;

   --  Raw bytes of a name (without '/' and with #xx decoded) or string.
   function Bytes (Item : Object) return Byte_Array
   with Pre => Kind (Item) in Name_Object | String_Object;

   --  Whether Item is a name whose bytes equal the ASCII text Value.
   function Is_Name (Item : Object; Value : String) return Boolean;

   --  Name bytes as a Latin-1 String (raw byte per character), for keys.
   function Name_Text (Item : Object) return String
   with Pre => Kind (Item) = Name_Object;

   --  Whether a string object was written in hexadecimal form.
   function Is_Hex (Item : Object) return Boolean
   with Pre => Kind (Item) = String_Object;

   ---------------------------------------------------------------------------
   --  Arrays
   ---------------------------------------------------------------------------

   function Length (Item : Object) return Natural
   with Pre => Kind (Item) in Array_Object | Dictionary_Object;

   --  1-based element of an array.
   function Element (Item : Object; Index : Positive) return Object
   with Pre => Kind (Item) = Array_Object and then Index <= Length (Item);

   ---------------------------------------------------------------------------
   --  Dictionaries (also the dictionary of a stream)
   ---------------------------------------------------------------------------

   --  Whether Key (raw name bytes as Latin-1 text) is present, possibly null.
   function Has_Key (Item : Object; Key : String) return Boolean
   with Pre => Kind (Item) in Dictionary_Object | Stream_Object;

   --  Value of Key, or Null_Value when absent; use Has_Key to distinguish
   --  an explicit null.
   function Get (Item : Object; Key : String) return Object
   with Pre => Kind (Item) in Dictionary_Object | Stream_Object;

   --  The I-th key in byte order, for deterministic iteration (1-based).
   function Key_At (Item : Object; Index : Positive) return String
   with Pre => Kind (Item) = Dictionary_Object and then Index <= Length (Item);

   function Value_At (Item : Object; Index : Positive) return Object
   with Pre => Kind (Item) = Dictionary_Object and then Index <= Length (Item);

   ---------------------------------------------------------------------------
   --  Streams: dictionary plus a validated slice of the containing source
   ---------------------------------------------------------------------------

   function Stream_Dictionary (Item : Object) return Object
   with Pre => Kind (Item) = Stream_Object, Post => Kind (Stream_Dictionary'Result) = Dictionary_Object;

   --  Zero-based offset of the first data byte in the source.
   function Stream_Offset (Item : Object) return Byte_Count
   with Pre => Kind (Item) = Stream_Object;

   --  Encoded data length in bytes (validated /Length).
   function Stream_Length (Item : Object) return Byte_Count
   with Pre => Kind (Item) = Stream_Object;

   --  A stream value. Number and Generation identify the indirect object it
   --  was parsed from (0 for none, such as an inline image), for diagnostics.
   function Make_Stream
     (Dictionary : Object;
      Offset     : Byte_Count;
      Length     : Byte_Count;
      Number     : Object_Number := 0;
      Generation : Generation_Number := 0) return Object
   with Pre => Kind (Dictionary) = Dictionary_Object;

   --  The object number Item was parsed from, or 0 when it has none.
   function Stream_Number (Item : Object) return Object_Number
   with Pre => Kind (Item) = Stream_Object;

   --  The generation of Stream_Number.
   function Stream_Generation (Item : Object) return Generation_Number
   with Pre => Kind (Item) = Stream_Object;

   ---------------------------------------------------------------------------
   --  Builders used by the parser
   ---------------------------------------------------------------------------

   type Array_Builder is tagged limited private;

   procedure Append (Builder : in out Array_Builder; Item : Object);
   function Count (Builder : Array_Builder) return Natural;
   --  Produces the array; the builder is left empty.
   procedure Finish (Builder : in out Array_Builder; Result : out Object);

   type Dictionary_Builder is tagged limited private;

   --  Adds Key; Inserted is False (and nothing changes) when Key is present.
   procedure Insert
     (Builder  : in out Dictionary_Builder;
      Key      : String;
      Value    : Object;
      Inserted : out Boolean);
   --  Gives Key, which is present, the value Value; the dictionary Finish
   --  makes then Has_Repeated_Key.
   procedure Replace (Builder : in out Dictionary_Builder; Key : String; Value : Object);
   function Count (Builder : Dictionary_Builder) return Natural;
   procedure Finish (Builder : in out Dictionary_Builder; Result : out Object);

   --  Whether Item, or an object within it, is a dictionary that repeated a
   --  key in the file, so that other readers may see another value than its
   --  last (SPECIFICATION D67). References are not followed.
   function Has_Repeated_Key (Item : Object) return Boolean;

   --  Approximate retained bytes of Item, for accounting.
   function Footprint (Item : Object) return Byte_Count;

   --  Structural equality (same kind and contents), for tests.
   function "=" (Left, Right : Object) return Boolean;

private

   type Node;
   type Node_Access is access Node;

   type Node_Ref is new Ada.Finalization.Controlled with record
      Target : Node_Access;
   end record;

   overriding procedure Adjust (Item : in out Node_Ref);
   overriding procedure Finalize (Item : in out Node_Ref);

   type Object is record
      Kind       : Object_Kind := Null_Object;
      Flag       : Boolean := False;              --  boolean value, hex string marker, or Has_Repeated_Key
      Int        : Long_Long_Integer := 0;        --  integer value, or reference number
      Real       : Long_Float := 0.0;
      Generation : Generation_Number := 0;
      Offset     : Byte_Count := 0;               --  stream data offset
      Size       : Byte_Count := 0;               --  stream data length
      Ref        : Node_Ref;                      --  bytes, items, entries or stream dictionary
   end record;

   Null_Value : constant Object :=
     (Kind => Null_Object, Flag => False, Int => 0, Real => 0.0, Generation => 0, Offset => 0, Size => 0,
      Ref => (Ada.Finalization.Controlled with Target => null));

   package Object_Vectors is new Ada.Containers.Vectors (Positive, Object);
   package Entry_Maps is new Ada.Containers.Indefinite_Ordered_Maps (String, Object);

   type Array_Builder is tagged limited record
      Items    : Object_Vectors.Vector;
      Repeated : Boolean := False;    --  an element Has_Repeated_Key
   end record;

   type Dictionary_Builder is tagged limited record
      Entries  : Entry_Maps.Map;
      Repeated : Boolean := False;    --  a key was replaced, or a value Has_Repeated_Key
   end record;

end Pdflib.Internal.Objects;
