with Ada.Containers.Ordered_Maps;
with Ada.Containers.Ordered_Sets;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;
with Pdflib.Metadata;

package body Pdflib.Layers is

   use type Internal.Objects.Object_Kind;

   package Objects renames Internal.Objects;
   package Diag renames Pdflib.Diagnostics;

   package Number_Sets is new Ada.Containers.Ordered_Sets (Objects.Object_Number, Objects."<", Objects."=");
   package Radio_Maps is new Ada.Containers.Ordered_Maps (Objects.Object_Number, Positive, Objects."<");

   function Length (List : Layer_List) return Natural is (Natural (List.Items.Length));

   function Element (List : Layer_List; Index : Positive) return Layer_Info is (List.Items (Index));

   --  The entries of the default configuration of Catalog, into Items.
   procedure Collect
     (Walk    : in out Internal.Resolver.Traversal;
      Catalog : Objects.Object;
      Items   : in out Info_Vectors.Vector;
      Result  : out Status)
   is
      Properties, Default : Objects.Object := Objects.Null_Value;
      Groups, On, Off, Locked : Number_Sets.Set;
      Radio   : Radio_Maps.Map;
      Base_On : Boolean := True;

      procedure Malformed is
      begin
         Walk.Op.Fail (Diag.Optional_Content_Unsupported, Invalid_Document, Result);
      end Malformed;

      function Text_Of (Item : Objects.Object) return Unbounded_Wide_Wide_String is
        (if Objects.Kind (Item) = Objects.String_Object then Metadata.Decode_Text (Objects.Bytes (Item)).Text
         else Null_Unbounded_Wide_Wide_String);

      --  The entry Key of Dict, resolved.
      function Entry_Of (Dict : Objects.Object; Key : String) return Objects.Object is
         Item : Objects.Object := Objects.Null_Value;
      begin
         if Result = Success and then Objects.Kind (Dict) = Objects.Dictionary_Object then
            Walk.Direct (Objects.Get (Dict, Key), Item, Result);
         end if;
         return Item;
      end Entry_Of;

      --  Adds the referenced objects of the array List to Set (null and other entries are skipped).
      procedure Read_Set (List : Objects.Object; Set : in out Number_Sets.Set) is
      begin
         if Objects.Is_Null (List) or else Result /= Success then
            return;
         elsif Objects.Kind (List) /= Objects.Array_Object then
            Malformed;
            return;
         end if;
         for K in 1 .. Objects.Length (List) loop
            Walk.Op.Charge (1, Result);
            exit when Result /= Success;
            if Objects.Kind (Objects.Element (List, K)) = Objects.Reference_Object then
               Set.Include (Objects.Reference_Value (Objects.Element (List, K)).Number);
            end if;
         end loop;
      end Read_Set;

      --  Appends Info, failing past Most_Layers.
      procedure Add (Info : Layer_Info) is
      begin
         if Natural (Items.Length) >= Most_Layers then
            Walk.Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         else
            Items.Append (Info);
         end if;
      end Add;

      --  The entry of the group referenced by Ref at Level; other objects are skipped.
      procedure Add_Group (Ref : Objects.Object; Level : Natural) is
         Group  : Objects.Object;
         Number : Objects.Object_Number;
      begin
         if Objects.Kind (Ref) /= Objects.Reference_Object then
            return;
         end if;
         Number := Objects.Reference_Value (Ref).Number;
         if not Groups.Contains (Number) then
            return;   --  not a group of the document
         end if;
         Walk.Direct (Ref, Group, Result);
         if Result /= Success or else Objects.Kind (Group) /= Objects.Dictionary_Object then
            return;
         end if;
         Add ((Layer        => Optional_Content.Layer_Id (Number),
               Name         => Text_Of (Entry_Of (Group, "Name")),
               Level        => Level,
               Initially_On => not Off.Contains (Number) and then (Base_On or else On.Contains (Number)),
               Locked       => Locked.Contains (Number),
               Radio_Group  => (if Radio.Contains (Number) then Radio (Number) else 0)));
      end Add_Group;

      --  Whether Item is an array whose first element is a text string (a labelled collection).
      function Labelled (Item : Objects.Object) return Boolean is
        (Objects.Kind (Item) = Objects.Array_Object and then Objects.Length (Item) >= 1
         and then Objects.Kind (Objects.Element (Item, 1)) = Objects.String_Object);

      --  The entries of the /Order array List: a labelled collection's label
      --  at Level and its groups below it; otherwise its groups at Level.
      procedure Read_Order (List : Objects.Object; Level : Natural) is
         Item  : Objects.Object;
         Child : constant Natural := (if Labelled (List) then Level + 1 else Level);
      begin
         if Level >= Max_Order_Depth then
            Malformed;
            return;
         end if;
         if Labelled (List) then
            Add ((Name => Text_Of (Objects.Element (List, 1)), Level => Level, others => <>));
         end if;
         for K in (if Labelled (List) then 2 else 1) .. Objects.Length (List) loop
            Walk.Op.Charge (1, Result);
            if Result = Success then
               Walk.Direct (Objects.Element (List, K), Item, Result);
            end if;
            exit when Result /= Success;
            if Objects.Kind (Item) = Objects.Array_Object then
               --  The children of the group before it (one level down), or a labelled collection.
               Read_Order (Item, (if Labelled (Item) then Child else Child + 1));
            else
               Add_Group (Objects.Element (List, K), Child);
            end if;
            exit when Result /= Success;
         end loop;
      end Read_Order;

      --  The radio button groups: each group's first /RBGroups entry.
      procedure Read_Radio (List : Objects.Object) is
         Members : Objects.Object;
      begin
         if Objects.Is_Null (List) or else Result /= Success then
            return;
         elsif Objects.Kind (List) /= Objects.Array_Object then
            Malformed;
            return;
         end if;
         for K in 1 .. Objects.Length (List) loop
            Walk.Direct (Objects.Element (List, K), Members, Result);
            exit when Result /= Success;
            if Objects.Kind (Members) = Objects.Array_Object then
               for M in 1 .. Objects.Length (Members) loop
                  Walk.Op.Charge (1, Result);
                  exit when Result /= Success;
                  if Objects.Kind (Objects.Element (Members, M)) = Objects.Reference_Object
                    and then not Radio.Contains (Objects.Reference_Value (Objects.Element (Members, M)).Number)
                  then
                     Radio.Insert (Objects.Reference_Value (Objects.Element (Members, M)).Number, K);
                  end if;
               end loop;
            end if;
         end loop;
      end Read_Radio;

      All_Groups, Order, Base : Objects.Object;
   begin
      Result := Success;
      Walk.Direct (Objects.Get (Catalog, "OCProperties"), Properties, Result);
      if Result /= Success or else Objects.Is_Null (Properties) then
         return;
      elsif Objects.Kind (Properties) /= Objects.Dictionary_Object then
         Malformed;
         return;
      end if;
      All_Groups := Entry_Of (Properties, "OCGs");
      Read_Set (All_Groups, Groups);
      Default := Entry_Of (Properties, "D");
      if Result = Success and then Objects.Kind (Default) /= Objects.Dictionary_Object then
         Malformed;
      end if;
      if Result /= Success then
         return;
      end if;
      Base := Entry_Of (Default, "BaseState");
      Base_On := not Objects.Is_Name (Base, "OFF");
      Read_Set (Entry_Of (Default, "ON"), On);
      Read_Set (Entry_Of (Default, "OFF"), Off);
      Read_Set (Entry_Of (Default, "Locked"), Locked);
      Read_Radio (Entry_Of (Default, "RBGroups"));
      Order := Entry_Of (Default, "Order");
      if Result /= Success then
         return;
      elsif Objects.Kind (Order) = Objects.Array_Object then
         Read_Order (Order, 0);
      elsif not Objects.Is_Null (Order) then
         Malformed;
      elsif Objects.Kind (All_Groups) = Objects.Array_Object then
         for K in 1 .. Objects.Length (All_Groups) loop
            Add_Group (Objects.Element (All_Groups, K), 0);
            exit when Result /= Success;
         end loop;
      end if;
   end Collect;

   procedure Get_Layers
     (Doc      : Documents.Document;
      Layers   : out Layer_List;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   is
      State : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Op    : aliased Internal.Budgets.Operation;
      Items : Info_Vectors.Vector;
   begin
      Layers := (others => <>);
      Messages.Clear;
      Internal.Document_State.Begin_Query (State, Op, Cancel, Result);
      if Result = Success then
         declare
            Walk : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
         begin
            Collect (Walk, State.Catalog, Items, Result);
         end;
      end if;
      if Result = Success then
         Layers.Items := Items;
      end if;
      Messages := Op.Messages.all;
   end Get_Layers;

end Pdflib.Layers;
