with Pdflib.Cancellation;
with Ada.Strings.Wide_Wide_Unbounded;
with Pdflib.Diagnostics;
with Pdflib.Documents;
private with Ada.Containers.Vectors;

--  @summary
--  The interactive form's field hierarchy and stored values (read only).
--
--  @description
--  Fields are read as inert data: nothing is filled, calculated, formatted,
--  validated, submitted or reset, XFA is never interpreted, and widget
--  appearances are only those stored in the file (painted by
--  Display_Lists.Build). Values of password text fields are withheld.
--  Signature fields report whether a signature value is present; pdflib
--  never verifies signatures, so no field is ever reported as validly
--  signed. The tree is bounded by Outline_Depth and Navigation_Entries and
--  a field reached twice is skipped with an Object_Cycle warning.
package Pdflib.Forms is

   use Ada.Strings.Wide_Wide_Unbounded;

   --  @value No_Type No /FT (a pure container field).
   --  @value Button Check boxes, radio buttons and push buttons (/Btn).
   --  @value Text Text fields (/Tx).
   --  @value Choice List and combo boxes (/Ch).
   --  @value Signature Signature fields (/Sig).
   type Field_Kind is (No_Type, Button, Text, Choice, Signature);

   --  @value No_Value Absent.
   --  @value Text_Value A text string.
   --  @value Name_Value A name (button states), as Latin-1 text.
   --  @value List_Value An array of strings (multiple selection).
   --  @value Withheld Present but not disclosed (password field).
   --  @value Other_Value Another object (for example a signature dictionary
   --  or a rich-text stream), not returned.
   type Value_Kind is (No_Value, Text_Value, Name_Value, List_Value, Withheld, Other_Value);

   --  @field Kind The kind of value.
   --  @field Text The text (Text_Value, Name_Value).
   --  @field Items Number of list items (List_Value; read with Value_Item).
   type Field_Value is record
      Kind  : Value_Kind := No_Value;
      Text  : Unbounded_Wide_Wide_String;
      Items : Natural := 0;
   end record;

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
   --  @field Signed Signature field with a signature value (never verified).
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

   --  @field Present Whether the catalog has /AcroForm.
   --  @field Need_Appearances /NeedAppearances is true: stored appearances
   --  may be out of date; missing ones are reported, never generated.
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

   --  @param List The fields.
   --  @return Number of fields.
   function Length (List : Field_List) return Natural;

   --  @param List The fields.
   --  @param Index 1-based position.
   --  @return The field.
   function Element (List : Field_List; Index : Positive) return Field_Info
   with Pre => Index <= Length (List);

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

private

   package Field_Vectors is new Ada.Containers.Vectors (Positive, Field_Info);
   package Text_Vectors is new Ada.Containers.Vectors (Positive, Unbounded_Wide_Wide_String);
   package Index_Vectors is new Ada.Containers.Vectors (Positive, Natural);

   type Field_List is tagged record
      Fields : Field_Vectors.Vector;
      Items  : Text_Vectors.Vector;
      First  : Index_Vectors.Vector;   --  first item position of each field's value
   end record;

end Pdflib.Forms;
