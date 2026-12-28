with Pdflib.Internal.Name_Trees;
separate (Pdflib.Page_Copies.Write.Copy_Source)
procedure Read_Navigation (Walk : in out Internal.Resolver.Traversal) is
   package Trees renames Internal.Name_Trees;
   Budget : Trees.Entry_Budget;
   First_Item : constant Natural := Natural (Items.Length) + 1;
   Seen : Position_Sets.Set;

   --  Whether Ref is a page that is copied.
   function Kept_Page (Ref : Objects.Reference) return Boolean is
     (Page_Tree.Find (State.Pages, Ref) > 0 and then Chosen (Source).Contains (Page_Tree.Find (State.Pages, Ref)));

   --  The label of Page from the /PageLabels entries Entries (ISO 32000-2 12.4.2).
   function Label_For (Entries : Trees.Number_Vectors.Vector; Page : Positive) return Label_Info is
      Found_At : Natural := 0;
      Info : Label_Info;
      Dict, Start : Objects.Object;
   begin
      for K in 1 .. Entries.Last_Index loop
         exit when Entries (K).Key > Long_Long_Integer (Page - 1);
         if Entries (K).Key >= 0 then
            Found_At := K;
         end if;
      end loop;
      if Found_At = 0 then
         return Info;
      end if;
      Walk.Direct (Entries (Found_At).Value, Dict, Result);
      if Result /= Success or else Objects.Kind (Dict) /= Objects.Dictionary_Object then
         return Info;
      end if;
      Walk.Direct (Objects.Get (Dict, "S"), Info.Style, Result);
      if Result = Success then
         Walk.Direct (Objects.Get (Dict, "P"), Info.Prefix, Result);
      end if;
      if Result = Success then
         Walk.Direct (Objects.Get (Dict, "St"), Start, Result);
      end if;
      Info.Has := True;
      Info.Number := (if Objects.Kind (Start) = Objects.Integer_Object
                        and then Objects.Integer_Value (Start) in 1 .. 2 ** 31 - 1
                      then Objects.Integer_Value (Start) else 1)
        + Long_Long_Integer (Page - 1) - Entries (Found_At).Key;
      if Objects.Kind (Info.Style) /= Objects.Name_Object then
         Info.Style := Objects.Null_Value;
      end if;
      if Objects.Kind (Info.Prefix) /= Objects.String_Object then
         Info.Prefix := Objects.Null_Value;
      end if;
      return Info;
   end Label_For;

   --  The label of each chosen page of this source.
   procedure Read_Labels is
      Entries : Trees.Number_Vectors.Vector;
   begin
      if not Objects.Has_Key (State.Catalog, "PageLabels") then
         return;
      end if;
      Labelled := True;
      Trees.Read_Numbers (Walk, Objects.Get (State.Catalog, "PageLabels"), Budget, Entries, Result);
      for I in 1 .. Choices.Last_Index loop
         exit when Result /= Success;
         if Choices (I).Source = Source and then not Choices (I).Blank then
            Labels (I) := Label_For (Entries, Choices (I).Page);
         end if;
      end loop;
   end Read_Labels;

   --  The entries from First on and their children, each node once and at most Max_Outline_Items in all.
   procedure Read_Items (First : Objects.Object; Parent : Natural; Depth : Natural) is
      Current : Objects.Object := First;
      Item, Count : Objects.Object;
   begin
      while Result = Success and then Objects.Kind (Current) = Objects.Reference_Object loop
         declare
            Ref : constant Objects.Reference := Objects.Reference_Value (Current);
            Node : Outline_Item;
         begin
            exit when Seen.Contains (Positive (Ref.Number)) or else Natural (Items.Length) >= Max_Outline_Items;
            Seen.Insert (Positive (Ref.Number));
            Walk.Resolve (Ref, Item, Result);
            exit when Result /= Success or else Objects.Kind (Item) /= Objects.Dictionary_Object;
            Node.Source := Source;
            Node.Parent := Parent;
            Walk.Direct (Objects.Get (Item, "Title"), Node.Title, Result);
            if Result = Success then
               Walk.Direct (Objects.Get (Item, "Count"), Count, Result);
            end if;
            exit when Result /= Success;
            Node.Open := Objects.Kind (Count) = Objects.Integer_Object and then Objects.Integer_Value (Count) > 0;
            Node.Dest := Objects.Get (Item, "Dest");
            Node.Action := Objects.Get (Item, "A");
            Node.Colour := Objects.Get (Item, "C");
            Node.Flags := Objects.Get (Item, "F");
            Items.Append (Node);
            if Depth < 64 then
               Read_Items (Objects.Get (Item, "First"), Items.Last_Index, Depth + 1);
            end if;
            Current := Objects.Get (Item, "Next");
         end;
      end loop;
   end Read_Items;

   --  Whether an entry's own destination is a copied page, a named destination or another action.
   function Target_Kept (Node : Outline_Item) return Boolean is
      Target, Action, Kind_Of : Objects.Object := Objects.Null_Value;
   begin
      Walk.Direct (Node.Dest, Target, Result);
      if Result = Success and then Objects.Is_Null (Target) and then not Objects.Is_Null (Node.Action) then
         Walk.Direct (Node.Action, Action, Result);
         if Result = Success and then Objects.Kind (Action) = Objects.Dictionary_Object then
            Walk.Direct (Objects.Get (Action, "S"), Kind_Of, Result);
            if not Objects.Is_Name (Kind_Of, "GoTo") then
               return True;
            end if;
            Walk.Direct (Objects.Get (Action, "D"), Target, Result);
         end if;
      end if;
      if Result /= Success or else Objects.Is_Null (Target) then
         return False;
      elsif Objects.Kind (Target) = Objects.Array_Object and then Objects.Length (Target) > 0
        and then Objects.Kind (Objects.Element (Target, 1)) = Objects.Reference_Object
      then
         return Kept_Page (Objects.Reference_Value (Objects.Element (Target, 1)));
      end if;
      return True;
   end Target_Kept;

   --  This source's outline items.
   procedure Read_Outline is
      Root : Objects.Object;
   begin
      if Objects.Has_Key (State.Catalog, "Outlines") then
         Walk.Direct (Objects.Get (State.Catalog, "Outlines"), Root, Result);
         if Result = Success and then Objects.Kind (Root) = Objects.Dictionary_Object then
            Read_Items (Objects.Get (Root, "First"), 0, 1);
         end if;
      end if;
   end Read_Outline;

   --  Keeps the items whose targets stay and their parents, and follows what the kept ones reach.
   procedure Keep_Items is
   begin
      for I in reverse First_Item .. Items.Last_Index loop
         exit when Result /= Success;
         if not Items (I).Kept then
            Items (I).Kept := Target_Kept (Items (I));
         end if;
         if Items (I).Kept and then Items (I).Parent > 0 then
            Items (Items (I).Parent).Kept := True;
         end if;
      end loop;
      for I in First_Item .. Items.Last_Index loop
         exit when Result /= Success;
         if Items (I).Kept then
            Scan (Walk, Items (I).Dest);
            Scan (Walk, Items (I).Action);
         end if;
      end loop;
   end Keep_Items;

   --  This source's /Names /Dests tree and /Dests dictionary, with what they reach.
   procedure Read_Destinations is
      Names : Objects.Object;
   begin
      Walk.Direct (Objects.Get (State.Catalog, "Names"), Names, Result);
      if Result = Success and then Objects.Kind (Names) = Objects.Dictionary_Object then
         Name_Dests (Source) := Objects.Get (Names, "Dests");
         Scan (Walk, Name_Dests (Source));
      end if;
      if Result = Success then
         Old_Dests (Source) := Objects.Get (State.Catalog, "Dests");
         Scan (Walk, Old_Dests (Source));
      end if;
   end Read_Destinations;
begin
   Read_Labels;
   if Result = Success and then not Replace_Outline then
      Read_Outline;
   end if;
   if Result = Success and then not Replace_Outline then
      Keep_Items;
   end if;
   if Result = Success then
      Read_Destinations;
   end if;
end Read_Navigation;
