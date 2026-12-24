package body Pdflib.Limits is

   function Default_Profile return Limit_Profile is
     ((Input_File_Bytes          => 1 * GiB,
       Memory_Source_Bytes       => 256 * MiB,
       Document_Live_Bytes       => 512 * MiB,
       Operation_Work_Bytes      => 1 * GiB,     --  plan §8.1: 256 MiB; raised (SPECIFICATION D27)
       Total_Live_Bytes          => 1_536 * MiB, --  plan §8.1: 768 MiB; raised with it (D27)
       Max_Concurrent_Operations => 4,
       Object_Count              => 500_000,
       Max_Object_Number         => 8_388_607,
       Revision_Count            => 128,
       Object_Nesting            => 64,
       Reference_Depth           => 64,
       Page_Tree_Depth           => 64,
       Page_Count                => 50_000,
       Container_Entries         => 100_000,
       Token_Bytes               => 1 * MiB,
       Numeric_Token_Bytes       => 64,
       Encoded_Stream_Bytes      => 128 * MiB,
       Decoded_Stream_Bytes      => 128 * MiB,
       Filter_Chain_Length       => 8,
       Total_Decoded_Bytes       => 512 * MiB,
       Content_Operations        => 1_000_000,
       Content_Operands          => 256,
       Nested_Forms              => 32,
       Graphics_State_Depth      => 128,
       Marked_Content_Depth      => 64,
       Pattern_Tiles             => 100_000,
       Shading_Pieces            => 4_000_000,   --  SPECIFICATION D29
       Path_Segments             => 1_000_000,
       Curve_Subdivision_Depth   => 24,
       Font_Bytes                => 32 * MiB,
       Font_Count                => 1_024,
       Glyph_Operations          => 50_000,
       Glyph_Outline_Points      => 100_000,
       Glyph_Subroutine_Depth    => 10,
       Glyphs_Per_Page           => 1_000_000,
       CMap_Entries              => 1_000_000,
       CMap_Use_Depth            => 16,
       Image_Width               => 32_768,
       Image_Height              => 32_768,
       Image_Pixels              => 32_000_000,
       Image_Decoded_Bytes       => 128 * MiB,
       Output_Width              => 16_384,
       Output_Height             => 16_384,
       Output_Pixels             => 32_000_000,
       Transparency_Group_Depth  => 16,
       Function_Depth            => 16,
       Function_Samples          => 4_000_000,
       Page_Coordinate_Magnitude => 10_000_000,
       Outline_Depth             => 64,
       Navigation_Entries        => 100_000,
       Extracted_Characters      => 2_000_000,
       Search_Matches            => 10_000,
       Diagnostic_Count          => 1_024,
       Diagnostic_Bytes          => 256 * KiB,
       Cache_Bytes               => 128 * MiB,
       Work_Units                => 200_000_000));

   --  Maximum values: byte limits stay below 2**48 so that any sum of a few
   --  of them is representable; counts stay within what the sparse indexes,
   --  depth-bounded recursion and pixel arithmetic can carry safely.
   function Maximum_Profile return Limit_Profile is
     ((Input_File_Bytes          => 2 ** 48,
       Memory_Source_Bytes       => 2 ** 40,
       Document_Live_Bytes       => 2 ** 44,
       Operation_Work_Bytes      => 2 ** 44,
       Total_Live_Bytes          => 2 ** 46,
       Max_Concurrent_Operations => 256,
       Object_Count              => 8_388_607,
       Max_Object_Number         => 8_388_607,
       Revision_Count            => 4_096,
       Object_Nesting            => 512,
       Reference_Depth           => 512,
       Page_Tree_Depth           => 512,
       Page_Count                => 1_000_000,
       Container_Entries         => 10_000_000,
       Token_Bytes               => 256 * MiB,
       Numeric_Token_Bytes       => 256,
       Encoded_Stream_Bytes      => 2 ** 40,
       Decoded_Stream_Bytes      => 2 ** 40,
       Filter_Chain_Length       => 32,
       Total_Decoded_Bytes       => 2 ** 44,
       Content_Operations        => 1_000_000_000,
       Content_Operands          => 4_096,
       Nested_Forms              => 256,
       Graphics_State_Depth      => 4_096,
       Marked_Content_Depth      => 1_024,
       Pattern_Tiles             => 100_000_000,
       Shading_Pieces            => 1_000_000_000,
       Path_Segments             => 1_000_000_000,
       Curve_Subdivision_Depth   => 32,
       Font_Bytes                => 1 * GiB,
       Font_Count                => 65_536,
       Glyph_Operations          => 10_000_000,
       Glyph_Outline_Points      => 10_000_000,
       Glyph_Subroutine_Depth    => 10,
       Glyphs_Per_Page           => 100_000_000,
       CMap_Entries              => 100_000_000,
       CMap_Use_Depth            => 64,
       Image_Width               => 1_000_000,
       Image_Height              => 1_000_000,
       Image_Pixels              => 1_000_000_000,
       Image_Decoded_Bytes       => 16 * GiB,
       Output_Width              => 65_536,
       Output_Height             => 65_536,
       Output_Pixels             => 1_000_000_000,
       Transparency_Group_Depth  => 64,
       Function_Depth            => 64,
       Function_Samples          => 100_000_000,
       Page_Coordinate_Magnitude => 1_000_000_000,
       Outline_Depth             => 1_024,
       Navigation_Entries        => 10_000_000,
       Extracted_Characters      => 100_000_000,
       Search_Matches            => 1_000_000,
       Diagnostic_Count          => 65_536,
       Diagnostic_Bytes          => 64 * MiB,
       Cache_Bytes               => 2 ** 44,
       Work_Units                => 2 ** 50));

   function Validate (Profile : Limit_Profile) return Status is
      Max : constant Limit_Profile := Maximum_Profile;

      function Within (Value, Bound : Byte_Count) return Boolean is (Value <= Bound);
      function Within (Value, Bound : Count_Limit) return Boolean is (Value <= Bound);

      --  Source, memory and object-table limits are within their maxima.
      function Storage_Within return Boolean is
        (Within (Profile.Input_File_Bytes, Max.Input_File_Bytes)
         and then Within (Profile.Memory_Source_Bytes, Max.Memory_Source_Bytes)
         and then Within (Profile.Document_Live_Bytes, Max.Document_Live_Bytes)
         and then Within (Profile.Operation_Work_Bytes, Max.Operation_Work_Bytes)
         and then Within (Profile.Total_Live_Bytes, Max.Total_Live_Bytes)
         and then Within (Profile.Max_Concurrent_Operations, Max.Max_Concurrent_Operations)
         and then Within (Profile.Object_Count, Max.Object_Count)
         and then Within (Profile.Max_Object_Number, Max.Max_Object_Number)
         and then Within (Profile.Revision_Count, Max.Revision_Count)
         and then Within (Profile.Object_Nesting, Max.Object_Nesting));

      --  Structure, token and stream-decoding limits are within their maxima.
      function Parsing_Within return Boolean is
        (Within (Profile.Reference_Depth, Max.Reference_Depth)
         and then Within (Profile.Page_Tree_Depth, Max.Page_Tree_Depth)
         and then Within (Profile.Page_Count, Max.Page_Count)
         and then Within (Profile.Container_Entries, Max.Container_Entries)
         and then Within (Profile.Token_Bytes, Max.Token_Bytes)
         and then Within (Profile.Numeric_Token_Bytes, Max.Numeric_Token_Bytes)
         and then Within (Profile.Encoded_Stream_Bytes, Max.Encoded_Stream_Bytes)
         and then Within (Profile.Decoded_Stream_Bytes, Max.Decoded_Stream_Bytes)
         and then Within (Profile.Filter_Chain_Length, Max.Filter_Chain_Length)
         and then Within (Profile.Total_Decoded_Bytes, Max.Total_Decoded_Bytes));

      --  Content-stream, graphics and font-size limits are within their maxima.
      function Content_Within return Boolean is
        (Within (Profile.Content_Operations, Max.Content_Operations)
         and then Within (Profile.Content_Operands, Max.Content_Operands)
         and then Within (Profile.Nested_Forms, Max.Nested_Forms)
         and then Within (Profile.Graphics_State_Depth, Max.Graphics_State_Depth)
         and then Within (Profile.Marked_Content_Depth, Max.Marked_Content_Depth)
         and then Within (Profile.Pattern_Tiles, Max.Pattern_Tiles)
         and then Within (Profile.Shading_Pieces, Max.Shading_Pieces)
         and then Within (Profile.Path_Segments, Max.Path_Segments)
         and then Within (Profile.Curve_Subdivision_Depth, Max.Curve_Subdivision_Depth)
         and then Within (Profile.Font_Bytes, Max.Font_Bytes)
         and then Within (Profile.Font_Count, Max.Font_Count));

      --  Glyph, CMap and image limits are within their maxima.
      function Glyph_Image_Within return Boolean is
        (Within (Profile.Glyph_Operations, Max.Glyph_Operations)
         and then Within (Profile.Glyph_Outline_Points, Max.Glyph_Outline_Points)
         and then Within (Profile.Glyph_Subroutine_Depth, Max.Glyph_Subroutine_Depth)
         and then Within (Profile.Glyphs_Per_Page, Max.Glyphs_Per_Page)
         and then Within (Profile.CMap_Entries, Max.CMap_Entries)
         and then Within (Profile.CMap_Use_Depth, Max.CMap_Use_Depth)
         and then Within (Profile.Image_Width, Max.Image_Width)
         and then Within (Profile.Image_Height, Max.Image_Height)
         and then Within (Profile.Image_Pixels, Max.Image_Pixels)
         and then Within (Profile.Image_Decoded_Bytes, Max.Image_Decoded_Bytes));

      --  Output, transparency, function and coordinate limits are within their maxima.
      function Output_Within return Boolean is
        (Within (Profile.Output_Width, Max.Output_Width)
         and then Within (Profile.Output_Height, Max.Output_Height)
         and then Within (Profile.Output_Pixels, Max.Output_Pixels)
         and then Within (Profile.Transparency_Group_Depth, Max.Transparency_Group_Depth)
         and then Within (Profile.Function_Depth, Max.Function_Depth)
         and then Within (Profile.Function_Samples, Max.Function_Samples)
         and then Within (Profile.Page_Coordinate_Magnitude, Max.Page_Coordinate_Magnitude));

      --  Navigation, extraction, diagnostic, cache and work limits are within their maxima.
      function Results_Within return Boolean is
        (Within (Profile.Outline_Depth, Max.Outline_Depth)
         and then Within (Profile.Navigation_Entries, Max.Navigation_Entries)
         and then Within (Profile.Extracted_Characters, Max.Extracted_Characters)
         and then Within (Profile.Search_Matches, Max.Search_Matches)
         and then Within (Profile.Diagnostic_Count, Max.Diagnostic_Count)
         and then Within (Profile.Diagnostic_Bytes, Max.Diagnostic_Bytes)
         and then Within (Profile.Cache_Bytes, Max.Cache_Bytes)
         and then Within (Profile.Work_Units, Max.Work_Units));
   begin
      if not (Storage_Within
              and then Parsing_Within
              and then Content_Within
              and then Glyph_Image_Within
              and then Output_Within
              and then Results_Within)
      then
         return Invalid_Argument;
      end if;

      --  Consistency: per-document and per-operation ceilings cannot exceed
      --  the context-wide total that contains them, and a single decoded
      --  stream cannot exceed the cumulative per-operation decode ceiling.
      if Profile.Document_Live_Bytes > Profile.Total_Live_Bytes
        or else Profile.Operation_Work_Bytes > Profile.Total_Live_Bytes
        or else Profile.Cache_Bytes > Profile.Document_Live_Bytes
        or else Profile.Decoded_Stream_Bytes > Profile.Total_Decoded_Bytes
        or else Profile.Memory_Source_Bytes > Profile.Document_Live_Bytes
        or else Profile.Max_Object_Number < Profile.Object_Count
      then
         return Invalid_Argument;
      end if;

      return Success;
   end Validate;

end Pdflib.Limits;
