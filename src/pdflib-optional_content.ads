--  @summary
--  Settings that set the state of optional content groups from usage
--  information (ISO 32000-2 8.11.4.4, 8.11.4.5).
--
--  @description
--  A group's initial state comes from the default configuration /D of the
--  catalog's /OCProperties (BaseState, ON, OFF). Its usage application
--  dictionaries (/D /AS) then adjust the groups they list for one event,
--  from the categories they name of each group's /Usage dictionary: View
--  (ViewState), Print (PrintState), Export (ExportState), Zoom (min and
--  max magnification), User (Type and Name) and Language (Lang and
--  Preferred). A group's state is ON when every recommendation it receives
--  is ON, OFF when one is OFF, and its initial state when it receives none
--  (SPECIFICATION D34).
--
--  Display lists keep content whose groups these settings decide, so the
--  same list can be rendered or extracted for any of them: pass the
--  settings as the Optional_Content field of Rendering.Render_Options or
--  Text.Extraction_Options. Content whose visibility no setting can change
--  is decided when the list is built.
--
--  Texts are UTF-8 and at most Max_Text_Length bytes; an empty text is
--  absent.
package Pdflib.Optional_Content is

   --  The event whose usage application dictionaries apply.
   --  @enum From_Intent The event of the intent the display list was built
   --  for (Display_Lists.Render_Intent): View or Print.
   --  @enum View Viewing (Event /View).
   --  @enum Print Printing (Event /Print).
   --  @enum Export Export to a format without optional content, such as a
   --  raster image (Event /Export).
   type Usage_Event is (From_Intent, View, Print, Export);

   --  Longest text of the settings, in bytes.
   Max_Text_Length : constant := 128;

   --  Length of a text.
   subtype Text_Length is Natural range 0 .. Max_Text_Length;

   --  A bounded UTF-8 text.
   --  @field Length Bytes used.
   --  @field Data The bytes; only Data (1 .. Length) counts.
   type Bounded_Text is record
      Length : Text_Length := 0;
      Data   : String (1 .. Max_Text_Length) := [others => ' '];
   end record;

   --  No text.
   No_Text : constant Bounded_Text := (others => <>);

   --  A bounded text.
   --  @param Value UTF-8 bytes, at most Max_Text_Length.
   --  @return The text.
   function To_Text (Value : String) return Bounded_Text is
     ((Length => Value'Length, Data => Value & [1 .. Max_Text_Length - Value'Length => ' ']))
   with Pre => Value'Length <= Max_Text_Length;

   --  The bytes of a bounded text.
   --  @param Value A text.
   --  @return Its UTF-8 bytes.
   function To_String (Value : Bounded_Text) return String is (Value.Data (1 .. Value.Length));

   --  How a user usage dictionary's Name is meant (its Type).
   --  @enum Individual Type /Ind: the name of a person.
   --  @enum Title Type /Ttl: a title or position.
   --  @enum Organisation Type /Org: an organisation.
   type User_Kind is (Individual, Title, Organisation);

   --  One identification of the user.
   --  @field Kind What Name is.
   --  @field Name The name; an empty name is no identification.
   type User_Identity is record
      Kind : User_Kind := Individual;
      Name : Bounded_Text := No_Text;
   end record;

   --  Most identifications of the user.
   Max_Users : constant := 8;

   --  The user's identifications; entries with an empty name are unused.
   type User_List is array (1 .. Max_Users) of User_Identity;

   --  No identification of the user.
   No_Users : constant User_List := [others => (others => <>)];

   --  How usage application sets the state of optional content groups.
   --  @field Apply_Usage False: every group keeps its state of the default
   --  configuration (BaseState, ON, OFF), as an aggregating or printing
   --  application that ignores /AS shows it.
   --  @field Event The event whose usage application dictionaries apply.
   --  Print and Export are applied over the default configuration's states,
   --  not over those of the View event.
   --  @field Zoom The magnification for the Zoom category (1.0 is 100 %),
   --  at least 0. 0.0 (the default) means: when rendering, the device
   --  pixels per canonical unit of the device matrix (the square root of
   --  the absolute value of its determinant: DPI / 72 for Rendering.Render);
   --  elsewhere 1.0.
   --  @field Users The user's identifications for the User category. With
   --  none, the User category gives no recommendation.
   --  @field Language The user's language, a BCP 47 tag such as es-MX, for
   --  the Language category. Empty (the default): the Language category
   --  gives no recommendation.
   type Usage_Settings is record
      Apply_Usage : Boolean := True;
      Event       : Usage_Event := From_Intent;
      Zoom        : Long_Float := 0.0;
      Users       : User_List := No_Users;
      Language    : Bounded_Text := No_Text;
   end record;

   --  Usage application for the list's intent, zoom from the device
   --  matrix (1.0 outside rendering), no user and no language.
   Default_Settings : constant Usage_Settings := (others => <>);

   --  An optional content group, by its object number; 0 is no group
   --  (Layers.Layer_Info uses it for a label of the document's layer order).
   type Layer_Id is new Natural;

   --  The most layer choices one build takes.
   Max_Layer_Choices : constant := 256;

   --  A user's choice for one layer, which replaces its state in the
   --  default configuration and any usage application of it (D69).
   --  @field Layer The group; 0 marks an unused entry.
   --  @field On Whether its content is shown.
   type Layer_Choice is record
      Layer : Layer_Id := 0;
      On    : Boolean := True;
   end record;

   --  Layer choices for a build; unused entries have Layer 0. A group
   --  chosen twice takes the later choice; an id that is no group of the
   --  document's /OCProperties /OCGs is ignored.
   type Layer_Choices is array (1 .. Max_Layer_Choices) of Layer_Choice;

   --  No choices: every group has its state from the document.
   No_Layer_Choices : constant Layer_Choices := [others => (others => <>)];

end Pdflib.Optional_Content;
