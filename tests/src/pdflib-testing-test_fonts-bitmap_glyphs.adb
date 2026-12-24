separate (Pdflib.Testing.Test_Fonts)
procedure Bitmap_Glyphs (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   package TX renames Pdflib.Text;
   use type FB.Bitmap_Kind;
   Show : constant String := "BT /F1 10 Tf 20 30 Td (A) Tj ET";

   --  The square: (100,0)-(600,500) at size 10 from (20,30).
   function Inside (X, Y : Natural) return Boolean is (X in 21 .. 25 and then Y in 30 .. 34);

   procedure Check
     (Kind : FB.Bitmap_Kind; Content : String := Show; Red : Boolean; Label : String)
   is
      List     : DL.Display_List;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
      S        : R.Surface;
      Wrong    : Natural := 0;
      Target   : TX.Extracted_Text;

      --  Counts into Wrong the pixels around the square that are not as expected.
      procedure Count_Wrong_Pixels is
      begin
         for Y in 25 .. 39 loop
            for X in 16 .. 30 loop
               declare
                  P : constant R.Pixel_Value := R.Pixel (S, X, 99 - Y);
                  Painted : constant Boolean :=
                    (if Red then P.R > 200 and then P.G < 50 and then P.B < 50
                     else P.R < 50 and then P.G < 50 and then P.B < 50);
                  Blank   : constant Boolean := P.R > 200 and then P.G > 200 and then P.B > 200;
               begin
                  if (if Inside (X, Y) then not Painted else not Blank) then
                     Wrong := Wrong + 1;
                  end if;
               end;
            end loop;
         end loop;
      end Count_Wrong_Pixels;
   begin
      Build (File (Content, "/F1 5 0 R", Bitmap_Objects (Kind)), List, Messages, Result);
      Assert (Result = Success, Label & " build: " & Result'Image);
      Assert (Count (List, DC.Draw_Image) = 1 and then Count (List, DC.Fill_Path) = 0, Label & ": one image");
      declare
         Info : constant DL.Image_Info := DL.Image (List, DL.Element (List, Find (List, DC.Draw_Image)).Image);
      begin
         Assert (Info.Width = 5 and then Info.Height = 5, Label & ": the strike's pixels");
         Assert (Info.Stencil = (Kind = FB.Coverage_Strike), Label & ": stencil only for coverage");
      end;
      R.Render (List, 72.0, S, Messages, Result, (Samples => R.Aliased_1x1, others => <>));
      Assert (Result = Success, Label & " render: " & Result'Image);
      Count_Wrong_Pixels;
      Assert (Wrong = 0, Label & ": the glyph's pixels differ in" & Wrong'Image);
      TX.Extract (List, Target, Messages, Result);
      Assert (Result = Success and then TX.Cluster_Count (Target) = 1, Label & ": one cluster");
      Assert (TX.Cluster (Target, 1).Has_Ink
              and then abs (TX.Cluster (Target, 1).Ink.Lower_Left.X - 21.0) < 1.0E-6
              and then abs (TX.Cluster (Target, 1).Ink.Lower_Left.Y - 30.0) < 1.0E-6
              and then abs (TX.Cluster (Target, 1).Ink.Upper_Right.X - 26.0) < 1.0E-6
              and then abs (TX.Cluster (Target, 1).Ink.Upper_Right.Y - 35.0) < 1.0E-6,
              Label & ": the bitmap's box is the ink");
   end Check;

   --  Per bitmap kind: a missing glyph, clip and invisible modes, a damaged bitmap.
   procedure Missing_And_Damaged is
   begin
      for Kind in FB.Bitmap_Kind loop
         --  Glyph 3 (C) has no bitmap; a clip mode cannot use one; a damaged one.
         Assert (Build_Status ("BT /F1 10 Tf (C) Tj ET", Bitmap_Objects (Kind), Expect => Diag.Glyph_Missing)
                 = Unsupported_Feature, Kind'Image & ": no bitmap, Strict");
         declare
            Outcome : constant Status := Build_Status ("BT /F1 10 Tf (C) Tj ET", Bitmap_Objects (Kind),
                                                       DL.Best_Effort, Expect => Diag.Glyph_Missing);
         begin
            Assert (Outcome = Incomplete_Rendering, Kind'Image & ": no bitmap, Best_Effort: " & Outcome'Image);
         end;
         Assert (Build_Status ("BT /F1 10 Tf 7 Tr (A) Tj ET", Bitmap_Objects (Kind),
                               Expect => Diag.Feature_Unsupported) = Unsupported_Feature, Kind'Image & ": clip");
         Assert (Build_Status ("BT /F1 10 Tf 3 Tr (A) Tj ET", Bitmap_Objects (Kind)) = Success,
                 Kind'Image & ": invisible");
         Assert (Build_Status (Show, Bitmap_Objects (Kind, Corrupt => True), Expect => Diag.Font_Invalid)
                 = Invalid_Document, Kind'Image & ": damaged, Strict");
         Assert (Build_Status (Show, Bitmap_Objects (Kind, Corrupt => True), DL.Best_Effort,
                               Expect => Diag.Font_Invalid) = Incomplete_Rendering,
                 Kind'Image & ": damaged, Best_Effort");
      end loop;
   end Missing_And_Damaged;

   --  The image pixel limit stops PNG, JPEG and TIFF strikes.
   procedure Pixel_Limits is
      Small : Limits.Limit_Profile := Limits.Default_Profile;
   begin
      Small.Image_Pixels := 24;
      Assert (Build_Status (Show, Bitmap_Objects (FB.CBDT_Strike), Profile => Small,
                            Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded, "PNG pixel limit");
      Assert (Build_Status (Show, Bitmap_Objects (FB.Sbix_Jpeg_Strike), Profile => Small,
                            Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded, "JPEG pixel limit");
      Assert (Build_Status (Show, Bitmap_Objects (FB.Sbix_Tiff_Strike), Profile => Small,
                            Expect => Diag.Limit_Exceeded) = Resource_Limit_Exceeded, "TIFF pixel limit");
   end Pixel_Limits;

   --  A TIFF turned a quarter (Orientation 6) is drawn upright.
   procedure Turned_TIFF is
      List     : DL.Display_List;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
      Target   : TX.Extracted_Text;
      Turned   : constant String :=
        FB.TIFF (3, 5, [for I in 1 .. 45 => Character'Val (if I mod 3 = 1 then 255 else 0)], Orientation => 6);
   begin
      Build (File (Show, "/F1 5 0 R", Sbix_Objects ("tiff", Turned)), List, Messages, Result);
      Assert (Result = Success, "turned TIFF build: " & Result'Image);
      declare
         Info : constant DL.Image_Info := DL.Image (List, DL.Element (List, Find (List, DC.Draw_Image)).Image);
      begin
         Assert (Info.Width = 5 and then Info.Height = 3, "turned TIFF: drawn upright, 5 x 3");
      end;
      TX.Extract (List, Target, Messages, Result);
      Assert (Result = Success and then TX.Cluster_Count (Target) = 1, "turned TIFF: one cluster");
      Assert (abs (TX.Cluster (Target, 1).Ink.Upper_Right.X - TX.Cluster (Target, 1).Ink.Lower_Left.X - 5.0) < 1.0E-6
              and then abs (TX.Cluster (Target, 1).Ink.Upper_Right.Y - TX.Cluster (Target, 1).Ink.Lower_Left.Y
                            - 3.0) < 1.0E-6,
              "turned TIFF: the ink box is the upright picture's, 5 x 3");
   end Turned_TIFF;

   --  A TIFF with unassociated alpha: its two left columns are transparent.
   procedure TIFF_Alpha is
      List     : DL.Display_List;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
      S        : R.Surface;
      Wrong    : Natural := 0;
      Pixels   : constant String :=
        [for I in 1 .. 100 =>
           Character'Val (if (I - 1) mod 4 = 0 then 255
                          elsif (I - 1) mod 4 = 3 then (if (I - 1) / 4 mod 5 < 2 then 0 else 255) else 0)];
   begin
      Build (File (Show, "/F1 5 0 R", Sbix_Objects ("tiff", FB.TIFF (5, 5, Pixels, Alpha => True))),
             List, Messages, Result);
      Assert (Result = Success, "TIFF with alpha build: " & Result'Image);
      R.Render (List, 72.0, S, Messages, Result, (Samples => R.Aliased_1x1, others => <>));
      Assert (Result = Success, "TIFF with alpha render: " & Result'Image);
      for Y in 30 .. 34 loop
         for X in 21 .. 25 loop
            declare
               P : constant R.Pixel_Value := R.Pixel (S, X, 99 - Y);
            begin
               if (if X <= 22 then not (P.R > 200 and then P.G > 200 and then P.B > 200)
                   else not (P.R > 200 and then P.G < 50 and then P.B < 50))
               then
                  Wrong := Wrong + 1;
               end if;
            end;
         end loop;
      end loop;
      Assert (Wrong = 0, "TIFF with alpha: transparent columns show the page, in" & Wrong'Image & " pixels");
   end TIFF_Alpha;

   --  Repeated glyphs share one decoded image.
   procedure Shared_Image is
      List     : DL.Display_List;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
   begin
      Build (File ("BT /F1 10 Tf (AAA) Tj ET", "/F1 5 0 R", Bitmap_Objects (FB.CBDT_Strike)), List, Messages,
             Result);
      Assert (Result = Success and then Count (List, DC.Draw_Image) = 3 and then DL.Image_Count (List) = 1,
              "one image for a repeated glyph:" & DL.Image_Count (List)'Image);
   end Shared_Image;
begin
   Check (FB.Coverage_Strike, Red => False, Label => "EBDT");
   Check (FB.Coverage_Strike, "1 0 0 rg " & Show, Red => True, Label => "EBDT in the fill colour");
   Check (FB.Coverage_Strike, "1 0 0 RG 0 0 1 rg BT /F1 10 Tf 1 Tr 20 30 Td (A) Tj ET", Red => True,
          Label => "EBDT mode 1 in the stroke colour");
   Check (FB.CBDT_Strike, Red => True, Label => "CBDT");
   Check (FB.CBDT_Strike, "0 0 1 rg " & Show, Red => True, Label => "CBDT keeps its colours");
   Check (FB.Sbix_Strike, Red => True, Label => "sbix");
   Check (FB.Sbix_Jpeg_Strike, Red => True, Label => "sbix JPEG");
   Check (FB.Sbix_Tiff_Strike, Red => True, Label => "sbix TIFF");
   Missing_And_Damaged;
   Pixel_Limits;
   --  A TIFF turned a quarter (Orientation 6): stored 3 x 5, drawn 5 x 3, its box the upright size.
   Turned_TIFF;
   --  A TIFF with unassociated alpha: its two left columns transparent.
   TIFF_Alpha;
   --  Repeated glyphs share one decoded image.
   Shared_Image;
end Bitmap_Glyphs;
