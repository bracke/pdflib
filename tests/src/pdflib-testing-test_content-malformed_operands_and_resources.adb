separate (Pdflib.Testing.Test_Content)
procedure Malformed_Operands_And_Resources (T : in out AUnit.Test_Cases.Test_Case'Class) is
   pragma Unreferenced (T);
   package FF renames Pdflib.Testing.Font_Files;

   Tiling : constant String := "/PatternType 1 /TilingType 1 /BBox [0 0 1 1] /XStep 1 /YStep 1";
   Axial  : constant String :=
     "<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 1 0]"
     & " /Function << /FunctionType 2 /Domain [0 1] /C0 [0 0 0] /C1 [1 1 1] /N 1 >> >>";
   Form   : constant String := "/Type /XObject /Subtype /Form /BBox [0 0 1 1]";
   Group  : constant String := "/Group << /S /Transparency /CS /DeviceRGB >>";
   function Up (Inner : Positive) return String is
     (" /Matrix [10000000 0 0 10000000 0 0] /Resources << /XObject << /Up" & Inner'Image & " 0 R >> >>");
   Objects : constant FF.Extra_List :=
     [FF.Obj (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"),
      FF.Obj (6, "<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>"),
      FF.Obj (7, "<< /Type /OCG /Name (g) >>"),
      FF.Obj (8, "<< /Type /OCMD /OCGs [7 0 R] /VE [/Not 7 0 R] >>"),
      FF.Str (9, Form & " /OC 8 0 R", "0 0 1 1 re f"),
      --  Uncoloured tiling patterns whose cells set colours or paint images and shadings.
      FF.Str (10, Tiling & " /PaintType 2", "/DeviceRGB cs"),
      FF.Str (11, Tiling & " /PaintType 2", "1 sc"),
      FF.Str (12, Tiling & " /PaintType 2", "BI /W 1 /H 1 /BPC 8 /CS /G ID x EI"),
      FF.Str (13, Tiling & " /PaintType 2", "/Sh1 sh"),
      --  Malformed patterns.
      FF.Obj (14, "<< /PatternType 2 /ExtGState << /CA 0.5 >> /Shading " & Axial & " >>"),
      FF.Obj (15, "<< /PatternType 2 >>"),
      FF.Str (16, "/PatternType 1 /TilingType 1 /PaintType 1 /BBox [0 0 0 1] /XStep 1 /YStep 1", ""),
      FF.Str (17, "/PatternType 1 /TilingType 1 /PaintType 1 /BBox [0 0 1] /XStep 1 /YStep 1", ""),
      FF.Obj (18, "<< /PatternType 1 /TilingType 1 /PaintType 1 /BBox [0 0 1 1] /XStep 1 /YStep 1 >>"),
      FF.Obj (19, "<< /PatternType 99 0 R >>"),
      FF.Obj (20, "<< /PatternType 2 /Matrix [1 0 0 1 0] /Shading " & Axial & " >>"),
      FF.Obj (21, "<< /PatternType 2 /Matrix [1 0 0 1 0 /x] /Shading " & Axial & " >>"),
      FF.Obj (22, "<< /PatternType 2 /Matrix [20000000 0 0 1 0 0] /Shading " & Axial & " >>"),
      FF.Obj (23, "<< /PatternType 2 /Matrix 99 0 R /Shading " & Axial & " >>"),
      FF.Obj (24, "<< /PatternType 2 /ExtGState 99 0 R /Shading " & Axial & " >>"),
      FF.Str (25, "/PatternType 1 /TilingType 1 /PaintType 1 /BBox [0 0 1 /x] /XStep 1 /YStep 1", ""),
      FF.Str (26, "/PatternType 1 /TilingType 1 /PaintType 1 /BBox [0 0 20000000 1] /XStep 1 /YStep 1", ""),
      FF.Str (27, "/PatternType 1 /TilingType 1 /PaintType 1 /BBox 99 0 R /XStep 1 /YStep 1", ""),
      FF.Str (28, "/PatternType 1 /TilingType 99 0 R /PaintType 1 /BBox [0 0 1 1] /XStep 1 /YStep 1", ""),
      FF.Obj (29, "<< /PatternType 1 /TilingType 1 /PaintType 1 >>"),
      --  Forms with malformed group, matrix, box and resources.
      FF.Str (30, Form & " /Group 99 0 R", ""),
      FF.Str (31, Form & " /Group 5", ""),
      FF.Str (32, Form & " /Group << /S /Transparency /I 99 0 R >>", ""),
      FF.Str (33, Form & " /Group << /S /Transparency /I 1 >>", ""),
      FF.Str (34, Form & " /Group << /S /Transparency /CS 99 0 R >>", ""),
      FF.Str (35, Form & " /Group << /CS /DeviceRGB >>", ""),
      FF.Str (36, Form & " /Matrix 99 0 R", ""),
      FF.Str (37, Form & " /Matrix [1 0 0 1 0]", ""),
      FF.Str (38, Form & " /Matrix [1 0 0 1 0 /x]", ""),
      FF.Str (39, "/Type /XObject /Subtype /Form /BBox 99 0 R", ""),
      FF.Str (40, "/Type /XObject /Subtype /Form /BBox [0 0 1 /x]", ""),
      FF.Str (41, Form & " /Resources 99 0 R", ""),
      FF.Str (42, "/Type /XObject /Subtype /Form /BBox [0 0 20000000 1]", ""),
      --  Five nested forms, each scaling by 10^7: the composed matrix exceeds its ceiling.
      FF.Str (43, Form & Up (56), "/Up Do"),
      FF.Str (56, Form & Up (57), "/Up Do"),
      FF.Str (57, Form & Up (58), "/Up Do"),
      FF.Str (58, Form & Up (59), "/Up Do"),
      FF.Str (59, Form & Up (60), "/Up Do"),
      FF.Str (60, Form, ""),
      --  Soft-mask groups.
      FF.Str (44, Form & " " & Group, "0 0 1 1 re f"),
      FF.Str (45, Form & " /Group 99 0 R", ""),
      FF.Str (46, Form & " /Group << /S /Transparency /CS 99 0 R >>", ""),
      FF.Str (47, Form & " /Group << /S /Transparency /CS [/Indexed /DeviceRGB 1 <000000FFFFFF>] >>", ""),
      FF.Str (48, Form & " " & Group & " /Matrix [1 2]", ""),
      FF.Str (49, "/Type /XObject /Subtype /Form /BBox 99 0 R " & Group, ""),
      FF.Str (50, "/Type /XObject /Subtype /Form /BBox [0 0 1 /x] " & Group, ""),
      FF.Str (51, "/Type /XObject /Subtype /Form /BBox [0 0 20000000 1] " & Group, ""),
      FF.Str (52, Form & " " & Group & " /Matrix 99 0 R", ""),
      FF.Str (53, Form & " " & Group & " /Matrix [20000000 0 0 1 0 0]", ""),
      FF.Str (54, Form & " " & Group & " /Resources 99 0 R", ""),
      FF.Str (55, Form & " /Group << /S /Transparency /CS /DeviceRGB /K 99 0 R >>", ""),
      FF.Obj (99, "<< /Broken")];

   Standard : constant String :=
     "/ExtGState << /LWr << /LW 99 0 R >> /LWn << /LW -1 >> /LC << /LC 5 >> /ML << /ML 0.5 >>"
     & " /D1 << /D [1] >> /D2 << /D [[-1] 0] >> /RI << /RI 1 >> /FL << /FL -1 >> /SA << /SA 1 >>"
     & " /OP << /OP 1 >> /SM5 << /SMask 5 >> /Fr << /Font [99 0 R 12] >> /Fn << /Font [5 12] >>"
     & " /Fo << /Font [6 0 R 12] >> /Unk << /Foo 1 >> /BMa << /BM [1 /Multiply] >> /BMr << /BM [99 0 R] >>"
     & " /BMn << /BM 5 >> /Num 5"
     & " /Ms << /SMask << /S 99 0 R /G 44 0 R >> >> /Mg << /SMask << /S /Alpha /G 45 0 R >> >>"
     & " /Mc << /SMask << /S /Alpha /G 46 0 R >> >> /Mi << /SMask << /S /Alpha /G 47 0 R >> >>"
     & " /Mb << /SMask << /S /Alpha /G 44 0 R /BC 99 0 R >> >>"
     & " /Mv << /SMask << /S /Luminosity /G 44 0 R /BC [/x 0 0] >> >>"
     & " /Mt << /SMask << /S /Alpha /G 44 0 R /TR 99 0 R >> >> /Mm << /SMask << /S /Alpha /G 48 0 R >> >>"
     & " /Mx1 << /SMask << /S /Alpha /G 49 0 R >> >> /Mx2 << /SMask << /S /Alpha /G 50 0 R >> >>"
     & " /Mx3 << /SMask << /S /Alpha /G 51 0 R >> >> /Mx4 << /SMask << /S /Alpha /G 52 0 R >> >>"
     & " /Mx5 << /SMask << /S /Alpha /G 53 0 R >> >> /Mx6 << /SMask << /S /Alpha /G 54 0 R >> >> >>"
     & " /Pattern << /U10 10 0 R /U11 11 0 R /U12 12 0 R /U13 13 0 R /P14 14 0 R /P15 15 0 R /P16 16 0 R"
     & " /P17 17 0 R /P18 18 0 R /P19 19 0 R /P20 20 0 R /P21 21 0 R /P22 22 0 R /P23 23 0 R /P24 24 0 R"
     & " /P25 25 0 R /P26 26 0 R /P27 27 0 R /P28 28 0 R /P29 29 0 R >>"
     & " /ColorSpace << /CSP [/Pattern /DeviceRGB] >>"
     & " /XObject << /Hid 9 0 R /X30 30 0 R /X31 31 0 R /X32 32 0 R /X33 33 0 R /X34 34 0 R /X35 35 0 R"
     & " /X36 36 0 R /X37 37 0 R /X38 38 0 R /X39 39 0 R /X40 40 0 R /X41 41 0 R /X42 42 0 R /X43 43 0 R"
     & " /X55 55 0 R >>"
     & " /Properties << /Mr << /MCID 99 0 R >> /Ar << /ActualText 99 0 R >> /An << /ActualText 5 >>"
     & " /Oc 8 0 R /Hd 7 0 R >>";

   OC_Catalog : constant String := "/OCProperties << /OCGs [7 0 R] /D << /OFF [7 0 R] >> >>";

   type Case_Row is record
      Content  : String_Access;
      Expected : Status;
      Id       : Diag.Code;
      Mode     : DL.Build_Mode := DL.Strict;
   end record;

   OK : constant Status := Success;
   ID : constant Status := Invalid_Document;
   UF : constant Status := Unsupported_Feature;
   RL : constant Status := Resource_Limit_Exceeded;
   BE : constant DL.Build_Mode := DL.Best_Effort;
   Ops : constant Diag.Code := Diag.Operator_Operands_Invalid;
   Res : constant Diag.Code := Diag.Resource_Invalid;
   Pat : constant Diag.Code := Diag.Pattern_Invalid;
   Mal : constant Diag.Code := Diag.Object_Malformed;
   Lim : constant Diag.Code := Diag.Limit_Exceeded;

   Rows : constant array (Positive range <>) of Case_Row :=
     [
      --  Operand counts of operators without operands.
      (S ("q 1 Q"), ID, Ops, others => <>),
      (S ("[1] d"), ID, Ops, others => <>),
      (S ("[1] -1 d"), ID, Ops, others => <>),
      (S ("[-1] 0 d"), ID, Ops, others => <>),
      (S ("0 0 m 1 h S"), ID, Ops, others => <>),
      (S ("0 0 m 1 S"), ID, Ops, others => <>),
      (S ("0 0 m 1 W n"), ID, Ops, others => <>),
      (S ("BT 1 ET"), ID, Ops, others => <>),
      (S ("BT 1 T* ET"), ID, Ops, others => <>),
      (S ("BT 1 TJ ET"), ID, Ops, others => <>),
      (S ("/T BMC 1 EMC"), ID, Ops, others => <>),
      (S ("1 BX EX"), ID, Ops, others => <>),
      (S ("BX 1 EX"), ID, Ops, others => <>),
      (S ("1 cs"), ID, Ops, others => <>),
      (S ("/Pattern cs /U10 sc"), ID, Ops, others => <>),
      (S ("/CSP cs /x 0 0 /U10 scn"), ID, Ops, others => <>),
      (S ("1 gs"), ID, Ops, others => <>),
      --  ExtGState entries.
      (S ("/Num gs"), ID, Res, others => <>),
      (S ("/LWr gs"), ID, Mal, others => <>),
      (S ("/LWn gs"), ID, Res, others => <>),
      (S ("/LC gs"), ID, Res, others => <>),
      (S ("/ML gs"), ID, Res, others => <>),
      (S ("/D1 gs"), ID, Res, others => <>),
      (S ("/D2 gs"), ID, Ops, others => <>),
      (S ("/RI gs"), ID, Res, others => <>),
      (S ("/FL gs"), ID, Res, others => <>),
      (S ("/SA gs"), ID, Res, others => <>),
      (S ("/OP gs"), ID, Res, others => <>),
      (S ("/SM5 gs"), ID, Res, others => <>),
      (S ("/Fr gs"), ID, Mal, others => <>),
      (S ("/Fn gs"), ID, Res, others => <>),
      (S ("/BMr gs"), ID, Mal, others => <>),
      (S ("/BMn gs"), ID, Res, others => <>),
      (S ("/Ms gs"), ID, Mal, others => <>),
      (S ("/Mg gs"), ID, Mal, others => <>),
      (S ("/Mc gs"), ID, Mal, others => <>),
      (S ("/Mi gs"), ID, Res, others => <>),
      (S ("/Mb gs"), ID, Mal, others => <>),
      (S ("/Mv gs"), ID, Res, others => <>),
      (S ("/Mt gs"), ID, Mal, others => <>),
      (S ("/Mm gs"), ID, Res, others => <>),
      (S ("/Mx1 gs"), ID, Mal, others => <>),
      (S ("/Mx2 gs"), ID, Res, others => <>),
      (S ("/Mx3 gs"), RL, Lim, others => <>),
      (S ("/Mx4 gs"), ID, Mal, others => <>),
      (S ("/Mx5 gs"), RL, Lim, others => <>),
      (S ("/Mx6 gs"), ID, Mal, others => <>),
      --  Colour and painting inside uncoloured pattern cells.
      (S ("/CSP cs 1 0 0 /U10 scn"), ID, Pat, others => <>),
      (S ("/CSP cs 1 0 0 /U11 scn"), ID, Pat, others => <>),
      (S ("/CSP cs 1 0 0 /U12 scn"), ID, Pat, others => <>),
      (S ("/CSP cs 1 0 0 /U13 scn"), ID, Pat, others => <>),
      --  Malformed patterns.
      (S ("/Pattern cs /P14 scn"), UF, Diag.Feature_Unsupported, others => <>),
      (S ("/Pattern cs /P15 scn"), ID, Pat, others => <>),
      (S ("/Pattern cs /P16 scn"), ID, Pat, others => <>),
      (S ("/Pattern cs /P17 scn"), ID, Res, others => <>),
      (S ("/Pattern cs /P18 scn"), ID, Pat, others => <>),
      (S ("/Pattern cs /P19 scn"), ID, Mal, others => <>),
      (S ("/Pattern cs /P20 scn"), ID, Res, others => <>),
      (S ("/Pattern cs /P21 scn"), ID, Res, others => <>),
      (S ("/Pattern cs /P22 scn"), RL, Lim, others => <>),
      (S ("/Pattern cs /P23 scn"), ID, Mal, others => <>),
      (S ("/Pattern cs /P24 scn"), ID, Mal, others => <>),
      (S ("/Pattern cs /P25 scn"), ID, Res, others => <>),
      (S ("/Pattern cs /P26 scn"), RL, Lim, others => <>),
      (S ("/Pattern cs /P27 scn"), ID, Mal, others => <>),
      (S ("/Pattern cs /P28 scn"), ID, Mal, others => <>),
      (S ("/Pattern cs /P29 scn"), ID, Pat, others => <>),
      (S ("/Pattern cs /P14 scn 0 0 1 1 re f"), Incomplete_Rendering, Diag.Feature_Unsupported, BE),
      (S ("/Pattern cs /P18 scn BI /IM true /W 1 /H 1 ID x EI"), ID, Pat, others => <>),
      --  Forms.
      (S ("/X30 Do"), ID, Mal, others => <>),
      (S ("/X31 Do"), ID, Res, others => <>),
      (S ("/X32 Do"), ID, Mal, others => <>),
      (S ("/X33 Do"), ID, Res, others => <>),
      (S ("/X34 Do"), ID, Mal, others => <>),
      (S ("/X35 Do"), ID, Res, others => <>),
      (S ("/X36 Do"), ID, Mal, others => <>),
      (S ("/X37 Do"), ID, Res, others => <>),
      (S ("/X38 Do"), ID, Res, others => <>),
      (S ("/X39 Do"), ID, Mal, others => <>),
      (S ("/X40 Do"), ID, Res, others => <>),
      (S ("/X41 Do"), ID, Mal, others => <>),
      (S ("/X42 Do"), RL, Lim, others => <>),
      (S ("/X43 Do"), RL, Lim, others => <>),
      (S ("/X55 Do"), ID, Mal, others => <>),
      --  Marked content properties.
      (S ("/T /Mr BDC EMC"), ID, Mal, others => <>),
      (S ("/T /Ar BDC EMC"), ID, Mal, others => <>),
      (S ("/T /An BDC EMC"), OK, Mal, others => <>),
      --  Hidden optional content draws nothing, even images and forms.
      (S ("/OC /Hd BDC /Hid Do /X31 Do BI /W 1 /H 1 /BPC 8 /CS /G ID x EI EMC"), OK, Diag.No_Code, others => <>),
      (S ("/OC /Oc BDC EMC"), UF, Diag.Optional_Content_Unsupported, others => <>),
      (S ("/OC /Oc BDC EMC"), Incomplete_Rendering, Diag.Optional_Content_Unsupported, BE),
      (S ("/Hid Do"), UF, Diag.Optional_Content_Unsupported, others => <>),
      (S ("/Hid Do"), Incomplete_Rendering, Diag.Optional_Content_Unsupported, BE),
      --  Unknown ExtGState keys warn; blend arrays skip non-names.
      (S ("/Unk gs /BMa gs 0 0 1 1 re f"), OK, Res, others => <>),
      (S ("BT (a) Tj ET"), Incomplete_Rendering, Diag.Font_Invalid, BE),
      (S ("BT /F1 1 Tf [(a) -5] TJ ET"), OK, Diag.No_Code, others => <>)];

   procedure Run_Row (Row : Case_Row) is
      List     : DL.Display_List;
      Messages : Diag.Diagnostic_List;
      R        : Status;
   begin
      FF.Build (FF.File (Row.Content.all, "/F1 5 0 R /F2 6 0 R", Objects, Standard, Catalog_Extra => OC_Catalog),
                List, Messages, R, Row.Mode, Font_Dir => FF.Fonts_Dir);
      Assert (R = Row.Expected, Row.Content.all & ": " & R'Image & " " & Messages.Primary_Failure.Id'Image);
      Assert (Row.Id = Diag.No_Code or else Messages.Contains (Row.Id),
              Row.Content.all & ": no " & Row.Id'Image & ", got " & Messages.Primary_Failure.Id'Image);
   end Run_Row;
begin
   for Row of Rows loop
      Run_Row (Row);
   end loop;
   --  Limits: fonts per document, marked-content depth.
   declare
      P        : Limits.Limit_Profile := Limits.Default_Profile;
      List     : DL.Display_List;
      Messages : Diag.Diagnostic_List;
      R        : Status;
   begin
      P.Font_Count := 1;
      FF.Build (FF.File ("BT /F1 1 Tf /F2 1 Tf ET", "/F1 5 0 R /F2 6 0 R", Objects, Standard), List, Messages, R,
                Profile => P);
      Assert (R = Resource_Limit_Exceeded and then Messages.Contains (Diag.Limit_Exceeded), "font count");
      FF.Build (FF.File ("BT /F1 1 Tf ET /Fo gs", "/F1 5 0 R /F2 6 0 R", Objects, Standard), List, Messages, R,
                Profile => P);
      Assert (R = Resource_Limit_Exceeded and then Messages.Contains (Diag.Limit_Exceeded), "font count in gs");
      P := Limits.Default_Profile;
      P.Marked_Content_Depth := 1;
      FF.Build (FF.File ("/T BMC /T BMC EMC EMC", "", Objects, Standard), List, Messages, R, Profile => P);
      Assert (R = Resource_Limit_Exceeded and then Messages.Contains (Diag.Limit_Exceeded), "BMC depth");
      FF.Build (FF.File ("/T << >> BDC /T << >> BDC EMC EMC", "", Objects, Standard), List, Messages, R,
                Profile => P);
      Assert (R = Resource_Limit_Exceeded and then Messages.Contains (Diag.Limit_Exceeded), "BDC depth");
   end;
   --  A resource category that cannot be resolved.
   declare
      List     : DL.Display_List;
      Messages : Diag.Diagnostic_List;
      R        : Status;
   begin
      FF.Build (FF.File ("/Pattern cs /P scn", "", Objects, "/Pattern 99 0 R"), List, Messages, R);
      Assert (R = Invalid_Document and then Messages.Contains (Diag.Object_Malformed), "resource category");
   end;
end Malformed_Operands_And_Resources;
