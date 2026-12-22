with Ada.Strings.Wide_Wide_Unbounded;
with Pdflib.Diagnostics;
with Pdflib.Documents;

package Pdflib.Metadata is

   use Ada.Strings.Wide_Wide_Unbounded;

   --  @summary
   --  Document information dictionary, dates, raw XMP bytes and version.
   --
   --  @description
   --  Metadata is untrusted text: callers that display it must escape it for
   --  their medium. Text strings are decoded to Unicode (PDFDocEncoding,
   --  UTF-16BE with BOM, or UTF-8 with BOM); a value with undecodable bytes is
   --  returned with replacement characters and Valid set to False. Dates are
   --  parsed into fields; components that are absent are reported as absent
   --  (Precision, Zone), never invented. The XMP packet is returned as raw,
   --  bounded bytes; it is never parsed as XML, so no entity, DTD or external
   --  reference is ever processed. None of these queries parses page content.

   --  The encoding a text string was decoded from.
   --  @enum PDF_Doc PDFDocEncoding.
   --  @enum UTF_16BE UTF-16BE with byte-order mark.
   --  @enum UTF_8 UTF-8 with byte-order mark (PDF 2.0).
   type Text_Encoding is (PDF_Doc, UTF_16BE, UTF_8);

   --  A decoded PDF text string.
   --  @field Present Whether the entry exists and is a string.
   --  @field Valid Whether every byte decoded without replacement.
   --  @field Encoding The detected encoding.
   --  @field Text The decoded text.
   type Text_Value is record
      Present  : Boolean := False;
      Valid    : Boolean := True;
      Encoding : Text_Encoding := PDF_Doc;
      Text     : Unbounded_Wide_Wide_String;
   end record;

   --  Decodes raw text-string bytes.
   --  @param Raw The bytes of a PDF string.
   --  @return The decoded value (Present is True).
   function Decode_Text (Raw : Byte_Array) return Text_Value;

   --  Most precise component present in a date.
   --  @enum Years Only the year.
   --  @enum Months Year and month.
   --  @enum Days Down to the day.
   --  @enum Hours Down to the hour.
   --  @enum Minutes Down to the minute.
   --  @enum Seconds Down to the second.
   type Date_Precision is (Years, Months, Days, Hours, Minutes, Seconds);

   --  The time-zone information of a date.
   --  @enum Unspecified No time-zone information (local time unknown).
   --  @enum Universal "Z": UT.
   --  @enum Offset Signed offset from UT in Offset_Minutes.
   type Zone_Kind is (Unspecified, Universal, Offset);

   --  A parsed PDF date; absent components keep their defaults.
   --  @field Present Whether the entry exists.
   --  @field Valid Whether it follows the PDF date syntax with valid ranges.
   --  @field Raw The decoded text of the entry.
   --  @field Year Year (0 .. 9999).
   --  @field Month Month when Precision >= Months, else 1.
   --  @field Day Day when Precision >= Days, else 1.
   --  @field Hour Hour when Precision >= Hours, else 0.
   --  @field Minute Minute when Precision >= Minutes, else 0.
   --  @field Second Second when Precision = Seconds, else 0.
   --  @field Precision Most precise component present.
   --  @field Zone Time-zone kind.
   --  @field Offset_Minutes Offset from UT when Zone = Offset.
   type Date_Value is record
      Present        : Boolean := False;
      Valid          : Boolean := False;
      Raw            : Unbounded_Wide_Wide_String;
      Year           : Natural range 0 .. 9_999 := 0;
      Month          : Positive range 1 .. 12 := 1;
      Day            : Positive range 1 .. 31 := 1;
      Hour           : Natural range 0 .. 23 := 0;
      Minute         : Natural range 0 .. 59 := 0;
      Second         : Natural range 0 .. 59 := 0;
      Precision      : Date_Precision := Years;
      Zone           : Zone_Kind := Unspecified;
      Offset_Minutes : Integer range -1_439 .. 1_439 := 0;
   end record;

   --  Parses "D:YYYYMMDDHHmmSSOHH'mm'" with every component after the year
   --  optional, in order; the "D:" prefix and the final apostrophe may be
   --  omitted.
   --  @param Text The decoded date text.
   --  @return The parsed date (Present is True; Valid tells whether it parsed).
   function Parse_Date (Text : Wide_Wide_String) return Date_Value;

   --  /Trapped: absent, the names True/False/Unknown, or another value.
   --  @enum Absent No /Trapped entry.
   --  @enum Trapped The name True (or the boolean true).
   --  @enum Not_Trapped The name False (or the boolean false).
   --  @enum Unknown The name Unknown.
   --  @enum Invalid Any other value.
   type Trapped_Value is (Absent, Trapped, Not_Trapped, Unknown, Invalid);

   --  The text entries of the document information dictionary.
   --  @enum Title /Title.
   --  @enum Author /Author.
   --  @enum Subject /Subject.
   --  @enum Keywords /Keywords.
   --  @enum Creator /Creator (the application that made the original).
   --  @enum Producer /Producer (the application that wrote the PDF).
   type Info_Key is (Title, Author, Subject, Keywords, Creator, Producer);

   --  The text entries, one value per key (Present is False when absent or not a string).
   type Info_Texts is array (Info_Key) of Text_Value;

   --  The values of the document information dictionary.
   --  @field Texts The text entries.
   --  @field Creation_Date /CreationDate.
   --  @field Modification_Date /ModDate.
   --  @field Trapped /Trapped.
   type Document_Info is record
      Texts             : Info_Texts;
      Creation_Date     : Date_Value;
      Modification_Date : Date_Value;
      Trapped           : Trapped_Value := Absent;
   end record;

   --  Reads the trailer's /Info dictionary. A missing dictionary gives an
   --  empty Info; entries of the wrong type are absent with a warning.
   --  @param Doc An open document.
   --  @param Info The values.
   --  @param Messages Diagnostics of this call.
   --  @param Result Success, Invalid_Document (Info unresolvable),
   --  Resource_Limit_Exceeded or Invalid_State.
   procedure Get_Info
     (Doc      : Documents.Document;
      Info     : out Document_Info;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status)
   with Pre => Doc.Is_Open;

   --  The catalog's /Metadata stream bytes, decoded but not interpreted.
   --  @param Doc An open document.
   --  @param Present Whether the catalog has a /Metadata stream.
   --  @param Result Success (also when absent), Invalid_Document,
   --  Unsupported_Feature (a filter outside the supported set) or
   --  Resource_Limit_Exceeded (larger than Decoded_Stream_Bytes).
   --  @return The bytes (empty unless Present and Success).
   function XMP (Doc : Documents.Document; Present : out Boolean; Result : out Status) return Byte_Array
   with Pre => Doc.Is_Open;

   --  A PDF version number, such as 1.7 or 2.0.
   --  @field Major Major version.
   --  @field Minor Minor version.
   type Pdf_Version is record
      Major : Natural := 1;
      Minor : Natural := 0;
   end record;

   --  The later of the header version and the catalog's /Version name.
   --  @param Doc An open document.
   --  @return The effective version.
   function Effective_Version (Doc : Documents.Document) return Pdf_Version
   with Pre => Doc.Is_Open;

end Pdflib.Metadata;
