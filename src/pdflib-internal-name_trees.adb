with Ada.Containers.Ordered_Sets;
with Interfaces;
with Pdflib.Diagnostics;

package body Pdflib.Internal.Name_Trees is

   use type Objects.Object_Kind;

   package Diag renames Pdflib.Diagnostics;

   use type Interfaces.Unsigned_8;

   package Number_Sets is new Ada.Containers.Ordered_Sets (Objects.Object_Number, Objects."<", Objects."=");

   function Before (Left, Right : Number_Entry) return Boolean is
     (Left.Key < Right.Key or else (Left.Key = Right.Key and then Left.Order < Right.Order));

   package Sorting is new Number_Vectors.Generic_Sorting (Before);

   procedure Count_Entry (Walk : in out Resolver.Traversal; Budget : in out Entry_Budget; Result : out Status) is
   begin
      if Budget.Used >= Natural (Walk.Op.Profile.Navigation_Entries) then
         Walk.Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      Budget.Used := Budget.Used + 1;
      Walk.Op.Charge (1, Result);
   end Count_Entry;

   --  Byte-wise comparison of PDF string keys.
   function Less (Left, Right : Byte_Array) return Boolean is
   begin
      for K in 0 .. Natural'Min (Left'Length, Right'Length) - 1 loop
         if Left (Left'First + K) /= Right (Right'First + K) then
            return Left (Left'First + K) < Right (Right'First + K);
         end if;
      end loop;
      return Left'Length < Right'Length;
   end Less;

   --  Resolves Node, rejecting a node object seen before in this traversal.
   procedure Enter
     (Walk    : in out Resolver.Traversal;
      Node    : Objects.Object;
      Visited : in out Number_Sets.Set;
      Depth   : Natural;
      Budget  : in out Entry_Budget;
      Dict    : out Objects.Object;
      Result  : out Status)
   is
   begin
      Dict := Objects.Null_Value;
      if Depth > Natural (Walk.Op.Profile.Outline_Depth) then
         Walk.Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      if Objects.Kind (Node) = Objects.Reference_Object then
         if Visited.Contains (Objects.Reference_Value (Node).Number) then
            Walk.Op.Fail (Diag.Object_Cycle, Invalid_Document, Result);
            return;
         end if;
         Visited.Insert (Objects.Reference_Value (Node).Number);
      end if;
      Count_Entry (Walk, Budget, Result);
      if Result /= Success then
         return;
      end if;
      Walk.Direct (Node, Dict, Result);
      if Result = Success and then Objects.Kind (Dict) /= Objects.Dictionary_Object then
         Walk.Op.Fail (Diag.Object_Malformed, Invalid_Document, Result);
      end if;
   end Enter;

   procedure Find_Name
     (Walk   : in out Resolver.Traversal;
      Root   : Objects.Object;
      Key    : Byte_Array;
      Budget : in out Entry_Budget;
      Value  : out Objects.Object;
      Found  : out Boolean;
      Result : out Status)
   is
      Visited : Number_Sets.Set;
      Use_Limits : Boolean := True;

      procedure Search (Node : Objects.Object; Depth : Natural) is
         Dict  : Objects.Object;
         Names : Objects.Object;
         Kids  : Objects.Object;
         Stop  : Boolean;

         --  Scans this node's /Names pairs for Key. Stop is True when Search must return now
         --  (failure or Key found).
         procedure Scan_Names (Stop : out Boolean) is
         begin
            Stop := True;
            if Objects.Kind (Names) = Objects.Array_Object then
               if Objects.Length (Names) mod 2 /= 0 then
                  Walk.Op.Fail (Diag.Object_Malformed, Invalid_Document, Result);
                  return;
               end if;
               for K in 1 .. Objects.Length (Names) / 2 loop
                  declare
                     Item : Objects.Object;
                  begin
                     Count_Entry (Walk, Budget, Result);
                     if Result = Success then
                        Walk.Direct (Objects.Element (Names, 2 * K - 1), Item, Result);
                     end if;
                     if Result /= Success then
                        return;
                     end if;
                     if Objects.Kind (Item) /= Objects.String_Object then
                        Walk.Op.Note (Diag.Object_Malformed, Diag.Warning);
                     elsif Objects.Bytes (Item) = Key then
                        Value := Objects.Element (Names, 2 * K);
                        Found := True;
                        return;
                     end if;
                  end;
               end loop;
            elsif not Objects.Is_Null (Names) then
               Walk.Op.Fail (Diag.Object_Malformed, Invalid_Document, Result);
               return;
            end if;
            Stop := False;
         end Scan_Names;

         --  Reads the kid dictionary's /Limits; Skip is True when well-formed Limits exclude Key.
         procedure Read_Limits (Kid : Objects.Object; Skip : out Boolean) is
            Limits : Objects.Object;
         begin
            Skip := False;
            Walk.Direct (Objects.Get (Kid, "Limits"), Limits, Result);
            if Result /= Success then
               return;
            end if;
            --  Well-formed Limits exclude the kid; anything else is searched.
            if Objects.Kind (Limits) = Objects.Array_Object and then Objects.Length (Limits) = 2
              and then Objects.Kind (Objects.Element (Limits, 1)) = Objects.String_Object
              and then Objects.Kind (Objects.Element (Limits, 2)) = Objects.String_Object
            then
               Skip := Less (Key, Objects.Bytes (Objects.Element (Limits, 1)))
                 or else Less (Objects.Bytes (Objects.Element (Limits, 2)), Key);
            end if;
         end Read_Limits;

         --  Searches this node's /Kids. Stop is True when Search must return now.
         procedure Scan_Kids (Stop : out Boolean) is
         begin
            Stop := True;
            if Objects.Kind (Kids) = Objects.Array_Object then
               for K in 1 .. Objects.Length (Kids) loop
                  declare
                     Kid    : Objects.Object;
                     Skip   : Boolean := False;
                  begin
                     Walk.Direct (Objects.Element (Kids, K), Kid, Result);
                     if Result /= Success then
                        return;
                     end if;
                     if Use_Limits and then Objects.Kind (Kid) = Objects.Dictionary_Object then
                        Read_Limits (Kid, Skip);
                        if Result /= Success then
                           return;
                        end if;
                     end if;
                     if not Skip then
                        Search (Objects.Element (Kids, K), Depth + 1);
                        if Result /= Success or else Found then
                           return;
                        end if;
                     end if;
                  end;
               end loop;
            elsif not Objects.Is_Null (Kids) then
               Walk.Op.Fail (Diag.Object_Malformed, Invalid_Document, Result);
               return;
            end if;
            Stop := False;
         end Scan_Kids;
      begin
         Enter (Walk, Node, Visited, Depth, Budget, Dict, Result);
         if Result /= Success then
            return;
         end if;
         Walk.Direct (Objects.Get (Dict, "Names"), Names, Result);
         if Result = Success then
            Walk.Direct (Objects.Get (Dict, "Kids"), Kids, Result);
         end if;
         if Result /= Success then
            return;
         end if;
         Scan_Names (Stop);
         if Stop then
            return;
         end if;
         Scan_Kids (Stop);
         if Stop then
            return;
         end if;
         Result := Success;
      end Search;
   begin
      Value := Objects.Null_Value;
      Found := False;
      Search (Root, 1);
      if Result = Success and then not Found then
         --  Not found through /Limits: search every node, so that wrong
         --  limits cannot hide an entry.
         Visited.Clear;
         Use_Limits := False;
         Search (Root, 1);
         if Result = Success and then Found then
            Walk.Op.Note (Diag.Object_Malformed, Diag.Warning);
         end if;
      end if;
   end Find_Name;

   procedure Read_Numbers
     (Walk    : in out Resolver.Traversal;
      Root    : Objects.Object;
      Budget  : in out Entry_Budget;
      Entries : out Number_Vectors.Vector;
      Result  : out Status)
   is
      Visited : Number_Sets.Set;
      Ordered : Boolean := True;

      procedure Insert (Key : Long_Long_Integer; Value : Objects.Object) is
      begin
         if not Entries.Is_Empty and then Entries.Last_Element.Key >= Key then
            Ordered := False;
         end if;
         Entries.Append (Number_Entry'(Key, Value, Natural (Entries.Length) + 1));
      end Insert;

      procedure Walk_Node (Node : Objects.Object; Depth : Natural) is
         Dict : Objects.Object;
         Nums : Objects.Object;
         Kids : Objects.Object;
      begin
         Enter (Walk, Node, Visited, Depth, Budget, Dict, Result);
         if Result /= Success then
            return;
         end if;
         Walk.Direct (Objects.Get (Dict, "Nums"), Nums, Result);
         if Result = Success then
            Walk.Direct (Objects.Get (Dict, "Kids"), Kids, Result);
         end if;
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Nums) = Objects.Array_Object then
            if Objects.Length (Nums) mod 2 /= 0 then
               Walk.Op.Fail (Diag.Object_Malformed, Invalid_Document, Result);
               return;
            end if;
            for K in 1 .. Objects.Length (Nums) / 2 loop
               declare
                  Item : Objects.Object;
               begin
                  Count_Entry (Walk, Budget, Result);
                  if Result = Success then
                     Walk.Direct (Objects.Element (Nums, 2 * K - 1), Item, Result);
                  end if;
                  if Result /= Success then
                     return;
                  end if;
                  if Objects.Kind (Item) /= Objects.Integer_Object then
                     Walk.Op.Fail (Diag.Object_Malformed, Invalid_Document, Result);
                     return;
                  end if;
                  Insert (Objects.Integer_Value (Item), Objects.Element (Nums, 2 * K));
               end;
            end loop;
         elsif not Objects.Is_Null (Nums) then
            Walk.Op.Fail (Diag.Object_Malformed, Invalid_Document, Result);
            return;
         end if;
         if Objects.Kind (Kids) = Objects.Array_Object then
            for K in 1 .. Objects.Length (Kids) loop
               Walk_Node (Objects.Element (Kids, K), Depth + 1);
               if Result /= Success then
                  return;
               end if;
            end loop;
         elsif not Objects.Is_Null (Kids) then
            Walk.Op.Fail (Diag.Object_Malformed, Invalid_Document, Result);
            return;
         end if;
         Result := Success;
      end Walk_Node;
   begin
      Entries.Clear;
      Walk_Node (Root, 1);
      if Result = Success and then not Ordered then
         --  Out of order or duplicated: sort by key, keeping the first entry of each key.
         Walk.Op.Note (Diag.Object_Malformed, Diag.Warning);
         Sorting.Sort (Entries);
         declare
            Unique : Number_Vectors.Vector;
         begin
            for Item of Entries loop
               if Unique.Is_Empty or else Unique.Last_Element.Key /= Item.Key then
                  Unique.Append (Item);
               end if;
            end loop;
            Entries := Unique;
         end;
      end if;
   end Read_Numbers;

   procedure Read_Names
     (Walk    : in out Resolver.Traversal;
      Root    : Objects.Object;
      Budget  : in out Entry_Budget;
      Entries : out Name_Vectors.Vector;
      Result  : out Status)
   is
      Visited : Number_Sets.Set;

      function Text (Bytes : Byte_Array) return Ada.Strings.Unbounded.Unbounded_String is
         Value : String (1 .. Bytes'Length);
      begin
         for K in Value'Range loop
            Value (K) := Character'Val (Bytes (Bytes'First + K - 1));
         end loop;
         return Ada.Strings.Unbounded.To_Unbounded_String (Value);
      end Text;

      procedure Read_Pairs (Names : Objects.Object) is
         Item : Objects.Object;
      begin
         if Objects.Length (Names) mod 2 /= 0 then
            Walk.Op.Fail (Diag.Object_Malformed, Invalid_Document, Result);
            return;
         end if;
         for K in 1 .. Objects.Length (Names) / 2 loop
            Count_Entry (Walk, Budget, Result);
            if Result = Success then
               Walk.Direct (Objects.Element (Names, 2 * K - 1), Item, Result);
            end if;
            if Result /= Success then
               return;
            elsif Objects.Kind (Item) /= Objects.String_Object then
               Walk.Op.Fail (Diag.Object_Malformed, Invalid_Document, Result);
               return;
            end if;
            Entries.Append (Name_Entry'(Text (Objects.Bytes (Item)), Objects.Element (Names, 2 * K)));
         end loop;
      end Read_Pairs;

      procedure Walk_Node (Node : Objects.Object; Depth : Natural) is
         Dict, Names, Kids : Objects.Object;
      begin
         Enter (Walk, Node, Visited, Depth, Budget, Dict, Result);
         if Result = Success then
            Walk.Direct (Objects.Get (Dict, "Names"), Names, Result);
         end if;
         if Result = Success then
            Walk.Direct (Objects.Get (Dict, "Kids"), Kids, Result);
         end if;
         if Result /= Success then
            return;
         elsif Objects.Kind (Names) = Objects.Array_Object then
            Read_Pairs (Names);
         elsif not Objects.Is_Null (Names) then
            Walk.Op.Fail (Diag.Object_Malformed, Invalid_Document, Result);
         end if;
         if Result /= Success then
            return;
         elsif Objects.Kind (Kids) = Objects.Array_Object then
            for K in 1 .. Objects.Length (Kids) loop
               Walk_Node (Objects.Element (Kids, K), Depth + 1);
               exit when Result /= Success;
            end loop;
         elsif not Objects.Is_Null (Kids) then
            Walk.Op.Fail (Diag.Object_Malformed, Invalid_Document, Result);
         end if;
      end Walk_Node;
   begin
      Entries.Clear;
      Result := Success;
      Walk_Node (Root, 1);
   end Read_Names;

end Pdflib.Internal.Name_Trees;
