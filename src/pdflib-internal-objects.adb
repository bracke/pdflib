with Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with System.Atomic_Counters;

package body Pdflib.Internal.Objects is

   use Ada.Strings.Unbounded;

   type Byte_Array_Access is access Byte_Array;

   type Dictionary_Entry is record
      Key   : Unbounded_String;
      Value : Object;
   end record;

   package Entry_Vectors is new Ada.Containers.Vectors (Positive, Dictionary_Entry);

   type Node_Kind is (Bytes_Node, Array_Node, Dictionary_Node, Stream_Node);

   type Node (Kind : Node_Kind) is limited record
      Count : System.Atomic_Counters.Atomic_Counter;
      case Kind is
         when Bytes_Node =>
            Data : Byte_Array_Access;
         when Array_Node =>
            Items : Object_Vectors.Vector;
         when Dictionary_Node =>
            Entries : Entry_Vectors.Vector;   --  sorted by key bytes
         when Stream_Node =>
            Dictionary : Object;
      end case;
   end record;

   procedure Free is new Ada.Unchecked_Deallocation (Node, Node_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);

   overriding procedure Adjust (Item : in out Node_Ref) is
   begin
      if Item.Target /= null then
         System.Atomic_Counters.Increment (Item.Target.Count);
      end if;
   end Adjust;

   overriding procedure Finalize (Item : in out Node_Ref) is
      Target : Node_Access := Item.Target;
   begin
      Item.Target := null;
      if Target /= null and then System.Atomic_Counters.Decrement (Target.Count) then
         if Target.Kind = Bytes_Node then
            Free (Target.Data);
         end if;
         Free (Target);
      end if;
   end Finalize;

   function Wrap (Target : Node_Access) return Node_Ref is
     (Ada.Finalization.Controlled with Target => Target);
   --  A new node starts with count 1 (Atomic_Counter's initial value), owned
   --  by the Node_Ref returned here; build-in-place avoids an extra Adjust.

   function Kind (Item : Object) return Object_Kind is (Item.Kind);

   function Make_Boolean (Value : Boolean) return Object is
     (Null_Value with delta Kind => Boolean_Object, Flag => Value);

   function Make_Integer (Value : Long_Long_Integer) return Object is
     (Null_Value with delta Kind => Integer_Object, Int => Value);

   function Make_Real (Value : Long_Float) return Object is
     (Null_Value with delta Kind => Real_Object, Real => Value);

   function Make_Reference (Value : Reference) return Object is
     (Null_Value with delta Kind => Reference_Object, Int => Long_Long_Integer (Value.Number),
                            Generation => Value.Generation);

   function Make_Bytes (Kind : Object_Kind; Bytes : Byte_Array; Hex : Boolean) return Object is
      Target : constant Node_Access := new Node (Bytes_Node);
   begin
      Target.Data := new Byte_Array (1 .. Bytes'Length);
      Target.Data.all := Bytes;
      return Result : Object do
         Result.Kind := Kind;
         Result.Flag := Hex;
         Result.Ref := Wrap (Target);
      end return;
   end Make_Bytes;

   function Make_Name (Bytes : Byte_Array) return Object is (Make_Bytes (Name_Object, Bytes, False));

   function Make_String (Bytes : Byte_Array; Hex : Boolean := False) return Object is
     (Make_Bytes (String_Object, Bytes, Hex));

   function Boolean_Value (Item : Object) return Boolean is (Item.Flag);
   function Integer_Value (Item : Object) return Long_Long_Integer is (Item.Int);
   function Real_Value (Item : Object) return Long_Float is (Item.Real);

   function Number_Value (Item : Object) return Long_Float is
     (if Item.Kind = Integer_Object then Long_Float (Item.Int) else Item.Real);

   function Reference_Value (Item : Object) return Reference is
     ((Number => Object_Number (Item.Int), Generation => Item.Generation));

   function Bytes (Item : Object) return Byte_Array is (Item.Ref.Target.Data.all);

   function To_Text (Data : Byte_Array) return String is
   begin
      return Result : String (1 .. Data'Length) do
         for I in Data'Range loop
            Result (I - Data'First + 1) := Character'Val (Data (I));
         end loop;
      end return;
   end To_Text;

   function Name_Text (Item : Object) return String is (To_Text (Item.Ref.Target.Data.all));

   function Is_Name (Item : Object; Value : String) return Boolean is
     (Item.Kind = Name_Object and then Name_Text (Item) = Value);

   function Is_Hex (Item : Object) return Boolean is (Item.Flag);

   function Length (Item : Object) return Natural is
     (if Item.Kind = Array_Object then Natural (Item.Ref.Target.Items.Length)
      else Natural (Item.Ref.Target.Entries.Length));

   function Element (Item : Object; Index : Positive) return Object is (Item.Ref.Target.Items (Index));

   function Find (Item : Object; Key : String) return Natural is
      Dict    : constant Object := (if Item.Kind = Stream_Object then Item.Ref.Target.Dictionary else Item);
      Entries : Entry_Vectors.Vector renames Dict.Ref.Target.Entries;
      Low     : Positive := 1;
      High    : Natural := Natural (Entries.Length);
   begin
      while Low <= High loop
         declare
            Mid  : constant Positive := Low + (High - Low) / 2;
            Test : constant String := To_String (Entries (Mid).Key);
         begin
            if Test = Key then
               return Mid;
            elsif Test < Key then
               Low := Mid + 1;
            else
               High := Mid - 1;
            end if;
         end;
      end loop;
      return 0;
   end Find;

   function Dictionary_Of (Item : Object) return Object is
     (if Item.Kind = Stream_Object then Item.Ref.Target.Dictionary else Item);

   function Has_Key (Item : Object; Key : String) return Boolean is (Find (Item, Key) /= 0);

   function Get (Item : Object; Key : String) return Object is
      Index : constant Natural := Find (Item, Key);
   begin
      if Index = 0 then
         return Null_Value;
      end if;
      return Dictionary_Of (Item).Ref.Target.Entries (Index).Value;
   end Get;

   function Key_At (Item : Object; Index : Positive) return String is
     (To_String (Item.Ref.Target.Entries (Index).Key));

   function Value_At (Item : Object; Index : Positive) return Object is (Item.Ref.Target.Entries (Index).Value);

   function Stream_Dictionary (Item : Object) return Object is (Item.Ref.Target.Dictionary);
   function Stream_Offset (Item : Object) return Byte_Count is (Item.Offset);
   function Stream_Length (Item : Object) return Byte_Count is (Item.Size);

   function Stream_Number (Item : Object) return Object_Number is (Object_Number (Item.Int));
   function Stream_Generation (Item : Object) return Generation_Number is (Item.Generation);

   function Make_Stream
     (Dictionary : Object;
      Offset     : Byte_Count;
      Length     : Byte_Count;
      Number     : Object_Number := 0;
      Generation : Generation_Number := 0) return Object
   is
      Target : constant Node_Access := new Node (Stream_Node);
   begin
      Target.Dictionary := Dictionary;
      return Result : Object do
         Result.Kind := Stream_Object;
         Result.Offset := Offset;
         Result.Size := Length;
         Result.Int := Long_Long_Integer (Number);
         Result.Generation := Generation;
         Result.Flag := Has_Repeated_Key (Dictionary);
         Result.Ref := Wrap (Target);
      end return;
   end Make_Stream;

   procedure Append (Builder : in out Array_Builder; Item : Object) is
   begin
      Builder.Items.Append (Item);
      Builder.Repeated := Builder.Repeated or else Has_Repeated_Key (Item);
   end Append;

   function Count (Builder : Array_Builder) return Natural is (Natural (Builder.Items.Length));

   procedure Finish (Builder : in out Array_Builder; Result : out Object) is
      Target : constant Node_Access := new Node (Array_Node);
   begin
      Object_Vectors.Move (Target => Target.Items, Source => Builder.Items);
      Result := Null_Value;
      Result.Kind := Array_Object;
      Result.Flag := Builder.Repeated;
      Builder.Repeated := False;
      Result.Ref := Wrap (Target);
   end Finish;

   procedure Insert
     (Builder  : in out Dictionary_Builder;
      Key      : String;
      Value    : Object;
      Inserted : out Boolean)
   is
      Position : Entry_Maps.Cursor;
   begin
      Builder.Entries.Insert (Key, Value, Position, Inserted);
      Builder.Repeated := Builder.Repeated or else Has_Repeated_Key (Value);
   end Insert;

   procedure Replace (Builder : in out Dictionary_Builder; Key : String; Value : Object) is
   begin
      Builder.Entries.Replace (Key, Value);
      Builder.Repeated := True;
   end Replace;

   function Count (Builder : Dictionary_Builder) return Natural is (Natural (Builder.Entries.Length));

   procedure Finish (Builder : in out Dictionary_Builder; Result : out Object) is
      Target : constant Node_Access := new Node (Dictionary_Node);
   begin
      Target.Entries.Reserve_Capacity (Builder.Entries.Length);
      --  Ordered map iteration is ascending by String "<", the order Find uses.
      for Position in Builder.Entries.Iterate loop
         Target.Entries.Append
           (Dictionary_Entry'(To_Unbounded_String (Entry_Maps.Key (Position)), Entry_Maps.Element (Position)));
      end loop;
      Builder.Entries.Clear;
      Result := Null_Value;
      Result.Kind := Dictionary_Object;
      Result.Flag := Builder.Repeated;
      Builder.Repeated := False;
      Result.Ref := Wrap (Target);
   end Finish;

   function Has_Repeated_Key (Item : Object) return Boolean is
     (Item.Kind in Array_Object | Dictionary_Object | Stream_Object and then Item.Flag);

   function Footprint (Item : Object) return Byte_Count is
      Base : constant Byte_Count := 64;
   begin
      case Item.Kind is
         when Null_Object | Boolean_Object | Integer_Object | Real_Object | Reference_Object =>
            return Base;
         when Name_Object | String_Object =>
            return Base + 32 + Byte_Count (Item.Ref.Target.Data'Length);
         when Array_Object =>
            return Base + 32 + Byte_Count (Item.Ref.Target.Items.Length) * Base;
         when Dictionary_Object =>
            return Base + 32 + Byte_Count (Item.Ref.Target.Entries.Length) * (Base + 48);
         when Stream_Object =>
            return Base + 32;
      end case;
   end Footprint;

   --  Whether the arrays Left and Right have equal elements.
   function Equal_Arrays (Left, Right : Object) return Boolean is
   begin
      if Length (Left) /= Length (Right) then
         return False;
      end if;
      for I in 1 .. Length (Left) loop
         if not (Element (Left, I) = Element (Right, I)) then
            return False;
         end if;
      end loop;
      return True;
   end Equal_Arrays;

   --  Whether the dictionaries Left and Right have equal entries in the same order.
   function Equal_Dictionaries (Left, Right : Object) return Boolean is
   begin
      if Length (Left) /= Length (Right) then
         return False;
      end if;
      for I in 1 .. Length (Left) loop
         if Key_At (Left, I) /= Key_At (Right, I) or else not (Value_At (Left, I) = Value_At (Right, I)) then
            return False;
         end if;
      end loop;
      return True;
   end Equal_Dictionaries;

   function "=" (Left, Right : Object) return Boolean is
   begin
      if Left.Kind /= Right.Kind then
         return False;
      end if;
      case Left.Kind is
         when Null_Object =>
            return True;
         when Boolean_Object =>
            return Left.Flag = Right.Flag;
         when Integer_Object =>
            return Left.Int = Right.Int;
         when Real_Object =>
            return Left.Real = Right.Real;
         when Reference_Object =>
            return Left.Int = Right.Int and then Left.Generation = Right.Generation;
         when Name_Object | String_Object =>
            return Left.Ref.Target.Data.all = Right.Ref.Target.Data.all;
         when Array_Object =>
            return Equal_Arrays (Left, Right);
         when Dictionary_Object =>
            return Equal_Dictionaries (Left, Right);
         when Stream_Object =>
            return Left.Offset = Right.Offset and then Left.Size = Right.Size
              and then Stream_Dictionary (Left) = Stream_Dictionary (Right);
      end case;
   end "=";

end Pdflib.Internal.Objects;
