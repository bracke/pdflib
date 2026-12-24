with Ada.Unchecked_Deallocation;

package body Pdflib.Internal.Image_Cache is

   use type Objects.Object_Number;
   use type Objects.Generation_Number;

   procedure Free is new Ada.Unchecked_Deallocation (Shared, Shared_Access);

   protected body Counter is
      procedure Increment is
      begin
         Count := Count + 1;
      end Increment;

      procedure Decrement (Last : out Boolean) is
      begin
         Count := Count - 1;
         Last := Count = 0;
      end Decrement;

      function Value return Natural is (Count);
   end Counter;

   function Create (Image : in out Images.Image_Access; Messages : Diagnostics.Diagnostic_List) return Handle is
      Item : constant Shared_Access := new Shared;
   begin
      Item.Image := Image;
      Item.Messages := Messages;
      Image := null;
      return (Ada.Finalization.Controlled with Item => Item);
   end Create;

   function Is_Null (Item : Handle) return Boolean is (Item.Item = null);

   function Get (Item : Handle) return not null Images.Image_Access is (Item.Item.Image);

   function Decode_Messages (Item : Handle) return Diagnostics.Diagnostic_List is (Item.Item.Messages);

   function Holders (Item : Handle) return Natural is (Item.Item.Count.Value);

   overriding procedure Adjust (Item : in out Handle) is
   begin
      if Item.Item /= null then
         Item.Item.Count.Increment;
      end if;
   end Adjust;

   overriding procedure Finalize (Item : in out Handle) is
      Last : Boolean;
   begin
      if Item.Item /= null then
         Item.Item.Count.Decrement (Last);
         if Last then
            Images.Free (Item.Item.Image);
            Free (Item.Item);
         end if;
         Item.Item := null;
      end if;
   end Finalize;

   --  The order of the keys' Intent_Profile, then Tints.
   function Later_Profile (Left, Right : Key) return Boolean is
     (Left.Intent_Profile.Number < Right.Intent_Profile.Number
      or else (Left.Intent_Profile.Number = Right.Intent_Profile.Number
               and then (Left.Intent_Profile.Generation < Right.Intent_Profile.Generation
                         or else (Left.Intent_Profile.Generation = Right.Intent_Profile.Generation
                                  and then Left.Tints < Right.Tints))));

   --  The order of the keys' Want_Height, then Later_Profile.
   function Later_Size (Left, Right : Key) return Boolean is
     (Left.Want_Height < Right.Want_Height
      or else (Left.Want_Height = Right.Want_Height and then Later_Profile (Left, Right)));

   function "<" (Left, Right : Key) return Boolean is
     (Left.Number < Right.Number
      or else (Left.Number = Right.Number
               and then (Left.Generation < Right.Generation
                         or else (Left.Generation = Right.Generation
                                  and then (Left.Context < Right.Context
                                            or else (Left.Context = Right.Context
                                                     and then (Left.Want_Width < Right.Want_Width
                                                               or else (Left.Want_Width = Right.Want_Width
                                                                        and then Later_Size (Left, Right)))))))));

   protected body Store is

      procedure Configure (Session : Session_Handle; Capacity : Byte_Count) is
      begin
         Account := Session;
         Limit := Capacity;
      end Configure;

      procedure Find (Name : Key; Found : out Handle) is
         Cursor : constant Slot_Maps.Cursor := Map.Find (Name);
      begin
         if Slot_Maps.Has_Element (Cursor) then
            Clock := Clock + 1;
            Map.Reference (Cursor).Stamp := Clock;
            Found := Map.Reference (Cursor).Value;
         else
            Found := Null_Handle;
         end if;
      end Find;

      --  Evicts the least recently used entry held only by the cache.
      procedure Evict_One (Done : out Boolean) is
         Oldest : Slot_Maps.Cursor := Slot_Maps.No_Element;
         Cursor : Slot_Maps.Cursor := Map.First;
      begin
         while Slot_Maps.Has_Element (Cursor) loop
            if Map.Reference (Cursor).Value.Item.Count.Value = 1
              and then (not Slot_Maps.Has_Element (Oldest)
                        or else Map.Reference (Cursor).Stamp < Map.Reference (Oldest).Stamp)
            then
               Oldest := Cursor;
            end if;
            Slot_Maps.Next (Cursor);
         end loop;
         Done := Slot_Maps.Has_Element (Oldest);
         if Done then
            Total := Total - Map.Reference (Oldest).Bytes;
            Release (Account, Map.Reference (Oldest).Bytes);
            Map.Delete (Oldest);
            Dropped := Dropped + 1;
         end if;
      end Evict_One;

      procedure Insert (Name : Key; Value : in out Handle; Inserted : out Boolean) is
         Existing : constant Slot_Maps.Cursor := Map.Find (Name);
         Bytes    : constant Byte_Count := Images.Footprint (Value.Item.Image.all);
         Granted  : Boolean;
         Done     : Boolean := True;
      begin
         Inserted := False;
         if Slot_Maps.Has_Element (Existing) then
            Value := Map.Reference (Existing).Value;   --  another build was first
            Inserted := True;
            return;
         end if;
         if Is_Null (Account) or else Bytes > Limit then
            return;
         end if;
         while Total + Bytes > Limit and then Done loop
            Evict_One (Done);
         end loop;
         if Total + Bytes > Limit then
            return;   --  only pinned entries left: the image stays private
         end if;
         Reserve (Account, Bytes, Granted);
         if not Granted then
            return;
         end if;
         Clock := Clock + 1;
         Map.Insert (Name, (Value => Value, Bytes => Bytes, Stamp => Clock));
         Total := Total + Bytes;
         Inserted := True;
      end Insert;

      procedure Clear is
      begin
         if not Is_Null (Account) then
            Release (Account, Total);
         end if;
         Map.Clear;
         Total := 0;
      end Clear;

      function Used return Byte_Count is (Total);

      function Size return Natural is (Natural (Map.Length));

      function Pinned return Natural is
         Count : Natural := 0;
      begin
         for Item of Map loop
            if Item.Value.Item.Count.Value > 1 then
               Count := Count + 1;
            end if;
         end loop;
         return Count;
      end Pinned;

      function Evicted return Natural is (Dropped);

   end Store;

   procedure Configure (Item : in out Cache; Session : Session_Handle; Capacity : Byte_Count) is
   begin
      Item.Owner.Data.Configure (Session, Capacity);
   end Configure;

   procedure Find (Item : in out Cache; Name : Key; Found : out Handle) is
   begin
      Item.Owner.Data.Find (Name, Found);
   end Find;

   procedure Insert (Item : in out Cache; Name : Key; Value : in out Handle; Inserted : out Boolean) is
   begin
      Item.Owner.Data.Insert (Name, Value, Inserted);
   end Insert;

   procedure Clear (Item : in out Cache) is
   begin
      Item.Owner.Data.Clear;
   end Clear;

   function Used_Bytes (Item : Cache) return Byte_Count is (Item.Owner.Data.Used);

   function Length (Item : Cache) return Natural is (Item.Owner.Data.Size);

   function Pinned (Item : Cache) return Natural is (Item.Owner.Data.Pinned);

   function Evictions (Item : Cache) return Natural is (Item.Owner.Data.Evicted);

   overriding procedure Finalize (Item : in out Guard) is
   begin
      Item.Data.Clear;
   end Finalize;

end Pdflib.Internal.Image_Cache;
