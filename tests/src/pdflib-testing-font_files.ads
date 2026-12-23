with Ada.Strings.Unbounded;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Limits;
with Pdflib.Testing.Font_Builder;

--  @summary
--  One-page test documents with the in-memory test fonts.
package Pdflib.Testing.Font_Files is

   use Ada.Strings.Unbounded;

   package DL renames Pdflib.Display_Lists;
   package Diag renames Pdflib.Diagnostics;
   package FB renames Pdflib.Testing.Font_Builder;

   type Extra is record
      Number    : Positive;
      Dict      : Unbounded_String;
      Data      : Unbounded_String;
      Is_Stream : Boolean;
   end record;

   type Extra_List is array (Positive range <>) of Extra;

   No_Extra : constant Extra_List (1 .. 0) := [others => (1, Null_Unbounded_String, Null_Unbounded_String, False)];

   function Obj (Number : Positive; Text : String) return Extra is
     (Number, To_Unbounded_String (Text), Null_Unbounded_String, False);

   function Str (Number : Positive; Dict : String; Data : String) return Extra is
     (Number, To_Unbounded_String (Dict), To_Unbounded_String (Data), True);

   --  One page (MediaBox 200 x 100, Page_Extra added to its dictionary) whose
   --  /Font resources are Fonts, other resources Other_Resources and whose
   --  content is Content; Objects are added from number 5; Catalog_Extra is
   --  added to the catalog.
   function File (Content : String; Fonts : String; Objects : Extra_List; Other_Resources : String := "";
                  Page_Extra : String := ""; Catalog_Extra : String := "") return Byte_Array;

   --  The URW base35 directory under share/.
   function Fonts_Dir return String;

   --  Opens Data and builds page 1.
   procedure Build
     (Data       : Byte_Array;
      List       : in out DL.Display_List;
      Messages   : out Diag.Diagnostic_List;
      Result     : out Status;
      Mode       : DL.Build_Mode := DL.Strict;
      Profile    : Limits.Limit_Profile := Limits.Default_Profile;
      Font_Dir   : String := "");

   --  Width array for codes 32 .. 97 of the test fonts.
   function Widths return String;





   Descriptor_Tail : constant String :=
     " /FontBBox [0 0 1300 500] /ItalicAngle 0 /Ascent 800 /Descent -200 /CapHeight 500 /StemV 80";

   --  /F1 5 0 R: a simple TrueType font, with Flags and Encoding as given.
   function TrueType_Objects
     (Maps : FB.Cmap_Kind := FB.Unicode_And_Mac; Flags : Natural := 32; Encoding : String := "/WinAnsiEncoding";
      Corrupt : Natural := 0) return Extra_List is
     (Extra_List'[Obj (5, "<< /Type /Font /Subtype /TrueType /BaseFont /TestTT /FirstChar 32 /LastChar 97 /Widths "
           & Widths
           & (if Encoding'Length > 0 then " /Encoding " & Encoding else "") & " /FontDescriptor 6 0 R >>"),
      Obj (6, "<< /Type /FontDescriptor /FontName /TestTT /Flags" & Flags'Image & Descriptor_Tail
           & " /FontFile2 7 0 R >>"),
      Str (7, "", FB.TrueType (Maps, Corrupt))]);

   --  /F1 5 0 R: a simple Type1 font with a bare CFF program.
   function CFF_Objects (Encoding : String := "") return Extra_List is
     (Extra_List'[Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /TestCFF /FirstChar 32 /LastChar 97 /Widths "
           & Widths
           & (if Encoding'Length > 0 then " /Encoding " & Encoding else "") & " /FontDescriptor 6 0 R >>"),
      Obj (6, "<< /Type /FontDescriptor /FontName /TestCFF /Flags 4" & Descriptor_Tail & " /FontFile3 7 0 R >>"),
      Str (7, "/Subtype /Type1C", FB.Name_Keyed_CFF)]);

   --  /F1 5 0 R: a simple Type1 font with an embedded Type 1 (FontFile) program.
   function Type1_Objects (Encoding : String := ""; Hexadecimal : Boolean := False; Length1 : Boolean := True)
     return Extra_List is
     (Extra_List'[Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /TestT1 /FirstChar 32 /LastChar 97 /Widths "
           & Widths
           & (if Encoding'Length > 0 then " /Encoding " & Encoding else "") & " /FontDescriptor 6 0 R >>"),
      Obj (6, "<< /Type /FontDescriptor /FontName /TestT1 /Flags 4" & Descriptor_Tail & " /FontFile 7 0 R >>"),
      Str (7, (if Length1 then "/Length1" & FB.Type1_Clear_Length'Image & " /Length2 0 /Length3 0" else ""),
           FB.Type1 (Hexadecimal))]);

   --  /F1 5 0 R: a simple TrueType font with a bitmap-only program.
   function Bitmap_Objects (Kind : FB.Bitmap_Kind; Corrupt : Boolean := False) return Extra_List is
     (Extra_List'[Obj (5, "<< /Type /Font /Subtype /TrueType /BaseFont /TestBitmap /FirstChar 32 /LastChar 97"
           & " /Widths " & Widths & " /Encoding /WinAnsiEncoding /FontDescriptor 6 0 R >>"),
      Obj (6, "<< /Type /FontDescriptor /FontName /TestBitmap /Flags 32" & Descriptor_Tail & " /FontFile2 7 0 R >>"),
      Str (7, "", FB.Bitmap_Font (Kind, Corrupt))]);

   --  /F1 5 0 R: Bitmap_Objects' font over FB.Sbix_Font (Tag, Picture).
   function Sbix_Objects (Tag, Picture : String) return Extra_List is
     (Extra_List'[Obj (5, "<< /Type /Font /Subtype /TrueType /BaseFont /TestBitmap /FirstChar 32 /LastChar 97"
           & " /Widths " & Widths & " /Encoding /WinAnsiEncoding /FontDescriptor 6 0 R >>"),
      Obj (6, "<< /Type /FontDescriptor /FontName /TestBitmap /Flags 32" & Descriptor_Tail & " /FontFile2 7 0 R >>"),
      Str (7, "", FB.Sbix_Font (Tag, Picture))]);

   --  /F1 5 0 R: a Type0 font with the CID-keyed CFF program.
   function CID_Objects (Encoding : String := "/Identity-H"; Metrics : String := "/DW 1000";
                         Extra_Objects : Extra_List := [1 .. 0 => Obj (1, "")]) return Extra_List is
     (Extra_List'[Obj (5, "<< /Type /Font /Subtype /Type0 /BaseFont /TestCID /Encoding " & Encoding
           & " /DescendantFonts [8 0 R] >>"),
      Obj (8, "<< /Type /Font /Subtype /CIDFontType0 /BaseFont /TestCID /CIDSystemInfo << /Registry (Adobe)"
           & " /Ordering (Identity) /Supplement 0 >> /FontDescriptor 6 0 R " & Metrics & " >>"),
      Obj (6, "<< /Type /FontDescriptor /FontName /TestCID /Flags 4" & Descriptor_Tail & " /FontFile3 7 0 R >>"),
      Str (7, "/Subtype /CIDFontType0C", FB.CID_Keyed_CFF)] & Extra_Objects);

   --  /F1 5 0 R: a Type0 font over a CIDFontType2 TrueType program.
   function CID_TrueType_Objects (Maps : FB.Cmap_Kind; Map : String := "/Identity";
                                  Extra_Objects : Extra_List := [1 .. 0 => Obj (1, "")]) return Extra_List is
     (Extra_List'[Obj (5, "<< /Type /Font /Subtype /Type0 /BaseFont /TestCT /Encoding /Identity-H"
           & " /DescendantFonts [8 0 R] >>"),
      Obj (8, "<< /Type /Font /Subtype /CIDFontType2 /BaseFont /TestCT /CIDSystemInfo << /Registry (Adobe)"
           & " /Ordering (Identity) /Supplement 0 >> /FontDescriptor 6 0 R /CIDToGIDMap " & Map
           & " /W [1 [700 600 1300 500 250]] >>"),
      Obj (6, "<< /Type /FontDescriptor /FontName /TestCT /Flags 4" & Descriptor_Tail & " /FontFile2 7 0 R >>"),
      Str (7, "", FB.TrueType (Maps))] & Extra_Objects);

end Pdflib.Testing.Font_Files;
