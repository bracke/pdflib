separate (Pdflib.Testing.Test_Images)
procedure JPEG_Reduced (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   Plain     : constant String := "/BitsPerComponent 8 /Filter /DCTDecode ";
   Gray_Data : constant String := JPEG (Jpeglib.Images.Gray_8, 1, Gray_Values, Baseline);
   RGB_Data  : constant String := JPEG (Jpeglib.Images.RGB_24, 3, RGB_Values, Baseline);
   Gray_Page : constant Byte_Array := Image_Page (16, 16, "/ColorSpace /DeviceGray " & Plain, Gray_Data);
   RGB_Page  : constant Byte_Array := Image_Page (16, 16, "/ColorSpace /DeviceRGB " & Plain, RGB_Data);
   Mask_Dict : constant String :=
     "/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8";
   Opaque    : constant String := [1 => Character'Val (255)];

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

   --  The size File's image is decoded at for Resolution, which Image_Info.Reduced must agree with.
   function Size_At (File : Byte_Array; Resolution : Long_Float) return Positive is
      List : DL.Display_List;
   begin
      Build_At (File, Resolution, List, "size");
      Assert (DL.Image (List, 1).Width = DL.Image (List, 1).Height, "square");
      Assert (DL.Image (List, 1).Reduced = (DL.Image (List, 1).Width < 16), "Reduced tells it");
      return DL.Image (List, 1).Width;
   end Size_At;

   --  The four quadrants of the page rendered from the reduced list against the encoder's input.
   procedure Expect_Quadrants (File : Byte_Array; Values : Quadrants; Tolerance : Natural; Label : String) is
      List     : DL.Display_List;
      S        : R.Surface;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build_At (File, 0.5, List, Label);
      R.Render (List, 72.0, S, Messages, Result);
      Assert (Result = Success and then R.Width (S) = 16, Label & ": render");
      Check_Quadrants (S, Values, Tolerance, Label);
   end Expect_Quadrants;

begin
   for Coloured in Boolean loop
      declare
         File : constant Byte_Array := (if Coloured then RGB_Page else Gray_Page);
      begin
         Assert (Size_At (File, 0.0) = 16 and then Size_At (File, 1.0) = 16, "in full");
         Assert (Size_At (File, 0.51) = 16, "never fewer samples than pixels");
         Assert (Size_At (File, 0.5) = 8 and then Size_At (File, 0.3) = 8, "a half");
         Assert (Size_At (File, 0.25) = 4 and then Size_At (File, 0.125) = 2, "a quarter, an eighth");
         Assert (Size_At (File, 0.01) = 2, "an eighth at least");
      end;
   end loop;
   Expect_Quadrants (Gray_Page, Gray_Values, 2, "gray, a half");
   Expect_Quadrants (RGB_Page, RGB_Values, 4, "rgb, a half");
   Expect_Quadrants
     (Image_Page (16, 16, "/ColorSpace /DeviceRGB " & Plain, JPEG (Jpeglib.Images.RGB_24, 3, RGB_Values, Progressive)),
      RGB_Values, 4, "rgb progressive, a half");
   --  What needs the image's own samples keeps them.
   Assert (Size_At (Image_Page (16, 16, "/ColorSpace /DeviceGray /Mask [0 1] " & Plain, Gray_Data), 0.25) = 16,
           "a colour key");
   Assert (Size_At (Image_Page (16, 16, "/ColorSpace /DeviceCMYK " & Plain,
                                JPEG (Jpeglib.Images.CMYK_32, 4, CMYK_Values, Baseline)), 0.25) = 16,
           "four components");
   Assert (Size_At (Image_Page (16, 16, "/ColorSpace [/Indexed /DeviceGray 255 <"
                                & [1 .. 512 => '0'] & ">] " & Plain, Gray_Data), 0.25) = 16,
           "indices");
   --  A soft mask has a grid of its own.
   Assert (Size_At (Image_Page (16, 16, "/ColorSpace /DeviceGray /SMask 6 0 R " & Plain, Gray_Data, "",
                                Mask_Dict, Opaque), 0.25) = 4,
           "under a soft mask");
   Assert (Size_At (Image_Page (16, 16, "/ColorSpace /DeviceGray /SMask 6 0 R " & Plain, Gray_Data, "",
                                "/Type /XObject /Subtype /Image /Width 16 /Height 16 /ColorSpace /DeviceGray"
                                & " /BitsPerComponent 8 /Matte [0]", [1 .. 256 => Character'Val (255)]), 0.25) = 16,
           "a matte is taken out on the image's own grid");
   --  Drawn at two sizes that take the same one: one decode; at another, a second.
   declare
      List : DL.Display_List;
   begin
      Build_At (Page_File (" q 16 0 0 16 0 0 cm /Im Do Q q 12 0 0 12 0 0 cm /Im Do Q", 16, 16,
                           "/Width 16 /Height 16 /ColorSpace /DeviceGray " & Plain, Gray_Data), 0.5, List, "shared");
      Assert (DL.Image_Count (List) = 1, "one decode for both:" & DL.Image_Count (List)'Image);
      Build_At (Page_File (" q 16 0 0 16 0 0 cm /Im Do Q q 8 0 0 8 0 0 cm /Im Do Q", 16, 16,
                           "/Width 16 /Height 16 /ColorSpace /DeviceGray " & Plain, Gray_Data), 0.5, List, "two");
      Assert (DL.Image_Count (List) = 2, "a decode for each size:" & DL.Image_Count (List)'Image);
   end;
   --  A dictionary that disagrees with the JPEG is refused at any size.
   declare
      Doc      : Documents.Document;
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Documents.Open_Memory
        (Doc, Image_Page (15, 16, "/ColorSpace /DeviceGray " & Plain, Gray_Data), Limits.Default_Profile, Result);
      DL.Build (List, Doc, 1, Messages, Result, Image_Resolution => 0.25);
      Assert (Result = Invalid_Document, "15 of 16 columns: " & Result'Image);
   end;
end JPEG_Reduced;
