with Pdflib.Internal.Page_Geometry;
with Pdflib.Internal.Page_Tree;
with Pdflib.Pages;

separate (Pdflib.Forms)
procedure Get_Widgets
  (Doc      : Documents.Document;
   Page     : Positive;
   Widgets  : out Widget_List;
   Messages : out Diagnostics.Diagnostic_List;
   Result   : out Status;
   Cancel   : Cancellation.Token_Access := null)
is
   State  : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
   Op     : aliased Internal.Budgets.Operation;
   Budget : Internal.Name_Trees.Entry_Budget;
   --  Annotation flags that keep a widget from being shown.
   Hidden_Flag : constant := 2;
   No_View_Flag : constant := 32;
begin
   Widgets := (others => <>);
   Messages.Clear;
   if Page > Pages.Count (Doc) then
      Result := Invalid_Argument;
      return;
   end if;
   Internal.Document_State.Begin_Query (State, Op, Cancel, Result, Page => Page);
   if Result /= Success then
      Messages := Op.Messages.all;
      return;
   end if;
   declare
      Walk       : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
      Data       : constant Internal.Page_Tree.Page_Entry := Internal.Page_Tree.Element (State.Pages, Page);
      Descriptor : Pages.Page_Descriptor;
      Annots     : Objects.Object;

      --  The integer entry Key of Dict, or Default.
      function Integer_Of (Dict : Objects.Object; Key : String; Default : Long_Long_Integer) return Long_Long_Integer
      is
         Item : Objects.Object;
      begin
         Walk.Direct (Objects.Get (Dict, Key), Item, Result);
         return (if Result = Success and then Objects.Kind (Item) = Objects.Integer_Object
                 then Objects.Integer_Value (Item) else Default);
      end Integer_Of;

      --  Text of a string or name entry.
      function Text_Of (Item : Objects.Object) return Unbounded_Wide_Wide_String is
        (if Objects.Kind (Item) = Objects.String_Object then Metadata.Decode_Text (Objects.Bytes (Item)).Text
         elsif Objects.Kind (Item) = Objects.Name_Object then Latin_1 (Objects.Name_Text (Item))
         else Null_Unbounded_Wide_Wide_String);

      --  The /Rect of Dict in canonical space; False when it is not four bounded numbers.
      function Read_Rect (Dict : Objects.Object; Rect : out Geometry.Rectangle) return Boolean is
         Raw : Objects.Object;
         N : array (1 .. 4) of Long_Float := [others => 0.0];
      begin
         Rect := ((0.0, 0.0), (0.0, 0.0));
         Walk.Direct (Objects.Get (Dict, "Rect"), Raw, Result);
         if Result /= Success or else Objects.Kind (Raw) /= Objects.Array_Object or else Objects.Length (Raw) /= 4 then
            return False;
         end if;
         for K in 1 .. 4 loop
            declare
               E : constant Objects.Object := Objects.Element (Raw, K);
            begin
               if not Objects.Is_Number (E) or else not Geometry.Is_Finite (Objects.Number_Value (E))
                 or else abs Objects.Number_Value (E) > Long_Float (Op.Profile.Page_Coordinate_Magnitude)
               then
                  return False;
               end if;
               N (K) := Objects.Number_Value (E);
            end;
         end loop;
         declare
            P : constant Geometry.Point := Geometry.Apply (Descriptor.To_Canonical, (N (1), N (2)));
            Q : constant Geometry.Point := Geometry.Apply (Descriptor.To_Canonical, (N (3), N (4)));
         begin
            Rect := Geometry.Normalize (P.X, P.Y, Q.X, Q.Y);
         end;
         return True;
      end Read_Rect;

      --  The first appearance state of the widget's normal appearances other than Off.
      function On_State_Of (Dict : Objects.Object) return Unbounded_Wide_Wide_String is
         AP, Normal : Objects.Object;
      begin
         Walk.Direct (Objects.Get (Dict, "AP"), AP, Result);
         if Result = Success and then Objects.Kind (AP) = Objects.Dictionary_Object then
            Walk.Direct (Objects.Get (AP, "N"), Normal, Result);
            if Result = Success and then Objects.Kind (Normal) = Objects.Dictionary_Object then
               for I in 1 .. Objects.Length (Normal) loop
                  if Objects.Key_At (Normal, I) /= "Off" then
                     return Latin_1 (Objects.Key_At (Normal, I));
                  end if;
               end loop;
            end if;
         end if;
         return Null_Unbounded_Wide_Wide_String;
      end On_State_Of;

      --  The /Opt entries of the field, appended to Widgets.Options.
      procedure Read_Options (Opt : Objects.Object; Info : in out Widget_Info) is
         List : Objects.Object;
      begin
         Walk.Direct (Opt, List, Result);
         if Result /= Success or else Objects.Kind (List) /= Objects.Array_Object then
            return;
         end if;
         for K in 1 .. Objects.Length (List) loop
            declare
               Item, Export, Display : Objects.Object;
               Choice : Choice_Option;
            begin
               Internal.Name_Trees.Count_Entry (Walk, Budget, Result);
               if Result = Success then
                  Walk.Direct (Objects.Element (List, K), Item, Result);
               end if;
               exit when Result /= Success;
               if Objects.Kind (Item) = Objects.Array_Object and then Objects.Length (Item) = 2 then
                  Walk.Direct (Objects.Element (Item, 1), Export, Result);
                  if Result = Success then
                     Walk.Direct (Objects.Element (Item, 2), Display, Result);
                  end if;
                  exit when Result /= Success;
                  Choice := (Text_Of (Export), Text_Of (Display));
               else
                  Choice := (Text_Of (Item), Text_Of (Item));
               end if;
               Widgets.Options.Append (Choice);
               Info.Options := Info.Options + 1;
            end;
         end loop;
      end Read_Options;

      --  The inheritable entries of the terminal field, read walking up from the widget.
      type Inherited is record
         Kind, Flags, Value, Opt, Max, Q : Objects.Object;
         Named : Boolean := False;
      end record;

      --  Walks from the widget through /Parent: Info gets the name, and Here the nearest inheritable entries.
      procedure Climb (Widget : Objects.Object; Info : in out Widget_Info; Here : out Inherited) is
         Node : Objects.Object := Widget;
         Depth : Natural := 0;
         procedure Take (Key : String; Slot : in out Objects.Object) is
         begin
            if Objects.Is_Null (Slot) and then Objects.Has_Key (Node, Key) then
               Slot := Objects.Get (Node, Key);
            end if;
         end Take;
      begin
         Here := (Named => False, others => Objects.Null_Value);
         loop
            Take ("FT", Here.Kind);
            Take ("Ff", Here.Flags);
            Take ("V", Here.Value);
            Take ("Opt", Here.Opt);
            Take ("MaxLen", Here.Max);
            Take ("Q", Here.Q);
            if Objects.Has_Key (Node, "T") then
               declare
                  Name : Objects.Object;
               begin
                  Walk.Direct (Objects.Get (Node, "T"), Name, Result);
                  exit when Result /= Success;
                  if Objects.Kind (Name) = Objects.String_Object then
                     if Here.Named then
                        Info.Field_Name := Metadata.Decode_Text (Objects.Bytes (Name)).Text & "." & Info.Field_Name;
                     else
                        Info.Field_Name := Metadata.Decode_Text (Objects.Bytes (Name)).Text;
                     end if;
                     Here.Named := True;
                  end if;
               end;
            end if;
            exit when not Objects.Has_Key (Node, "Parent");
            Depth := Depth + 1;
            if Depth > Natural (Op.Profile.Outline_Depth) then
               Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
               return;
            end if;
            declare
               Up : Objects.Object;
            begin
               Walk.Direct (Objects.Get (Node, "Parent"), Up, Result);
               exit when Result /= Success or else Objects.Kind (Up) /= Objects.Dictionary_Object;
               Node := Up;
            end;
         end loop;
      end Climb;

      --  Whether Dict is a shown widget with a usable /Rect, which goes to Info.
      function Shown (Dict : Objects.Object; Info : in out Widget_Info) return Boolean is
        (Objects.Kind (Dict) = Objects.Dictionary_Object
         and then Objects.Is_Name (Objects.Get (Dict, "Subtype"), "Widget")
         and then Integer_Of (Dict, "F", 0) / Hidden_Flag mod 2 = 0
         and then Integer_Of (Dict, "F", 0) / No_View_Flag mod 2 = 0
         and then Read_Rect (Dict, Info.Rect));

      --  The field's value; a password's is withheld and a list gives its first item.
      procedure Read_Value (Value : Objects.Object; Info : in out Widget_Info) is
         First : Objects.Object := Objects.Null_Value;
      begin
         if Info.Password and then not Objects.Is_Null (Value) then
            Info.Value.Kind := Withheld;
         elsif Objects.Kind (Value) = Objects.String_Object then
            Info.Value := (Text_Value, Text_Of (Value), 0);
         elsif Objects.Kind (Value) = Objects.Name_Object then
            Info.Value := (Name_Value, Text_Of (Value), 0);
         elsif Objects.Kind (Value) = Objects.Array_Object then
            if Objects.Length (Value) > 0 then
               Walk.Direct (Objects.Element (Value, 1), First, Result);
            end if;
            Info.Value := (List_Value, Text_Of (First), 0);
         elsif not Objects.Is_Null (Value) then
            Info.Value.Kind := Other_Value;
         end if;
      end Read_Value;

      --  The field's type, flags and value from the inherited entries.
      procedure Read_Field (Here : Inherited; Info : in out Widget_Info) is
         Kind, Flags, Value : Objects.Object;
      begin
         Walk.Direct (Here.Kind, Kind, Result);
         if Result = Success then
            Walk.Direct (Here.Flags, Flags, Result);
         end if;
         if Result = Success then
            Walk.Direct (Here.Value, Value, Result);
         end if;
         if Result /= Success then
            return;
         end if;
         Info.Kind := (if Objects.Is_Name (Kind, "Btn") then Button elsif Objects.Is_Name (Kind, "Tx") then Text
                       elsif Objects.Is_Name (Kind, "Ch") then Choice
                       elsif Objects.Is_Name (Kind, "Sig") then Signature else No_Type);
         if Objects.Kind (Flags) = Objects.Integer_Object and then Objects.Integer_Value (Flags) >= 0 then
            Info.Flags := Objects.Integer_Value (Flags) mod 2 ** 32;
         end if;
         Info.Read_Only := Info.Flags mod 2 = 1;
         Info.Password := Info.Kind = Text and then (Info.Flags / Password_Flag) mod 2 = 1;
         Read_Value (Value, Info);
      end Read_Field;

      --  A button widget's states, and the field's /MaxLen and /Q.
      procedure Read_Details (Dict : Objects.Object; Here : Inherited; Info : in out Widget_Info) is
         Item : Objects.Object;
      begin
         if Info.Kind = Button then
            Info.On_State := On_State_Of (Dict);
            Walk.Direct (Objects.Get (Dict, "AS"), Item, Result);
            if Result = Success and then Objects.Kind (Item) = Objects.Name_Object then
               Info.State := Latin_1 (Objects.Name_Text (Item));
            end if;
         end if;
         if Result = Success then
            Walk.Direct (Here.Max, Item, Result);
         end if;
         if Result = Success and then Objects.Kind (Item) = Objects.Integer_Object
           and then Objects.Integer_Value (Item) > 0
         then
            Info.Max_Length := Natural (Long_Long_Integer'Min (Long_Long_Integer (Natural'Last),
                                                               Objects.Integer_Value (Item)));
         end if;
         if Result = Success then
            Walk.Direct (Here.Q, Item, Result);
         end if;
         if Result = Success and then Objects.Kind (Item) = Objects.Integer_Object
           and then Objects.Integer_Value (Item) in 0 .. 2
         then
            Info.Quadding := Natural (Objects.Integer_Value (Item));
         end if;
      end Read_Details;

      procedure Read (Position : Positive; Ref : Objects.Object) is
         Dict : Objects.Object;
         Info : Widget_Info;
         Here : Inherited;
      begin
         Internal.Name_Trees.Count_Entry (Walk, Budget, Result);
         if Result = Success then
            Walk.Direct (Ref, Dict, Result);
         end if;
         if Result /= Success or else not Shown (Dict, Info) then
            return;
         end if;
         Info.Position := Position;
         Climb (Dict, Info, Here);
         if Result = Success and then Here.Named then
            Read_Field (Here, Info);
         end if;
         if Result = Success and then Here.Named then
            Read_Details (Dict, Here, Info);
         end if;
         if Result /= Success or else not Here.Named then
            return;
         end if;
         Widgets.First.Append (Natural (Widgets.Options.Length) + 1);
         if Info.Kind = Choice then
            Read_Options (Here.Opt, Info);
         end if;
         if Result = Success then
            Widgets.Widgets.Append (Info);
         end if;
      end Read;
   begin
      Internal.Page_Geometry.Describe (Walk, Data, Page, Descriptor, Result);
      if Result = Success then
         Walk.Direct (Objects.Get (Data.Dictionary, "Annots"), Annots, Result);
      end if;
      if Result = Success and then Objects.Kind (Annots) = Objects.Array_Object then
         for K in 1 .. Objects.Length (Annots) loop
            Read (K, Objects.Element (Annots, K));
            exit when Result /= Success;
         end loop;
      end if;
      if Result /= Success then
         Widgets := (others => <>);
      end if;
      Messages := Op.Messages.all;
   end;
end Get_Widgets;
