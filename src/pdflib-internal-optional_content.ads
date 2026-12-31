private with Ada.Containers.Ordered_Maps;
private with Ada.Containers.Ordered_Sets;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Optional_Content_States;
with Pdflib.Internal.Resolver;
with Pdflib.Optional_Content;

--  @summary
--  Optional-content visibility (ISO 32000-2 8.11; SPECIFICATION D34).
--
--  @description
--  The catalog's default configuration /OCProperties /D gives each group
--  its initial state: BaseState (ON; Unchanged is ON for the default
--  configuration), then ON, then OFF (OFF wins when a group is in both).
--  Groups listed in a usage application dictionary of /D /AS (any event)
--  are managed: their state depends on the usage settings of a render or
--  extraction, so content they decide gets a condition of the display
--  list's Optional_Content_States table instead of being decided here.
--  Groups outside the configuration's intent, or not listed in /OCGs, have
--  no effect (they count as ON). Membership dictionaries use their
--  visibility expression /VE when present, else combine /OCGs with /P:
--  AnyOn (default), AllOn, AnyOff or AllOff. Null or missing groups are
--  ignored; a membership or expression left without groups has no effect.
package Pdflib.Internal.Optional_Content is

   --  @value View Interactive display (the View event).
   --  @value Print Printing (the Print event).
   type Intent_Kind is (View, Print);

   --  The deepest nesting of visibility expressions (an expression nested
   --  deeper is Resource_Limit_Exceeded).
   Max_Expression_Depth : constant := 32;

   type Configuration is private;

   --  Reads the default configuration, and the usage of managed groups into Table.
   --  @param Walk Resolver traversal of the build.
   --  @param Catalog The document catalog.
   --  @param Config The configuration.
   --  @param Table Receives the managed groups and usage applications.
   --  @param Result Success, Invalid_Document or Resource_Limit_Exceeded.
   --  @param Choices The user's layer choices: each chosen group takes the
   --  chosen state and is not managed by usage application (D69).
   procedure Load
     (Walk    : in out Resolver.Traversal;
      Catalog : Objects.Object;
      Config  : out Configuration;
      Table   : in out Optional_Content_States.Table;
      Result  : out Status;
      Choices : Pdflib.Optional_Content.Layer_Choices := Pdflib.Optional_Content.No_Layer_Choices);

   --  Visibility of content.
   --  @value Shown Visible whatever the usage settings.
   --  @value Hidden Hidden whatever the usage settings.
   --  @value Depends Visible when the condition holds.
   type Decision_Kind is (Shown, Hidden, Depends);

   --  @field Kind The visibility.
   --  @field Condition For Depends: the node of the table that decides it.
   type Decision is record
      Kind      : Decision_Kind := Shown;
      Condition : Natural := 0;
   end record;

   --  Decides the visibility of content with optional-content entry Item.
   --  @param Walk Resolver traversal of the build.
   --  @param Config The configuration (caches decisions of indirect items).
   --  @param Table Receives the condition nodes of a Depends decision.
   --  @param Item An /OC value: group or membership dictionary (or reference).
   --  @param Outcome The visibility.
   --  @param Result Success; Invalid_Document (not an optional-content
   --  dictionary, a malformed membership or visibility expression, a cycle
   --  of expressions); Resource_Limit_Exceeded (nesting deeper than
   --  Max_Expression_Depth, operations).
   procedure Decide
     (Walk    : in out Resolver.Traversal;
      Config  : in out Configuration;
      Table   : in out Optional_Content_States.Table;
      Item    : Objects.Object;
      Outcome : out Decision;
      Result  : out Status);

   --  The condition of content inside content with condition Outer.
   --  @param Table The table.
   --  @param Outer The enclosing condition (0: none).
   --  @param Inner The content's own condition.
   --  @param Combined Inner when Outer is 0, else a new node Outer and Inner.
   procedure Conjoin
     (Table    : in out Optional_Content_States.Table;
      Outer    : Natural;
      Inner    : Positive;
      Combined : out Positive);

private

   package Number_Sets is new Ada.Containers.Ordered_Sets (Objects.Object_Number, Objects."<", Objects."=");

   package Index_Maps is new Ada.Containers.Ordered_Maps (Objects.Object_Number, Positive, Objects."<");

   package Decision_Maps is new Ada.Containers.Ordered_Maps (Objects.Object_Number, Decision, Objects."<");

   package Leaf_Maps is new Ada.Containers.Ordered_Maps (Positive, Positive);

   --  @field Present Whether the catalog has /OCProperties.
   --  @field Base_On BaseState of the default configuration.
   --  @field Groups Groups listed in /OCProperties /OCGs.
   --  @field On Groups in /D /ON.
   --  @field Off Groups in /D /OFF.
   --  @field Chosen Groups the user chose a state for (D69): never managed.
   --  @field Managed Groups listed in /D /AS, by object number: their index in the table.
   --  @field Leaves The table node of each managed group used, by group index.
   --  @field Decided Decisions of indirect /OC items, by object number.
   --  @field All_Intents /D /Intent includes /All.
   --  @field Design_Intent /D /Intent includes /Design.
   --  @field View_Intent /D /Intent includes /View.
   type Configuration is record
      Present       : Boolean := False;
      Base_On       : Boolean := True;
      Groups        : Number_Sets.Set;
      On            : Number_Sets.Set;
      Off           : Number_Sets.Set;
      Chosen        : Number_Sets.Set;
      Managed       : Index_Maps.Map;
      Leaves        : Leaf_Maps.Map;
      Decided       : Decision_Maps.Map;
      All_Intents   : Boolean := False;
      Design_Intent : Boolean := False;
      View_Intent   : Boolean := True;
   end record;

end Pdflib.Internal.Optional_Content;
