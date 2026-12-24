separate (Pdflib.Testing.Test_Fonts)
procedure Malformed_Dictionaries (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   Square : constant Box := (21.0, 30.0, 26.0, 35.0);
   TT     : constant Extra_List := TrueType_Objects;
   CID    : constant Extra_List := CID_Objects;
   CT     : constant Extra_List := CID_TrueType_Objects (FB.Unicode_And_Mac);
   Show   : constant String := "BT /F1 10 Tf 20 30 Td <0064> Tj ET";
   Failures : Unbounded_String;

   --  Builds Content over Objects and checks the status and, unless No_Code, a diagnostic.
   procedure Check (Content : String; Objects : Extra_List; Expect : Status; Code : Diag.Code; Label : String;
                    Font_Dir : String := ""; Profile : Limits.Limit_Profile := Limits.Default_Profile)
   is
      List     : DL.Display_List;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
   begin
      Build (File (Content, "/F1 5 0 R", Objects), List, Messages, Result, Profile => Profile, Font_Dir => Font_Dir);
      if Result /= Expect or else not (Code = Diag.No_Code or else Diag.Contains (Messages, Code))
        or else Diag.Contains (Messages, Diag.Duplicate_Key)   --  each case states every key once
      then
         Append (Failures, "; " & Label & ": " & Result'Image);
      end if;
   end Check;

   function Type3 (Tail : String; Matrix : String := "[0.001 0 0 0.001 0 0]";
                   Procs : String := "/CharProcs << /a 6 0 R >>"; Box : String := "[0 0 1000 1000]")
                   return Extra_List is
     ([Obj (5, "<< /Type /Font /Subtype /Type3 /FontBBox " & Box & " /FontMatrix " & Matrix & " " & Procs
           & " /Encoding << /Differences [97 /a] >> /FirstChar 97 /LastChar 97 /Widths [1000] " & Tail & " >>"),
       Str (6, "", "1000 0 0 0 1000 1000 d1 0 0 1000 1000 re f")]);

   --  TrueType_Objects with the font dictionary's /Encoding Value.
   function With_Encoding (Value : String) return Extra_List is
     ([Obj (5, "<< /Type /Font /Subtype /TrueType /BaseFont /TestTT /FirstChar 32 /LastChar 97 /Widths "
           & Widths & " /Encoding " & Value & " /FontDescriptor 6 0 R >>"), TT (2), TT (3)]);

   --  CID_Objects with the CIDFont dictionary (object 8) ending in Tail.
   function CID_Font (Tail : String; Kind : String := "/CIDFontType0") return Extra_List is
     ([CID (1), Obj (8, "<< /Type /Font /Subtype " & Kind & " /BaseFont /TestCID /CIDSystemInfo"
                        & " << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /FontDescriptor 6 0 R "
                        & Tail & " >>"), CID (3), CID (4)]);

   Damaged : constant Extra := Obj (20, "<< /Broken (unterminated");
begin
   --  Type3: FontMatrix, Resources and CharProcs as Table 110 requires.
   Check ("BT /F1 10 Tf (a) Tj ET", Type3 ("", Matrix => "5"), Invalid_Document, Diag.Font_Invalid,
          "FontMatrix not an array");
   Check ("BT /F1 10 Tf (a) Tj ET", Type3 ("", Matrix => "[0 0 0 0.001 0 0]"), Invalid_Document,
          Diag.Font_Invalid, "singular FontMatrix");
   Check ("BT /F1 10 Tf (a) Tj ET", Type3 ("/Resources 7"), Invalid_Document, Diag.Font_Invalid,
          "Resources not a dictionary");
   Check ("BT /F1 10 Tf (a) Tj ET", Type3 ("", Procs => ""), Invalid_Document, Diag.Font_Invalid,
          "CharProcs missing");
   Check ("BT /F1 10 Tf (a) Tj ET", Type3 ("", Procs => "/CharProcs << /a << /Length 0 >> >>"), Invalid_Document,
          Diag.Font_Invalid, "a direct glyph procedure");
   --  Simple font encodings.
   Check ("BT /F1 10 Tf 20 30 Td (A) Tj ET", With_Encoding ("/NoSuchEncoding"), Success, Diag.Font_Invalid,
          "an unknown encoding name is a warning");
   Check ("BT /F1 10 Tf (A) Tj ET", With_Encoding ("7"), Invalid_Document, Diag.Font_Invalid,
          "Encoding neither name nor dictionary");
   Check ("BT /F1 10 Tf (A) Tj ET", With_Encoding ("<< /Differences 7 >>"), Invalid_Document, Diag.Font_Invalid,
          "Differences not an array");
   --  Embedded programs that are empty.
   Check ("BT /F1 10 Tf (A) Tj ET", [TT (1), TT (2), Str (7, "", "")], Invalid_Document, Diag.Font_Invalid,
          "empty FontFile2");
   declare
      T1 : constant Extra_List := Type1_Objects;
   begin
      Check ("BT /F1 10 Tf (A) Tj ET", [T1 (1), T1 (2), Str (7, "/Length1 0 /Length2 0 /Length3 0", "")],
             Invalid_Document, Diag.Font_Invalid, "empty FontFile");
   end;
   --  An embedded program of a type this reader does not draw, of a standard font: its substitute.
   Check ("BT /F1 10 Tf 20 30 Td (A) Tj ET",
          [Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /FontDescriptor 6 0 R >>"),
           Obj (6, "<< /Type /FontDescriptor /FontName /Helvetica /Flags 32" & Descriptor_Tail
                & " /FontFile3 7 0 R >>"),
           Str (7, "/Subtype /Unknown", "data")], Success, Diag.Font_Unsupported,
          "undrawable program of a standard font", Font_Dir => Fonts_Dir);
   --  Standard font aliases (Implementation note: Times-Roman,Italic and SymbolMT).
   for Name of Text_Array'[+"Times-Roman,Italic", +"SymbolMT", +"Symbol,Bold"] loop
      declare
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Build (File ("BT /F1 10 Tf 20 30 Td (a) Tj ET", "/F1 5 0 R",
                      [Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /" & To_String (Name) & " >>")]),
                List, Messages, Result, Font_Dir => Fonts_Dir);
         Assert (Result = Success and then Count (List, DC.Fill_Path) = 1,
                 To_String (Name) & " drawn with its standard substitute: " & Result'Image);
      end;
   end loop;
   --  A simple TrueType font without a cmap: the code is the glyph.
   Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td <01> Tj ET", TrueType_Objects (FB.No_Cmap)), Square),
           "no cmap: code 1 is glyph 1");
   --  A symbolic font through its (3,1) cmap by a glyph name.
   Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (A) Tj ET",
                              TrueType_Objects (FB.CJK_Unicode, Flags => 4,
                                                Encoding => "<< /Differences [65 /uni3042] >>")), Square),
           "symbolic: (3,1) by the glyph name's scalar");
   --  cmap formats 6 and 12 and format 4 through its glyph index array.
   for Maps in FB.Unicode_Trimmed .. FB.Unicode_Glyph_Array loop
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (A) Tj ET", TrueType_Objects (Maps)), Square),
              Maps'Image & ": A is the square");
      Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td (B) Tj ET", TrueType_Objects (Maps)),
                    (20.0, 30.0, 25.0, 35.0)), Maps'Image & ": B is the triangle");
      Check ("BT /F1 10 Tf 20 30 Td (E) Tj ET", TrueType_Objects (Maps), Unsupported_Feature, Diag.No_Code,
             Maps'Image & ": E has no glyph");
   end loop;
   --  The Unicode of a CIDFontType2 glyph from its program's format 12 cmap, beyond the BMP.
   declare
      List     : DL.Display_List;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
      Target   : Pdflib.Text.Extracted_Text;
   begin
      Build (File ("BT /F1 10 Tf 20 30 Td <00010003> Tj ET", "/F1 5 0 R",
                   CID_TrueType_Objects (FB.Unicode_Groups)), List, Messages, Result);
      Assert (Result = Success, "format 12 CIDFontType2: " & Result'Image);
      Pdflib.Text.Extract (List, Target, Messages, Result);
      Assert (Result = Success and then Pdflib.Text.Text (Target) = "A" & Wide_Wide_Character'Val (16#1_F600#),
              "format 12 inverse: " & Result'Image & " " & Pdflib.Text.UTF_8 (Target));
   end;
   --  Composite fonts: DescendantFonts, the CIDFont and its maps and metrics.
   Check (Show, [Obj (5, "<< /Type /Font /Subtype /Type0 /BaseFont /TestCID /Encoding /Identity-H"
                      & " /DescendantFonts 8 0 R >>"), CID (2), CID (3), CID (4)],
          Invalid_Document, Diag.Font_Invalid, "DescendantFonts not an array");
   Check (Show, [Obj (5, "<< /Type /Font /Subtype /Type0 /BaseFont /TestCID /Encoding /Identity-H"
                      & " /DescendantFonts [7] >>")],
          Invalid_Document, Diag.Font_Invalid, "descendant not a dictionary");
   Check (Show, CID_Font ("", Kind => "/CIDFontType3"), Invalid_Document, Diag.Font_Invalid,
          "unknown CIDFont subtype");
   Check (Show, CID_Font ("/DW2 [880 (x)]"), Invalid_Document, Diag.Font_Invalid, "malformed DW2");
   Check (Show, CID_Font ("/W 7"), Invalid_Document, Diag.Font_Invalid, "W not an array");
   Check (Show, CID_Font ("/W [(x) [500]]"), Invalid_Document, Diag.Font_Invalid, "W: a CID expected");
   Check (Show, CID_Font ("/W [100 [(x)]]"), Invalid_Document, Diag.Font_Invalid, "W: a width expected");
   Check (Show, CID_Font ("/W [100 200 (x)]"), Invalid_Document, Diag.Font_Invalid, "W range: a width expected");
   Check (Show, CID_Font ("/W [200 100 500]"), Invalid_Document, Diag.Font_Invalid, "W range reversed");
   Check (Show, [CID (1), CID (2), Obj (6, "<< /Type /FontDescriptor /FontName /TestCID /Flags 4"
                                       & Descriptor_Tail & " /FontFile 7 0 R >>"),
                 Str (7, "/Length1 0", FB.Type1)],
          Unsupported_Feature, Diag.Font_Unsupported, "a Type 1 program in a CIDFont is not drawn");
   Check ("BT /F1 10 Tf 20 30 Td <0001> Tj ET",
          CID_TrueType_Objects (FB.No_Cmap, "9 0 R", [Str (9, "", "abc")]), Invalid_Document, Diag.Font_Invalid,
          "CIDToGIDMap stream of odd length");
   Check ("BT /F1 10 Tf 20 30 Td <0001> Tj ET", CID_TrueType_Objects (FB.No_Cmap, "/Other"), Invalid_Document,
          Diag.Font_Invalid, "CIDToGIDMap neither stream nor Identity");
   --  Embedded encoding CMaps: a predefined parent, an embedded one, empty, neither.
   Assert (Near (Fill_Bounds (Show, CID_Objects ("9 0 R", Extra_Objects =>
                                [Str (9, "/Type /CMap /UseCMap /Identity-H",
                                      "1 begincodespacerange <0000> <FFFF> endcodespacerange"
                                      & " 1 begincidchar <0001> 200 endcidchar")])), Square),
           "usecmap Identity-H: unmapped codes are their CIDs");
   Assert (Near (Fill_Bounds ("BT /F1 10 Tf 20 30 Td <0001> Tj ET", CID_Objects ("9 0 R", Extra_Objects =>
                                [Str (9, "/Type /CMap /UseCMap /Identity-H",
                                      "1 begincodespacerange <0000> <FFFF> endcodespacerange"
                                      & " 1 begincidchar <0001> 200 endcidchar")])), (20.0, 30.0, 25.0, 35.0)),
           "the embedded map's own entry wins");
   Check (Show, CID_Objects ("9 0 R", Extra_Objects => [Str (9, "/Type /CMap /UseCMap 10 0 R", "x"),
                                                        Str (10, "/Type /CMap", "x")]),
          Unsupported_Feature, Diag.CMap_Invalid, "an embedded parent CMap");
   Check (Show, CID_Objects ("9 0 R", Extra_Objects => [Str (9, "/Type /CMap", "")]), Invalid_Document,
          Diag.CMap_Invalid, "an empty CMap stream");
   Check (Show, CID_Objects ("7"), Invalid_Document, Diag.CMap_Invalid, "Encoding neither name nor stream");
   --  A damaged object behind any font key fails the font in strict mode: each dictionary below with
   --  Key's value (added when absent) the damaged object 20.
   declare
      function Damage (Pairs : Text_Array; Key : String) return String is
         Text  : Unbounded_String := To_Unbounded_String ("<<");
         Found : Boolean := False;
      begin
         for P of Pairs loop
            if Index (P, "/" & Key & " ") = 1 then
               Append (Text, " /" & Key & " 20 0 R");
               Found := True;
            else
               Append (Text, " " & P);
            end if;
         end loop;
         return To_String (Text) & (if Found then "" else " /" & Key & " 20 0 R") & " >>";
      end Damage;

      function Join (Pairs : Text_Array; Tail : String) return String is
         Text : Unbounded_String := To_Unbounded_String ("<<");
      begin
         for P of Pairs loop
            Append (Text, " " & P);
         end loop;
         return To_String (Text) & " " & Tail & " >>";
      end Join;

      Simple     : constant Text_Array :=
        [+"/Type /Font", +"/Subtype /TrueType", +"/BaseFont /TestTT", +"/FirstChar 32", +"/LastChar 97",
         +("/Widths " & Widths), +"/Encoding /WinAnsiEncoding", +"/FontDescriptor 6 0 R"];
      Descriptor : constant Text_Array :=
        [+"/Type /FontDescriptor", +"/FontName /TestTT", +"/Flags 32", +"/FontBBox [0 0 1300 500]",
         +"/Ascent 800", +"/Descent -200", +"/FontFile2 7 0 R"];
      Type0      : constant Text_Array :=
        [+"/Type /Font", +"/Subtype /Type0", +"/BaseFont /TestCT", +"/Encoding /Identity-H",
         +"/DescendantFonts [8 0 R]"];
      Descendant : constant Text_Array :=
        [+"/Type /Font", +"/Subtype /CIDFontType2", +"/BaseFont /TestCT",
         +"/CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >>", +"/FontDescriptor 6 0 R",
         +"/CIDToGIDMap /Identity", +"/W [1 [700 600 1300 500 250]]"];
      CID_Show   : constant String := "BT /F1 10 Tf 20 30 Td <0001> Tj ET";
   begin
      for Key of Text_Array'[+"Subtype", +"BaseFont", +"FontDescriptor", +"Encoding", +"Widths", +"FirstChar",
                             +"ToUnicode"]
      loop
         Check ("BT /F1 10 Tf (A) Tj ET", [Obj (5, Damage (Simple, To_String (Key))), TT (2), TT (3), Damaged],
                Invalid_Document, Diag.No_Code, "damaged /" & To_String (Key));
      end loop;
      for Key of Text_Array'[+"Flags", +"Ascent", +"Descent", +"FontFile2", +"MissingWidth"] loop
         Check ("BT /F1 10 Tf (A) Tj ET", [TT (1), Obj (6, Damage (Descriptor, To_String (Key))), TT (3), Damaged],
                Invalid_Document, Diag.No_Code, "damaged descriptor /" & To_String (Key));
      end loop;
      for Key of Text_Array'[+"Encoding", +"DescendantFonts", +"ToUnicode"] loop
         Check (CID_Show, [Obj (5, Damage (Type0, To_String (Key))), CT (2), CT (3), CT (4), Damaged],
                Invalid_Document, Diag.No_Code, "damaged Type0 /" & To_String (Key));
      end loop;
      for Key of Text_Array'[+"Subtype", +"CIDSystemInfo", +"FontDescriptor", +"CIDToGIDMap", +"DW", +"DW2", +"W",
                             +"W2"]
      loop
         Check (CID_Show, [CT (1), Obj (8, Damage (Descendant, To_String (Key))), CT (3), CT (4), Damaged],
                Invalid_Document, Diag.No_Code, "damaged CIDFont /" & To_String (Key));
      end loop;
      --  Elements of arrays.
      Check ("BT /F1 10 Tf (A) Tj ET",
             [Obj (5, "<< /Type /Font /Subtype /TrueType /BaseFont /TestTT /FirstChar 65 /Widths [20 0 R]"
                   & " /Encoding /WinAnsiEncoding /FontDescriptor 6 0 R >>"), TT (2), TT (3), Damaged],
             Invalid_Document, Diag.No_Code, "damaged Widths element");
      for W of Text_Array'[+"/W [1 [20 0 R]]", +"/W [1 2 20 0 R]", +"/W2 [1 [20 0 R 0 880]]"] loop
         Check (CID_Show, [CT (1), Obj (8, Join (Descendant (1 .. 6), To_String (W))), CT (3), CT (4),
                           Obj (20, "1000")],
                Success, Diag.No_Code, "a whole " & To_String (W));
         Check (CID_Show, [CT (1), Obj (8, Join (Descendant (1 .. 6), To_String (W))), CT (3), CT (4), Damaged],
                Invalid_Document, Diag.No_Code, "damaged " & To_String (W));
      end loop;
      --  Embedded data that does not decode.
      Check ("BT /F1 10 Tf (A) Tj ET", [TT (1), TT (2), Str (7, "/Filter /FlateDecode", "not deflate data")],
             Invalid_Document, Diag.No_Code, "FontFile2 that does not inflate");
      Check (CID_Show, CID_TrueType_Objects (FB.Unicode_And_Mac, "9 0 R",
                                             [Str (9, "/Filter /FlateDecode", "not deflate data")]),
             Invalid_Document, Diag.No_Code, "CIDToGIDMap that does not inflate");
      Check (Show, CID_Objects ("9 0 R", Extra_Objects => [Str (9, "/Type /CMap /Filter /FlateDecode", "garbage")]),
             Invalid_Document, Diag.No_Code, "an encoding CMap that does not inflate");
      declare
         T1 : constant Extra_List := Type1_Objects;
      begin
         Check ("BT /F1 10 Tf (A) Tj ET", [T1 (1), T1 (2), Str (7, "/Length1 20 0 R", FB.Type1), Damaged],
                Invalid_Document, Diag.No_Code, "damaged Length1");
         Check ("BT /F1 10 Tf (A) Tj ET", [T1 (1), T1 (2), Str (7, "/Filter /FlateDecode", "not deflate data")],
                Invalid_Document, Diag.No_Code, "FontFile that does not inflate");
      end;
   end;
   Check ("BT /F1 10 Tf (A) Tj ET",
          [Obj (5, "<< /Type /Font /Subtype /TrueType /BaseFont /Unknown /FontDescriptor 6 0 R >>"),
           Obj (6, "<< /Type /FontDescriptor /FontName /Unknown /Flags 32 /FontWeight 20 0 R >>"), Damaged],
          Invalid_Document, Diag.No_Code, "damaged FontWeight of a substituted font", Font_Dir => Fonts_Dir);
   Check ("BT /F1 10 Tf (a) Tj ET", Type3 ("/Resources 20 0 R") & Damaged, Invalid_Document, Diag.No_Code,
          "damaged Type3 /Resources");
   Check ("BT /F1 10 Tf (a) Tj ET", Type3 ("", Matrix => "[20 0 R 0 0 0.001 0 0]") & Damaged, Invalid_Document,
          Diag.No_Code, "damaged FontMatrix element");
   Check ("BT /F1 10 Tf (a) Tj ET", Type3 ("", Box => "20 0 R") & Damaged, Invalid_Document, Diag.No_Code,
          "damaged Type3 /FontBBox");
   Check ("BT /F1 10 Tf (A) Tj ET", With_Encoding ("<< /BaseEncoding 20 0 R >>") & Damaged, Invalid_Document,
          Diag.No_Code, "damaged BaseEncoding");
   Check ("BT /F1 10 Tf (A) Tj ET", With_Encoding ("<< /Differences 20 0 R >>") & Damaged, Invalid_Document,
          Diag.No_Code, "damaged Differences");
   Check (Show, CID_Objects ("9 0 R", Extra_Objects => [Str (9, "/Type /CMap /UseCMap 20 0 R", "x"), Damaged]),
          Invalid_Document, Diag.No_Code, "damaged UseCMap");
   --  Limits: W entries count against CMap_Entries; a program without a cmap gains one within Font_Bytes.
   declare
      Five  : constant Limits.Limit_Profile := (Limits.Default_Profile with delta CMap_Entries => 4);
      Tight : constant Limits.Limit_Profile :=
        (Limits.Default_Profile with delta Font_Bytes => Byte_Count (FB.TrueType (FB.No_Cmap)'Length + 64));
   begin
      Check ("BT /F1 10 Tf 20 30 Td <0001> Tj ET", CT, Resource_Limit_Exceeded, Diag.Limit_Exceeded,
             "W entries over CMap_Entries", Profile => Five);
      Check ("BT /F1 10 Tf 20 30 Td <0001> Tj ET", CID_TrueType_Objects (FB.No_Cmap), Resource_Limit_Exceeded,
             Diag.Limit_Exceeded, "an added cmap over Font_Bytes", Profile => Tight);
   end;
   --  A program cmap that cannot be inverted (format 6, or more codes than CMap_Entries) gives no text.
   declare
      Exact : constant Limits.Limit_Profile := (Limits.Default_Profile with delta CMap_Entries => 5);

      function Text_Of (Objects : Extra_List; Profile : Limits.Limit_Profile := Limits.Default_Profile)
                        return Wide_Wide_String
      is
         List     : DL.Display_List;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
         Target   : Pdflib.Text.Extracted_Text;
      begin
         Build (File ("BT /F1 10 Tf 20 30 Td <0001> Tj ET", "/F1 5 0 R", Objects), List, Messages, Result,
                Profile => Profile);
         Assert (Result = Success, "inverse build: " & Result'Image);
         Pdflib.Text.Extract (List, Target, Messages, Result);
         return Pdflib.Text.Text (Target);
      end Text_Of;
   begin
      Assert (Text_Of (CID_TrueType_Objects (FB.Unicode_Glyph_Array)) = "A", "format 4 glyph array inverted");
      Assert (Text_Of (CID_TrueType_Objects (FB.Unicode_Glyph_Array), Exact) /= "A", "inverse over CMap_Entries");
      Assert (Text_Of (CID_TrueType_Objects (FB.Unicode_Trimmed)) /= "A", "format 6 is not inverted");
   end;
   Assert (Failures = Null_Unbounded_String, "unexpected outcomes" & To_String (Failures));
end Malformed_Dictionaries;
