--  @summary
--  Resource-limit profiles and validation of caller overrides.
--
--  @description
--  A Limit_Profile is a record of named, independent ceilings. Limits are not
--  reservations: pdflib charges the actual bytes and work it uses and fails
--  with Resource_Limit_Exceeded before passing a ceiling. There is no flag
--  that disables a limit and no unbounded value; a caller may choose larger
--  values up to the documented Maximum_Profile. Sizes are bytes in binary
--  units (KiB = 1024). The work-unit charging table is in docs/SECURITY.md.
package Pdflib.Limits
  with Preelaborate
is

   --  One kibibyte, 1_024 bytes; used to write the byte limits below.
   KiB : constant := 1_024;
   --  One mebibyte, 1_024 KiB.
   MiB : constant := 1_024 * KiB;
   --  One gibibyte, 1_024 MiB.
   GiB : constant := 1_024 * MiB;

   --  A count limit. Every count limit is at least 1.
   type Count_Limit is range 1 .. 2 ** 31 - 1;

   --  A byte limit. Every byte limit is at least 1.
   subtype Byte_Limit is Byte_Count range 1 .. Byte_Count'Last;

   --  The named limits of §8.1 of the specification, and Shading_Pieces
   --  (SPECIFICATION D29). Field documentation gives unit and scope; see
   --  Default_Profile for the default values.
   type Limit_Profile is record
      Input_File_Bytes          : Byte_Limit;   --  per document, bytes
      Memory_Source_Bytes       : Byte_Limit;   --  owned memory input, bytes
      Document_Live_Bytes       : Byte_Limit;   --  per document live bytes
      Operation_Work_Bytes      : Byte_Limit;   --  per operation temporary bytes
      Total_Live_Bytes          : Byte_Limit;   --  per context, all owners
      Max_Concurrent_Operations : Count_Limit;  --  per context
      Object_Count              : Count_Limit;  --  distinct indexed xref entries
      Max_Object_Number         : Count_Limit;  --  largest object number accepted
      Revision_Count            : Count_Limit;  --  Prev/XRefStm traversal
      Object_Nesting            : Count_Limit;  --  nested literal arrays/dictionaries
      Reference_Depth           : Count_Limit;  --  active reference traversal
      Page_Tree_Depth           : Count_Limit;  --  active page-tree recursion
      Page_Count                : Count_Limit;  --  pages per document
      Container_Entries         : Count_Limit;  --  entries per array or dictionary
      Token_Bytes               : Byte_Limit;   --  one token or decoded string
      Numeric_Token_Bytes       : Byte_Limit;   --  one number token
      Encoded_Stream_Bytes      : Byte_Limit;   --  each encoded stream
      Decoded_Stream_Bytes      : Byte_Limit;   --  each filter stage output
      Filter_Chain_Length       : Count_Limit;  --  filters per stream
      Total_Decoded_Bytes       : Byte_Limit;   --  cumulative per operation
      Content_Operations        : Count_Limit;  --  executed operators per page compilation
      Content_Operands          : Count_Limit;  --  operands per operator
      Nested_Forms              : Count_Limit;  --  active XObject traversal
      Graphics_State_Depth      : Count_Limit;  --  q/Q stack
      Marked_Content_Depth      : Count_Limit;  --  BMC/BDC stack
      Pattern_Tiles             : Count_Limit;  --  tile visits per operation
      Shading_Pieces            : Count_Limit;  --  mesh triangles and patch pieces per render
      Path_Segments             : Count_Limit;  --  cumulative per page, incl. flattened
      Curve_Subdivision_Depth   : Count_Limit;  --  per curve
      Font_Bytes                : Byte_Limit;   --  decoded font program
      Font_Count                : Count_Limit;  --  fonts per document
      Glyph_Operations          : Count_Limit;  --  outline work per glyph
      Glyph_Outline_Points      : Count_Limit;  --  points per glyph
      Glyph_Subroutine_Depth    : Count_Limit;  --  CFF call depth
      Glyphs_Per_Page           : Count_Limit;  --  glyph placements per page
      CMap_Entries              : Count_Limit;  --  CMap representation entries
      CMap_Use_Depth            : Count_Limit;  --  active usecmap chain
      Image_Width               : Count_Limit;  --  pixels
      Image_Height              : Count_Limit;  --  pixels
      Image_Pixels              : Count_Limit;  --  per image
      Image_Decoded_Bytes       : Byte_Limit;   --  per image
      Output_Width              : Count_Limit;  --  pixels per surface or tile
      Output_Height             : Count_Limit;  --  pixels per surface or tile
      Output_Pixels             : Count_Limit;  --  per output surface
      Transparency_Group_Depth  : Count_Limit;  --  active group stack
      Function_Depth            : Count_Limit;  --  active function recursion
      Function_Samples          : Count_Limit;  --  samples per sampled function
      Page_Coordinate_Magnitude : Count_Limit;  --  points, absolute
      Outline_Depth             : Count_Limit;  --  outline tree depth
      Navigation_Entries        : Count_Limit;  --  cumulative per document
      Extracted_Characters      : Count_Limit;  --  per extraction or searched page
      Search_Matches            : Count_Limit;  --  per search batch
      Diagnostic_Count          : Count_Limit;  --  per operation
      Diagnostic_Bytes          : Byte_Limit;   --  per operation
      Cache_Bytes               : Byte_Limit;   --  per document
      Work_Units                : Byte_Limit;   --  weighted work per operation
   end record;

   --  The initial default policy of §8.1, except that Operation_Work_Bytes
   --  is 1 GiB and Total_Live_Bytes 1.5 GiB (§8.1: 256 and 768 MiB), so that
   --  JPEG 2000 images up to the default Image_Pixels decode (SPECIFICATION
   --  D27). Memory is reserved only as an operation needs it.
   --  @return The default profile; always passes Validate.
   function Default_Profile return Limit_Profile;

   --  The largest values pdflib accepts for each field. Larger values are
   --  rejected by Validate because they are not safely representable or not
   --  supported by the internal index types.
   --  @return The maximum profile.
   function Maximum_Profile return Limit_Profile;

   --  Validates a caller profile once, before use.
   --  @param Profile The profile to check.
   --  @return Success, or Invalid_Argument when a field exceeds Maximum_Profile
   --  or the fields are mutually inconsistent (for example a per-operation
   --  limit larger than the context total).
   function Validate (Profile : Limit_Profile) return Status;

end Pdflib.Limits;
