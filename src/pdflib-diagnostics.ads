private with Ada.Containers.Vectors;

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
--  stable key such as "pdf.xref.bad_offset".
package Pdflib.Diagnostics
  with Preelaborate
is

   --  How serious a diagnostic is.
   --  @value Information A fact about the document, not a problem.
   --  @value Warning Supported semantics were preserved but something was unusual or approximated.
   --  @value Error The operation could not complete with full semantics.
   type Severity is (Information, Warning, Error);

   --  Stable diagnostic codes. New codes are only appended.
   type Code is
     (No_Code,
      --  General
      Invalid_Argument_Value,
      Invalid_Call_State,
      Limit_Exceeded,
      Operation_Cancelled,
      Deadline_Passed,
      Internal_Consistency,
      --  Source
      Source_Open_Failed,
      Source_Read_Failed,
      Source_Short_Read,
      Source_Length_Changed,
      Source_Too_Large,
      --  Syntax and structure
      Header_Missing,
      Header_Version_Unsupported,
      Eof_Marker_Missing,
      Startxref_Missing,
      Xref_Bad_Offset,
      Xref_Malformed,
      Xref_Cycle,
      Trailer_Malformed,
      Object_Header_Mismatch,
      Object_Malformed,
      Object_Missing,
      Object_Cycle,
      Token_Malformed,
      Number_Out_Of_Range,
      Duplicate_Key,
      Stream_Length_Invalid,
      Stream_Terminator_Missing,
      Object_Stream_Malformed,
      Encryption_Present,
      External_Stream_Rejected,
      --  Filters
      Filter_Unknown,
      Filter_Unsupported,
      Filter_Parameters_Invalid,
      Filter_Data_Corrupt,
      Filter_Trailing_Data,
      --  Pages and content
      Catalog_Invalid,
      Page_Tree_Invalid,
      Page_Count_Mismatch,
      Page_Box_Invalid,
      Page_Rotation_Invalid,
      Page_User_Unit_Invalid,
      Operator_Unknown,
      Operator_Operands_Invalid,
      Operator_Context_Invalid,
      Resource_Missing,
      Resource_Invalid,
      Graphics_State_Unbalanced,
      Feature_Unsupported,
      --  Fonts, colour, images
      Font_Invalid,
      Font_Unsupported,
      Font_Substituted_Note,
      Glyph_Missing,
      CMap_Invalid,
      Colour_Space_Unsupported,
      Colour_Approximated,
      Image_Invalid,
      Function_Invalid,
      Pattern_Invalid,
      Transparency_Unsupported,
      --  Text and navigation
      Text_Unmapped,
      Text_Invalid_Unicode,
      Destination_Invalid,
      Annotation_Appearance_Missing,
      Optional_Content_Unsupported,
      --  Active content (recognized and never executed)
      Active_Content_Present,
      Attachment_Present,
      Signature_Present);

   --  Stable textual identifier for a code, e.g. "pdf.xref.bad_offset".
   --  @param Value The code.
   --  @return A lowercase dotted identifier that never changes for Value.
   function Identifier (Value : Code) return String;

   --  Optional numeric location fields use this value when absent.
   No_Value : constant := -1;

   --  Number of structured integer arguments a diagnostic can carry.
   Max_Arguments : constant := 4;

   type Argument_Array is array (1 .. Max_Arguments) of Long_Long_Integer;

   --  An operator spelling, up to three bytes (PDF operators are 1-3 bytes).
   subtype Operator_Name is String (1 .. 3);
   No_Operator : constant Operator_Name := "   ";

   --  One diagnostic. All location fields are optional.
   --  @field Id Stable code.
   --  @field Level Severity.
   --  @field Offset Byte offset in the source, or No_Value.
   --  @field Object_Number Indirect object number, or No_Value.
   --  @field Generation Generation of Object_Number, or No_Value.
   --  @field Page Page index (1-based), or No_Value.
   --  @field Operator Content operator, or No_Operator.
   --  @field Argument_Count Number of meaningful Arguments.
   --  @field Arguments Bounded integer arguments, meaning fixed per code.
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
   type Quality_Flag is
     (Active_Content_Ignored,
      Font_Substituted,
      Unmapped_Text,
      Approximate_Colour,
      Unsupported_Visible_Content,
      Unavailable_Static_Appearance,
      Heuristic_Reading_Order,
      ICC_Profile_Not_Applied);

   type Quality_Flags is array (Quality_Flag) of Boolean
     with Pack;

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
   procedure Add
     (List   : in out Diagnostic_List;
      Id     : Code;
      Level  : Severity;
      Offset : Long_Long_Integer := No_Value);

   --  Sets a quality flag.
   procedure Flag (List : in out Diagnostic_List; Which : Quality_Flag);

   --  Number of retained diagnostics.
   function Length (List : Diagnostic_List) return Natural;

   --  Retained diagnostic at Index, 1-based.
   --  @param List The list.
   --  @param Index Position, 1 .. Length (List).
   function Element (List : Diagnostic_List; Index : Positive) return Diagnostic
   with Pre => Index <= List.Length;

   --  Number of diagnostics not retained because the list was full.
   function Suppressed (List : Diagnostic_List) return Natural;

   --  Whether any retained or suppressed diagnostic is an Error.
   function Has_Error (List : Diagnostic_List) return Boolean;

   --  The first Error added, or a No_Code diagnostic when there is none.
   function Primary_Failure (List : Diagnostic_List) return Diagnostic;

   --  Whether a list contains a diagnostic with code Id.
   function Contains (List : Diagnostic_List; Id : Code) return Boolean;

   --  Quality flags set so far.
   function Flags (List : Diagnostic_List) return Quality_Flags;

   --  Removes all entries and flags; keeps the capacity.
   procedure Clear (List : in out Diagnostic_List);

   --  Appends every entry and flag of Source to Target, honouring Target's cap.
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
