with Ada.Containers.Ordered_Sets;
with Pdflib.Diagnostics;
with Pdflib.Internal.Budgets;
with Pdflib.Limits;

package body Pdflib.Internal.Page_Tree is

   use type Objects.Object_Kind;
   use type Objects.Reference;

   package Diag renames Pdflib.Diagnostics;

   package Number_Sets is new Ada.Containers.Ordered_Sets (Objects.Object_Number, Objects."<", Objects."=");

   --  Accounted bytes per recorded page, besides its dictionary's footprint.
   Entry_Bytes : constant := 224;   --  entry plus its position-map node

   type Frame is record
      Ref        : Objects.Reference;
      Kids       : Objects.Object;
      Next       : Positive := 1;
      First_Page : Positive := 1;      --  index of the first page recorded under this node
      Declared   : Objects.Object;      --  its /Count
      Resources  : Objects.Object;
      Media_Box  : Objects.Object;
      Crop_Box   : Objects.Object;
      Rotate     : Objects.Object;
   end record;

   package Frame_Vectors is new Ada.Containers.Vectors (Positive, Frame);

   function Count (Index : Page_Index) return Natural is (Natural (Index.Pages.Length));

   function Element (Index : Page_Index; Position : Positive) return Page_Entry is (Index.Pages (Position));

   function Find (Index : Page_Index; Ref : Objects.Reference) return Natural is
      Cursor : constant Position_Maps.Cursor := Index.Positions.Find (Ref.Number);
   begin
      if not Position_Maps.Has_Element (Cursor) or else Index.Pages (Position_Maps.Element (Cursor)).Ref /= Ref then
         return 0;   --  absent, or the same number with another generation
      end if;
      return Position_Maps.Element (Cursor);
   end Find;

   --  The node's own value for Key when present, else the inherited one.
   function Inherit (Node : Objects.Object; Key : String; Inherited : Objects.Object) return Objects.Object is
     (if Objects.Has_Key (Node, Key) then Objects.Get (Node, Key) else Inherited);

   procedure Build
     (Walk    : in out Resolver.Traversal;
      Catalog : Objects.Object;
      Index   : in out Page_Index;
      Bytes   : out Byte_Count;
      Result  : out Status)
   is
      Op      : constant not null access Budgets.Operation := Walk.Op;
      Limits_Of : constant Pdflib.Limits.Limit_Profile := Op.Profile;
      Stack   : Frame_Vectors.Vector;
      Visited : Number_Sets.Set;
      Root    : constant Objects.Object := Objects.Get (Catalog, "Pages");

      procedure Bad (Id : Diag.Code; Ref : Objects.Reference) is
      begin
         Op.Fail (Id, Invalid_Document, Result, Object => Long_Long_Integer (Ref.Number),
                  Generation => Long_Long_Integer (Ref.Generation));
      end Bad;

      --  Resolves a kid reference to its dictionary and checks the type,
      --  uniqueness and /Parent link. Is_Tree is True for /Pages.
      procedure Visit
        (Ref : Objects.Reference; Parent : Objects.Reference; Has_Parent : Boolean; Node : out Objects.Object;
         Is_Tree : out Boolean)
      is
      begin
         Is_Tree := False;
         Node := Objects.Null_Value;
         Op.Charge (1, Result);
         if Result /= Success then
            return;
         end if;
         if Visited.Contains (Ref.Number) then
            Bad (Diag.Page_Tree_Invalid, Ref);   --  cycle or node shared by two parents
            return;
         end if;
         Visited.Insert (Ref.Number);
         Walk.Resolve (Ref, Node, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Node) /= Objects.Dictionary_Object then
            Bad (Diag.Page_Tree_Invalid, Ref);
            return;
         end if;
         if Objects.Is_Name (Objects.Get (Node, "Type"), "Pages") then
            Is_Tree := True;
         elsif not Objects.Is_Name (Objects.Get (Node, "Type"), "Page") then
            Bad (Diag.Page_Tree_Invalid, Ref);
            return;
         end if;
         if Has_Parent then
            declare
               Link : constant Objects.Object := Objects.Get (Node, "Parent");
            begin
               if Objects.Is_Null (Link) then
                  Op.Note (Diag.Page_Tree_Invalid, Diag.Warning, Object => Long_Long_Integer (Ref.Number),
                           Generation => Long_Long_Integer (Ref.Generation));
               elsif Objects.Kind (Link) /= Objects.Reference_Object or else Objects.Reference_Value (Link) /= Parent
               then
                  Bad (Diag.Page_Tree_Invalid, Ref);
                  return;
               end if;
            end;
         end if;
         if Is_Tree and then Objects.Kind (Objects.Get (Node, "Kids")) /= Objects.Array_Object then
            Bad (Diag.Page_Tree_Invalid, Ref);
            return;
         end if;
         Result := Success;
      end Visit;

      procedure Push (Ref : Objects.Reference; Node : Objects.Object; Above : Frame) is
      begin
         if Natural (Stack.Length) >= Natural (Limits_Of.Page_Tree_Depth) then
            Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result, Object => Long_Long_Integer (Ref.Number),
                     Generation => Long_Long_Integer (Ref.Generation));
            return;
         end if;
         Stack.Append (Frame'
           (Ref        => Ref,
             Kids       => Objects.Get (Node, "Kids"),
             Next       => 1,
             First_Page => Natural (Index.Pages.Length) + 1,
             Declared   => Objects.Get (Node, "Count"),
             Resources  => Inherit (Node, "Resources", Above.Resources),
             Media_Box  => Inherit (Node, "MediaBox", Above.Media_Box),
             Crop_Box   => Inherit (Node, "CropBox", Above.Crop_Box),
             Rotate     => Inherit (Node, "Rotate", Above.Rotate)));
         Result := Success;
      end Push;

      --  Compares a finished node's /Count with the pages found under it.
      procedure Check_Count (Done : Frame) is
         Found : constant Long_Long_Integer :=
           Long_Long_Integer (Index.Pages.Length) - Long_Long_Integer (Done.First_Page) + 1;
      begin
         if Objects.Kind (Done.Declared) /= Objects.Integer_Object
           or else Objects.Integer_Value (Done.Declared) /= Found
         then
            --  Arguments: the pages found under the node, then its /Count when that is an integer.
            if Objects.Kind (Done.Declared) = Objects.Integer_Object then
               Op.Note (Diag.Page_Count_Mismatch, Diag.Warning,
                        Arguments => [Found, Objects.Integer_Value (Done.Declared)],
                        Object => Long_Long_Integer (Done.Ref.Number),
                        Generation => Long_Long_Integer (Done.Ref.Generation));
            else
               Op.Note (Diag.Page_Count_Mismatch, Diag.Warning, Arguments => [1 => Found],
                        Object => Long_Long_Integer (Done.Ref.Number),
                        Generation => Long_Long_Integer (Done.Ref.Generation));
            end if;
         end if;
      end Check_Count;

      Node    : Objects.Object;
      Is_Tree : Boolean;
      Total   : Byte_Count := 0;
   begin
      Bytes := 0;
      if Objects.Kind (Root) /= Objects.Reference_Object then
         Op.Fail (Diag.Catalog_Invalid, Invalid_Document, Result);
         return;
      end if;
      Visit (Objects.Reference_Value (Root), (0, 0), False, Node, Is_Tree);
      if Result /= Success then
         return;
      end if;
      if not Is_Tree then
         Op.Fail (Diag.Catalog_Invalid, Invalid_Document, Result);
         return;
      end if;
      Push (Objects.Reference_Value (Root), Node, (others => <>));
      if Result /= Success then
         return;
      end if;
      while not Stack.Is_Empty loop
         declare
            Top : constant Frame := Stack.Last_Element;
         begin
            if Top.Next > Objects.Length (Top.Kids) then
               Check_Count (Top);
               Stack.Delete_Last;
            else
               Stack.Reference (Stack.Last_Index).Next := Top.Next + 1;
               declare
                  Kid : constant Objects.Object := Objects.Element (Top.Kids, Top.Next);
               begin
                  --  Kids are indirect references (ISO 32000-1 Table 29).
                  if Objects.Kind (Kid) /= Objects.Reference_Object then
                     Bad (Diag.Page_Tree_Invalid, Top.Ref);
                     return;
                  end if;
                  Visit (Objects.Reference_Value (Kid), Top.Ref, True, Node, Is_Tree);
                  if Result /= Success then
                     return;
                  end if;
                  if Is_Tree then
                     Push (Objects.Reference_Value (Kid), Node, Top);
                     if Result /= Success then
                        return;
                     end if;
                  else
                     if Natural (Index.Pages.Length) >= Natural (Limits_Of.Page_Count) then
                        Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result,
                                 Long_Long_Integer (Objects.Reference_Value (Kid).Number));
                        return;
                     end if;
                     Index.Pages.Append (Page_Entry'
                       (Ref        => Objects.Reference_Value (Kid),
                         Dictionary => Node,
                         Resources  => Inherit (Node, "Resources", Top.Resources),
                         Media_Box  => Inherit (Node, "MediaBox", Top.Media_Box),
                         Crop_Box   => Inherit (Node, "CropBox", Top.Crop_Box),
                         Rotate     => Inherit (Node, "Rotate", Top.Rotate)));
                     Index.Positions.Insert (Objects.Reference_Value (Kid).Number, Natural (Index.Pages.Length));
                     Total := Total + Entry_Bytes + Objects.Footprint (Node);
                  end if;
               end;
            end if;
         end;
      end loop;
      Bytes := Total;
      Result := Success;
   end Build;


   procedure Rebuild
     (Walk       : in out Resolver.Traversal;
      Candidates : Cross_References.Reference_Vectors.Vector;
      Index      : in out Page_Index;
      Bytes      : out Byte_Count;
      Result     : out Status)
   is
      Op        : constant not null access Budgets.Operation := Walk.Op;
      Limits_Of : constant Pdflib.Limits.Limit_Profile := Op.Profile;
      Was_Quiet : constant Boolean := Op.Is_Quiet;
      Total     : Byte_Count := 0;
      Lettered  : Long_Long_Integer := 0;

      function Fatal (Value : Status) return Boolean is
        (Value in Resource_Limit_Exceeded | Cancelled | IO_Error | Internal_Error);

      --  Resolves Ref quietly; Node is Null_Value when it does not resolve.
      procedure Quiet_Resolve (Ref : Objects.Reference; Node : out Objects.Object) is
         Probe : Status;
      begin
         Op.Set_Quiet (True);
         Walk.Resolve (Ref, Node, Probe);
         Op.Set_Quiet (Was_Quiet);
         if Probe /= Success then
            Node := Objects.Null_Value;
            if Fatal (Probe) then
               Result := Probe;
            end if;
         end if;
      end Quiet_Resolve;

      Letter : Objects.Object;
   begin
      Bytes := 0;
      Index.Pages.Clear;
      Index.Positions.Clear;
      Result := Success;
      declare
         B : Objects.Array_Builder;
      begin
         B.Append (Objects.Make_Integer (0));
         B.Append (Objects.Make_Integer (0));
         B.Append (Objects.Make_Integer (612));
         B.Append (Objects.Make_Integer (792));
         B.Finish (Letter);
      end;
      for Ref of Candidates loop
         declare
            Node : Objects.Object;
         begin
            Op.Charge (1, Result);
            if Result /= Success then
               return;
            end if;
            Quiet_Resolve (Ref, Node);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Node) = Objects.Dictionary_Object
              and then Objects.Is_Name (Objects.Get (Node, "Type"), "Page")
              and then not Index.Positions.Contains (Ref.Number)
            then
               declare
                  Visited   : Number_Sets.Set;
                  Current   : Objects.Object := Node;
                  Depth     : Natural := 0;
                  Resources : Objects.Object := Objects.Get (Node, "Resources");
                  Media_Box : Objects.Object := Objects.Get (Node, "MediaBox");
                  Crop_Box  : Objects.Object := Objects.Get (Node, "CropBox");
                  Rotate    : Objects.Object := Objects.Get (Node, "Rotate");
                  Has_Res   : Boolean := Objects.Has_Key (Node, "Resources");
                  Has_Media : Boolean := Objects.Has_Key (Node, "MediaBox");
                  Has_Crop  : Boolean := Objects.Has_Key (Node, "CropBox");
                  Has_Rot   : Boolean := Objects.Has_Key (Node, "Rotate");
               begin
                  Visited.Insert (Ref.Number);
                  loop
                     declare
                        Link   : constant Objects.Object := Objects.Get (Current, "Parent");
                        Parent : Objects.Object;
                     begin
                        exit when Objects.Kind (Link) /= Objects.Reference_Object;
                        if Visited.Contains (Objects.Reference_Value (Link).Number) then
                           Op.Fail (Diag.Page_Tree_Invalid, Invalid_Document, Result,
                                    Object => Long_Long_Integer (Objects.Reference_Value (Link).Number),
                                    Generation => Long_Long_Integer (Objects.Reference_Value (Link).Generation));
                           return;
                        end if;
                        Depth := Depth + 1;
                        if Depth > Natural (Limits_Of.Page_Tree_Depth) then
                           Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result,
                                    Object => Long_Long_Integer (Ref.Number),
                                    Generation => Long_Long_Integer (Ref.Generation));
                           return;
                        end if;
                        Visited.Insert (Objects.Reference_Value (Link).Number);
                        Op.Charge (1, Result);
                        if Result /= Success then
                           return;
                        end if;
                        Quiet_Resolve (Objects.Reference_Value (Link), Parent);
                        if Result /= Success then
                           return;
                        end if;
                        exit when Objects.Kind (Parent) /= Objects.Dictionary_Object;
                        if not Has_Res and then Objects.Has_Key (Parent, "Resources") then
                           Resources := Objects.Get (Parent, "Resources");
                           Has_Res := True;
                        end if;
                        if not Has_Media and then Objects.Has_Key (Parent, "MediaBox") then
                           Media_Box := Objects.Get (Parent, "MediaBox");
                           Has_Media := True;
                        end if;
                        if not Has_Crop and then Objects.Has_Key (Parent, "CropBox") then
                           Crop_Box := Objects.Get (Parent, "CropBox");
                           Has_Crop := True;
                        end if;
                        if not Has_Rot and then Objects.Has_Key (Parent, "Rotate") then
                           Rotate := Objects.Get (Parent, "Rotate");
                           Has_Rot := True;
                        end if;
                        Current := Parent;
                     end;
                  end loop;
                  if not Has_Media then
                     Media_Box := Letter;
                     Lettered := Lettered + 1;
                  end if;
                  if Natural (Index.Pages.Length) >= Natural (Limits_Of.Page_Count) then
                     Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result, Long_Long_Integer (Ref.Number));
                     return;
                  end if;
                  Index.Pages.Append (Page_Entry'
                    (Ref        => Ref,
                     Dictionary => Node,
                     Resources  => Resources,
                     Media_Box  => Media_Box,
                     Crop_Box   => Crop_Box,
                     Rotate     => Rotate));
                  Index.Positions.Insert (Ref.Number, Natural (Index.Pages.Length));
                  Total := Total + Entry_Bytes + Objects.Footprint (Node);
               end;
            end if;
         end;
      end loop;
      Op.Note (Diag.Page_Tree_Rebuilt, Diag.Warning,
               Arguments => [Long_Long_Integer (Index.Pages.Length), Lettered]);
      Bytes := Total;
      Result := Success;
   end Rebuild;

end Pdflib.Internal.Page_Tree;
