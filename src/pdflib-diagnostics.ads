--  @summary
--  Machine-readable diagnostics: stable codes, severity, locations, bounded
--  arguments and quality flags.
--
--  @description
--  A Diagnostic_List belongs to one operation. It keeps at most a configured
--  number of entries, always retains the first error (the primary failure)
--  and counts suppressed entries. Diagnostics never contain document strings,
--  passwords, paths or URI text; arguments are bounded integers. Presenting a
--  diagnostic in a human language is a consumer concern: Identifier gives a
--  stable key such as "pdf.syntax.xref_bad_offset".

private with Ada.Containers.Vectors;

package Pdflib.Diagnostics
  with Preelaborate
is

   --  How serious a diagnostic is.
   --  @enum Information A fact about the document, not a problem.
   --  @enum Warning Supported semantics were preserved but something was unusual or approximated.
   --  @enum Error The operation could not complete with full semantics.
   type Severity is (Information, Warning, Error);

   --  Stable diagnostic codes. New codes are only appended. Identifier groups
   --  them as general (No_Code .. Internal_Consistency), source
   --  (Source_Open_Failed .. Source_Too_Large), syntax (Header_Missing ..
   --  External_Stream_Rejected), filter (Filter_Unknown ..
   --  Filter_Trailing_Data), content (Catalog_Invalid .. Feature_Unsupported),
   --  graphics (Font_Invalid .. Transparency_Unsupported), navigation
   --  (Text_Unmapped .. Optional_Content_Unsupported), active
   --  (Active_Content_Present .. Signature_Present) and repair
   --  (Xref_Reconstructed .. Duplicate_Key_Repaired). Each literal below names
   --  the condition that emits it and the usual status; "Reserved" marks a
   --  code that the current library never emits. Error diagnostics end the
   --  operation; Warning and Information ones accompany a result.
   type Code is
     (
      --  No diagnostic: the Id of a default Diagnostic and of Primary_Failure when there is no error.
      No_Code,
      --  A caller argument to Rendering, Search or Text was rejected (Invalid_Argument).
      Invalid_Argument_Value,
      --  Reserved: never emitted.
      Invalid_Call_State,
      --  A configured resource or work limit was reached (Resource_Limit_Exceeded).
      Limit_Exceeded,
      --  The caller's cancellation token stopped the operation (Cancelled).
      Operation_Cancelled,
      --  The operation's deadline passed (Cancelled).
      Deadline_Passed,
      --  Built-in data failed a consistency check: a predefined CMap decoded to an
      --  unexpected length (reported with Internal_Error).
      Internal_Consistency,
      --  The input file could not be opened; the status is the one the file adapter reported.
      Source_Open_Failed,
      --  Reading the source failed (IO_Error).
      Source_Read_Failed,
      --  Reserved: never emitted.
      Source_Short_Read,
      --  Reserved: never emitted.
      Source_Length_Changed,
      --  A memory input exceeds Memory_Source_Bytes; the status is the one the adapter reported.
      Source_Too_Large,
      --  No valid "%PDF-x.y" header at offset 0 (Invalid_Document).
      Header_Missing,
      --  The header version is outside the supported profile (Unsupported_Version).
      Header_Version_Unsupported,
      --  No "%%EOF" marker in the tail of the source (Invalid_Document).
      Eof_Marker_Missing,
      --  No usable startxref in the tail of the source (Invalid_Document).
      Startxref_Missing,
      --  A startxref, /Prev or cross-reference entry offset does not point at what it
      --  should (Invalid_Document).
      Xref_Bad_Offset,
      --  A cross-reference table or stream is malformed (Invalid_Document).
      Xref_Malformed,
      --  The /Prev chain of cross-reference sections loops (Invalid_Document).
      Xref_Cycle,
      --  The trailer dictionary is malformed or its /Root is not a reference (Invalid_Document).
      Trailer_Malformed,
      --  An object's "N G obj" header does not match the reference that located it
      --  (Invalid_Document).
      Object_Header_Mismatch,
      --  An object or a structure built from objects (name tree, dictionary entry) is malformed;
      --  an error (Invalid_Document) or, where the entry can be skipped, a warning.
      Object_Malformed,
      --  A referenced object does not exist, or an outline chain item is not a dictionary; a
      --  warning, the item is treated as absent. Object_Number and Generation name the missing
      --  reference.
      Object_Missing,
      --  A reference chain revisits an object; an error (Invalid_Document) in name trees, colour
      --  spaces, content and optional-content visibility expressions, a warning where the walk
      --  can stop (outlines, form fields).
      Object_Cycle,
      --  The lexer met a malformed token (Invalid_Document).
      Token_Malformed,
      --  A numeric token overflows the supported range (Invalid_Document).
      Number_Out_Of_Range,
      --  A dictionary repeats a key (Invalid_Document); see Duplicate_Key_Repaired.
      Duplicate_Key,
      --  A stream /Length is missing, invalid or inconsistent with its data, or the "stream"
      --  keyword is not followed by an end of line (Invalid_Document).
      Stream_Length_Invalid,
      --  A stream's data is not followed by "endstream" (Invalid_Document).
      Stream_Terminator_Missing,
      --  An object stream is malformed (Invalid_Document).
      Object_Stream_Malformed,
      --  The document is encrypted with a security handler, version or revision outside the supported
      --  set, or a crypt filter method it cannot apply (Encrypted_Document).
      Encryption_Present,
      --  The encryption dictionary is malformed (Invalid_Document).
      Encryption_Malformed,
      --  No password was given and the empty user password does not open the document
      --  (Password_Required).
      Password_Missing,
      --  The password given opens the document neither as the user nor as the owner
      --  (Password_Required).
      Password_Incorrect,
      --  Encrypted data is malformed: AES data that is not a whole number of blocks, or invalid
      --  padding (Invalid_Document).
      Decryption_Failed,
      --  /Perms does not repeat /P and /EncryptMetadata, so the permissions may have been altered
      --  (warning; the document opens).
      Permissions_Inconsistent,
      --  A stream names external data with /F, /FFilter or /FDecodeParms (Unsupported_Feature).
      External_Stream_Rejected,
      --  A stream names an unrecognized filter (Unsupported_Feature).
      Filter_Unknown,
      --  A known filter is not supported: JPX, JBIG2 or Crypt (Unsupported_Feature), or an image
      --  filter used where it is not allowed (Invalid_Document or Unsupported_Feature).
      Filter_Unsupported,
      --  A filter's decode parameters are invalid (Invalid_Document).
      Filter_Parameters_Invalid,
      --  Encoded filter data is corrupt (Invalid_Document).
      Filter_Data_Corrupt,
      --  Data follows the end of an encoded filter stream (Invalid_Document).
      Filter_Trailing_Data,
      --  The /Root object is not a /Catalog dictionary, or its /Pages entry is not a page tree
      --  (Invalid_Document).
      Catalog_Invalid,
      --  The page tree is malformed: a cycle, a node shared by two parents or a bad node is an
      --  error (Invalid_Document); a node without /Parent is a warning. Object_Number names the
      --  node.
      Page_Tree_Invalid,
      --  A page tree node's /Count differs from the pages found; a warning. Object_Number names
      --  the node; argument 1 is the number of pages found under it, argument 2 its /Count when
      --  that is an integer.
      Page_Count_Mismatch,
      --  A page box is invalid: an error (Invalid_Document) for the media box, a warning when a
      --  fallback box is used, also for destinations.
      Page_Box_Invalid,
      --  A page /Rotate is not a valid multiple of 90 (Invalid_Document).
      Page_Rotation_Invalid,
      --  A page /UserUnit is invalid (Invalid_Document).
      Page_User_Unit_Invalid,
      --  A content operator is unknown: an error (Unsupported_Feature), or Information when it
      --  is skipped inside BX ... EX.
      Operator_Unknown,
      --  A content operator has the wrong operands, including indirect references
      --  (Invalid_Document).
      Operator_Operands_Invalid,
      --  A content operator appears where the content grammar does not allow it
      --  (Invalid_Document); a page-level "n" with no path is accepted with a warning.
      Operator_Context_Invalid,
      --  A named resource is missing: an error (Invalid_Document) in content and colour spaces,
      --  a warning for a page without /Resources.
      Resource_Missing,
      --  A resource is present but malformed (Invalid_Document).
      Resource_Invalid,
      --  q/Q, marked-content or BX/EX nesting is unbalanced (Invalid_Document).
      Graphics_State_Unbalanced,
      --  Content uses a feature outside the implemented subset: an error (Unsupported_Feature)
      --  in Strict mode, a warning with Unsupported_Visible_Content in Best_Effort mode.
      Feature_Unsupported,
      --  A font dictionary or font program is malformed (Invalid_Document); in Best_Effort mode
      --  a malformed glyph is a warning.
      Font_Invalid,
      --  A font type or font program is outside the subset, or no substitute font program is
      --  available (Unsupported_Feature).
      Font_Unsupported,
      --  A non-embedded font was replaced by a substitute font program; a warning with the
      --  Font_Substituted flag.
      Font_Substituted_Note,
      --  A glyph is missing from its font: an error (Unsupported_Feature) in Strict mode, a
      --  warning in Best_Effort mode. Also a warning, in both modes, when text drawn for an
      --  annotation without appearance stream has a character its font cannot encode (shown as
      --  '?' or left out; SPECIFICATION D21).
      Glyph_Missing,
      --  A CMap is invalid: a warning for a ToUnicode map, which is then ignored; an error
      --  (Invalid_Document or Unsupported_Feature) for an encoding CMap.
      CMap_Invalid,
      --  A colour space is outside the subset (Unsupported_Feature; a warning in Best_Effort
      --  mode for a calibrated group blending space).
      Colour_Space_Unsupported,
      --  Reserved: never emitted; approximation is reported by the Approximate_Colour flag.
      Colour_Approximated,
      --  An image XObject or inline image is malformed (Invalid_Document), or a JPEG has an
      --  unsupported precision or component count (Unsupported_Feature).
      Image_Invalid,
      --  A function is malformed (Invalid_Document): its entries, its samples or its calculator program.
      Function_Invalid,
      --  A pattern or shading is malformed or used where it is not allowed (Invalid_Document); in
      --  Best_Effort mode damaged mesh-shading data is a warning and the complete pieces are drawn.
      Pattern_Invalid,
      --  Reserved: never emitted.
      Transparency_Unsupported,
      --  Extracted text is incomplete or has glyphs without a Unicode mapping; a warning with the
      --  Unmapped_Text flag.
      Text_Unmapped,
      --  A text string or mapping is not valid Unicode; a warning (with Unmapped_Text in text
      --  extraction).
      Text_Invalid_Unicode,
      --  A destination is malformed and is ignored; a warning.
      Destination_Invalid,
      --  An annotation's appearance is unavailable: an error (Unsupported_Feature) in Strict
      --  mode, a warning with Unavailable_Static_Appearance in Best_Effort mode.
      Annotation_Appearance_Missing,
      --  Optional content is malformed (Invalid_Document); Information when content is marked
      --  optional but the document has no /OCProperties, so it is shown. Unsupported_Feature is
      --  no longer produced with it: visibility expressions and every usage category are
      --  decided (SPECIFICATION D34).
      Optional_Content_Unsupported,
      --  Actions, scripts or PostScript XObjects are present and were not run; a warning with
      --  the Active_Content_Ignored flag. For an annotation, argument 1 is its 1-based position
      --  in the page's /Annots.
      Active_Content_Present,
      --  The document has embedded files or an annotation is a file attachment; a warning. For an
      --  annotation, argument 1 is its 1-based position in the page's /Annots.
      Attachment_Present,
      --  Signatures.Get_Signatures found signatures or document time stamps;
      --  information. Argument 1 is how many (SPECIFICATION D40).
      Signature_Present,
      --  Repair (Documents.Open_File and Open_Memory with Repair => True, SPECIFICATION D28): the
      --  cross-reference data could not be used, so the index was rebuilt by scanning the file for
      --  "N G obj"; a warning. Offset is the position of the failure that caused it when known;
      --  argument 1 is the number of objects found, argument 2 1 when the whole index was rebuilt
      --  and 0 when only entries that did not point at their object were replaced.
      Xref_Reconstructed,
      --  Repair: the "%PDF-" header starts after offset 0 (within the first 1 KiB); a warning. Offset
      --  is the header position; argument 1 is 1 when the cross-reference offsets were read relative
      --  to it, 0 when they were used as written.
      Header_Offset_Applied,
      --  Repair: a stream's /Length did not lead to "endstream", so its data was taken to end before
      --  the "endstream" found by scanning (or at the end of the file); a warning. Object_Number
      --  names the stream; Offset is the start of its data; argument 1 is the length used,
      --  argument 2 the /Length declared (-1 when it was not a usable integer).
      Stream_Length_Repaired,
      --  Repair: the page tree could not be used, so the pages are the /Type /Page objects in file
      --  order; a warning. Argument 1 is the number of pages found; argument 2 the number of them
      --  whose MediaBox was missing and set to US Letter (612 x 792).
      Page_Tree_Rebuilt,
      --  Best_Effort build: Flate or LZW data of a content stream or image is truncated or corrupt,
      --  and what was decoded before the error is used; a warning, the result is incomplete.
      --  Object_Number names the stream; Offset is the position in its encoded data where decoding
      --  stopped; argument 1 is the number of bytes kept.
      Stream_Truncated_Kept,
      --  Repair: a dictionary repeats a key, whose last value is used; a warning. Object_Number names
      --  the object that holds it; Offset is the first repeated key; argument 1 is the number of
      --  repeated entries in the dictionary.
      Duplicate_Key_Repaired);

   --  Stable textual identifier for a code, "pdf." & group & "." & the
   --  lowercase literal, e.g. "pdf.syntax.xref_bad_offset".
   --  @param Value The code.
   --  @return A lowercase dotted identifier that never changes for Value.
   function Identifier (Value : Code) return String;

   --  Optional numeric location fields use this value when absent.
   No_Value : constant := -1;

   --  Number of structured integer arguments a diagnostic can carry.
   Max_Arguments : constant := 4;

   --  Structured integer arguments of a Diagnostic.
   type Argument_Array is array (1 .. Max_Arguments) of Long_Long_Integer;

   --  An operator spelling, up to three bytes (PDF operators are 1-3 bytes).
   subtype Operator_Name is String (1 .. 3);
   --  The absent Operator: three spaces.
   No_Operator : constant Operator_Name := "   ";

   --  One diagnostic. All location fields are optional: each is set when the
   --  library knows it where the diagnostic arises, and otherwise keeps its default.
   --  Caller errors (invalid arguments, admission, limits of a call) usually carry none.
   --  @field Id Stable code.
   --  @field Level Severity.
   --  @field Offset A byte position, or No_Value. Without Object_Number it is a position in the
   --  source file. With Object_Number it is a position in that object: in its decoded data for
   --  content streams, forms and object-stream members, in its encoded data for filter codes.
   --  @field Object_Number The indirect object being parsed, decoded or run, or the object a code
   --  names (see the code), or No_Value.
   --  @field Generation Generation of Object_Number, or No_Value.
   --  @field Page Page index (1-based) of the page query, build, render or extraction, or No_Value.
   --  @field Operator The content operator being run, padded with spaces, or No_Operator.
   --  @field Argument_Count Number of meaningful Arguments.
   --  @field Arguments Bounded integer arguments; their meaning is fixed per code, see the code.
   --  An annotation appearance failure turned into a warning in Best_Effort mode keeps the location
   --  inside the appearance and adds the annotation's 1-based /Annots position as argument 1.
   type Diagnostic is record
      Id             : Code := No_Code;
      Level          : Severity := Information;
      Offset         : Long_Long_Integer := No_Value;
      Object_Number  : Long_Long_Integer := No_Value;
      Generation     : Long_Long_Integer := No_Value;
      Page           : Long_Long_Integer := No_Value;
      Operator       : Operator_Name := No_Operator;
      Argument_Count : Natural range 0 .. Max_Arguments := 0;
      Arguments      : Argument_Array := [others => 0];
   end record;

   --  Independent quality flags reported with results. They describe the
   --  quality of supported output; a caller may reject approximations.
   --  @enum Active_Content_Ignored Actions, scripts or PostScript XObjects were found and not run.
   --  @enum Font_Substituted A non-embedded font was drawn with a substitute font program.
   --  @enum Unmapped_Text Extracted text is incomplete, unmapped or not valid Unicode.
   --  @enum Approximate_Colour A colour was converted approximately, for example DeviceCMYK without an output intent,
   --  a spot colour, or ICC-based colour whose profile was not applied, to RGB.
   --  @enum Unsupported_Visible_Content Best_Effort mode omitted visible content that is
   --  outside the subset.
   --  @enum Unavailable_Static_Appearance An annotation appearance was unavailable in Best_Effort mode.
   --  @enum Heuristic_Reading_Order Text order was computed by the reading-order layout heuristic.
   --  @enum ICC_Profile_Not_Applied An ICC-based colour space was drawn through its alternate,
   --  because its profile could not be used (a warning says why).
   type Quality_Flag is
     (Active_Content_Ignored,
      Font_Substituted,
      Unmapped_Text,
      Approximate_Colour,
      Unsupported_Visible_Content,
      Unavailable_Static_Appearance,
      Heuristic_Reading_Order,
      ICC_Profile_Not_Applied);

   --  A set of quality flags; True means the flag is raised.
   type Quality_Flags is array (Quality_Flag) of Boolean
     with Pack;

   --  The empty flag set.
   No_Flags : constant Quality_Flags := [others => False];

   --  A bounded list of diagnostics for one operation.
   type Diagnostic_List is tagged private;

   --  Default cap used when a list is not configured from a profile.
   Default_Capacity : constant := 1_024;

   --  Sets the maximum entry count; existing entries beyond it are kept.
   --  @param List The list.
   --  @param Capacity Maximum retained entries, at least 1.
   procedure Set_Capacity (List : in out Diagnostic_List; Capacity : Positive);

   --  Appends Item, or counts it as suppressed when the list is full. The
   --  first Error is always retained as the primary failure.
   --  @param List The list.
   --  @param Item The diagnostic.
   procedure Add (List : in out Diagnostic_List; Item : Diagnostic);

   --  Convenience: appends a diagnostic with an optional offset.
   --  @param List The list.
   --  @param Id The code.
   --  @param Level The severity.
   --  @param Offset The Offset field; the other fields keep their defaults.
   procedure Add
     (List   : in out Diagnostic_List;
      Id     : Code;
      Level  : Severity;
      Offset : Long_Long_Integer := No_Value);

   --  Sets a quality flag.
   --  @param List The list.
   --  @param Which The flag to raise; flags are never lowered except by Clear.
   procedure Flag (List : in out Diagnostic_List; Which : Quality_Flag);

   --  Number of retained diagnostics.
   --  @param List The list.
   --  @return The retained entry count, excluding suppressed entries.
   function Length (List : Diagnostic_List) return Natural;

   --  Retained diagnostic at Index, 1-based.
   --  @param List The list.
   --  @param Index Position, 1 .. Length (List).
   --  @return The diagnostic at Index, in the order added.
   function Element (List : Diagnostic_List; Index : Positive) return Diagnostic
   with Pre => Index <= List.Length;

   --  Number of diagnostics not retained because the list was full.
   --  @param List The list.
   --  @return The suppressed count, saturating at Natural'Last.
   function Suppressed (List : Diagnostic_List) return Natural;

   --  Whether any retained or suppressed diagnostic is an Error.
   --  @param List The list.
   --  @return True when an Error was added.
   function Has_Error (List : Diagnostic_List) return Boolean;

   --  The first Error added, or a No_Code diagnostic when there is none.
   --  @param List The list.
   --  @return The primary failure, kept even when it was suppressed.
   function Primary_Failure (List : Diagnostic_List) return Diagnostic;

   --  Whether a list contains a diagnostic with code Id.
   --  @param List The list.
   --  @param Id The code to look for.
   --  @return True when a retained entry or the primary failure has code Id.
   function Contains (List : Diagnostic_List; Id : Code) return Boolean;

   --  Quality flags set so far.
   --  @param List The list.
   --  @return The raised flags.
   function Flags (List : Diagnostic_List) return Quality_Flags;

   --  Removes all entries and flags; keeps the capacity.
   --  @param List The list; afterwards it has no entries, no suppressed count and no error.
   procedure Clear (List : in out Diagnostic_List);

   --  Appends every entry and flag of Source to Target, honouring Target's cap.
   --  @param Target The list that receives the entries; it takes Source's primary failure
   --  when it has none, and adds Source's suppressed count.
   --  @param Source The list to copy from; it is not changed.
   procedure Append (Target : in out Diagnostic_List; Source : Diagnostic_List);

private

   package Diagnostic_Vectors is new Ada.Containers.Vectors (Positive, Diagnostic);

   type Diagnostic_List is tagged record
      Items      : Diagnostic_Vectors.Vector;
      Capacity   : Positive := Default_Capacity;
      Suppressed : Natural := 0;
      Has_Error  : Boolean := False;
      Primary    : Diagnostic;
      Flags      : Quality_Flags := No_Flags;
   end record;

end Pdflib.Diagnostics;
