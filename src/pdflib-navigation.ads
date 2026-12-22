with Pdflib.Cancellation;
with Ada.Strings.Unbounded;
with Ada.Strings.Wide_Wide_Unbounded;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Metadata;
private with Ada.Containers.Vectors;

package Pdflib.Navigation is

   use Ada.Strings.Unbounded;
   use Ada.Strings.Wide_Wide_Unbounded;

   --  @summary
   --  Destinations, outlines, page labels, links and the document's active
   --  content, as inert values.
   --
   --  @description
   --  Nothing here performs an action. Internal GoTo destinations are
   --  resolved to a page and typed view; URI actions are returned as their
   --  raw, inert bytes (never normalized, resolved or opened); every other
   --  action (JavaScript, Launch, GoToR, GoToE, SubmitForm, ImportData,
   --  Rendition, Sound, Movie, ResetForm, Named and others) is reported by its
   --  name as Ignored_Action, and /Next chains are never followed. A
   --  malformed destination yields an invalid value with a Destination_Invalid
   --  warning; it never affects page rendering.
   --
   --  Geometry is in canonical page space (Pdflib.Pages). A destination keeps
   --  its raw coordinates (default user space of the target page) and the
   --  target page's To_Canonical matrix, and gives canonical values where they
   --  are fully determined. Every query reads at most Navigation_Entries
   --  entries (tree nodes, items, links); trees deeper than Outline_Depth and
   --  cycles are rejected.

   --  Destination view modes (ISO 32000-2 12.3.2.2).
   --  @enum XYZ /XYZ: position Left, Top with Zoom.
   --  @enum Fit /Fit: the whole page.
   --  @enum Fit_H /FitH: the page's width, Top at the window's top.
   --  @enum Fit_V /FitV: the page's height, Left at the window's left.
   --  @enum Fit_R /FitR: the rectangle Left, Bottom, Right, Top.
   --  @enum Fit_B /FitB: the page content's bounding box.
   --  @enum Fit_BH /FitBH: the bounding box's width, Top at the window's top.
   --  @enum Fit_BV /FitBV: the bounding box's height, Left at the window's left.
   type Fit_Mode is (XYZ, Fit, Fit_H, Fit_V, Fit_R, Fit_B, Fit_BH, Fit_BV);

   --  A destination parameter that may be null.
   --  @field Present Whether the value is given (not null).
   --  @field Value The value.
   type Optional_Number is record
      Present : Boolean := False;
      Value   : Long_Float := 0.0;
   end record;

   --  A resolved destination: target page and view.
   --  @field Valid Whether the destination is well formed and its page exists.
   --  @field Page Target page, 1-based (0 when not Valid).
   --  @field Mode The view mode.
   --  @field Left Left coordinate (XYZ, FitV, FitBV, FitR), default user space.
   --  @field Top Top coordinate (XYZ, FitH, FitBH, FitR).
   --  @field Right Right coordinate (FitR).
   --  @field Bottom Bottom coordinate (FitR).
   --  @field Zoom Zoom factor (XYZ); absent or 0 means unchanged.
   --  @field To_Canonical The target page's default user space to canonical space.
   --  @field Has_Point Whether Point is given (XYZ with Left and Top).
   --  @field Point Canonical position of (Left, Top).
   --  @field Has_Box Whether Box is given (FitR).
   --  @field Box Canonical rectangle of FitR.
   --  @field Named Whether the destination was given by name.
   --  @field Name The name's raw bytes, as Latin-1 characters (inert).
   type Destination is record
      Valid        : Boolean := False;
      Page         : Natural := 0;
      Mode         : Fit_Mode := Fit;
      Left         : Optional_Number;
      Top          : Optional_Number;
      Right        : Optional_Number;
      Bottom       : Optional_Number;
      Zoom         : Optional_Number;
      To_Canonical : Geometry.Matrix := Geometry.Identity;
      Has_Point    : Boolean := False;
      Point        : Geometry.Point := (0.0, 0.0);
      Has_Box      : Boolean := False;
      Box          : Geometry.Rectangle := ((0.0, 0.0), (0.0, 0.0));
      Named        : Boolean := False;
      Name         : Unbounded_String;
   end record;

   --  What a link or outline item leads to.
   --  @enum No_Target Nothing to go to.
   --  @enum Internal_Destination A destination in this document.
   --  @enum External_URI A URI action: inert bytes in URI.
   --  @enum Ignored_Action Any other action, named in Action; never run.
   type Target_Kind is (No_Target, Internal_Destination, External_URI, Ignored_Action);

   --  The target of a link or outline item, as inert data.
   --  @field Kind The kind of target.
   --  @field Destination The destination (Internal_Destination).
   --  @field URI Raw URI bytes as Latin-1 characters (External_URI), at most
   --  Token_Bytes long; never normalized or resolved.
   --  @field URI_Is_ASCII Whether every URI byte is printable 7-bit ASCII.
   --  @field Action The action type name (Ignored_Action), e.g. "JavaScript".
   type Link_Target is record
      Kind         : Target_Kind := No_Target;
      Destination  : Navigation.Destination;
      URI          : Unbounded_String;
      URI_Is_ASCII : Boolean := True;
      Action       : Unbounded_String;
   end record;

   --  Looks up a named destination (catalog /Dests by name, then the
   --  /Names /Dests tree by string).
   --  @param Doc An open document.
   --  @param Name The destination name's bytes.
   --  @param Target The destination (Valid False when absent or malformed).
   --  @param Messages Diagnostics of this call.
   --  @param Result Success (also when not found), Invalid_Document (tree
   --  malformed), Resource_Limit_Exceeded or Invalid_State.
   --  @param Cancel Optional cancellation token.
   procedure Find_Destination
     (Doc      : Documents.Document;
      Name     : Byte_Array;
      Target   : out Destination;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   with Pre => Doc.Is_Open;

   --  One item of the document outline.
   --  @field Level Depth in the outline, 1 for top-level items.
   --  @field Title The item's title (untrusted text).
   --  @field Open Whether the item is shown open (positive /Count).
   --  @field Children Number of direct children read.
   --  @field Target Its destination or action.
   --  @field Italic Style flag bit 1.
   --  @field Bold Style flag bit 2.
   type Outline_Item is record
      Level    : Positive := 1;
      Title    : Metadata.Text_Value;
      Open     : Boolean := False;
      Children : Natural := 0;
      Target   : Link_Target;
      Italic   : Boolean := False;
      Bold     : Boolean := False;
   end record;

   --  The outline in document order (depth first), at most
   --  Navigation_Entries items.
   type Outline_List is tagged private;

   --  The number of outline items.
   --  @param List The outline.
   --  @return Number of items.
   function Length (List : Outline_List) return Natural;

   --  One outline item.
   --  @param List The outline.
   --  @param Index 1-based item position.
   --  @return The item.
   function Element (List : Outline_List; Index : Positive) return Outline_Item
   with Pre => Index <= Length (List);

   --  Reads the document outline. Items whose references are missing are
   --  skipped with a warning; a sibling or child chain that loops is cut at
   --  the first repeated item with an Object_Cycle warning.
   --  @param Doc An open document.
   --  @param Items The items.
   --  @param Messages Diagnostics of this call.
   --  @param Result Success (also without outline), Invalid_Document,
   --  Resource_Limit_Exceeded or Invalid_State.
   --  @param Cancel Optional cancellation token.
   procedure Get_Outline
     (Doc      : Documents.Document;
      Items    : out Outline_List;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   with Pre => Doc.Is_Open;

   --  The page label of a page (/PageLabels): prefix and number in the
   --  range's style (decimal, upper or lower Roman, upper or lower letters).
   --  @param Doc An open document.
   --  @param Page 1-based page number.
   --  @param Label The label; empty when Has_Label is False.
   --  @param Has_Label Whether a label range covers the page (callers fall
   --  back to the page number otherwise).
   --  @param Messages Diagnostics of this call.
   --  @param Result Success, Invalid_Argument (page out of range),
   --  Invalid_Document (malformed number tree), Resource_Limit_Exceeded
   --  (label longer than Token_Bytes) or Invalid_State.
   --  @param Cancel Optional cancellation token.
   procedure Get_Page_Label
     (Doc       : Documents.Document;
      Page      : Positive;
      Label     : out Unbounded_Wide_Wide_String;
      Has_Label : out Boolean;
      Messages  : out Diagnostics.Diagnostic_List;
      Result    : out Status;
      Cancel    : Cancellation.Token_Access := null)
   with Pre => Doc.Is_Open;

   --  A quadrilateral in canonical page space (QuadPoints order).
   type Quad is array (1 .. 4) of Geometry.Point;

   --  One Link annotation of a page.
   --  @field Annotation Position of the Link annotation in the page's /Annots.
   --  @field Rect The link rectangle in canonical page space.
   --  @field Quad_Count Number of valid quadrilaterals (0: use Rect).
   --  @field Target The link's destination or action.
   type Link is record
      Annotation : Positive := 1;
      Rect       : Geometry.Rectangle := ((0.0, 0.0), (0.0, 0.0));
      Quad_Count : Natural := 0;
      Target     : Link_Target;
   end record;

   --  The links of a page in /Annots order.
   type Link_List is tagged private;

   --  The number of links.
   --  @param List The links.
   --  @return Number of links.
   function Length (List : Link_List) return Natural;

   --  One link of the list.
   --  @param List The links.
   --  @param Index 1-based link position.
   --  @return The link.
   function Element (List : Link_List; Index : Positive) return Link
   with Pre => Index <= Length (List);

   --  One /QuadPoints quadrilateral of a link.
   --  @param List The links.
   --  @param Index 1-based link position.
   --  @param Position 1-based quadrilateral of that link.
   --  @return The quadrilateral.
   function Element_Quad (List : Link_List; Index : Positive; Position : Positive) return Quad
   with Pre => Index <= Length (List) and then Position <= Element (List, Index).Quad_Count;

   --  Reads the Link annotations of a page. /QuadPoints are used when they
   --  hold a multiple of 8 numbers, otherwise ignored with a warning.
   --  @param Doc An open document.
   --  @param Page 1-based page number.
   --  @param Links The links.
   --  @param Messages Diagnostics of this call.
   --  @param Result Success, Invalid_Argument, Invalid_Document,
   --  Resource_Limit_Exceeded or Invalid_State.
   --  @param Cancel Optional cancellation token.
   procedure Get_Links
     (Doc      : Documents.Document;
      Page     : Positive;
      Links    : out Link_List;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   with Pre => Doc.Is_Open;

   --  Document-level features that pdflib recognizes and never runs.
   --  @field Open_Action The catalog's /OpenAction (a destination or an action).
   --  @field Document_Actions The catalog has additional actions (/AA).
   --  @field JavaScript The name dictionary has a /JavaScript tree.
   --  @field Embedded_Files The document has embedded files (/EmbeddedFiles or /AF).
   --  @field XFA The interactive form has an /XFA entry.
   --  @field Signatures The interactive form declares signatures (/SigFlags).
   --  @field Optional_Content The catalog has /OCProperties.
   --  @field Outline The catalog has an outline.
   --  @field Page_Labels The catalog has page labels.
   type Document_Features is record
      Open_Action      : Link_Target;
      Document_Actions : Boolean := False;
      JavaScript       : Boolean := False;
      Embedded_Files   : Boolean := False;
      XFA              : Boolean := False;
      Signatures       : Boolean := False;
      Optional_Content : Boolean := False;
      Outline          : Boolean := False;
      Page_Labels      : Boolean := False;
   end record;

   --  Reports the document's active and inert features. Active content
   --  adds Active_Content_Present (and the Active_Content_Ignored flag),
   --  embedded files Attachment_Present; none of it is executed or read.
   --  @param Doc An open document.
   --  @param Features The features.
   --  @param Messages Diagnostics of this call.
   --  @param Result Success, Invalid_Document, Resource_Limit_Exceeded or Invalid_State.
   --  @param Cancel Optional cancellation token.
   procedure Get_Features
     (Doc      : Documents.Document;
      Features : out Document_Features;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   with Pre => Doc.Is_Open;

private

   package Outline_Vectors is new Ada.Containers.Vectors (Positive, Outline_Item);
   package Link_Vectors is new Ada.Containers.Vectors (Positive, Link);
   package Quad_Vectors is new Ada.Containers.Vectors (Positive, Quad);

   type Outline_List is tagged record
      Items : Outline_Vectors.Vector;
   end record;

   package Index_Vectors is new Ada.Containers.Vectors (Positive, Positive);

   --  @field Links The links.
   --  @field Quads Quadrilaterals of all links, in link order.
   --  @field First Position in Quads of each link's first quadrilateral.
   type Link_List is tagged record
      Links : Link_Vectors.Vector;
      Quads : Quad_Vectors.Vector;
      First : Index_Vectors.Vector;
   end record;

end Pdflib.Navigation;
