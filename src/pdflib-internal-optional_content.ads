private with Ada.Containers.Ordered_Maps;
private with Ada.Containers.Ordered_Sets;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;

--  @summary
--  Default optional-content visibility (ISO 32000-2 8.11).
--
--  @description
--  The catalog's default configuration /OCProperties /D gives each group
--  its state: BaseState (ON; Unchanged is ON for the default
--  configuration), then ON, then OFF (OFF wins when a group is in both),
--  then the usage application /AS for the render intent's event, for the
--  View, Print and Export categories (ViewState, PrintState, ExportState).
--  Categories whose effect depends on viewer settings (Zoom, User,
--  Language) make the affected group unsupported, and so does a visibility
--  expression /VE: content whose visibility cannot be decided is never
--  shown as if visible by default. Groups outside the configuration's
--  intent, or not listed in /OCGs, have no effect (visible). Membership
--  dictionaries combine their groups with AnyOn (default), AllOn, AnyOff
--  or AllOff.
package Pdflib.Internal.Optional_Content is

   --  @value View Interactive display (the View event).
   --  @value Print Printing (the Print event).
   type Intent_Kind is (View, Print);

   type Configuration is private;

   --  Reads the default configuration.
   --  @param Walk Resolver traversal of the build.
   --  @param Catalog The document catalog.
   --  @param Intent The render intent.
   --  @param Config The configuration.
   --  @param Result Success, Invalid_Document or Resource_Limit_Exceeded.
   procedure Load
     (Walk    : in out Resolver.Traversal;
      Catalog : Objects.Object;
      Intent  : Intent_Kind;
      Config  : out Configuration;
      Result  : out Status);

   --  Whether content with optional-content entry Item is visible.
   --  @param Walk Resolver traversal of the build.
   --  @param Config The configuration.
   --  @param Item An /OC value: group or membership dictionary (or reference).
   --  @param Visible Whether the content is shown.
   --  @param Result Success; Unsupported_Feature (visibility expression,
   --  setting-dependent usage); Invalid_Document (not an optional-content
   --  dictionary); Resource_Limit_Exceeded.
   procedure Is_Visible
     (Walk    : in out Resolver.Traversal;
      Config  : Configuration;
      Item    : Objects.Object;
      Visible : out Boolean;
      Result  : out Status);

private

   package Number_Sets is new Ada.Containers.Ordered_Sets (Objects.Object_Number, Objects."<", Objects."=");

   package State_Maps is new Ada.Containers.Ordered_Maps (Objects.Object_Number, Boolean, Objects."<");

   --  @field Present Whether the catalog has /OCProperties.
   --  @field Base_On BaseState of the default configuration.
   --  @field Groups Groups listed in /OCProperties /OCGs.
   --  @field On Groups in /D /ON.
   --  @field Off Groups in /D /OFF.
   --  @field Usage States set by the usage application for the intent.
   --  @field Unsupported Groups whose usage depends on viewer settings.
   --  @field All_Intents /D /Intent includes /All.
   --  @field Design_Intent /D /Intent includes /Design.
   --  @field View_Intent /D /Intent includes /View.
   type Configuration is record
      Present       : Boolean := False;
      Base_On       : Boolean := True;
      Groups        : Number_Sets.Set;
      On            : Number_Sets.Set;
      Off           : Number_Sets.Set;
      Usage         : State_Maps.Map;
      Unsupported   : Number_Sets.Set;
      All_Intents   : Boolean := False;
      Design_Intent : Boolean := False;
      View_Intent   : Boolean := True;
   end record;

end Pdflib.Internal.Optional_Content;
