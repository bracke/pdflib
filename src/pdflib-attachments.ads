with Ada.Strings.Wide_Wide_Unbounded;
with Pdflib.Cancellation;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Metadata;
private with Ada.Containers.Vectors;

package Pdflib.Attachments is

   use Ada.Strings.Wide_Wide_Unbounded;

   --  @summary
   --  The document's attached files (ISO 32000-2 7.11), listed and decoded
   --  on request as inert bytes (SPECIFICATION D43).
   --
   --  @description
   --  Attachments come from the /EmbeddedFiles name tree, the catalog's /AF
   --  associated files and FileAttachment annotations, in that order; a file
   --  specification reached twice is listed once. Read_Attachment decodes the
   --  embedded file stream through the ordinary filters and limits and hands
   --  the bytes to the caller. Nothing is opened, launched, written or
   --  interpreted, and the stored /CheckSum is not trusted as proof of anything.

   --  Where an attachment is referred to.
   --  @enum Document_Files The /EmbeddedFiles name tree.
   --  @enum Associated_File The catalog's /AF array.
   --  @enum Page_Annotation A FileAttachment annotation on a page.
   type Attachment_Source is (Document_Files, Associated_File, Page_Annotation);

   --  One attached file.
   --  @field Name The file name: /UF, else /F, else the name-tree key.
   --  @field Description /Desc, else an annotation's /Contents.
   --  @field Media_Type The embedded stream's /Subtype, such as text/plain, or empty.
   --  @field Size The /Params /Size, when Size_Known.
   --  @field Size_Known Whether /Params /Size is a non-negative integer.
   --  @field Modified /Params /ModDate.
   --  @field Source Where it is referred to.
   --  @field Page The page of an annotation, else 0.
   --  @field Placed Whether Rect holds the annotation's /Rect.
   --  @field Rect The annotation's /Rect in the page's canonical space, when Placed.
   --  @field Embedded Whether the file's bytes are in the document (/EF), so it can be read.
   type Attachment_Info is record
      Name        : Unbounded_Wide_Wide_String;
      Description : Unbounded_Wide_Wide_String;
      Media_Type  : Unbounded_Wide_Wide_String;
      Size        : Byte_Count := 0;
      Size_Known  : Boolean := False;
      Modified    : Metadata.Date_Value;
      Source      : Attachment_Source := Document_Files;
      Page        : Natural := 0;
      Placed      : Boolean := False;
      Rect        : Geometry.Rectangle;
      Embedded    : Boolean := False;
   end record;

   --  The most attachments listed for one document.
   Most_Attachments : constant := 1_024;

   --  The attachments of a document, in listing order.
   type Attachment_List is tagged private;

   --  The number of attachments.
   --  @param List The attachments.
   --  @return Number of attachments.
   function Length (List : Attachment_List) return Natural;

   --  One attachment.
   --  @param List The attachments.
   --  @param Index 1-based position.
   --  @return The attachment.
   function Element (List : Attachment_List; Index : Positive) return Attachment_Info
   with Pre => Index <= Length (List);

   --  Lists the document's attachments.
   --  @param Doc An open document.
   --  @param Attachments The attachments, at most Most_Attachments.
   --  @param Messages Diagnostics of this call.
   --  @param Result Success (also without attachments), Invalid_Document,
   --  IO_Error, Resource_Limit_Exceeded (more than Most_Attachments, or an
   --  entry budget), Cancelled or Invalid_State.
   --  @param Cancel Optional cancellation token.
   procedure Get_Attachments
     (Doc         : Documents.Document;
      Attachments : out Attachment_List;
      Messages    : out Diagnostics.Diagnostic_List;
      Result      : out Status;
      Cancel      : Cancellation.Token_Access := null)
   with Pre => Doc.Is_Open;

   --  Decodes one attachment's bytes and hands them to Emit in order, in parts.
   --  @param Doc An open document.
   --  @param Index Position in the order of Get_Attachments.
   --  @param Emit Receives the decoded bytes.
   --  @param Messages Diagnostics of this call.
   --  @param Result Success, Invalid_Argument (no such attachment, or not
   --  Embedded), Unsupported_Feature (a filter that is not decoded),
   --  Invalid_Document, IO_Error, Resource_Limit_Exceeded (decoded size over
   --  the profile's Decoded_Stream_Bytes), Cancelled or Invalid_State.
   --  @param Cancel Optional cancellation token.
   procedure Read_Attachment
     (Doc      : Documents.Document;
      Index    : Positive;
      Emit     : not null access procedure (Data : Byte_Array);
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   with Pre => Doc.Is_Open;

private

   package Info_Vectors is new Ada.Containers.Vectors (Positive, Attachment_Info);

   type Attachment_List is tagged record
      Items : Info_Vectors.Vector;
   end record;

end Pdflib.Attachments;
