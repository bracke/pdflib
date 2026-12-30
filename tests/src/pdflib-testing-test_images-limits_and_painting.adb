separate (Pdflib.Testing.Test_Images)
procedure Limits_And_Painting (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   S : R.Surface;

   --  A compression bomb and the image byte budget.
   procedure Bomb_And_Byte_Budget is
      Profile : Limits.Limit_Profile := Limits.Default_Profile;
   begin
      Profile.Decoded_Stream_Bytes := 65_536;
      Expect_Failure (Image_Page (4, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode",
                                  Flate ([1 .. 1_048_576 => Character'Val (0)])),
                      Resource_Limit_Exceeded, Diagnostics.Limit_Exceeded, "bomb", Profile);
      Profile := Limits.Default_Profile;
      Profile.Image_Decoded_Bytes := 1_000;
      Expect_Failure (Image_Page (100, 100, "/ColorSpace /DeviceGray /BitsPerComponent 8", ""),
                      Resource_Limit_Exceeded, Diagnostics.Limit_Exceeded, "image byte budget", Profile);
   end Bomb_And_Byte_Budget;

   --  An unsupported image filter in Best_Effort: flagged, omitted, incomplete.
   procedure Unsupported_Filter is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /Crypt", "xx"), List,
             Messages, Result, DL.Best_Effort);
      Assert (Result = Incomplete_Rendering and then DL.Is_Built (List) and then not DL.Is_Complete (List),
              "unsupported image filter, best effort " & Result'Image);
      Assert (Messages.Flags (Diagnostics.Unsupported_Visible_Content), "unsupported image flag");
      Assert (not Messages.Has_Error and then Messages.Contains (Diagnostics.Filter_Unsupported),
              "unsupported image downgraded to a warning");
      R.Render (List, 72.0, S, Messages, Result);
      Assert (Result = Incomplete_Rendering, "unsupported image: incomplete rendering");
   end Unsupported_Filter;

   --  An image drawn twice is decoded once and stored once.
   procedure Shared_Image is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Page_File ("q 2 0 0 1 0 0 cm /Im Do Q q 2 0 0 1 2 0 cm /Im Do Q", 4, 1,
                        "/Width 2 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8", Bin ([0, 255])),
             List, Messages, Result);
      Assert (Result = Success and then DL.Length (List) = 2, "two draws");
      Assert (DL.Element (List, 1).Image = 1 and then DL.Element (List, 2).Image = 1, "shared image");
      Assert (DL.Image_Count (List) = 1, "one stored image");
      Assert (DL.Image (List, 1) = (Width => 2, Height => 1, Stencil => False, Has_Alpha => False,
                                    Interpolate => False, Reduced => False), "image info");
      R.Render (List, 72.0, S, Messages, Result);
      Assert (Grey (S, 0, 0) = 0 and then Grey (S, 1, 0) = 255 and then Grey (S, 2, 0) = 0
              and then Grey (S, 3, 0) = 255, "two placements");
   end Shared_Image;

   --  Rotated, clipped and interpolated images: tiles equal the whole render.
   procedure Rotated_Clipped is
   begin
      for Smooth in Boolean loop
         declare
            List     : DL.Display_List;
            Messages : Diagnostics.Diagnostic_List;
            Result   : Status;
            Data     : String (1 .. 64);
            Whole    : R.Surface;
            Page     : R.Pixel_Rectangle;
         begin
            for K in Data'Range loop
               Data (K) := Character'Val ((K * 37) mod 256);
            end loop;
            Build (Page_File ("q 10 10 60 50 re W n 40 30 -30 40 45 15 cm /Im Do Q", 100, 100,
                              "/Width 8 /Height 8 /ColorSpace /DeviceGray /BitsPerComponent 8 /Interpolate "
                              & (if Smooth then "true" else "false"), Data), List, Messages, Result);
            Assert (Result = Success, "rotated build");
            declare
               Device : constant Geometry.Matrix := R.Page_Transform (List, 97.0);
            begin
               R.Page_Region (List, 97.0, Page, Result);
               R.Render_Tile (List, Device, Page, Whole, Messages, Result);
               Assert (Result = Success, "whole");
               --  Clip: nothing outside the clip rectangle is painted.
               Assert (R.Pixel (Whole, 5, 5) = (255, 255, 255, 255), "outside clip");
               declare
                  Painted : Natural := 0;
               begin
                  for Y in 0 .. Page.Height - 1 loop
                     for X in 0 .. Page.Width - 1 loop
                        if R.Pixel (Whole, X, Y) /= (255, 255, 255, 255) then
                           Painted := Painted + 1;
                        end if;
                     end loop;
                  end loop;
                  Assert (Painted > 1_000, "rotated image painted" & Painted'Image);
               end;
               declare
                  Y : Natural := 0;
               begin
                  while Y < Page.Height loop
                     declare
                        X : Natural := 0;
                        H : constant Positive := Natural'Min (13, Page.Height - Y);
                     begin
                        while X < Page.Width loop
                           declare
                              W    : constant Positive := Natural'Min (17, Page.Width - X);
                              Tile : R.Surface;
                           begin
                              R.Render_Tile (List, Device, (X, Y, W, H), Tile, Messages, Result);
                              Assert (Result = Success, "tile");
                              for TY in 0 .. H - 1 loop
                                 for TX in 0 .. W - 1 loop
                                    Assert (R.Pixel (Tile, TX, TY) = R.Pixel (Whole, X + TX, Y + TY),
                                            "tile pixel" & Natural'(X + TX)'Image & Natural'(Y + TY)'Image);
                                 end loop;
                              end loop;
                           end;
                           X := X + 17;
                        end loop;
                     end;
                     Y := Y + 13;
                  end loop;
               end;
            end;
         end;
      end loop;
   end Rotated_Clipped;
begin
   --  Dimensions are validated before any sample is decoded.
   Expect_Failure (Page_File ("/Im Do", 1, 1, "/Width 40000 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8",
                              ""),
                   Resource_Limit_Exceeded, Diagnostics.Limit_Exceeded, "oversized width");
   Expect_Failure (Page_File ("/Im Do", 1, 1, "/Width 30000 /Height 30000 /ColorSpace /DeviceGray"
                              & " /BitsPerComponent 8", ""),
                   Resource_Limit_Exceeded, Diagnostics.Limit_Exceeded, "oversized pixels");
   Expect_Failure (Page_File ("/Im Do", 1, 1, "/Width 0 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8", ""),
                   Invalid_Document, Diagnostics.Image_Invalid, "zero width");
   --  Decoded sample counts must match exactly.
   Expect_Failure (Image_Page (4, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8", Bin ([1, 2, 3])),
                   Invalid_Document, Diagnostics.Image_Invalid, "short samples");
   Expect_Failure (Image_Page (4, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8", Bin ([1, 2, 3, 4, 5])),
                   Invalid_Document, Diagnostics.Image_Invalid, "long samples");
   --  A compression bomb stops at the decoded-stream budget.
   Bomb_And_Byte_Budget;
   --  Corrupt JPX data; JBIG2 and Crypt: visible failures, and omitted with a flag in Best_Effort.
   Expect_Failure (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /JPXDecode", "xx"),
                   Invalid_Document, Diagnostics.Filter_Data_Corrupt, "corrupt JPX");
   Expect_Failure (Image_Page (2, 1, "/ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /JBIG2Decode", "xx"),
                   Invalid_Document, Diagnostics.Filter_Data_Corrupt, "corrupt JBIG2");
   Unsupported_Filter;
   --  An image drawn twice is decoded once and stored once.
   Shared_Image;
   --  Rotated, clipped image: identical in tiles and in the whole render;
   --  interpolated images too.
   Rotated_Clipped;
end Limits_And_Painting;
