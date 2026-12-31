with Ada.Strings.Unbounded;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Ada.Strings.Wide_Wide_Unbounded;
with Pdflib.Metadata;
with Pdflib.Optional_Content;

separate (Pdflib.Internal.Optional_Content)
procedure Load
  (Walk    : in out Resolver.Traversal;
   Catalog : Objects.Object;
   Config  : out Configuration;
   Table   : in out Optional_Content_States.Table;
   Result  : out Status;
   Choices : Pdflib.Optional_Content.Layer_Choices := Pdflib.Optional_Content.No_Layer_Choices)
is
   Properties : Objects.Object;
   Default    : Objects.Object;

   --  Categories already read, by group index.
   package Read_Vectors is new Ada.Containers.Vectors (Positive, States.Category_Set, States."=");
   Read : Read_Vectors.Vector;

   procedure Malformed is
   begin
      Walk.Op.Fail (Diag.Optional_Content_Unsupported, Invalid_Document, Result);
   end Malformed;

   --  The UTF-8 form of a text string.
   function Text_Of (Item : Objects.Object) return String is
     (Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode
        (Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String (Metadata.Decode_Text (Objects.Bytes (Item)).Text)));

   --  Adds the referenced groups of array Key of Dict to Set.
   procedure Read_Set (Dict : Objects.Object; Key : String; Set : in out Number_Sets.Set) is
      List : Objects.Object;
   begin
      Walk.Direct (Objects.Get (Dict, Key), List, Result);
      if Result /= Success or else Objects.Is_Null (List) then
         return;
      end if;
      if Objects.Kind (List) /= Objects.Array_Object then
         Malformed;
         return;
      end if;
      for K in 1 .. Objects.Length (List) loop
         Walk.Op.Charge (1, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Objects.Element (List, K)) = Objects.Reference_Object then
            Set.Include (Objects.Reference_Value (Objects.Element (List, K)).Number);
         elsif not Objects.Is_Null (Objects.Element (List, K)) then
            Malformed;
            return;
         end if;
      end loop;
   end Read_Set;

   --  /Intent of the configuration: a name or an array of names.
   procedure Read_Intent is
      Value : Objects.Object;

      procedure Add (Name : Objects.Object) is
      begin
         if Objects.Is_Name (Name, "All") then
            Config.All_Intents := True;
         elsif Objects.Is_Name (Name, "Design") then
            Config.Design_Intent := True;
         elsif Objects.Is_Name (Name, "View") then
            Config.View_Intent := True;
         elsif Objects.Kind (Name) /= Objects.Name_Object then
            Malformed;
         end if;
      end Add;
   begin
      Walk.Direct (Objects.Get (Default, "Intent"), Value, Result);
      if Result /= Success or else Objects.Is_Null (Value) then
         return;
      end if;
      Config.View_Intent := False;
      if Objects.Kind (Value) = Objects.Array_Object then
         for K in 1 .. Objects.Length (Value) loop
            Add (Objects.Element (Value, K));
            exit when Result /= Success;
         end loop;
      else
         Add (Value);
      end if;
   end Read_Intent;

   --  The state name Key of the usage entry Entry_Value (ViewState, PrintState, ExportState).
   procedure Read_State (Entry_Value : Objects.Object; Key : String; State : out States.Recommendation) is
      Name : Objects.Object;
   begin
      State := States.None;
      Walk.Direct (Objects.Get (Entry_Value, Key), Name, Result);
      if Result = Success and then Objects.Is_Name (Name, "ON") then
         State := States.On;
      elsif Result = Success and then Objects.Is_Name (Name, "OFF") then
         State := States.Off;
      end if;
   end Read_State;

   --  The number Key of Dict; Present is False (and Value 0) when it is absent or not a number.
   procedure Read_Number (Dict : Objects.Object; Key : String; Value : out Long_Float; Present : out Boolean) is
      Item : Objects.Object;
   begin
      Value := 0.0;
      Walk.Direct (Objects.Get (Dict, Key), Item, Result);
      Present := Result = Success and then Objects.Is_Number (Item);
      if Present then
         Value := Objects.Number_Value (Item);
      end if;
   end Read_Number;

   --  The Zoom entry: min (default 0), max (default infinity).
   procedure Read_Zoom (Entry_Value : Objects.Object; Group : in out States.Group_Usage) is
      Has_Min : Boolean;
   begin
      Read_Number (Entry_Value, "min", Group.Zoom_Min, Has_Min);
      Group.Zoom_Min := (if Has_Min then Group.Zoom_Min else 0.0);
      if Result = Success then
         Read_Number (Entry_Value, "max", Group.Zoom_Max, Group.Bounded_Max);
      end if;
      Group.Has_Zoom := Result = Success;
   end Read_Zoom;

   --  Adds the names of the User entry's Name (a text string or an array of them).
   procedure Read_Names (Name : Objects.Object; Valid : out Boolean) is
      Item : Objects.Object;
   begin
      Valid := True;
      if Objects.Kind (Name) = Objects.String_Object then
         Table.Names.Append (Ada.Strings.Unbounded.To_Unbounded_String (Text_Of (Name)));
         return;
      end if;
      Valid := Objects.Kind (Name) = Objects.Array_Object;
      for K in 1 .. (if Valid then Objects.Length (Name) else 0) loop
         Walk.Op.Charge (1, Result);
         if Result = Success then
            Walk.Direct (Objects.Element (Name, K), Item, Result);
         end if;
         exit when Result /= Success;
         if Objects.Kind (Item) = Objects.String_Object then
            Table.Names.Append (Ada.Strings.Unbounded.To_Unbounded_String (Text_Of (Item)));
         else
            Valid := False;
         end if;
      end loop;
   end Read_Names;

   --  The User entry: Type /Ind, /Ttl or /Org and Name. A malformed entry is
   --  a warning and recommends nothing.
   procedure Read_User (Entry_Value : Objects.Object; Group : in out States.Group_Usage) is
      Kind  : Objects.Object;
      Name  : Objects.Object;
      Valid : Boolean;
   begin
      Walk.Direct (Objects.Get (Entry_Value, "Type"), Kind, Result);
      if Result = Success then
         Walk.Direct (Objects.Get (Entry_Value, "Name"), Name, Result);
      end if;
      if Result /= Success then
         return;
      end if;
      Group.Names_First := Natural (Table.Names.Length) + 1;
      Read_Names (Name, Valid);
      Group.Names_Count := Natural (Table.Names.Length) + 1 - Group.Names_First;
      if Result /= Success then
         return;
      end if;
      if Objects.Is_Name (Kind, "Ind") then
         Group.User_Type := Pdflib.Optional_Content.Individual;
      elsif Objects.Is_Name (Kind, "Ttl") then
         Group.User_Type := Pdflib.Optional_Content.Title;
      elsif Objects.Is_Name (Kind, "Org") then
         Group.User_Type := Pdflib.Optional_Content.Organisation;
      else
         Valid := False;
      end if;
      Group.Has_User := Valid;
      if not Valid then
         Walk.Op.Note (Diag.Object_Malformed, Diag.Warning);
      end if;
   end Read_User;

   --  The Language entry: Lang (required) and Preferred (default OFF). A
   --  malformed entry is a warning and recommends nothing.
   procedure Read_Language (Entry_Value : Objects.Object; Group : in out States.Group_Usage) is
      Lang      : Objects.Object;
      Preferred : Objects.Object;
   begin
      Walk.Direct (Objects.Get (Entry_Value, "Lang"), Lang, Result);
      if Result = Success then
         Walk.Direct (Objects.Get (Entry_Value, "Preferred"), Preferred, Result);
      end if;
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Lang) = Objects.String_Object then
         Group.Has_Language := True;
         Group.Language := Ada.Strings.Unbounded.To_Unbounded_String (Text_Of (Lang));
         Group.Preferred := Objects.Is_Name (Preferred, "ON");
      else
         Walk.Op.Note (Diag.Object_Malformed, Diag.Warning);
      end if;
   end Read_Language;

   --  The usage dictionary key of a category.
   function Key_Of (Kind : States.Category) return String is
     (case Kind is
        when States.View_Usage     => "View",
        when States.Print_Usage    => "Print",
        when States.Export_Usage   => "Export",
        when States.Zoom_Usage     => "Zoom",
        when States.User_Usage     => "User",
        when States.Language_Usage => "Language");

   --  Category Kind of the group Index, from its /Usage dictionary.
   procedure Usage_Category (Kind : States.Category; Index : Positive; Usage : Objects.Object) is
      Entry_Value : Objects.Object;
      Group       : States.Group_Usage := Table.Groups (Index);
   begin
      Walk.Direct (Objects.Get (Usage, Key_Of (Kind)), Entry_Value, Result);
      if Result /= Success or else Objects.Kind (Entry_Value) /= Objects.Dictionary_Object then
         return;   --  absent or not a dictionary: no recommendation
      end if;
      case Kind is
         when States.View_Usage =>
            Read_State (Entry_Value, "ViewState", Group.View_State);
         when States.Print_Usage =>
            Read_State (Entry_Value, "PrintState", Group.Print_State);
         when States.Export_Usage =>
            Read_State (Entry_Value, "ExportState", Group.Export_State);
         when States.Zoom_Usage =>
            Read_Zoom (Entry_Value, Group);
         when States.User_Usage =>
            Read_User (Entry_Value, Group);
         when States.Language_Usage =>
            Read_Language (Entry_Value, Group);
      end case;
      Table.Groups.Replace_Element (Index, Group);
   end Usage_Category;

   --  The initial state of the group Number in the default configuration.
   function Initial (Number : Objects.Object_Number) return Boolean is
     (not Config.Off.Contains (Number) and then (Config.Base_On or else Config.On.Contains (Number)));

   --  The table index of the group Number, added when new.
   function Group_Index (Number : Objects.Object_Number) return Positive is
   begin
      if not Config.Managed.Contains (Number) then
         Table.Groups.Append (States.Group_Usage'(Initial => Initial (Number), others => <>));
         Read.Append (States.Category_Set'[others => False]);
         Config.Managed.Insert (Number, Natural (Table.Groups.Length));
      end if;
      return Config.Managed (Number);
   end Group_Index;

   --  The usage of the group Ref for the categories Categories.
   procedure Usage_Group (Ref : Objects.Object; Categories : States.Category_Set) is
      Group : Objects.Object;
      Usage : Objects.Object;
      Index : Positive;
   begin
      Walk.Op.Charge (1, Result);
      if Result = Success then
         Walk.Direct (Ref, Group, Result);
      end if;
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Ref) /= Objects.Reference_Object
        or else Objects.Kind (Group) /= Objects.Dictionary_Object
      then
         Malformed;
         return;
      end if;
      if not Config.Groups.Contains (Objects.Reference_Value (Ref).Number)
        or else Config.Chosen.Contains (Objects.Reference_Value (Ref).Number)
      then
         return;   --  not a group of the document (no effect), or one the user chose a state for
      end if;
      Walk.Direct (Objects.Get (Group, "Usage"), Usage, Result);
      if Result /= Success then
         return;
      end if;
      Index := Group_Index (Objects.Reference_Value (Ref).Number);
      for Kind in States.Category loop
         if Categories (Kind) and then not Read (Index) (Kind) and then Result = Success then
            if Objects.Kind (Usage) = Objects.Dictionary_Object then
               Usage_Category (Kind, Index, Usage);
            end if;
            Read.Reference (Index) (Kind) := True;
         end if;
      end loop;
      Table.Members.Append (Index);
   end Usage_Group;

   --  The categories named by Names (other names are ignored).
   procedure Read_Categories (Names : Objects.Object; Set : out States.Category_Set) is
   begin
      Set := [others => False];
      for C in 1 .. Objects.Length (Names) loop
         if Objects.Kind (Objects.Element (Names, C)) /= Objects.Name_Object then
            Malformed;
            return;
         end if;
         for Kind in States.Category loop
            if Objects.Is_Name (Objects.Element (Names, C), Key_Of (Kind)) then
               Set (Kind) := True;
            end if;
         end loop;
      end loop;
   end Read_Categories;

   --  One usage application dictionary Item for Event.
   procedure Usage_Application (Item : Objects.Object; Event : States.Event_Kind) is
      Names  : Objects.Object;
      Groups : Objects.Object;
      App    : States.Application := (Event => Event, Members_First => Natural (Table.Members.Length) + 1,
                                      others => <>);
   begin
      Walk.Direct (Objects.Get (Item, "Category"), Names, Result);
      if Result = Success then
         Walk.Direct (Objects.Get (Item, "OCGs"), Groups, Result);
      end if;
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Names) /= Objects.Array_Object
        or else Objects.Kind (Groups) not in Objects.Array_Object | Objects.Null_Object
      then
         Malformed;
         return;
      end if;
      Read_Categories (Names, App.Categories);
      for G in 1 .. (if Objects.Is_Null (Groups) or else Result /= Success then 0 else Objects.Length (Groups)) loop
         Usage_Group (Objects.Element (Groups, G), App.Categories);
         if Result /= Success then
            return;
         end if;
      end loop;
      App.Members_Count := Natural (Table.Members.Length) + 1 - App.Members_First;
      if Result = Success then
         Table.Applications.Append (App);
      end if;
   end Usage_Application;

   --  The /AS entries of the default configuration, for every event.
   procedure Read_Usage is
      List : Objects.Object;
      Item : Objects.Object;
   begin
      Walk.Direct (Objects.Get (Default, "AS"), List, Result);
      if Result /= Success or else Objects.Is_Null (List) then
         return;
      end if;
      if Objects.Kind (List) /= Objects.Array_Object then
         Malformed;
         return;
      end if;
      for K in 1 .. Objects.Length (List) loop
         Walk.Direct (Objects.Element (List, K), Item, Result);
         exit when Result /= Success;
         if Objects.Kind (Item) /= Objects.Dictionary_Object then
            Malformed;
            return;
         end if;
         if Objects.Is_Name (Objects.Get (Item, "Event"), "View") then
            Usage_Application (Item, States.View);
         elsif Objects.Is_Name (Objects.Get (Item, "Event"), "Print") then
            Usage_Application (Item, States.Print);
         elsif Objects.Is_Name (Objects.Get (Item, "Event"), "Export") then
            Usage_Application (Item, States.Export);
         end if;
         exit when Result /= Success;
      end loop;
   end Read_Usage;

   --  /OCProperties and its /D, as dictionaries.
   procedure Read_Properties is
   begin
      Walk.Direct (Objects.Get (Catalog, "OCProperties"), Properties, Result);
      if Result /= Success or else Objects.Is_Null (Properties) then
         return;
      end if;
      if Objects.Kind (Properties) /= Objects.Dictionary_Object then
         Malformed;
         return;
      end if;
      Config.Present := True;
      Read_Set (Properties, "OCGs", Config.Groups);
      if Result = Success then
         Walk.Direct (Objects.Get (Properties, "D"), Default, Result);
      end if;
      if Result = Success and then Objects.Kind (Default) /= Objects.Dictionary_Object then
         Malformed;
      end if;
   end Read_Properties;

   Base : Objects.Object;
