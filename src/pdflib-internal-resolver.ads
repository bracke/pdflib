private with Ada.Containers.Ordered_Maps;
private with Ada.Finalization;
private with Ada.Containers.Ordered_Sets;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Cross_References;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Parser;
with Pdflib.Internal.Sources;

--  @summary
--  Lazy indirect-object resolution over one document's source and index
--  (ISO 32000-1 §7.3.10, §7.5.7).
--
--  @description
--  A Store owns the document source, its cross-reference index and a cache
--  of validated objects charged against the document pool up to
--  Cache_Bytes. Objects are resolved only when asked for. Each top-level
--  resolution uses a Traversal that records the object numbers currently
--  being resolved, so an object that (through an indirect /Length or an
--  object stream) depends on itself fails with Object_Cycle, while shared
--  objects reached along different paths do not. Only validated objects are
--  published to the cache; a corrupt object leaves the cache unchanged.
--
--  Reference semantics: a reference to an object number that no revision
--  lists, to a free entry, or whose generation differs from the newest
--  in-use entry, resolves to null with a warning (ISO 32000-1 §7.3.10). A
--  listed object whose bytes do not parse as the expected indirect object is
--  Invalid_Document. Compressed objects require generation 0, a valid
--  /Type /ObjStm container that is not itself compressed, a consistent
--  header (N pairs, unique object numbers, strictly increasing offsets
--  within the decoded data) and an object slice that parses to exactly one
--  non-stream object.
package Pdflib.Internal.Resolver is

   type Store is tagged limited private;
   type Store_Access is access all Store;

   --  Binds the store's document and cache accounts to the session.
   procedure Initialize
     (Item : in out Store; Session : Session_Handle; Document_Bytes : Byte_Count; Cache_Bytes : Byte_Count);

   --  Source of the document (opened by the caller).
   function Source (Item : not null access Store) return not null access Sources.Source;

   --  Index of the document (loaded by the caller).
   function Index (Item : not null access Store) return not null access Cross_References.Index;

   --  Document live-bytes account (source copy, index).
   function Account (Item : not null access Store) return not null access Budgets.Pool;

   --  Bytes currently held by the object cache.
   function Cached_Bytes (Item : Store) return Byte_Count;

   --  Number of cached objects.
   function Cached_Objects (Item : Store) return Natural;

   --  Whether objects are parsed with repair of a stream's /Length and of
   --  repeated keys (SPECIFICATION D28, D67). Set while the document opens, read-only afterwards.
   procedure Set_Repair (Item : in out Store; Value : Boolean);
   function Repair (Item : Store) return Boolean;

   --  Empties the object cache and releases its bytes, for an index that
   --  repair replaced while the document opens (never while it is shared).
   procedure Reset_Cache (Item : in out Store);

   --  Per-call resolution state. Implements indirect /Length resolution for
   --  the parser with the same cycle guard.
   type Traversal (Owner : not null access Store; Op : not null access Budgets.Operation) is
     limited new Parser.Length_Source with private;

   overriding procedure Resolve_Length
     (Source : in out Traversal;
      Ref    : Objects.Reference;
      Value  : out Long_Long_Integer;
      Result : out Status);

   --  Resolves a reference to its direct object.
   procedure Resolve
     (Walk   : in out Traversal;
      Ref    : Objects.Reference;
      Item   : out Objects.Object;
      Result : out Status);

   --  Returns Item itself, or the object it references when it is a reference.
   procedure Direct
     (Walk   : in out Traversal;
      Item   : Objects.Object;
      Value  : out Objects.Object;
      Result : out Status);

   --  The object numbers of the members of object stream Number, in order
   --  (its header, validated as for resolution; repair, SPECIFICATION D28).
   procedure Object_Stream_Members
     (Walk    : in out Traversal;
      Number  : Objects.Object_Number;
      Members : out Cross_References.Number_Vectors.Vector;
      Result  : out Status);

private

   package Object_Maps is new Ada.Containers.Ordered_Maps (Objects.Object_Number, Objects.Object, Objects."<",
                                                           Objects."=");
   package Number_Sets is new Ada.Containers.Ordered_Sets (Objects.Object_Number, Objects."<", Objects."=");


   type Member_Numbers is array (Positive range <>) of Objects.Object_Number;
   type Member_Offsets is array (Positive range <>) of Byte_Count;

   --  Immutable once built; shared by readers when cached.
   type Stream_Index (Count : Natural) is record
      Data    : Byte_Array_Access;
      First   : Byte_Count;
      Numbers : Member_Numbers (1 .. Count);  --  member K (0-based) at K + 1
      Offsets : Member_Offsets (1 .. Count);
   end record;
   type Stream_Index_Access is access Stream_Index;

   procedure Free (Item : in out Stream_Index_Access);

   package Index_Maps is new Ada.Containers.Ordered_Maps (Objects.Object_Number, Stream_Index_Access, Objects."<");


   --  One protected object guards both caches and their shared pool.
   protected type Object_Cache is
      procedure Lookup (Number : Objects.Object_Number; Item : out Objects.Object; Found : out Boolean);
      procedure Insert
        (Number : Objects.Object_Number; Item : Objects.Object; Bytes : Byte_Count; Pool : in out Budgets.Pool;
         Limit  : Byte_Count);
      procedure Lookup_Stream (Number : Objects.Object_Number; Item : out Stream_Index_Access; Found : out Boolean);
      procedure Insert_Stream
        (Number : Objects.Object_Number; Item : Stream_Index_Access; Pool : in out Budgets.Pool;
         Limit  : Byte_Count; Inserted : out Boolean);
      procedure Clear;
      function Bytes return Byte_Count;
      function Count return Natural;
   private
      Map     : Object_Maps.Map;
      Indexes : Index_Maps.Map;
      Size    : Byte_Count := 0;
   end Object_Cache;

   type Store is new Ada.Finalization.Limited_Controlled with record
      Doc_Source  : aliased Sources.Source;
      Doc_Index   : aliased Cross_References.Index;
      Doc_Pool    : aliased Budgets.Pool;
      Cache       : Object_Cache;
      Cache_Pool  : Budgets.Pool;
      Cache_Limit : Byte_Count := 0;
      Repairing   : Boolean := False;
   end record;

   overriding procedure Finalize (Item : in out Store);

   type Traversal (Owner : not null access Store; Op : not null access Budgets.Operation) is
     limited new Parser.Length_Source with record
      Active : Number_Sets.Set;
   end record;

end Pdflib.Internal.Resolver;
