with Ada.Strings.Wide_Wide_Unbounded;
with Pdflib.Cancellation;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Geometry;
private with Ada.Containers.Vectors;

--  @summary
--  The document's embedded sound and video, listed and decoded on request as
--  inert bytes (SPECIFICATION D54).
--  @description
--  Media come from the annotations of each page, in page and annotation
--  order: a Screen annotation's rendition actions (ISO 32000-2 12.6.4.14 and
--  13.2), a Movie annotation's movie (13.4), a Sound annotation's sound
--  (13.3) and the assets of a RichMedia annotation (Adobe Extension Level 3).
--  Read_Media decodes the embedded data through the ordinary filters and
--  limits and hands the bytes to the caller; what they hold is for the caller
--  to decode. Nothing is played, launched, fetched, written or interpreted.
package Pdflib.Media is

   use Ada.Strings.Wide_Wide_Unbounded;

   --  Which annotation names the media.
   --  @enum Clip A Screen annotation's media clip.
   --  @enum Movie A Movie annotation.
   --  @enum Sound A Sound annotation: samples described by Format.
   --  @enum Rich_Media One asset of a RichMedia annotation.
   type Media_Kind is (Clip, Movie, Sound, Rich_Media);

   --  How a Sound annotation's samples are encoded (/E).
   --  @enum Raw Unsigned values.
   --  @enum Signed Two's complement values.
   --  @enum Mu_Law Mu-law encoded 8-bit samples.
   --  @enum A_Law A-law encoded 8-bit samples.
   type Sound_Encoding is (Raw, Signed, Mu_Law, A_Law);

   --  A Sound annotation's sample format.
   --  @field Rate Samples per second and channel (/R), rounded.
   --  @field Channels Channels, interleaved (/C).
   --  @field Bits Bits per sample (/B).
   --  @field Encoding Sample encoding (/E).
   --  @field Compressed The samples are compressed with a scheme named by /CO, which is not decoded.
   type Sound_Format is record
      Rate       : Natural := 0;
      Channels   : Positive := 1;
      Bits       : Positive := 8;
      Encoding   : Sound_Encoding := Raw;
      Compressed : Boolean := False;
   end record;

   --  One sound or video.
   --  @field Kind Which annotation names it.
   --  @field Name The clip's /N, the file name, the asset's key or the annotation's /T, else empty.
   --  @field Media_Type The stated MIME type (/CT, else the embedded file's /Subtype), else empty.
   --  @field Description The annotation's /Contents, else empty.
   --  @field Page The page of the annotation.
   --  @field Placed Whether Rect holds the annotation's place.
   --  @field Rect The annotation's /Rect in canonical page space.
   --  @field Embedded Whether the data is in the document and Read_Media can decode it.
   --  @field Location The file name or URL of data that is not embedded, else empty.
   --  @field Size The stated size of embedded data, when Size_Known.
   --  @field Size_Known Whether Size was stated.
   --  @field Format The sample format, for Sound.
   type Media_Info is record
      Kind        : Media_Kind := Clip;
      Name        : Unbounded_Wide_Wide_String;
      Media_Type  : Unbounded_Wide_Wide_String;
      Description : Unbounded_Wide_Wide_String;
      Page        : Positive := 1;
      Placed      : Boolean := False;
      Rect        : Geometry.Rectangle;
      Embedded    : Boolean := False;
      Location    : Unbounded_Wide_Wide_String;
      Size        : Byte_Count := 0;
      Size_Known  : Boolean := False;
      Format      : Sound_Format;
   end record;

   --  The most media listed for one document.
   Most_Media : constant := 1_024;

   --  The media of a document, in listing order.
   type Media_List is tagged private;

   --  The number of media.
   --  @param List The list.
   --  @return Its length.
   function Length (List : Media_List) return Natural;

   --  One sound or video.
   --  @param List The list.
   --  @param Index Its position.
   --  @return The entry.
   function Element (List : Media_List; Index : Positive) return Media_Info
   with Pre => Index <= Length (List);

   --  Lists the document's sound and video.
   --  @param Doc An open document.
   --  @param Items The media, in page and annotation order.
   --  @param Messages Diagnostics.
   --  @param Result Success, IO_Error, Resource_Limit_Exceeded (more than
   --  Most_Media, or an entry budget), Cancelled or Invalid_State.
   --  @param Cancel Optional cancellation.
   procedure Get_Media
     (Doc      : Documents.Document;
      Items    : out Media_List;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   with Pre => Doc.Is_Open;

   --  Decodes one entry's embedded data and hands it to Emit in order, in parts.
   --  @param Doc An open document.
   --  @param Index The entry's position in Get_Media's list.
   --  @param Emit Receives the bytes.
   --  @param Messages Diagnostics.
   --  @param Result Success, Invalid_Argument (no such entry, or not
   --  Embedded), Unsupported_Feature (a filter that is not decoded),
   --  Invalid_Document, IO_Error, Resource_Limit_Exceeded (decoded size over
   --  the profile's Decoded_Stream_Bytes), Cancelled or Invalid_State.
   --  @param Cancel Optional cancellation.
   procedure Read_Media
     (Doc      : Documents.Document;
      Index    : Positive;
      Emit     : not null access procedure (Data : Byte_Array);
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   with Pre => Doc.Is_Open;

private

   package Info_Vectors is new Ada.Containers.Vectors (Positive, Media_Info);

   type Media_List is tagged record
      Items : Info_Vectors.Vector;
   end record;

end Pdflib.Media;