begin
   Config := (others => <>);
   Read_Properties;
   if Result /= Success or else not Config.Present then
      return;
   end if;
   Walk.Direct (Objects.Get (Default, "BaseState"), Base, Result);
   if Result /= Success then
      return;
   end if;
   if Objects.Is_Name (Base, "OFF") then
      Config.Base_On := False;
   elsif not (Objects.Is_Null (Base) or else Objects.Is_Name (Base, "ON")
              or else Objects.Is_Name (Base, "Unchanged"))
   then
      Malformed;
      return;
   end if;
   Read_Set (Default, "ON", Config.On);
   if Result = Success then
      Read_Set (Default, "OFF", Config.Off);
   end if;
   if Result = Success then
      Read_Intent;
   end if;
   for Choice of Choices loop
      if Natural (Choice.Layer) in 1 .. Natural (Objects.Max_Object_Number)
        and then Config.Groups.Contains (Objects.Object_Number (Choice.Layer))
      then
         declare
            Number : constant Objects.Object_Number := Objects.Object_Number (Choice.Layer);
         begin
            Config.Chosen.Include (Number);
            if Choice.On then
               Config.Off.Exclude (Number);
               Config.On.Include (Number);
            else
               Config.Off.Include (Number);
            end if;
         end;
      end if;
   end loop;
   if Result = Success then
      Read_Usage;
   end if;
end Load;
