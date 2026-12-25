with Ada.Unchecked_Deallocation;
with Pdflib.Testing.Font_Builder;
with Pdflib.Testing.ICC_Builder;
with Pdflib.Testing.Seeds;
with Pdflib.Testing.Writer;
with Zlib;

package body Pdflib.Testing.Directed is

   use Ada.Strings.Unbounded;
   package D renames Pdflib.Diagnostics;
   package S renames Pdflib.Testing.Seeds;

   function C (Name : String; Data : String; Where : Stage; Expected : Status; Id : D.Code := D.No_Code)
               return Case_Item is
     ((To_Unbounded_String (Name), To_Unbounded_String (Data), Where, Expected, Id));

   function Page (Resources, Content : String; Page_Extra : String := "") return String is
     (S.Emit (S.Page (Resources, Content, Page_Extra)));

   --  A trailer /Prev pointing at its own table.
   function Prev_Cycle return String is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [] /Count 0 >>");
      declare
         Here : constant Natural := W.Position;
      begin
         W.Classic_Xref ("<< /Size 3 /Root 1 0 R /Prev" & Here'Image & " >>");
      end;
      return W.Text;
   end Prev_Cycle;

   function Page_Tree_Cycle return String is
      M : S.Model;
   begin
      S.Add (M, 1, "<< /Type /Catalog /Pages 2 0 R >>");
      S.Add (M, 2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      S.Add (M, 3, "<< /Type /Pages /Parent 2 0 R /Kids [2 0 R] /Count 1 >>");
      return S.Emit (M);
   end Page_Tree_Cycle;

   function Reference_Cycle return String is
      M : S.Model;
   begin
      S.Add (M, 1, "<< /Type /Catalog /Pages 2 0 R >>");
      S.Add (M, 2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 100 100] >>");
      S.Add (M, 3, "<< /Type /Page /Parent 2 0 R /Contents 5 0 R >>");
      S.Add (M, 5, "6 0 R");
      S.Add (M, 6, "5 0 R");
      return S.Emit (M);
   end Reference_Cycle;

   function Form_Recursion return String is
      M : S.Model := S.Page ("/XObject << /A 5 0 R >>", "/A Do");
   begin
      S.Add_Stream (M, 5, "/Type /XObject /Subtype /Form /BBox [0 0 10 10] /Resources << /XObject << /A 5 0 R >> >>",
                    "/A Do");
      return S.Emit (M);
   end Form_Recursion;

   --  Count spaces, deflated (the input is built on the heap).
   function Spaces_Deflated (Count : Positive) return String is
      use type Zlib.Status_Code;
      type Bytes_Access is access Zlib.Byte_Array;
      procedure Free is new Ada.Unchecked_Deallocation (Zlib.Byte_Array, Bytes_Access);
      Input  : Bytes_Access := new Zlib.Byte_Array'(0 .. Count - 1 => 32);
      Status : Zlib.Status_Code;
   begin
      declare
         Output : constant Zlib.Byte_Array := Zlib.Deflate (Input.all, Zlib.Compression_Level'(6), Status);
         Text   : String (1 .. Output'Length);
      begin
         Free (Input);
         if Status /= Zlib.Ok then
            raise Program_Error with "bomb deflate";
         end if;
         for K in Output'Range loop
            Text (K - Output'First + 1) := Character'Val (Natural (Output (K)));
         end loop;
         return Text;
      end;
   end Spaces_Deflated;

   function Flate_Bomb return String is
      M : S.Model := S.Page ("", "");
      O : S.Object_Item := M.Objects (4);
   begin
      O.Dict := To_Unbounded_String ("/Filter /FlateDecode");
      O.Data := To_Unbounded_String (Spaces_Deflated (8_000_000));
      O.Binary := True;
      M.Objects.Replace_Element (4, O);
      return S.Emit (M);
   end Flate_Bomb;

   function Repeat (Text : String; Times : Positive) return String is
      Result : Unbounded_String;
   begin
      for K in 1 .. Times loop
         Append (Result, Text);
      end loop;
      return To_String (Result);
   end Repeat;

   function Image (Dict : String; Data : String) return String is
      M : S.Model := S.Page ("/XObject << /I 5 0 R >>", "q 10 0 0 10 0 0 cm /I Do Q");
   begin
      S.Add_Stream (M, 5, "/Type /XObject /Subtype /Image " & Dict, Data, Binary => True);
      return S.Emit (M);
   end Image;

   --  A Type3 font whose procedure for 'a' is Glyph.
   function Type3 (Glyph : String) return String is
      M : S.Model := S.Page ("/Font << /F 5 0 R >>", "BT /F 10 Tf 10 10 Td (aa) Tj ET");
   begin
      S.Add (M, 5, "<< /Type /Font /Subtype /Type3 /FontBBox [0 0 1000 1000] /FontMatrix [0.001 0 0 0.001 0 0]"
             & " /CharProcs << /a 6 0 R >> /Encoding << /Type /Encoding /Differences [97 /a] >> /FirstChar 97"
             & " /LastChar 97 /Widths [1000] >>");
      S.Add_Stream (M, 6, "", Glyph);
      return S.Emit (M);
   end Type3;

   function Font (Dict_Tail : String; Key : String; Kind : String; Program : String) return String is
      M : S.Model := S.Page ("/Font << /F 5 0 R >>", "BT /F 10 Tf 10 10 Td (AB) Tj ET");
   begin
      S.Add (M, 5, "<< /Type /Font " & Dict_Tail & " /FirstChar 65 /LastChar 66 /Widths [700 600]"
             & " /FontDescriptor 6 0 R >>");
      S.Add (M, 6, "<< /Type /FontDescriptor /FontName /X /Flags 32 /FontBBox [0 0 1000 1000] /ItalicAngle 0"
             & " /Ascent 800 /Descent -200 /CapHeight 500 /StemV 80 /" & Key & " 7 0 R >>");
      S.Add_Stream (M, 7, Kind, Program, Binary => True);
      return S.Emit (M);
   end Font;

   --  A page filled in an ICCBased space of profile Profile.
   function ICC_Page (Profile : String; N : Positive) return String is
      M : S.Model := S.Page ("/ColorSpace << /CS0 [/ICCBased 5 0 R] >>", "/CS0 cs 0 0 1 1 re f");
   begin
      S.Add_Stream (M, 5, "/N" & N'Image, Profile, Binary => True);
      return S.Emit (M);
   end ICC_Page;

   --  A page with one annotation (object 5) and no appearance stream.
   function Annotation_Page (Dict : String) return String is
      M : S.Model := S.Page ("", "", " /Annots [5 0 R]");
   begin
      S.Add (M, 5, "<< /Type /Annot /F 4 " & Dict & " >>");
      return S.Emit (M);
   end Annotation_Page;

   function Encrypted return String is
      M : S.Model := S.Page ("", "");
   begin
      S.Add (M, 9, "<< /Filter /Standard /V 1 /R 2 /O <00> /U <00> /P -4 >>");
      M.Trailer_Extra := To_Unbounded_String (" /Encrypt 9 0 R /ID [<00> <00>]");
      return S.Emit (M);
   end Encrypted;

   function Public_Key return String is
      M : S.Model := S.Page ("", "");
   begin
      S.Add (M, 9, "<< /Filter /Adobe.PubSec /SubFilter /adbe.pkcs7.s5 /V 4 /R 4 /P -4 >>");
      M.Trailer_Extra := To_Unbounded_String (" /Encrypt 9 0 R /ID [<00> <00>]");
      return S.Emit (M);
   end Public_Key;

   function Cases return Case_List is
      CFF : constant String := Font_Builder.Name_Keyed_CFF;
      T1  : constant String := Font_Builder.Type1;
   begin
      return
        [C ("xref /Prev cycle", Prev_Cycle, At_Open, Invalid_Document, D.Xref_Cycle),
         C ("page tree cycle", Page_Tree_Cycle, At_Open, Invalid_Document, D.Page_Tree_Invalid),
         C ("contents through a reference chain", Reference_Cycle, At_Build, Invalid_Document, D.Page_Tree_Invalid),
         C ("form XObject recursion", Form_Recursion, At_Build, Invalid_Document, D.Object_Cycle),
         C ("flate bomb (8 MB from 8 KB)", Flate_Bomb, At_Build, Resource_Limit_Exceeded, D.Limit_Exceeded),
         C ("array nesting bomb", Page ("", Repeat ("[", 5_000) & " Tj"), At_Build, Resource_Limit_Exceeded,
            D.Limit_Exceeded),
         C ("graphics state depth bomb", Page ("", Repeat ("q ", 50_000)), At_Build, Resource_Limit_Exceeded,
            D.Limit_Exceeded),
         C ("operator count bomb", Page ("", Repeat ("0 0 m ", 30_000)), At_Build, Resource_Limit_Exceeded,
            D.Limit_Exceeded),
         C ("integer overflow", Page ("", "99999999999999999999 0 0 1 0 0 cm 0 0 1 1 re f"), At_Build,
            Invalid_Document, D.Number_Out_Of_Range),
         C ("exponent syntax is not a number", Page ("", "1e9 0 0 1 0 0 cm"), At_Build, Invalid_Document,
            D.Token_Malformed),
         C ("coordinate beyond the magnitude limit", Page ("", "0 0 m 900000000 0 l S"), At_Build,
            Resource_Limit_Exceeded, D.Limit_Exceeded),
         C ("singular matrix paints nothing", Page ("", "0 0 0 0 0 0 cm 0 0 1 1 re f"), At_Build, Success),
         C ("page box magnitude", Page ("", "", " /MediaBox [0 0 99999999999 99999999999]"), At_Build,
            Resource_Limit_Exceeded, D.Limit_Exceeded),
         C ("image dimensions bomb", Image ("/Width 2147483647 /Height 2147483647 /ColorSpace /DeviceGray"
                                            & " /BitsPerComponent 8", "x"), At_Build, Resource_Limit_Exceeded,
            D.Limit_Exceeded),
         C ("image data short", Image ("/Width 8 /Height 8 /ColorSpace /DeviceRGB /BitsPerComponent 8", "abc"),
            At_Build, Invalid_Document, D.Image_Invalid),
         C ("image bits invalid", Image ("/Width 2 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 7",
                                         [1 .. 12 => 'x']), At_Build, Invalid_Document, D.Image_Invalid),
         C ("corrupt JPEG", Image ("/Width 8 /Height 8 /ColorSpace /DeviceRGB /BitsPerComponent 8"
                                   & " /Filter /DCTDecode", S.JPEG (8) (1 .. 40) & [1 .. 40 => 'z']), At_Build,
            Invalid_Document, D.Filter_Data_Corrupt),
         C ("JPX image", Image ("/Width 8 /Height 8 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /JPXDecode",
                                "jp2"), At_Build, Invalid_Document, D.Filter_Data_Corrupt),
         C ("JBIG2 image", Image ("/Width 8 /Height 8 /ImageMask true /Filter /JBIG2Decode",
                                  --  a page information segment cut off after 3 of its 19 bytes
                                  [Character'Val (0), Character'Val (0), Character'Val (0), Character'Val (0),
                                   Character'Val (16#30#), Character'Val (0), Character'Val (1), Character'Val (0),
                                   Character'Val (0), Character'Val (0), Character'Val (19), Character'Val (0),
                                   Character'Val (0), Character'Val (8)]),
            At_Build, Invalid_Document, D.Filter_Data_Corrupt),
         C ("unknown filter", Image ("/Width 1 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /Zip",
                                     "x"), At_Build, Unsupported_Feature, D.Filter_Unknown),
         C ("PostScript tint transform", Page ("/ColorSpace << /S [/Separation /X /DeviceGray << /FunctionType 4"
                                               & " /Domain [0 1] /Range [0 1] >>] >>", "/S cs 1 scn 0 0 1 1 re f"),
            At_Build, Unsupported_Feature, D.Function_Invalid),
         C ("DeviceN of nine colorants", Page ("/ColorSpace << /S [/DeviceN [/A /B /C /D /E /F /G /H /I] /DeviceGray"
                                               & " << /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 1 >>] >>",
                                               "/S cs 0 0 1 1 re f"),
            At_Build, Unsupported_Feature, D.Colour_Space_Unsupported),
         C ("synthesized line beyond the coordinate magnitude",
            Annotation_Page ("/Subtype /Line /Rect [0 0 10 10] /L [0 0 99999999999 0]"), At_Build,
            Resource_Limit_Exceeded, D.Limit_Exceeded),
         C ("InkList entry that is not a point list", Annotation_Page ("/Subtype /Ink /Rect [0 0 10 10] /InkList [7]"),
            At_Build, Success, D.Object_Malformed),
         C ("no synthesized appearance for a 3D annotation", Annotation_Page ("/Subtype /3D /Rect [0 0 10 10]"),
            At_Build, Unsupported_Feature, D.Annotation_Appearance_Missing),
         C ("FreeText DA with a string operand", Annotation_Page ("/Subtype /FreeText /Rect [0 0 10 10]"
                                                                  & " /DA ((x) Tj) /Contents (a)"),
            At_Build, Success, D.Object_Malformed),
         C ("truncated ICC profile", ICC_Page (ICC_Builder.RGB_Matrix (Fault => ICC_Builder.Truncated), 3),
            At_Build, Success, D.Resource_Invalid),
         C ("ICC device link", ICC_Page (ICC_Builder.RGB_Matrix (Fault => ICC_Builder.Device_Link), 3), At_Build,
            Success, D.Colour_Space_Unsupported),
         C ("ICC grid of 255 points per input", ICC_Page (ICC_Builder.CMYK_AtoB (Claimed => 255), 4), At_Build,
            Resource_Limit_Exceeded, D.Limit_Exceeded),
         C ("corrupt TrueType glyph", Font ("/Subtype /TrueType /BaseFont /X", "FontFile2", "",
                                           Font_Builder.TrueType (Corrupt_Glyph => 1)), At_Build,
            Invalid_Document, D.Font_Invalid),
         C ("truncated CFF", Font ("/Subtype /Type1 /BaseFont /X", "FontFile3", "/Subtype /Type1C",
                                  CFF (CFF'First .. CFF'First + CFF'Length / 3)), At_Build, Invalid_Document,
            D.Font_Invalid),
         C ("truncated Type 1", Font ("/Subtype /Type1 /BaseFont /X", "FontFile", "",
                                     T1 (T1'First .. T1'First + T1'Length / 3)), At_Build, Invalid_Document,
            D.Font_Invalid),
         C ("damaged colour glyph PNG", Font ("/Subtype /TrueType /BaseFont /X", "FontFile2", "",
                                             Font_Builder.Bitmap_Font (Font_Builder.CBDT_Strike, Corrupt => True)),
            At_Build, Invalid_Document, D.Font_Invalid),
         C ("cut-short glyph bitmap", Font ("/Subtype /TrueType /BaseFont /X", "FontFile2", "",
                                           Font_Builder.Bitmap_Font (Font_Builder.Coverage_Strike, Corrupt => True)),
            At_Build, Invalid_Document, D.Font_Invalid),
         C ("Type3 procedure without d0 or d1", Type3 ("0 0 1000 1000 re f"), At_Build, Invalid_Document,
            D.Font_Invalid),
         C ("Type3 d1 procedure setting a colour", Type3 ("1000 0 0 0 1000 1000 d1 1 0 0 rg 0 0 1000 1000 re f"),
            At_Build, Invalid_Document, D.Font_Invalid),
         C ("Type3 procedure showing its own font", Type3 ("1000 0 d0 BT /F 1 Tf (a) Tj ET"), At_Build,
            Invalid_Document, D.Object_Cycle),
         C ("encrypted document", Encrypted, At_Open, Invalid_Document, D.Encryption_Malformed),
         C ("public-key encryption", Public_Key, At_Open, Encrypted_Document, D.Encryption_Present),
         C ("not a PDF", "GIF89a" & [1 .. 100 => ASCII.NUL], At_Open, Invalid_Document, D.Header_Missing)];
   end Cases;

end Pdflib.Testing.Directed;
