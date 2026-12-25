with Pdflib.Cancellation;
with Ada.Strings.Wide_Wide_Unbounded;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Geometry;
private with Ada.Containers.Vectors;

package Pdflib.Forms is

   use Ada.Strings.Wide_Wide_Unbounded;

   --  @summary
   --  The interactive form's field hierarchy and stored values (read only).
   --
   --  @description
   --  Fields are read as inert data: nothing is calculated, formatted,
   --  validated, submitted or reset, and XFA is never interpreted. New values
   --  go only into copies written by Annotation_Copies (SPECIFICATION D42).
   --  Display_Lists.Build paints the appearances stored in the file; a widget
   --  without one is drawn from its field's stored value as a simple fallback
   --  (docs/SPECIFICATION.md D21), never from a password field's value.
   --  Values of password text fields are withheld.
   --  Signature fields report whether a signature value is present; pdflib
   --  never verifies signatures, so no field is ever reported as validly
   --  signed. The tree is bounded by Outline_Depth and Navigation_Entries and
   --  a field reached twice is skipped with an Object_Cycle warning.

   --  The field type (/FT).
   --  @enum No_Type No /FT (a pure container field).
   --  @enum Button Check boxes, radio buttons and push buttons (/Btn).
   --  @enum Text Text fields (/Tx).
   --  @enum Choice List and combo boxes (/Ch).
   --  @enum Signature Signature fields (/Sig).
   type Field_Kind is (No_Type, Button, Text, Choice, Signature);

   --  What a field value (/V or /DV) holds.
   --  @enum No_Value Absent.
   --  @enum Text_Value A text string.
   --  @enum Name_Value A name (button states), as Latin-1 text.
   --  @enum List_Value An array of strings (multiple selection).
   --  @enum Withheld Present but not disclosed (password field).
   --  @enum Other_Value Another object (for example a signature dictionary
   --  or a rich-text stream), not returned.
   type Value_Kind is (No_Value, Text_Value, Name_Value, List_Value, Withheld, Other_Value);

   --  A stored field value, as inert data.
   --  @field Kind The kind of value.
   --  @field Text The text (Text_Value, Name_Value).
   --  @field Items Number of list items (List_Value; read with Value_Item).
   type Field_Value is record
      Kind  : Value_Kind := No_Value;
      Text  : Unbounded_Wide_Wide_String;
      Items : Natural := 0;
   end record;

   --  One field of the hierarchy.
   --  @field Full_Name Fully qualified name (partial names joined by '.').
   --  @field Partial_Name The field's own /T.
   --  @field Parent Position of the parent field in the list, 0 for roots.
   --  @field Level Depth, 1 for roots.
   --  @field Kind Field type, inherited.
   --  @field Flags /Ff, inherited.
   --  @field Read_Only Flag bit 1.
   --  @field Required Flag bit 2.
   --  @field No_Export Flag bit 3.
   --  @field Password Text field flag bit 14.
   --  @field Value /V, inherited.
   --  @field Default_Value /DV, inherited.
   --  @field Widgets Number of widget annotations of the field.
   --  @field Signed Signature field with a signature value; Pdflib.Signatures validates it.
   type Field_Info is record
      Full_Name     : Unbounded_Wide_Wide_String;
      Partial_Name  : Unbounded_Wide_Wide_String;
      Parent        : Natural := 0;
      Level         : Positive := 1;
      Kind          : Field_Kind := No_Type;
      Flags         : Long_Long_Integer := 0;
      Read_Only     : Boolean := False;
      Required      : Boolean := False;
      No_Export     : Boolean := False;
      Password      : Boolean := False;
      Value         : Field_Value;
      Default_Value : Field_Value;
      Widgets       : Natural := 0;
      Signed        : Boolean := False;
   end record;

   --  Form-level entries of the catalog's /AcroForm.
   --  @field Present Whether the catalog has /AcroForm.
   --  @field Need_Appearances /NeedAppearances is true: stored appearances
   --  may be out of date; they are used as stored, and missing ones are drawn
   --  by the simple fallback of docs/SPECIFICATION.md D21.
   --  @field XFA An XFA form is present (never interpreted).
   --  @field Signature_Flags /SigFlags.
   --  @field Calculation_Order /CO is present (calculations never run).
   type Form_Info is record
      Present           : Boolean := False;
      Need_Appearances  : Boolean := False;
      XFA               : Boolean := False;
      Signature_Flags   : Natural := 0;
      Calculation_Order : Boolean := False;
   end record;

   --  The fields in depth-first order.
   type Field_List is tagged private;

   --  The number of fields.
   --  @param List The fields.
   --  @return Number of fields.
   function Length (List : Field_List) return Natural;

   --  One field of the list.
   --  @param List The fields.
   --  @param Index 1-based position.
   --  @return The field.
   function Element (List : Field_List; Index : Positive) return Field_Info
   with Pre => Index <= Length (List);

   --  One item of a field's list value (List_Value).
   --  @param List The fields.
   --  @param Index 1-based field position.
   --  @param Item 1-based list item of its value.
   --  @return The item text.
   function Value_Item (List : Field_List; Index : Positive; Item : Positive) return Unbounded_Wide_Wide_String
   with Pre => Index <= Length (List) and then Item <= Element (List, Index).Value.Items;

   --  Reads the form.
   --  @param Doc An open document.
   --  @param Form Form-level information.
   --  @param Fields The fields.
   --  @param Messages Diagnostics of this call.
   --  @param Result Success (also without a form), Invalid_Document,
   --  Resource_Limit_Exceeded or Invalid_State.
   --  @param Cancel Optional cancellation token.
   procedure Get_Fields
     (Doc      : Documents.Document;
      Form     : out Form_Info;
      Fields   : out Field_List;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   with Pre => Doc.Is_Open;

   --  Text field flag: a password, never shown (ISO 32000-2 Table 229).
   Password_Flag     : constant := 2 ** 13;
   --  Text field flag: several lines (ISO 32000-2 Table 229).
   Multiline_Flag    : constant := 2 ** 12;
   --  Radio button flag: one button stays on (Table 227).
   No_Toggle_Flag    : constant := 2 ** 14;
   --  Button flag: a radio button (Table 227).
   Radio_Flag        : constant := 2 ** 15;
   --  Button flag: a push button (Table 227).
   Pushbutton_Flag   : constant := 2 ** 16;
   --  Choice flag: a combo box (Table 231).
   Combo_Flag        : constant := 2 ** 17;
   --  Choice flag: a combo box that takes typed text (Table 231).
   Edit_Flag         : constant := 2 ** 18;
   --  Choice flag: several options at once (Table 231).
   Multi_Select_Flag : constant := 2 ** 21;
   --  Text field flag: one character per comb cell (Table 229).
   Comb_Flag         : constant := 2 ** 24;

   --  A visible widget annotation of a page and the terminal field it belongs to
   --  (SPECIFICATION D42).
   --  @field Position Position in the page's /Annots, from 1.
   --  @field Rect The widget rectangle in canonical page space.
   --  @field Field_Name The terminal field's fully qualified name.
   --  @field Kind Its type, inherited.
   --  @field Flags Its /Ff value, inherited.
   --  @field Read_Only The field cannot be changed.
   --  @field Password A password text field; its value is withheld.
   --  @field Value Its value, inherited; a list value is given as its first item.
   --  @field On_State A button widget's appearance state other than Off; empty when it has none.
   --  @field State The widget's /AS name, empty when absent.
   --  @field Max_Length A text field's /MaxLen, 0 when absent.
   --  @field Options The choice field's number of /Opt entries.
   --  @field Quadding Its /Q justification: 0 left, 1 centred, 2 right.
   type Widget_Info is record
      Position   : Positive := 1;
      Rect       : Geometry.Rectangle := ((0.0, 0.0), (0.0, 0.0));
      Field_Name : Unbounded_Wide_Wide_String;
      Kind       : Field_Kind := No_Type;
      Flags      : Long_Long_Integer := 0;
      Read_Only  : Boolean := False;
      Password   : Boolean := False;
      Value      : Field_Value;
      On_State   : Unbounded_Wide_Wide_String;
      State      : Unbounded_Wide_Wide_String;
      Max_Length : Natural := 0;
      Options    : Natural := 0;
      Quadding   : Natural range 0 .. 2 := 0;
   end record;

   --  An entry of a choice field's /Opt.
   --  @field Export The value written to /V.
   --  @field Display The text shown; the export value when the entry has one string.
   type Choice_Option is record
      Export  : Unbounded_Wide_Wide_String;
      Display : Unbounded_Wide_Wide_String;
   end record;

   --  The widgets of a page in /Annots order.
   type Widget_List is tagged private;

   --  The number of widgets.
   --  @param List The widgets.
   --  @return The count.
   function Length (List : Widget_List) return Natural;

   --  A widget.
   --  @param List The widgets.
   --  @param Index 1-based position.
   --  @return The widget.
   function Element (List : Widget_List; Index : Positive) return Widget_Info
   with Pre => Index <= Length (List);

   --  An option of a choice widget's field.
   --  @param List The widgets.
   --  @param Index 1-based widget position.
   --  @param Item 1-based option.
   --  @return The option.
   function Option (List : Widget_List; Index : Positive; Item : Positive) return Choice_Option
   with Pre => Index <= Length (List) and then Item <= Element (List, Index).Options;

   --  Reads the widget annotations of a page that are shown (neither Hidden nor
   --  NoView) and belong to a field, with the field's name, type and value.
   --  @param Doc An open document.
   --  @param Page Physical page.
   --  @param Widgets The widgets.
   --  @param Messages Diagnostics of this call.
   --  @param Result Success (also without widgets), Invalid_Argument for a page
   --  past the end, Invalid_Document, Resource_Limit_Exceeded or Invalid_State.
   --  @param Cancel Optional cancellation token.
   procedure Get_Widgets
     (Doc      : Documents.Document;
      Page     : Positive;
      Widgets  : out Widget_List;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   with Pre => Doc.Is_Open;

private

   package Field_Vectors is new Ada.Containers.Vectors (Positive, Field_Info);
   package Text_Vectors is new Ada.Containers.Vectors (Positive, Unbounded_Wide_Wide_String);
   package Index_Vectors is new Ada.Containers.Vectors (Positive, Natural);

   package Widget_Vectors is new Ada.Containers.Vectors (Positive, Widget_Info);
   package Option_Vectors is new Ada.Containers.Vectors (Positive, Choice_Option);
   type Widget_List is tagged record
      Widgets : Widget_Vectors.Vector;
      Options : Option_Vectors.Vector;
      First   : Index_Vectors.Vector;   --  first option position of each widget
   end record;
   type Field_List is tagged record
      Fields : Field_Vectors.Vector;
      Items  : Text_Vectors.Vector;
      First  : Index_Vectors.Vector;   --  first item position of each field's value
   end record;

end Pdflib.Forms;
