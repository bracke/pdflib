with Ada.Characters.Handling;
with Ada.Unchecked_Deallocation;

package body Pdflib.Internal.Optional_Content_States is

   use Ada.Strings.Unbounded;
   use type Pdflib.Optional_Content.User_Kind;

   package OC renames Pdflib.Optional_Content;

   function Footprint (Item : Table) return Byte_Count is
      Total : Byte_Count :=
        Group_Bytes * Byte_Count (Item.Groups.Length)
        + Application_Bytes * Byte_Count (Item.Applications.Length)
        + Index_Bytes * (Byte_Count (Item.Members.Length) + Byte_Count (Item.Children.Length))
        + Node_Bytes * Byte_Count (Item.Nodes.Length);
   begin
      for Name of Item.Names loop
         Total := Total + Name_Bytes + Byte_Count (Length (Name));
      end loop;
      for Group of Item.Groups loop
         Total := Total + Byte_Count (Length (Group.Language));
      end loop;
      return Total;
   end Footprint;

   procedure Deallocate is new Ada.Unchecked_Deallocation (Flags, Flags_Access);

   procedure Free (Item : in out Flags_Access) is
   begin
      Deallocate (Item);
   end Free;

   function Work_Bytes (Item : Table) return Byte_Count is
     (3 * Byte_Count (Item.Groups.Length) + Byte_Count (Item.Nodes.Length));

   function Lower (Text : String) return String renames Ada.Characters.Handling.To_Lower;

   --  The primary language subtag of a BCP 47 tag (up to the first hyphen).
   function Primary (Tag : String) return String is
   begin
      for K in Tag'Range loop
         if Tag (K) = '-' then
            return Tag (Tag'First .. K - 1);
         end if;
      end loop;
      return Tag;
   end Primary;

   --  Whether the group's Lang equals the user's language (case-insensitive).
   function Exact_Language (Group : Group_Usage; Language : String) return Boolean is
     (Group.Has_Language and then Lower (To_String (Group.Language)) = Lower (Language));

   --  Whether the language matches but the locale does not.
   function Partial_Language (Group : Group_Usage; Language : String) return Boolean is
     (Group.Has_Language and then not Exact_Language (Group, Language)
      and then Lower (Primary (To_String (Group.Language))) = Lower (Primary (Language)));

   --  Whether one of the user's identifications names the group's user.
   function User_Matches (Item : Table; Group : Group_Usage; Users : OC.User_List) return Boolean is
   begin
      for User of Users loop
         if User.Name.Length > 0 and then User.Kind = Group.User_Type then
            for K in Group.Names_First .. Group.Names_First + Group.Names_Count - 1 loop
               if To_String (Item.Names (K)) = OC.To_String (User.Name) then
                  return True;
               end if;
            end loop;
         end if;
      end loop;
      return False;
   end User_Matches;

   function Has_Users (Users : OC.User_List) return Boolean is (for some User of Users => User.Name.Length > 0);

   function State (Value : Boolean) return Recommendation is (if Value then On else Off);

   procedure Evaluate
     (Item     : Table;
      Settings : OC.Usage_Settings;
      Event    : Event_Kind;
      Shown    : out Flags_Access)
   is
      Count    : constant Natural := Natural (Item.Groups.Length);
      Language : constant String := OC.To_String (Settings.Language);
      Users    : constant Boolean := Has_Users (Settings.Users);
      Received : Flags_Access := new Flags'(1 .. Count => False);   --  a recommendation was given
      All_On   : Flags_Access := new Flags'(1 .. Count => True);    --  every recommendation is ON

      --  Zoom: ON from min up to (not including) max.
      function Zoom_State (Group : Group_Usage) return Recommendation is
        (if not Group.Has_Zoom then None
         else State (Settings.Zoom >= Group.Zoom_Min
                     and then (not Group.Bounded_Max or else Settings.Zoom < Group.Zoom_Max)));

      --  User: ON when one of the user's identifications matches.
      function User_State (Group : Group_Usage) return Recommendation is
        (if not Group.Has_User or else not Users then None
         else State (User_Matches (Item, Group, Settings.Users)));

      --  Language: ON for an exact match, else, when the application has no exact match, for a
      --  preferred partial match.
      function Language_State (Group : Group_Usage; Exact : Boolean) return Recommendation is
        (if not Group.Has_Language or else Language = "" then None
         else State (Exact_Language (Group, Language)
                     or else (not Exact and then Group.Preferred and then Partial_Language (Group, Language))));

      --  The recommendation of category Kind for Group; Exact tells
      --  whether a group of the application matches the language exactly.
      function Recommend (Group : Group_Usage; Kind : Category; Exact : Boolean) return Recommendation is
        (case Kind is
            when View_Usage     => Group.View_State,
            when Print_Usage    => Group.Print_State,
            when Export_Usage   => Group.Export_State,
            when Zoom_Usage     => Zoom_State (Group),
            when User_Usage     => User_State (Group),
            when Language_Usage => Language_State (Group, Exact));

      procedure Apply (App : Application) is
         Exact : Boolean := False;
      begin
         if App.Categories (Language_Usage) and then Language /= "" then
            for M in App.Members_First .. App.Members_First + App.Members_Count - 1 loop
               Exact := Exact or else Exact_Language (Item.Groups (Item.Members (M)), Language);
            end loop;
         end if;
         for M in App.Members_First .. App.Members_First + App.Members_Count - 1 loop
            for Kind in Category loop
               if App.Categories (Kind) then
                  case Recommend (Item.Groups (Item.Members (M)), Kind, Exact) is
                     when None =>
                        null;
                     when On =>
                        Received (Item.Members (M)) := True;
                     when Off =>
                        Received (Item.Members (M)) := True;
                        All_On (Item.Members (M)) := False;
                  end case;
               end if;
            end loop;
         end loop;
      end Apply;
   begin
      if Settings.Apply_Usage then
         for App of Item.Applications loop
            if App.Event = Event then
               Apply (App);
            end if;
         end loop;
      end if;
      if Item.Nodes.Is_Empty then
         Shown := null;
      else
         Shown := new Flags (1 .. Natural (Item.Nodes.Length));
         for K in Shown'Range loop
            declare
               N : constant Node := Item.Nodes (K);
            begin
               case N.Kind is
                  when Group_Node =>
                     Shown (K) := (if Received (N.Group) then All_On (N.Group) else Item.Groups (N.Group).Initial);
                  when And_Node =>
                     Shown (K) := (for all C in N.First .. N.First + N.Count - 1 => Shown (Item.Children (C)));
                  when Or_Node =>
                     Shown (K) := (for some C in N.First .. N.First + N.Count - 1 => Shown (Item.Children (C)));
                  when Not_Node =>
                     Shown (K) := not Shown (Item.Children (N.First));
               end case;
            end;
         end loop;
      end if;
      Free (Received);
      Free (All_On);
   end Evaluate;

end Pdflib.Internal.Optional_Content_States;
