with Ada.Containers.Vectors;
with Pdflib.Diagnostics;

package body Pdflib.Internal.Optional_Content is

   use type Objects.Object_Kind;
   use type Objects.Object_Number;
   use type Ada.Containers.Count_Type;

   package Diag renames Pdflib.Diagnostics;
   package States renames Optional_Content_States;

   procedure Load
     (Walk    : in out Resolver.Traversal;
      Catalog : Objects.Object;
      Config  : out Configuration;
      Table   : in out Optional_Content_States.Table;
      Result  : out Status;
      Choices : Pdflib.Optional_Content.Layer_Choices := Pdflib.Optional_Content.No_Layer_Choices) is separate;

   --  A value of a visibility expression while it is decided: Absent when
   --  it has no groups (no effect), Known when no usage setting can change
   --  it, else Variable with the table node that decides it.
   type Value_Kind is (Absent, Known, Variable);

   type Value is record
      Kind  : Value_Kind := Absent;
      State : Boolean := True;
      Node  : Natural := 0;
   end record;

   package Value_Vectors is new Ada.Containers.Vectors (Positive, Value);

   type Operator is (And_Operator, Or_Operator);

   --  Appends a node of Kind over Children; Index is the new node.
   procedure New_Node
     (Table    : in out States.Table;
      Kind     : States.Node_Kind;
      Children : States.Index_Vectors.Vector;
      Index    : out Positive)
   is
      First : constant Positive := Natural (Table.Children.Length) + 1;
   begin
      Table.Children.Append (Children);
      Table.Nodes.Append (States.Node'(Kind => Kind, Group => 0, First => First, Count => Natural (Children.Length)));
      Index := Natural (Table.Nodes.Length);
   end New_Node;

   procedure Conjoin
     (Table    : in out Optional_Content_States.Table;
      Outer    : Natural;
      Inner    : Positive;
      Combined : out Positive)
   is
   begin
      if Outer = 0 then
         Combined := Inner;
      else
         New_Node (Table, States.And_Node, States.Index_Vectors."&" (Outer, Inner), Combined);
      end if;
   end Conjoin;

   --  Op over Items: known operands decide it when they can, absent ones
   --  are ignored, and the variable ones make a node.
   procedure Combine
     (Table : in out States.Table; Op : Operator; Items : Value_Vectors.Vector; Outcome : out Value)
   is
      Nodes     : States.Index_Vectors.Vector;
      Any_Known : Boolean := False;
      Index     : Positive;
   begin
      for Item of Items loop
         case Item.Kind is
            when Absent =>
               null;
            when Known =>
               if Item.State = (Op = Or_Operator) then
                  Outcome := (Known, Item.State, 0);   --  false decides And, true decides Or
                  return;
               end if;
               Any_Known := True;
            when Variable =>
               Nodes.Append (Item.Node);
         end case;
      end loop;
      if Nodes.Is_Empty then
         Outcome := (if Any_Known then (Known, Op = And_Operator, 0) else (Absent, True, 0));
      elsif Nodes.Length = 1 then
         Outcome := (Variable, True, Nodes.First_Element);
      else
         New_Node (Table, (if Op = And_Operator then States.And_Node else States.Or_Node), Nodes, Index);
         Outcome := (Variable, True, Index);
      end if;
   end Combine;

   procedure Negate (Table : in out States.Table; Item : in out Value) is
      Index : Positive;
   begin
      case Item.Kind is
         when Absent =>
            null;
         when Known =>
            Item.State := not Item.State;
         when Variable =>
            New_Node (Table, States.Not_Node, States.Index_Vectors.To_Vector (Item.Node, 1), Index);
            Item.Node := Index;
      end case;
   end Negate;

   procedure Decide
     (Walk    : in out Resolver.Traversal;
      Config  : in out Configuration;
      Table   : in out Optional_Content_States.Table;
      Item    : Objects.Object;
      Outcome : out Decision;
      Result  : out Status)
   is
      procedure Malformed is
      begin
         Walk.Op.Fail (Diag.Optional_Content_Unsupported, Invalid_Document, Result);
      end Malformed;

      --  Whether the group's /Intent meets the configuration's.
      function Applies (Group : Objects.Object) return Boolean is
         Intent : constant Objects.Object := Objects.Get (Group, "Intent");

         function Matches (Name : Objects.Object) return Boolean is
           (Config.All_Intents
            or else (Objects.Is_Name (Name, "View") and then Config.View_Intent)
            or else (Objects.Is_Name (Name, "Design") and then Config.Design_Intent));
      begin
         if Objects.Kind (Intent) = Objects.Array_Object then
            return (for some K in 1 .. Objects.Length (Intent) => Matches (Objects.Element (Intent, K)));
         elsif Objects.Kind (Intent) = Objects.Name_Object then
            return Matches (Intent);
         end if;
         return Config.View_Intent or else Config.All_Intents;   --  default /View
      end Applies;

      --  The value of the group Ref (resolved to Group).
      function Group_Value (Ref : Objects.Object; Group : Objects.Object) return Value is
         Number : constant Objects.Object_Number :=
           (if Objects.Kind (Ref) = Objects.Reference_Object then Objects.Reference_Value (Ref).Number else 0);
      begin
         if not Applies (Group) or else (Number /= 0 and then not Config.Groups.Contains (Number)) then
            return (Known, True, 0);   --  ignored group: no effect on visibility
         elsif Number /= 0 and then Config.Managed.Contains (Number) then
            declare
               Group_Index : constant Positive := Config.Managed (Number);
            begin
               if not Config.Leaves.Contains (Group_Index) then
                  Table.Nodes.Append (States.Node'(Kind => States.Group_Node, Group => Group_Index, others => <>));
                  Config.Leaves.Insert (Group_Index, Natural (Table.Nodes.Length));
               end if;
               return (Variable, True, Config.Leaves (Group_Index));
            end;
         elsif Number /= 0 and then Config.Off.Contains (Number) then
            return (Known, False, 0);
         elsif Number /= 0 and then Config.On.Contains (Number) then
            return (Known, True, 0);
         end if;
         return (Known, Config.Base_On, 0);
      end Group_Value;

      --  An operand Ref of an expression or a member of a membership:
      --  resolved to Target, and whether it is to be used (null is not).
      procedure Resolve_Operand (Ref : Objects.Object; Target : out Objects.Object; Use_It : out Boolean) is
      begin
         Use_It := False;
         Walk.Op.Charge (1, Result);
         if Result = Success then
            Walk.Direct (Ref, Target, Result);
         end if;
         Use_It := Result = Success and then not Objects.Is_Null (Target);
      end Resolve_Operand;

      --  The visibility expression Expression (ISO 32000-2 8.11.2.2) at
      --  nesting Depth; Active holds the arrays reached by reference on the
      --  way to it.
      procedure Evaluate_Expression
        (Expression : Objects.Object; Depth : Positive; Active : in out Number_Sets.Set; Outcome : out Value)
      is
         Operation : Objects.Object;
         Operands  : Value_Vectors.Vector;

         procedure Operand (Ref : Objects.Object) is
            Target : Objects.Object;
            Use_It : Boolean;
            Number : constant Objects.Object_Number :=
              (if Objects.Kind (Ref) = Objects.Reference_Object then Objects.Reference_Value (Ref).Number else 0);
            Item   : Value;
         begin
            if Number /= 0 and then Active.Contains (Number) then
               Walk.Op.Fail (Diag.Object_Cycle, Invalid_Document, Result);
               return;
            end if;
            Resolve_Operand (Ref, Target, Use_It);
            if not Use_It then
               return;   --  a null or missing operand is ignored, as a null member of /OCGs
            elsif Objects.Kind (Target) = Objects.Dictionary_Object then
               Item := Group_Value (Ref, Target);
            elsif Objects.Kind (Target) = Objects.Array_Object then
               if Number /= 0 then
                  Active.Insert (Number);
               end if;
               Evaluate_Expression (Target, Depth + 1, Active, Item);
               if Number /= 0 then
                  Active.Delete (Number);
               end if;
            else
               Malformed;
            end if;
            if Result = Success then
               Operands.Append (Item);
            end if;
         end Operand;

         Arity_Ok : Boolean;
      begin
         Outcome := (Absent, True, 0);
         if Depth > Max_Expression_Depth then
            Walk.Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         if Objects.Length (Expression) = 0 then
            Malformed;
            return;
         end if;
         Walk.Direct (Objects.Element (Expression, 1), Operation, Result);
         if Result /= Success then
            return;
         end if;
         Arity_Ok := (if Objects.Is_Name (Operation, "Not") then Objects.Length (Expression) = 2
                      else Objects.Length (Expression) >= 2);
         if not (Objects.Is_Name (Operation, "And") or else Objects.Is_Name (Operation, "Or")
                 or else Objects.Is_Name (Operation, "Not")) or else not Arity_Ok
         then
            Malformed;
            return;
         end if;
         for K in 2 .. Objects.Length (Expression) loop
            Operand (Objects.Element (Expression, K));
            if Result /= Success then
               return;
            end if;
         end loop;
         if Objects.Is_Name (Operation, "Not") then
            Outcome := (if Operands.Is_Empty then (Absent, True, 0) else Operands.First_Element);
            Negate (Table, Outcome);
         else
            Combine (Table, (if Objects.Is_Name (Operation, "And") then And_Operator else Or_Operator), Operands,
                     Outcome);
         end if;
      end Evaluate_Expression;

      --  The value of the visibility expression /VE of a membership.
      procedure Expression_Value (Ref : Objects.Object; Expression : Objects.Object; Outcome : out Value) is
         Active : Number_Sets.Set;
      begin
         Outcome := (Absent, True, 0);
         if Objects.Kind (Expression) /= Objects.Array_Object then
            Malformed;
            return;
         end if;
         if Objects.Kind (Ref) = Objects.Reference_Object then
            Active.Insert (Objects.Reference_Value (Ref).Number);
         end if;
         Evaluate_Expression (Expression, 1, Active, Outcome);
      end Expression_Value;

      --  The members of a membership: /OCGs, a group or an array of groups (direct or by reference).
      procedure Collect_Members (Dict : Objects.Object; Members : out Value_Vectors.Vector) is
         Groups : Objects.Object;

         procedure Member (Ref : Objects.Object) is
            Group  : Objects.Object;
            Use_It : Boolean;
         begin
            Resolve_Operand (Ref, Group, Use_It);
            if not Use_It then
               return;   --  null members are ignored
            elsif Objects.Kind (Group) /= Objects.Dictionary_Object then
               Malformed;
               return;
            end if;
            Members.Append (Group_Value (Ref, Group));
         end Member;
      begin
         Members.Clear;
         Walk.Direct (Objects.Get (Dict, "OCGs"), Groups, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Groups) = Objects.Array_Object then
            for K in 1 .. Objects.Length (Groups) loop
               Member (Objects.Element (Groups, K));
               exit when Result /= Success;
            end loop;
         elsif Objects.Kind (Groups) = Objects.Dictionary_Object then
            Member (Objects.Get (Dict, "OCGs"));
         elsif not Objects.Is_Null (Groups) then
            Malformed;
         end if;
      end Collect_Members;

      --  The value of the membership dictionary Dict by its policy /P.
      procedure Policy_Value (Dict : Objects.Object; Outcome : out Value) is
         Policy  : Objects.Object;
         Members : Value_Vectors.Vector;
      begin
         Outcome := (Known, True, 0);
         Walk.Direct (Objects.Get (Dict, "P"), Policy, Result);
         if Result = Success then
            Collect_Members (Dict, Members);
         end if;
         if Result /= Success or else Members.Is_Empty then
            return;   --  no groups: the membership has no effect
         end if;
         if Objects.Is_Name (Policy, "AnyOff") or else Objects.Is_Name (Policy, "AllOff") then
            for Member of Members loop
               Negate (Table, Member);
            end loop;
         elsif not (Objects.Is_Null (Policy) or else Objects.Is_Name (Policy, "AnyOn")
                    or else Objects.Is_Name (Policy, "AllOn"))
         then
            Malformed;
            return;
         end if;
         Combine (Table, (if Objects.Is_Name (Policy, "AllOn") or else Objects.Is_Name (Policy, "AllOff")
                          then And_Operator else Or_Operator), Members, Outcome);
      end Policy_Value;

      --  The value of the membership dictionary Dict.
      procedure Membership (Dict : Objects.Object; Outcome : out Value) is
         Expression : Objects.Object;
      begin
         Outcome := (Known, True, 0);
         Walk.Direct (Objects.Get (Dict, "VE"), Expression, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Is_Null (Expression) then
            Policy_Value (Dict, Outcome);
         else
            Expression_Value (Objects.Get (Dict, "VE"), Expression, Outcome);   --  in preference to OCGs and P
         end if;
         if Result = Success and then Outcome.Kind = Absent then
            Outcome := (Known, True, 0);   --  no groups: no effect
         end if;
      end Membership;

      --  The value of the group or membership dictionary Dict (reached by Item).
      procedure Item_Value (Dict : Objects.Object; Found : out Value) is
      begin
         Found := (Known, True, 0);
         if Objects.Is_Name (Objects.Get (Dict, "Type"), "OCMD") then
            Membership (Dict, Found);
         elsif Objects.Is_Name (Objects.Get (Dict, "Type"), "OCG") then
            Found := Group_Value (Item, Dict);
         else
            Malformed;
         end if;
      end Item_Value;

      Dict   : Objects.Object;
      Number : constant Objects.Object_Number :=
        (if Objects.Kind (Item) = Objects.Reference_Object then Objects.Reference_Value (Item).Number else 0);
      Found  : Value;
   begin
      Outcome := (Shown, 0);
      Walk.Direct (Item, Dict, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Dict) /= Objects.Dictionary_Object then
         Malformed;
         return;
      end if;
      if not Config.Present then
         --  Optional content without /OCProperties has no configuration: shown.
         Walk.Op.Note (Diag.Optional_Content_Unsupported, Diag.Information);
         return;
      end if;
      if Number /= 0 and then Config.Decided.Contains (Number) then
         Outcome := Config.Decided (Number);
         return;
      end if;
      Item_Value (Dict, Found);
      if Result /= Success then
         return;
      end if;
      Outcome := (case Found.Kind is
                     when Absent   => (Shown, 0),
                     when Known    => (if Found.State then (Shown, 0) else (Hidden, 0)),
                     when Variable => (Depends, Found.Node));
      if Number /= 0 then
         Config.Decided.Include (Number, Outcome);
      end if;
   end Decide;

end Pdflib.Internal.Optional_Content;
