with Ada.Finalization;
with Pdflib.Diagnostics;
with Pdflib.Internal.Images;
with Pdflib.Internal.Objects;
private with Ada.Containers.Ordered_Maps;

--  @summary
--  Shared, reference-counted decoded images and the per-document image cache.
--
--  @description
--  A Handle shares one decoded image; the image is freed when the last
--  handle goes (display lists keep their handles after the document is
--  closed, so a snapshot never loses an image). The cache maps an image
--  XObject, together with the colour-space resources it was decoded with,
--  to a handle, so later builds of any page reuse the decoded samples.
--
--  Accounting is conservative: every holder is charged the image's full
--  footprint (each display list in its own pool, the cache against the
--  context and against Cache_Bytes), so shared memory is over-counted,
--  never under-counted. When an insertion would exceed Cache_Bytes, least
--  recently used entries that nobody else holds are evicted; an entry in use
--  by a display list (pinned) is never evicted, and if room cannot be made
--  the image simply stays private to its display list. Two builds that miss
--  at the same time both decode (both are budgeted); the first insertion
--  wins and the second build uses the cached copy. The cache is protected;
--  its critical sections only update the map and counters, never decode.
package Pdflib.Internal.Image_Cache is

   type Handle is new Ada.Finalization.Controlled with private;

   Null_Handle : constant Handle;

   --  Takes ownership of a decoded image.
   --  @param Image The image; null afterwards.
   --  @param Messages Diagnostics produced while decoding it, replayed on reuse.
   --  @return A handle holding it.
   function Create (Image : in out Images.Image_Access; Messages : Diagnostics.Diagnostic_List) return Handle;

   --  @param Item A handle.
   --  @return Whether it holds no image.
   function Is_Null (Item : Handle) return Boolean;

   --  @param Item A non-null handle.
   --  @return The shared image (read only by convention).
   function Get (Item : Handle) return not null Images.Image_Access
   with Pre => not Is_Null (Item);

   --  @param Item A non-null handle.
   --  @return The diagnostics of the decode.
   function Decode_Messages (Item : Handle) return Diagnostics.Diagnostic_List
   with Pre => not Is_Null (Item);

   --  @param Item A non-null handle.
   --  @return Number of handles sharing the image.
   function Holders (Item : Handle) return Natural
   with Pre => not Is_Null (Item);

   overriding procedure Adjust (Item : in out Handle);
   overriding procedure Finalize (Item : in out Handle);

   --  An image XObject and the resources it was decoded with.
   --  @field Number Object number of the image stream.
   --  @field Generation Its generation.
   --  @field Context Object number of the /ColorSpace resource dictionary
   --  (0 when the resources have none).
   --  @field Want_Width With Want_Height, the drawn size a JPXDecode or DCTDecode image
   --  was decoded at a reduced resolution for (0 and 0: in full).
   --  @field Want_Height See Want_Width.
   --  @field Intent_Profile The OutputIntent profile stream DeviceCMYK was
   --  converted through ((0, 0): none; SPECIFICATION D30).
   --  @field Tints Whether it was decoded with its tint plane (Images.Load
   --  Keep_Tints, SPECIFICATION D33).
   type Key is record
      Number      : Objects.Object_Number := 0;
      Generation  : Natural := 0;
      Context     : Natural := 0;
      Want_Width  : Natural := 0;
      Want_Height : Natural := 0;
      Intent_Profile : Objects.Reference := (0, 0);
      Tints       : Boolean := False;
   end record;

   function "<" (Left, Right : Key) return Boolean;

   type Cache is limited private;

   --  Sets the accounting of an empty cache.
   --  @param Item The cache.
   --  @param Session The context account charged for cached images.
   --  @param Capacity Cache_Bytes.
   procedure Configure (Item : in out Cache; Session : Session_Handle; Capacity : Byte_Count);

   --  Looks Name up and marks it recently used.
   --  @param Item The cache.
   --  @param Name The key.
   --  @param Found The handle, Null_Handle when absent.
   procedure Find (Item : in out Cache; Name : Key; Found : out Handle);

   --  Offers Value for Name. If another build inserted Name first, Value
   --  is replaced by the cached handle.
   --  @param Item The cache.
   --  @param Name The key.
   --  @param Value The decoded image's handle.
   --  @param Inserted Whether Value is now cached (False: not enough room).
   procedure Insert (Item : in out Cache; Name : Key; Value : in out Handle; Inserted : out Boolean);

   --  Drops every entry (display lists keep their own handles).
   --  @param Item The cache.
   procedure Clear (Item : in out Cache);

   --  @param Item The cache.
   --  @return Footprint of the cached images.
   function Used_Bytes (Item : Cache) return Byte_Count;

   --  @param Item The cache.
   --  @return Number of entries.
   function Length (Item : Cache) return Natural;

   --  @param Item The cache.
   --  @return Number of entries also held by a display list.
   function Pinned (Item : Cache) return Natural;

   --  @param Item The cache.
   --  @return Number of evictions so far.
   function Evictions (Item : Cache) return Natural;

private

   protected type Counter is
      procedure Increment;
      procedure Decrement (Last : out Boolean);
      function Value return Natural;
   private
      Count : Natural := 1;
   end Counter;

   type Shared is limited record
      Count    : Counter;
      Image    : Images.Image_Access;
      Messages : Diagnostics.Diagnostic_List;
   end record;

   type Shared_Access is access Shared;

   type Handle is new Ada.Finalization.Controlled with record
      Item : Shared_Access;
   end record;

   Null_Handle : constant Handle := (Ada.Finalization.Controlled with Item => null);

   type Slot is record
      Value : Handle;
      Bytes : Byte_Count := 0;
      Stamp : Natural := 0;
   end record;

   package Slot_Maps is new Ada.Containers.Ordered_Maps (Key, Slot);

   protected type Store is
      procedure Configure (Session : Session_Handle; Capacity : Byte_Count);
      procedure Find (Name : Key; Found : out Handle);
      procedure Insert (Name : Key; Value : in out Handle; Inserted : out Boolean);
      procedure Clear;
      function Used return Byte_Count;
      function Size return Natural;
      function Pinned return Natural;
      function Evicted return Natural;
   private
      Account : Session_Handle;
      Limit   : Byte_Count := 0;
      Map     : Slot_Maps.Map;
      Total   : Byte_Count := 0;
      Clock   : Natural := 0;
      Dropped : Natural := 0;
   end Store;

   type Guard is new Ada.Finalization.Limited_Controlled with record
      Data : Store;
   end record;

   overriding procedure Finalize (Item : in out Guard);

   type Cache is limited record
      Owner : Guard;
   end record;

end Pdflib.Internal.Image_Cache;
