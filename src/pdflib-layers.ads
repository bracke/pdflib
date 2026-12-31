with Ada.Strings.Wide_Wide_Unbounded;
with Pdflib.Cancellation;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Optional_Content;
private with Ada.Containers.Vectors;

package Pdflib.Layers is

   use Ada.Strings.Wide_Wide_Unbounded;

   --  @summary
   --  The document's layers (optional content groups, ISO 32000-2 8.11.4),
   --  listed as its default configuration presents them (SPECIFICATION D69).
   --
   --  @description
   --  The list follows the default configuration's /Order: each group at
   --  its nesting level, and a label (a text string that opens a sub-array)
   --  as an entry without a group. A group may appear more than once. When
   --  /Order is absent every group of /OCProperties /OCGs is listed, at
   --  level 0, in that order; groups /Order leaves out are not presented, as
   --  ISO 32000-2 says. Each entry tells its state in the default
   --  configuration (BaseState, ON, OFF), whether /Locked keeps the user
   --  from changing it, and which /RBGroups radio group, if any, it belongs
   --  to. Usage application (/AS) is not applied to these states: pass the
   --  user's choices to Display_Lists.Build as Optional_Content.Layer_Choices
   --  to show or hide a layer.

   --  One entry of the layer list.
   --  @field Layer The group, or 0 for a label.
   --  @field Name The group's /Name, or the label's text.
   --  @field Level Its nesting in /Order; 0 is the top.
   --  @field Initially_On Its state in the default configuration (a label: True).
   --  @field Locked Whether /Locked lists it.
   --  @field Radio_Group The 1-based /RBGroups entry that lists it first, or 0.
   type Layer_Info is record
      Layer        : Optional_Content.Layer_Id := 0;
      Name         : Unbounded_Wide_Wide_String;
      Level        : Natural := 0;
      Initially_On : Boolean := True;
      Locked       : Boolean := False;
      Radio_Group  : Natural := 0;
   end record;

   --  The most entries listed for one document.
   Most_Layers : constant := 1_024;

   --  The deepest nesting of /Order read.
   Max_Order_Depth : constant := 32;

   --  The layers of a document, in presentation order.
   type Layer_List is tagged private;

   --  The number of entries.
   --  @param List The layers.
   --  @return Number of entries.
   function Length (List : Layer_List) return Natural;

   --  One entry.
   --  @param List The layers.
   --  @param Index 1-based position.
   --  @return The entry.
   function Element (List : Layer_List; Index : Positive) return Layer_Info
   with Pre => Index <= Length (List);

   --  Lists the document's layers.
   --  @param Doc An open document.
   --  @param Layers The entries, at most Most_Layers; none without /OCProperties.
   --  @param Messages Diagnostics of this call.
   --  @param Result Success (also without layers), Invalid_Document (a
   --  malformed /OCProperties, /Order deeper than Max_Order_Depth), IO_Error,
   --  Resource_Limit_Exceeded (more than Most_Layers entries, or a budget),
   --  Cancelled or Invalid_State.
   --  @param Cancel Optional cancellation token.
   procedure Get_Layers
     (Doc      : Documents.Document;
      Layers   : out Layer_List;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   with Pre => Doc.Is_Open;

private

   package Info_Vectors is new Ada.Containers.Vectors (Positive, Layer_Info);

   type Layer_List is tagged record
      Items : Info_Vectors.Vector;
   end record;

end Pdflib.Layers;
