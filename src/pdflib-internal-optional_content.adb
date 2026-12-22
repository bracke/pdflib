with Pdflib.Diagnostics;

package body Pdflib.Internal.Optional_Content is

   use type Objects.Object_Kind;
   use type Objects.Object_Number;

   package Diag renames Pdflib.Diagnostics;

   procedure Load
     (Walk    : in out Resolver.Traversal;
      Catalog : Objects.Object;
      Intent  : Intent_Kind;
      Config  : out Configuration;
      Result  : out Status)
   is
      Properties : Objects.Object;
      Default    : Objects.Object;

      procedure Malformed is
      begin
         Walk.Op.Fail (Diag.Optional_Content_Unsupported, Invalid_Document, Result);
      end Malformed;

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

      --  /AS entries of the intent's event.
      procedure Read_Usage is
         List  : Objects.Object;
         Event : constant String := (case Intent is when View => "View", when Print => "Print");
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
            declare
               Item       : Objects.Object;
               Categories : Objects.Object;
               Groups     : Objects.Object;
            begin
               Walk.Direct (Objects.Element (List, K), Item, Result);
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (Item) /= Objects.Dictionary_Object then
                  Malformed;
                  return;
               end if;
               if Objects.Is_Name (Objects.Get (Item, "Event"), Event) then
                  Walk.Direct (Objects.Get (Item, "Category"), Categories, Result);
                  if Result = Success then
                     Walk.Direct (Objects.Get (Item, "OCGs"), Groups, Result);
                  end if;
                  if Result /= Success then
                     return;
                  end if;
                  if Objects.Kind (Categories) /= Objects.Array_Object
                    or else Objects.Kind (Groups) not in Objects.Array_Object | Objects.Null_Object
                  then
                     Malformed;
                     return;
                  end if;
                  for G in 1 .. (if Objects.Is_Null (Groups) then 0 else Objects.Length (Groups)) loop
                     declare
                        Ref   : constant Objects.Object := Objects.Element (Groups, G);
                        Group : Objects.Object;
                        Usage : Objects.Object;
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
                        Walk.Direct (Objects.Get (Group, "Usage"), Usage, Result);
                        if Result /= Success then
                           return;
                        end if;
                        for C in 1 .. Objects.Length (Categories) loop
                           declare
                              Category : constant Objects.Object := Objects.Element (Categories, C);
                              Number   : constant Objects.Object_Number := Objects.Reference_Value (Ref).Number;
                              Entry_Value : Objects.Object;
                              State       : Objects.Object;
                           begin
                              if Objects.Kind (Category) /= Objects.Name_Object then
                                 Malformed;
                                 return;
                              end if;
                              if Objects.Kind (Usage) = Objects.Dictionary_Object then
                                 Walk.Direct (Objects.Get (Usage, Objects.Name_Text (Category)), Entry_Value, Result);
                                 if Result /= Success then
                                    return;
                                 end if;
                                 if Objects.Kind (Entry_Value) = Objects.Dictionary_Object then
                                    if Objects.Name_Text (Category) in "View" | "Print" | "Export" then
                                       Walk.Direct
                                         (Objects.Get (Entry_Value, Objects.Name_Text (Category) & "State"), State,
                                          Result);
                                       if Result /= Success then
                                          return;
                                       end if;
                                       if Objects.Is_Name (State, "ON") then
                                          Config.Usage.Include (Number, True);
                                       elsif Objects.Is_Name (State, "OFF") then
                                          Config.Usage.Include (Number, False);
                                       end if;
                                    else
                                       --  Zoom, User, Language and others depend on viewer settings.
                                       Config.Unsupported.Include (Number);
                                    end if;
                                 end if;
                              end if;
                           end;
                        end loop;
                     end;
                  end loop;
               end if;
            end;
         end loop;
      end Read_Usage;

      Base : Objects.Object;
   begin
      Config := (others => <>);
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
      if Result /= Success then
         return;
      end if;
      Walk.Direct (Objects.Get (Properties, "D"), Default, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Default) /= Objects.Dictionary_Object then
         Malformed;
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
      if Result = Success then
         Read_Usage;
      end if;
   end Load;

   procedure Is_Visible
     (Walk    : in out Resolver.Traversal;
      Config  : Configuration;
      Item    : Objects.Object;
      Visible : out Boolean;
      Result  : out Status)
   is
      --  Whether the group's /Intent meets the configuration's.
      function Applies (Group : Objects.Object) return Boolean is
         Value : constant Objects.Object := Objects.Get (Group, "Intent");

         function Matches (Name : Objects.Object) return Boolean is
           (Config.All_Intents
            or else (Objects.Is_Name (Name, "View") and then Config.View_Intent)
            or else (Objects.Is_Name (Name, "Design") and then Config.Design_Intent));
      begin
         if Objects.Kind (Value) = Objects.Array_Object then
            for K in 1 .. Objects.Length (Value) loop
               if Matches (Objects.Element (Value, K)) then
                  return True;
               end if;
            end loop;
            return False;
         elsif Objects.Kind (Value) = Objects.Name_Object then
            return Matches (Value);
         end if;
         return Config.View_Intent or else Config.All_Intents;   --  default /View
      end Applies;

      --  State of the group Ref (resolved to Group).
      procedure Group_State (Ref : Objects.Object; Group : Objects.Object; On : out Boolean) is
         Number : Objects.Object_Number := 0;
      begin
         On := True;
         if Objects.Kind (Ref) = Objects.Reference_Object then
            Number := Objects.Reference_Value (Ref).Number;
         end if;
         if Number /= 0 and then Config.Unsupported.Contains (Number) then
            Walk.Op.Fail (Diag.Optional_Content_Unsupported, Unsupported_Feature, Result);
            return;
         end if;
         Result := Success;
         if not Applies (Group) or else (Number /= 0 and then not Config.Groups.Contains (Number)) then
            return;   --  ignored group: no effect on visibility
         end if;
         if Number /= 0 and then Config.Usage.Contains (Number) then
            On := Config.Usage (Number);
         elsif Number /= 0 and then Config.Off.Contains (Number) then
            On := False;
         elsif Number /= 0 and then Config.On.Contains (Number) then
            On := True;
         else
            On := Config.Base_On;
         end if;
      end Group_State;

      Dict : Objects.Object;
   begin
      Visible := True;
      Walk.Direct (Item, Dict, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Dict) /= Objects.Dictionary_Object then
         Walk.Op.Fail (Diag.Optional_Content_Unsupported, Invalid_Document, Result);
         return;
      end if;
      if not Config.Present then
         --  Optional content without /OCProperties has no configuration: shown.
         Walk.Op.Messages.Add (Diag.Optional_Content_Unsupported, Diag.Information);
         return;
      end if;
      if Objects.Is_Name (Objects.Get (Dict, "Type"), "OCMD") then
         declare
            Groups  : Objects.Object;
            Policy  : Objects.Object;
            Any_On  : Boolean := False;
            Any_Off : Boolean := False;
            Seen    : Boolean := False;

            procedure Member (Ref : Objects.Object) is
               Group : Objects.Object;
               On    : Boolean;
            begin
               Walk.Direct (Ref, Group, Result);
               if Result /= Success or else Objects.Is_Null (Group) then
                  return;   --  null members are ignored
               end if;
               if Objects.Kind (Group) /= Objects.Dictionary_Object then
                  Walk.Op.Fail (Diag.Optional_Content_Unsupported, Invalid_Document, Result);
                  return;
               end if;
               Group_State (Ref, Group, On);
               if Result = Success then
                  Seen := True;
                  Any_On := Any_On or else On;
                  Any_Off := Any_Off or else not On;
               end if;
            end Member;
         begin
            if Objects.Has_Key (Dict, "VE") then
               Walk.Op.Fail (Diag.Optional_Content_Unsupported, Unsupported_Feature, Result);
               return;
            end if;
            Walk.Direct (Objects.Get (Dict, "P"), Policy, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Objects.Get (Dict, "OCGs")) = Objects.Reference_Object then
               Walk.Direct (Objects.Get (Dict, "OCGs"), Groups, Result);
               if Result /= Success then
                  return;
               end if;
               if Objects.Kind (Groups) = Objects.Dictionary_Object then
                  Member (Objects.Get (Dict, "OCGs"));
               elsif Objects.Kind (Groups) = Objects.Array_Object then
                  for K in 1 .. Objects.Length (Groups) loop
                     Member (Objects.Element (Groups, K));
                     exit when Result /= Success;
                  end loop;
               end if;
            else
               Groups := Objects.Get (Dict, "OCGs");
               if Objects.Kind (Groups) = Objects.Array_Object then
                  for K in 1 .. Objects.Length (Groups) loop
                     Member (Objects.Element (Groups, K));
                     exit when Result /= Success;
                  end loop;
               elsif Objects.Kind (Groups) = Objects.Dictionary_Object then
                  Member (Groups);
               elsif not Objects.Is_Null (Groups) then
                  Walk.Op.Fail (Diag.Optional_Content_Unsupported, Invalid_Document, Result);
               end if;
            end if;
            if Result /= Success then
               return;
            end if;
            if not Seen then
               Visible := True;   --  no groups: the membership has no effect
            elsif Objects.Is_Null (Policy) or else Objects.Is_Name (Policy, "AnyOn") then
               Visible := Any_On;
            elsif Objects.Is_Name (Policy, "AllOn") then
               Visible := not Any_Off;
            elsif Objects.Is_Name (Policy, "AnyOff") then
               Visible := Any_Off;
            elsif Objects.Is_Name (Policy, "AllOff") then
               Visible := not Any_On;
            else
               Walk.Op.Fail (Diag.Optional_Content_Unsupported, Invalid_Document, Result);
            end if;
         end;
      elsif Objects.Is_Name (Objects.Get (Dict, "Type"), "OCG") then
         Group_State (Item, Dict, Visible);
      else
         Walk.Op.Fail (Diag.Optional_Content_Unsupported, Invalid_Document, Result);
      end if;
   end Is_Visible;

end Pdflib.Internal.Optional_Content;
