separate (Pdflib.Testing.Test_Images)
procedure JPX_Reduced (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   Gray    : constant String := JPX_Fixture ("pillow-gray-53-lrcp.j2k");
   RGB_Jp2 : constant String := JPX_Fixture ("ffmpeg-rgb-53-cprl-tiles.jp2");

   procedure Build_At
     (File : Byte_Array; Resolution : Long_Float; List : in out DL.Display_List; Label : String)
   is
      Doc      : Documents.Document;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Documents.Open_Memory (Doc, File, Limits.Default_Profile, Result);
      Assert (Result = Success, Label & " open: " & Result'Image);
      DL.Build (List, Doc, 1, Messages, Result, Image_Resolution => Resolution);
      Assert (Result = Success, Label & " build: " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
   end Build_At;

   --  The page rendered at Resolution pixels per point against interleaved 8-bit oracle samples.
   procedure Expect
     (File : Byte_Array; Resolution : Long_Float; Width, Height : Positive; Oracle : String;
      Channels : Positive; Label : String)
   is
      List     : DL.Display_List;
      S        : R.Surface;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build_At (File, Resolution, List, Label);
      Assert (DL.Image_Count (List) = 1, Label & ": one image");
      Assert (DL.Image (List, 1).Width = Width and then DL.Image (List, 1).Height = Height,
              Label & ": decoded" & DL.Image (List, 1).Width'Image & " x" & DL.Image (List, 1).Height'Image);
      R.Render (List, 72.0 * Resolution, S, Messages, Result);
      Assert (Result = Success and then R.Width (S) = Width and then R.Height (S) = Height, Label & ": render");
      Assert (Oracle'Length = Width * Height * Channels, Label & ": oracle size");
      for Y in 0 .. Height - 1 loop
         for X in 0 .. Width - 1 loop
            declare
               P : constant Natural := (Y * Width + X) * Channels;
               V : constant Natural := At_Byte (Oracle, P);
            begin
               if Channels = 1 then
                  Check_Pixel (S, X, Y, V, V, V, 0, Label);
               else
                  Check_Pixel (S, X, Y, V, At_Byte (Oracle, P + 1), At_Byte (Oracle, P + 2), 0, Label);
               end if;
            end;
         end loop;
      end loop;
   end Expect;

   function Size_At (File : Byte_Array; Resolution : Long_Float; Image : Positive := 1) return String is
      List : DL.Display_List;
   begin
      Build_At (File, Resolution, List, "size");
      return DL.Image (List, Image).Width'Image & DL.Image (List, Image).Height'Image;
   end Size_At;

   Gray_Page : constant Byte_Array := Image_Page (60, 42, "/Filter /JPXDecode", Gray);
   RGB_Page  : constant Byte_Array := Image_Page (48, 32, "/Filter /JPXDecode", RGB_Jp2);
begin
   --  Half the samples are needed: one level is discarded. The references are OpenJPEG's (Pillow reduce).
   Expect (Gray_Page, 0.5, 30, 21, JPX_Fixture ("pillow-gray-53-lrcp.reduce1.oracle.gray"), 1, "gray, reduce 1");
   Expect (RGB_Page, 0.5, 24, 16, JPX_Fixture ("ffmpeg-rgb-53-cprl-tiles.reduce1.oracle.rgb"), 3,
           "sRGB jp2, reduce 1");
   Expect (RGB_Page, 0.25, 12, 8, JPX_Fixture ("ffmpeg-rgb-53-cprl-tiles.reduce2.oracle.rgb"), 3,
           "sRGB jp2, reduce 2");
   --  Never fewer samples than pixels: 0.3 needs 18 x 12.6 of 60 x 42, so one level (30 x 21), not two.
   Assert (Size_At (Gray_Page, 0.3) = " 30 21", "0.3 keeps 30 x 21:" & Size_At (Gray_Page, 0.3));
   --  0.25 needs 15 x 10.5, rounded up to 11 rows, more than the 10.5 two levels down guarantee: one level.
   Assert (Size_At (Gray_Page, 0.25) = " 30 21", "0.25 keeps one level:" & Size_At (Gray_Page, 0.25));
   Assert (Size_At (Gray_Page, 0.2) = " 15 11", "0.2 discards two levels:" & Size_At (Gray_Page, 0.2));
   --  The codestream has two decomposition levels (COD), so no request goes below 15 x 11.
   Assert (Size_At (Gray_Page, 0.01) = " 15 11", "0.01 stops at the levels there are:" & Size_At (Gray_Page, 0.01));
   --  At or above full size, and by default, the image is decoded in full.
   Assert (Size_At (Gray_Page, 1.0) = " 60 42", "1.0 decodes in full");
   Assert (Size_At (Gray_Page, 0.0) = " 60 42", "0 decodes in full");
   --  An image with a soft mask keeps its grid (a /Matte mask must match it).
   Assert (Size_At (Image_Page (60, 42, "/Filter /JPXDecode /SMask 6 0 R", Gray, "",
                                "/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray"
                                & " /BitsPerComponent 8", [1 => Character'Val (255)]), 0.25) = " 60 42",
           "an image with /SMask is decoded in full");
   --  Other images are never reduced.
   Assert (Size_At (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8", "ab"), 0.01) = " 2 1",
           "a raw image is unchanged");
   --  Each axis decides on its own: squeezed in one direction only, the other still needs every sample.
   declare
      function One_Axis (Content : String) return String is
         List : DL.Display_List;
      begin
         Build_At (Page_File (Content, 60, 42, "/Width 60 /Height 42 /Filter /JPXDecode", Gray), 1.0, List,
                   "one axis");
         return DL.Image (List, 1).Width'Image & DL.Image (List, 1).Height'Image;
      end One_Axis;
   begin
      Assert (One_Axis (" q 15 0 0 42 0 0 cm /Im Do Q") = " 60 42", "narrow: the height needs every row");
      Assert (One_Axis (" q 60 0 0 10 0 0 cm /Im Do Q") = " 60 42", "flat: the width needs every column");
      Assert (One_Axis (" q 15 0 0 10 0 0 cm /Im Do Q") = " 15 11", "small in both: two levels");
      --  Rotated by 90 degrees the image's width runs along the page's y axis.
      Assert (One_Axis (" q 0 15 -10 0 10 0 cm /Im Do Q") = " 15 11", "rotated, small in both");
      Assert (One_Axis (" q 0 60 -10 0 10 0 cm /Im Do Q") = " 60 42", "rotated, long along the width");
   end;
   --  One image drawn small and large: one decode for each size.
   declare
      File : constant Byte_Array :=
        Page_File (" q 60 0 0 42 0 0 cm /Im Do Q q 15 0 0 10.5 0 0 cm /Im Do Q", 60, 42,
                   "/Width 60 /Height 42 /Filter /JPXDecode", Gray);
      List : DL.Display_List;
   begin
      Build_At (File, 0.5, List, "two sizes");
      Assert (DL.Image_Count (List) = 2, "two decodes:" & DL.Image_Count (List)'Image);
      Assert (DL.Image (List, 1).Width = 30 and then DL.Image (List, 2).Width = 15, "sizes per use");
      Build_At (File, 0.0, List, "two sizes, in full");
      Assert (DL.Image_Count (List) = 1, "in full: decoded once");
   end;
   --  The thumbnail's own scale.
   declare
      Doc        : Documents.Document;
      Page       : Pdflib.Pages.Page_Descriptor;
      Messages   : Diagnostics.Diagnostic_List;
      Result     : Status;
      List       : DL.Display_List;
      Thumb      : R.Surface;
   begin
      Documents.Open_Memory (Doc, Gray_Page, Limits.Default_Profile, Result);
      Pdflib.Pages.Get (Doc, 1, Page, Messages, Result);
      Assert (R.Thumbnail_Resolution (Page, 30, 30) = 0.5, "thumbnail scale");
      DL.Build (List, Doc, 1, Messages, Result, Image_Resolution => R.Thumbnail_Resolution (Page, 30, 30));
      Assert (DL.Image (List, 1).Width = 30, "thumbnail list decodes 30 x 21");
      R.Thumbnail (List, 30, 30, Thumb, Messages, Result);
      Assert (Result = Success and then R.Width (Thumb) = 30 and then R.Height (Thumb) = 21, "thumbnail");
      --  Invalid resolutions.
      DL.Build (List, Doc, 1, Messages, Result, Image_Resolution => -1.0);
      Assert (Result = Invalid_Argument, "negative resolution");
   end;
end JPX_Reduced;
