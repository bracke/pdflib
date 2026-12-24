separate (Pdflib.Testing.Test_Transparency)
procedure Transfer_Tiling (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   S : R.Surface;

   Invert : constant String := "<< /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >>";

   --  A 1 x 1 page filled, under an inverting transfer, with a 1 x 1 tiling pattern whose cell is Cell, its
   --  resources Cell_Resources; More are objects 6 and on, which the cell may use.
   function Page (Cell : String; Cell_Resources : String := ""; More : Extra_List := No_Extra) return Byte_Array is
     (File ("/G gs /Pattern cs /P scn 0 0 1 1 re f", 1, 1,
            "/ExtGState << /G << /TR " & Invert & " >> >> /Pattern << /P 5 0 R >>",
            Extra_List'[1 => Str ("/Type /Pattern /PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 1 1]"
                                  & " /XStep 1 /YStep 1 /Resources << " & Cell_Resources & " >>", Cell)] & More));

   Pixel : constant String := "" & Character'Val (51) & Character'Val (128) & Character'Val (204);
   Image : constant String :=
     "/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceRGB";
   Mask  : constant Extra :=
     Str ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray",
          "" & Character'Val (255));

   Half  : constant String := "/ExtGState << /H << /ca 0.5 >> /K << /CA 0.5 >> /M << /BM /Multiply >> >>";
   Blue  : constant String := " 0.2 0.5 0.8 rg 0 0 1 1 re f";
begin
   --  ISO 32000-2 11.7.5.2: an opaque cell takes the painting object's transfer.
   Draw (Page (Blue), S, "opaque cell");
   Check_Pixel (S, 0, 0, 204, 128, 51, 1, "D32 an opaque tiling cell is inverted");
   Draw (Page ("0 0 1 rg 0 0 1 1 re f" & Blue & " 1 0 0 RG 0 0 m 0 0 l S", Half), S, "opaque objects");
   Check_Pixel (S, 0, 0, 204, 128, 51, 1, "D32 several opaque objects: inverted");
   --  One object of the cell that is not fully opaque: the default transfer for the whole pattern.
   Draw (Page ("/H gs" & Blue, Half), S, "half cell");
   Check_Pixel (S, 0, 0, 153, 191, 230, 1, "D32 a cell with alpha 0.5: no transfer");
   Draw (Page (Blue & " /H gs 0 0 0 0 re f", Half), S, "empty translucent object");
   Check_Pixel (S, 0, 0, 51, 128, 204, 1, "D32 a translucent object that paints nothing: no transfer");
   Draw (Page (Blue & " q /K gs 1 0 0 RG 0 0 m 0 0 l S Q", Half), S, "translucent stroke");
   Check_Pixel (S, 0, 0, 51, 128, 204, 1, "D32 a translucent stroke in the cell: no transfer");
   Draw (Page (Blue & " /M gs 0 0 0 0 re f", Half), S, "multiply");
   Check_Pixel (S, 0, 0, 51, 128, 204, 1, "D32 a blend mode other than Normal in the cell: no transfer");
   --  Images: one with an /SMask is not fully opaque; one without is.
   Draw (Page (Blue & " /Im Do", "/XObject << /Im 6 0 R >>", [1 => Str (Image, Pixel)]), S, "opaque image");
   Check_Pixel (S, 0, 0, 204, 128, 51, 1, "D32 an opaque image in the cell: inverted");
   Draw (Page (Blue & " /Im Do", "/XObject << /Im 6 0 R >>", [Str (Image & " /SMask 7 0 R", Pixel), Mask]), S,
         "smask image");
   Check_Pixel (S, 0, 0, 51, 128, 204, 1, "D32 an image with an SMask in the cell: no transfer");
   --  Without a transfer of its own the translucent cell paints as before.
   Draw (File ("/Pattern cs /P scn 0 0 1 1 re f", 1, 1, "/Pattern << /P 5 0 R >>",
               [Str ("/Type /Pattern /PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 1 1] /XStep 1 /YStep 1"
                     & " /Resources << " & Half & " >>", "/H gs" & Blue)]), S, "no transfer");
   Check_Pixel (S, 0, 0, 153, 191, 230, 1, "D32 the translucent cell without a transfer");
end Transfer_Tiling;
