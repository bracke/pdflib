with Pdflib.Cancellation;
with Ada.Strings.Unbounded;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Metadata;
private with Ada.Containers.Vectors;

package Pdflib.Annotations is

   use Ada.Strings.Unbounded;

   --  @summary
   --  The annotations of a page as inert, bounded values.
   --
   --  @description
   --  Annotation text (Contents, NM, T) is untrusted and returned decoded but
   --  uninterpreted. Actions and additional actions are reported, never run.
   --  Appearances are painted by Display_Lists.Build (normal appearance only,
   --  selected by /AS); this package describes them. A page reads at most
   --  Navigation_Entries annotations.

   --  The annotation subtype (/Subtype).
   --  Subtypes recognized by name; others are Other_Kind with Subtype_Name.
   --  @enum Text /Text.
   --  @enum Link /Link.
   --  @enum Free_Text /FreeText.
   --  @enum Line /Line.
   --  @enum Square /Square.
   --  @enum Circle /Circle.
   --  @enum Polygon /Polygon.
   --  @enum Poly_Line /PolyLine.
   --  @enum Highlight /Highlight.
   --  @enum Underline /Underline.
   --  @enum Squiggly /Squiggly.
   --  @enum Strike_Out /StrikeOut.
   --  @enum Caret /Caret.
   --  @enum Stamp /Stamp.
   --  @enum Ink /Ink.
   --  @enum Popup /Popup.
   --  @enum File_Attachment /FileAttachment.
   --  @enum Widget /Widget.
   --  @enum Redact /Redact.
   --  @enum Other_Kind Any other or missing subtype; see Subtype_Name.
   type Annotation_Kind is
     (Text, Link, Free_Text, Line, Square, Circle, Polygon, Poly_Line, Highlight, Underline, Squiggly,
      Strike_Out, Caret, Stamp, Ink, Popup, File_Attachment, Widget, Redact, Other_Kind);

   --  Annotation flags (/F, ISO 32000-2 12.5.3).
   --  @field Invisible Bit 1.
   --  @field Hidden Bit 2.
   --  @field Print Bit 3.
   --  @field No_Zoom Bit 4.
   --  @field No_Rotate Bit 5.
   --  @field No_View Bit 6.
   --  @field Read_Only Bit 7.
   --  @field Locked Bit 8.
   --  @field Toggle_No_View Bit 9.
   --  @field Locked_Contents Bit 10.
   type Annotation_Flags is record
      Invisible       : Boolean := False;
      Hidden          : Boolean := False;
      Print           : Boolean := False;
      No_Zoom         : Boolean := False;
      No_Rotate       : Boolean := False;
      No_View         : Boolean := False;
      Read_Only       : Boolean := False;
      Locked          : Boolean := False;
      Toggle_No_View  : Boolean := False;
      Locked_Contents : Boolean := False;
   end record;

   --  One annotation of a page, as inert data.
   --  @field Position Position in the page's /Annots, from 1.
   --  @field Kind The subtype.
   --  @field Subtype_Name The /Subtype name (Latin-1 bytes).
   --  @field Rect The annotation rectangle in canonical page space.
   --  @field Flags The flags.
   --  @field Contents /Contents text.
   --  @field Name /NM text.
   --  @field Author /T text (markup annotations).
   --  @field Modified /M date.
   --  @field Has_Appearance Whether a normal appearance stream exists for
   --  the current state.
   --  @field Appearance_State /AS name, empty when absent.
   --  @field Has_Actions Whether /A or /AA is present (never run).
   --  @field Optional Whether the annotation has /OC.
   type Annotation_Info is record
      Position         : Positive := 1;
      Kind             : Annotation_Kind := Other_Kind;
      Subtype_Name     : Unbounded_String;
      Rect             : Geometry.Rectangle := ((0.0, 0.0), (0.0, 0.0));
      Flags            : Annotation_Flags;
      Contents         : Metadata.Text_Value;
      Name             : Metadata.Text_Value;
      Author           : Metadata.Text_Value;
      Modified         : Metadata.Date_Value;
      Has_Appearance   : Boolean := False;
      Appearance_State : Unbounded_String;
      Has_Actions      : Boolean := False;
      Optional         : Boolean := False;
   end record;

   --  The annotations of a page in /Annots order.
   type Annotation_List is tagged private;

   --  The number of annotations.
   --  @param List The annotations.
   --  @return Number of annotations.
   function Length (List : Annotation_List) return Natural;

   --  One annotation of the list.
   --  @param List The annotations.
   --  @param Index 1-based position in the list.
   --  @return The annotation.
   function Element (List : Annotation_List; Index : Positive) return Annotation_Info
   with Pre => Index <= Length (List);

   --  Reads a page's annotations. Entries that are not dictionaries, or
   --  whose /Rect is not 4 bounded numbers, are skipped with a warning.
   --  File attachments add Attachment_Present (the file is never read);
   --  actions add Active_Content_Present.
   --  @param Doc An open document.
   --  @param Page 1-based page number.
   --  @param Items The annotations.
   --  @param Messages Diagnostics of this call.
   --  @param Result Success, Invalid_Argument, Invalid_Document,
   --  Resource_Limit_Exceeded or Invalid_State.
   --  @param Cancel Optional cancellation token.
   procedure Get_Annotations
     (Doc      : Documents.Document;
      Page     : Positive;
      Items    : out Annotation_List;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   with Pre => Doc.Is_Open;

private

   package Info_Vectors is new Ada.Containers.Vectors (Positive, Annotation_Info);

   type Annotation_List is tagged record
      Items : Info_Vectors.Vector;
   end record;

end Pdflib.Annotations;
