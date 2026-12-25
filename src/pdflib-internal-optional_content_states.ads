with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Pdflib.Optional_Content;

--  @summary
--  Optional-content groups whose state depends on usage application, and
--  the visibility conditions over them, kept in a display list
--  (ISO 32000-2 8.11.2.2, 8.11.4.4, 8.11.4.5; SPECIFICATION D34).
--
--  @description
--  A Table holds what a display list needs to decide, for any
--  Optional_Content.Usage_Settings, the visibility of content whose groups
--  are listed in a usage application dictionary of the default
--  configuration: each such group's initial state and usage entries, the
--  usage application dictionaries, and condition nodes (a group, And, Or,
--  Not) built while the page was compiled. Content whose visibility does
--  not depend on the settings carries no condition (0). A node's children
--  always precede it, so the nodes are evaluated in order.
package Pdflib.Internal.Optional_Content_States is

   --  A recommended state.
   type Recommendation is (None, On, Off);

   --  The usage categories that can recommend a state.
   type Category is (View_Usage, Print_Usage, Export_Usage, Zoom_Usage, User_Usage, Language_Usage);

   type Category_Set is array (Category) of Boolean;

   --  The events of usage application dictionaries.
   type Event_Kind is (View, Print, Export);

   --  What a group's usage dictionary says, for the categories read.
   --  @field Initial Its state in the default configuration.
   --  @field View_State ViewState.
   --  @field Print_State PrintState.
   --  @field Export_State ExportState.
   --  @field Has_Zoom Whether it has a Zoom dictionary.
   --  @field Zoom_Min The minimum magnification (default 0).
   --  @field Bounded_Max Whether max was given (default infinity).
   --  @field Zoom_Max The magnification from which it is OFF.
   --  @field Has_User Whether it has a valid User dictionary.
   --  @field User_Type Its Type.
   --  @field Names_First First of its names in Names.
   --  @field Names_Count Its names.
   --  @field Has_Language Whether it has a Language dictionary with Lang.
   --  @field Language Lang, in UTF-8.
   --  @field Preferred Preferred is ON.
   type Group_Usage is record
      Initial      : Boolean := True;
      View_State   : Recommendation := None;
      Print_State  : Recommendation := None;
      Export_State : Recommendation := None;
      Has_Zoom     : Boolean := False;
      Zoom_Min     : Long_Float := 0.0;
      Bounded_Max  : Boolean := False;
      Zoom_Max     : Long_Float := 0.0;
      Has_User     : Boolean := False;
      User_Type    : Pdflib.Optional_Content.User_Kind := Pdflib.Optional_Content.Individual;
      Names_First  : Positive := 1;
      Names_Count  : Natural := 0;
      Has_Language : Boolean := False;
      Language     : Ada.Strings.Unbounded.Unbounded_String;
      Preferred    : Boolean := False;
   end record;

   --  A usage application dictionary: its event, categories and groups
   --  (Members (Members_First .. Members_First + Members_Count - 1)).
   type Application is record
      Event         : Event_Kind := View;
      Categories    : Category_Set := [others => False];
      Members_First : Positive := 1;
      Members_Count : Natural := 0;
   end record;

   type Node_Kind is (Group_Node, And_Node, Or_Node, Not_Node);

   --  A condition: the state of group Group, or the operator applied to
   --  the nodes Children (First .. First + Count - 1).
   type Node is record
      Kind  : Node_Kind := Group_Node;
      Group : Natural := 0;
      First : Positive := 1;
      Count : Natural := 0;
   end record;

   package Group_Vectors is new Ada.Containers.Vectors (Positive, Group_Usage);
   package Application_Vectors is new Ada.Containers.Vectors (Positive, Application);
   package Index_Vectors is new Ada.Containers.Vectors (Positive, Positive);
   package Node_Vectors is new Ada.Containers.Vectors (Positive, Node);
   package Name_Vectors is new Ada.Containers.Vectors
     (Positive, Ada.Strings.Unbounded.Unbounded_String, Ada.Strings.Unbounded."=");

   --  @field Groups The groups usage application manages.
   --  @field Names Their user names, UTF-8.
   --  @field Applications The usage application dictionaries of /D /AS.
   --  @field Members Group indexes of the applications.
   --  @field Nodes The conditions (a command's Visibility indexes them).
   --  @field Children Node indexes of the operators.
   type Table is record
      Groups       : Group_Vectors.Vector;
      Names        : Name_Vectors.Vector;
      Applications : Application_Vectors.Vector;
      Members      : Index_Vectors.Vector;
      Nodes        : Node_Vectors.Vector;
      Children     : Index_Vectors.Vector;
   end record;

   --  Accounted bytes per stored element (names add their length).
   Group_Bytes       : constant := 192;
   Name_Bytes        : constant := 64;
   Application_Bytes : constant := 64;
   Index_Bytes       : constant := 8;
   Node_Bytes        : constant := 32;

   --  The accounted size of a table.
   --  @param Item A table.
   --  @return Its bytes.
   function Footprint (Item : Table) return Byte_Count;

   type Flags is array (Positive range <>) of Boolean;
   type Flags_Access is access Flags;

   procedure Free (Item : in out Flags_Access);

   --  Bytes Evaluate allocates for a table.
   --  @param Item A table.
   --  @return Its working memory.
   function Work_Bytes (Item : Table) return Byte_Count;

   --  The event a setting selects for a list built for Built.
   --  @param Setting The settings' event.
   --  @param Built The build intent's event (View or Print).
   --  @return The event.
   function Event_Of (Setting : Pdflib.Optional_Content.Usage_Event; Built : Event_Kind) return Event_Kind is
     (case Setting is
        when Pdflib.Optional_Content.From_Intent => Built,
        when Pdflib.Optional_Content.View => View,
        when Pdflib.Optional_Content.Print => Print,
        when Pdflib.Optional_Content.Export => Export);

   --  Decides every condition of Item: Shown (K) is whether content with
   --  Visibility K is visible.
   --  @param Item A table.
   --  @param Settings Usage application settings (Zoom already resolved).
   --  @param Event The event that applies.
   --  @param Shown Receives Item.Nodes'Length flags (null when there are none).
   procedure Evaluate
     (Item     : Table;
      Settings : Pdflib.Optional_Content.Usage_Settings;
      Event    : Event_Kind;
      Shown    : out Flags_Access)
   with Pre => Settings.Zoom'Valid and then Settings.Zoom >= 0.0;

   --  Whether content with condition Visibility is shown under Shown.
   --  @param Shown The flags of Evaluate (null: no conditions).
   --  @param Visibility A command's or glyph's condition (0: always).
   --  @return Whether it is shown.
   function Is_Shown (Shown : Flags_Access; Visibility : Natural) return Boolean is
     (Visibility = 0 or else (Shown /= null and then Visibility in Shown'Range and then Shown (Visibility)));

end Pdflib.Internal.Optional_Content_States;
