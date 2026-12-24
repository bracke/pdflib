with Ada.Strings.Unbounded;
with AUnit.Assertions;
with Pdflib.Contexts;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Internal.Content;
with Pdflib.Limits;
with Pdflib.Testing.Font_Files;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Content is
   use AUnit.Assertions;
   use Pdflib.Testing.Writer;
   use type Pdflib.Display_Commands.Command_Kind;
   use type Pdflib.Display_Commands.Fill_Rule;
   use type Pdflib.Display_Commands.Segment_Kind;
   use type Pdflib.Display_Commands.Command;
   use type Pdflib.Geometry.Point;
   use type Pdflib.Display_Commands.Colour_Space_Kind;
   use type Pdflib.Display_Commands.Item_Range;
   use type Pdflib.Display_Lists.Build_Mode;
   use type Pdflib.Diagnostics.Code;
   use Ada.Strings.Unbounded;

   package DC renames Pdflib.Display_Commands;
   package DL renames Pdflib.Display_Lists;
   package Diag renames Pdflib.Diagnostics;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P06 content compiler and display lists");
   end Name;

   --  Resources shared by most test pages.
   Standard_Resources : constant String :=
     "<< /ExtGState << /G1 << /Type /ExtGState /LW 2 /CA 0.5 >> /T4 << /TR 30 0 R >> >>"
     & " /Font << /F1 31 0 R >> /XObject << /Fm1 20 0 R /Ps 32 0 R >>"
     & " /Properties << /P1 << /MCID 1 >> >>"
     & " /ColorSpace << /CS1 /DeviceRGB /CS2 [/Indexed /DeviceRGB 1 <000000FFFFFF>] >>"
     & " /Shading << /Sh1 << /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 1 0]"
     & " /Function << /FunctionType 2 /Domain [0 1] /C0 [0 0 0] /C1 [1 1 1] /N 1 >> >> >> >>";

   type String_Access is access constant String;
   type Text_List is array (Positive range <>) of String_Access;

   function S (Text : String) return String_Access is (new String'(Text));

   type String_Access_Array is array (Positive range <>) of String_Access;

   --  One page (MediaBox 200 x 100) with Contents streams 10, 11, ...;
   --  Extra holds additional raw object text appended verbatim.
   function Page_File
     (Contents  : Text_List;
      Resources : String := Standard_Resources;
      Forms     : Boolean := True;
      Catalog   : String := "";
      Page      : String := "") return Byte_Array
   is
      W : Writer.Writer;
      Refs : Unbounded_String;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R " & Catalog & " >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      for K in Contents'Range loop
         Append (Refs, Img (Long_Long_Integer (9 + K)) & " 0 R ");
      end loop;
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] /Resources " & Resources
                & " /Contents [" & To_String (Refs) & "] " & Page & " >>");
      for K in Contents'Range loop
         W.Stream (9 + K, "", Contents (K).all);
      end loop;
      if Forms then
         --  Fm1: matrix scale 2, draws Fm2; Fm2: translate 5 5, fills a rectangle.
         W.Stream (20, "/Type /XObject /Subtype /Form /BBox [0 0 50 50] /Matrix [2 0 0 2 0 0]"
                   & " /Resources << /XObject << /Fm2 21 0 R >> >>", "/Fm2 Do");
         W.Stream (21, "/Type /XObject /Subtype /Form /BBox [0 0 10 10] /Matrix [1 0 0 1 5 5]",
                   "0 0 1 1 re f");
         W.Stream (22, "/Type /XObject /Subtype /Form /BBox [0 0 1 1] /Resources << /XObject << /Me 22 0 R >> >>",
                   "/Me Do");
         W.Stream (23, "/Type /XObject /Subtype /Form /BBox [0 0 1 1]", "q");
         W.Stream (24, "/Type /XObject /Subtype /Form /BBox [0 0 1 1]", "Q");
         W.Stream (30, "/FunctionType 4 /Domain [0 1] /Range [0 1]", "{ dup mul }");
         W.Object (31, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>");
         W.Stream (32, "/Type /XObject /Subtype /PS", "showpage");
      end if;
      W.Classic_Xref ("<< /Size 40 /Root 1 0 R >>");
      return W.Bytes;
   end Page_File;

   procedure Build
     (Data     : Byte_Array;
      List     : in out DL.Display_List;
      Result   : out Status;
      Mode     : DL.Build_Mode := DL.Strict;
      Profile  : Limits.Limit_Profile := Limits.Default_Profile)
   is
      Doc      : Documents.Document;
      Messages : Diagnostics.Diagnostic_List;
   begin
      Documents.Open_Memory (Doc, Data, Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
      DL.Build (List, Doc, 1, Messages, Result, Mode);
   end Build;

   function Build_Status (Content : String; Mode : DL.Build_Mode := DL.Strict) return Status is
      List : DL.Display_List;
      R    : Status;
   begin
      Build (Page_File ([S (Content)]), List, R, Mode);
      Assert (DL.Is_Built (List) = (R in Success | Incomplete_Rendering), "built state disagrees with status");
      return R;
   end Build_Status;

   function Near (A, B : Geometry.Matrix) return Boolean is
     (abs (A.A - B.A) < 1.0E-9 and then abs (A.B - B.B) < 1.0E-9 and then abs (A.C - B.C) < 1.0E-9
      and then abs (A.D - B.D) < 1.0E-9 and then abs (A.E - B.E) < 1.0E-9 and then abs (A.F - B.F) < 1.0E-9);

   --  Kinds of the commands of a list, for compact sequence checks.
   type Kind_Array is array (Positive range <>) of DC.Command_Kind;

   function Kinds (List : DL.Display_List) return Kind_Array is
      Result : Kind_Array (1 .. DL.Length (List));
   begin
      for K in Result'Range loop
         Result (K) := DL.Element (List, K).Kind;
      end loop;
      return Result;
   end Kinds;

   ------------------------------------------------------------------

   procedure Paths_And_Order (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R : Status;
   begin
      declare
         List : DL.Display_List;
      begin
         Build (Page_File ([S ("0 0 m 10 0 l 10 10 l h f")]), List, R);
         Assert (R = Success and then DL.Is_Complete (List) and then Kinds (List) = [1 => DC.Fill_Path], "fill");
         declare
            Item : constant DC.Command := DL.Element (List, 1);
            Path : constant DL.Segment_Array := DL.Segments (List, Item.Path);
         begin
            Assert (Item.Rule = DC.Nonzero and then Near (Item.Transform, Geometry.Identity), "rule and transform");
            Assert (Path'Length = 4 and then Path (1).Kind = DC.Move_To and then Path (2).P1 = (10.0, 0.0)
                    and then Path (4).Kind = DC.Close_Path, "segments preserved");
            Assert (Item.Offset = 23, "operator offset" & Item.Offset'Image);
         end;
      end;
      declare
         List : DL.Display_List;
      begin
         Build (Page_File ([S ("q 2 0 0 2 5 5 cm 0 0 10 10 re S Q 1 0 0 rg 0 0 1 1 re f*")]), List, R);
         Assert (R = Success and then Kinds (List) = [DC.Stroke_Path, DC.Fill_Path], "paint order");
         Assert (Near (DL.Element (List, 1).Transform, (2.0, 0.0, 0.0, 2.0, 5.0, 5.0)), "cm applied in stroke");
         Assert (Near (DL.Element (List, 2).Transform, Geometry.Identity), "Q restored CTM");
         Assert (DL.Element (List, 2).Fill_Colour.Space = DC.Device_RGB
                 and then DL.Element (List, 2).Fill_Colour.Components (1) = 1.0, "fill colour");
         Assert (DL.Element (List, 2).Rule = DC.Even_Odd, "even-odd rule");
      end;
      declare
         List : DL.Display_List;
      begin
         --  The clip takes effect after the painting operator.
         Build (Page_File ([S ("q 0 0 50 50 re W* f 0 0 5 5 re W n Q 0 0 1 1 re f")]), List, R);
         Assert (R = Success and then Kinds (List) = [DC.Fill_Path, DC.Push_Clip, DC.Push_Clip, DC.Pop_Clip,
                                                      DC.Fill_Path], "clip order");
         Assert (DL.Element (List, 2).Rule = DC.Even_Odd and then DL.Element (List, 2).Path = DL.Element (List, 1).Path,
                 "clip uses the painted path");
         Assert (DL.Element (List, 4).Count = 2, "Q restores both clips");
      end;
      declare
         List : DL.Display_List;
      begin
         --  Signed rectangle sizes keep their orientation; v and y controls.
         Build (Page_File ([S ("10 10 -5 -5 re 1 1 m 2 2 3 3 v 4 4 5 5 y S")]), List, R);
         declare
            Path : constant DL.Segment_Array := DL.Segments (List, DL.Element (List, 1).Path);
         begin
            Assert (Path (2).P1 = (5.0, 10.0) and then Path (3).P1 = (5.0, 5.0) and then Path (4).P1 = (10.0, 5.0),
                    "rectangle orientation");
            Assert (Path (7).P1 = (1.0, 1.0) and then Path (7).P2 = (2.0, 2.0) and then Path (7).P3 = (3.0, 3.0),
                    "v uses the current point");
            Assert (Path (8).P2 = (5.0, 5.0) and then Path (8).P3 = (5.0, 5.0), "y uses the end point");
         end;
      end;
      --  q/Q do not save the path; painting ends the path object.
      Assert (Build_Status ("0 0 m q 1 1 l S Q") = Invalid_Document, "q inside a path accepted");
      Assert (Build_Status ("0 0 m 1 1 l S 2 2 l S") = Invalid_Document, "path survived painting");
      Assert (Build_Status ("0 0 1 1 re W 0 0 2 2 re n") = Success, "re continues a path with a pending clip");
      Assert (Build_Status ("0 0 m 1 1 l") = Invalid_Document, "unterminated path accepted");
      --  Rotated page: commands carry the page's canonical transform.
      declare
         W    : Writer.Writer;
         List : DL.Display_List;
      begin
         W.Header;
         W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
         W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
         W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] /Rotate 90 /Contents 4 0 R >>");
         W.Stream (4, "", "0 0 1 1 re f");
         W.Classic_Xref ("<< /Size 5 /Root 1 0 R >>");
         Build (W.Bytes, List, R);
         Assert (R = Success and then Near (DL.Element (List, 1).Transform, (0.0, -1.0, 1.0, 0.0, 0.0, 200.0)),
                 "rotated canonical transform");
         Assert (DL.Page_Width (List) = 100.0 and then DL.Page_Height (List) = 200.0, "rotated page size");
      end;
   end Paths_And_Order;

   --  One operator-inventory row: a snippet that must succeed and one that
   --  must fail with Failure.
   type Inventory_Row is record
      Code     : Internal.Content.Operator;
      Positive : String_Access;   --  null when the operator has no valid use yet
      Expected : Status;
      Mode     : DL.Build_Mode;
      Negative : String_Access;
      Failure  : Status;
   end record;

   procedure Operator_Rules (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Internal.Content;
      ID : constant Status := Invalid_Document;
      OK : constant Status := Success;
      IR : constant Status := Incomplete_Rendering;
      St : constant DL.Build_Mode := DL.Strict;
      BE : constant DL.Build_Mode := DL.Best_Effort;
      Rows : constant array (Positive range <>) of Inventory_Row :=
        [(Op_q, S ("q Q"), OK, St, S ("q"), ID),
         (Op_Q_Restore, S ("q Q"), OK, St, S ("Q"), ID),
         (Op_cm, S ("1 0 0 1 5 5 cm"), OK, St, S ("1 0 0 1 5 cm"), ID),
         (Op_w, S ("2 w"), OK, St, S ("-2 w"), ID),
         (Op_J_Cap, S ("1 J"), OK, St, S ("3 J"), ID),
         (Op_j_Join, S ("2 j"), OK, St, S ("1.5 j"), ID),
         (Op_M_Miter, S ("4 M"), OK, St, S ("0.5 M"), ID),
         (Op_d, S ("[3 2] 1 d [] 0 d"), OK, St, S ("[0 0] 0 d"), ID),
         (Op_ri, S ("/Perceptual ri"), OK, St, S ("1 ri"), ID),
         (Op_i, S ("50 i"), OK, St, S ("-1 i"), ID),
         (Op_gs, S ("/G1 gs"), OK, St, S ("/Missing gs"), ID),
         (Op_m, S ("0 0 m n"), OK, St, S ("0 m n"), ID),
         (Op_l, S ("0 0 m 1 1 l S"), OK, St, S ("1 1 l"), ID),
         (Op_c, S ("0 0 m 1 1 2 2 3 3 c S"), OK, St, S ("0 0 m 1 1 2 2 c S"), ID),
         (Op_v, S ("0 0 m 1 1 2 2 v S"), OK, St, S ("1 1 2 2 v"), ID),
         (Op_y, S ("0 0 m 1 1 2 2 y S"), OK, St, S ("0 0 m 1 1 y S"), ID),
         (Op_h, S ("0 0 m 1 1 l h S"), OK, St, S ("h"), ID),
         (Op_re, S ("0 0 1 1 re f"), OK, St, S ("0 0 1 re f"), ID),
         (Op_S_Stroke, S ("0 0 1 1 re S"), OK, St, S ("S"), ID),
         (Op_s_Close_Stroke, S ("0 0 1 1 re s"), OK, St, S ("s"), ID),
         (Op_f, S ("0 0 1 1 re f"), OK, St, S ("f"), ID),
         (Op_F_Fill, S ("0 0 1 1 re F"), OK, St, S ("1 F"), ID),
         (Op_f_Star, S ("0 0 1 1 re f*"), OK, St, S ("f*"), ID),
         (Op_B_Fill_Stroke, S ("0 0 1 1 re B"), OK, St, S ("B"), ID),
         (Op_B_Star, S ("0 0 1 1 re B*"), OK, St, S ("B*"), ID),
         (Op_b_Close, S ("0 0 1 1 re b"), OK, St, S ("b"), ID),
         (Op_b_Star_Close, S ("0 0 1 1 re b*"), OK, St, S ("b*"), ID),
         (Op_n, S ("0 0 1 1 re n"), OK, St, S ("BT n ET"), ID),
         (Op_W_Clip, S ("0 0 1 1 re W n"), OK, St, S ("W"), ID),
         (Op_W_Star, S ("0 0 1 1 re W* n"), OK, St, S ("W* n"), ID),
         (Op_BT, S ("BT ET"), OK, St, S ("BT"), ID),
         (Op_ET, S ("BT ET"), OK, St, S ("ET"), ID),
         (Op_Tc, S ("1 Tc BT 2 Tc ET"), OK, St, S ("/A Tc"), ID),
         (Op_Tw, S ("1 Tw"), OK, St, S ("Tw"), ID),
         (Op_Tz, S ("90 Tz"), OK, St, S ("(x) Tz"), ID),
         (Op_TL, S ("12 TL"), OK, St, S ("1 2 TL"), ID),
         (Op_Tf, S ("/F1 12 Tf"), OK, St, S ("/F9 12 Tf"), ID),
         (Op_Tr, S ("3 Tr"), OK, St, S ("8 Tr"), ID),
         (Op_Ts, S ("2 Ts"), OK, St, S ("/x Ts"), ID),
         (Op_Td, S ("BT 1 2 Td ET"), OK, St, S ("1 2 Td"), ID),
         (Op_TD_Lead, S ("BT 1 2 TD ET"), OK, St, S ("BT 1 TD ET"), ID),
         (Op_Tm, S ("BT 1 0 0 1 0 0 Tm ET"), OK, St, S ("BT 1 0 0 1 0 Tm ET"), ID),
         (Op_T_Star, S ("BT T* ET"), OK, St, S ("T*"), ID),
         (Op_Tj, S ("BT /F1 1 Tf (a) Tj ET"), IR, BE, S ("BT 1 Tj ET"), ID),
         (Op_TJ_Array, S ("BT /F1 1 Tf [(a) -5 (b)] TJ ET"), IR, BE, S ("BT [/x] TJ ET"), ID),
         (Op_Quote, S ("BT /F1 1 Tf (a) ' ET"), IR, BE, S ("BT 1 ' ET"), ID),
         (Op_Double_Quote, S ("BT /F1 1 Tf 1 2 (a) "" ET"), IR, BE, S ("BT 1 (a) "" ET"), ID),
         (Op_CS_Stroke, S ("/DeviceRGB CS"), OK, St, S ("/Nope CS"), ID),
         (Op_cs, S ("/CS2 cs 1 sc /Pattern cs"), OK, St, S ("/DeviceN cs"), ID),
         (Op_SC_Stroke, S ("/DeviceRGB CS 1 0 0 SC"), OK, St, S ("/DeviceRGB CS 1 SC"), ID),
         (Op_sc, S ("/DeviceCMYK cs 0 0 0 1 sc"), OK, St, S ("1 0 sc"), ID),
         (Op_SCN_Stroke, S ("0.5 SCN"), OK, St, S ("/P SCN"), ID),
         (Op_scn, S ("/DeviceRGB cs 1 1 1 scn"), OK, St, S ("/Pattern cs /P1 scn"), ID),
         (Op_G_Stroke, S ("0.5 G"), OK, St, S ("0.5 0.5 G"), ID),
         (Op_g, S ("2 g"), OK, St, S ("g"), ID),
         (Op_RG_Stroke, S ("1 0 0 RG"), OK, St, S ("1 0 RG"), ID),
         (Op_rg, S ("1 0 0 rg"), OK, St, S ("1 0 0 0 rg"), ID),
         (Op_K_Stroke, S ("0 0 0 1 K"), OK, St, S ("0 0 0 K"), ID),
         (Op_k, S ("0 0 0 1 k"), OK, St, S ("(c) 0 0 1 k"), ID),
         (Op_sh, S ("/Sh1 sh"), OK, St, S ("1 sh"), ID),
         (Op_Do, S ("/Fm1 Do"), OK, St, S ("/Fm9 Do"), ID),
         (Op_BI, S ("BI /W 1 /H 1 /BPC 8 /CS /G ID x EI"), OK, St, S ("BI /W 1 /H 1 ID x EI"), ID),
         (Op_ID, null, OK, St, S ("ID"), ID),
         (Op_EI, null, OK, St, S ("EI"), ID),
         (Op_BMC, S ("/T BMC EMC"), OK, St, S ("/T BMC"), ID),
         (Op_BDC, S ("/T /P1 BDC EMC /T << /MCID 0 >> BDC EMC"), OK, St, S ("/T /P9 BDC EMC"), ID),
         (Op_EMC, S ("/T BMC EMC"), OK, St, S ("EMC"), ID),
         (Op_MP, S ("/T MP"), OK, St, S ("MP"), ID),
         (Op_DP, S ("/T << >> DP /T /P1 DP"), OK, St, S ("/T DP"), ID),
         (Op_BX, S ("BX EX"), OK, St, S ("BX"), ID),
         (Op_EX, S ("BX BX EX EX"), OK, St, S ("EX"), ID),
         (Op_d0, null, OK, St, S ("1 0 d0"), ID),
         (Op_d1, null, OK, St, S ("1 0 0 0 1 1 d1"), ID)];
      Covered : array (Operator) of Boolean := [others => False];
   begin
      for Row of Rows loop
         Covered (Row.Code) := True;
         if Row.Positive /= null then
            Assert (Build_Status (Row.Positive.all, Row.Mode) = Row.Expected,
                    Spelling (Row.Code) & " positive: " & Row.Positive.all);
            if Row.Mode = DL.Best_Effort then
               Assert (Build_Status (Row.Positive.all) = Unsupported_Feature,
                       Spelling (Row.Code) & " is not yet complete in Strict mode");
            end if;
         end if;
         Assert (Build_Status (Row.Negative.all) = Row.Failure, Spelling (Row.Code) & " negative: " & Row.Negative.all);
      end loop;
      for Code in Operator loop
         Assert (Covered (Code), "operator without inventory row: " & Spelling (Code));
         declare
            Found : Boolean;
            Back  : Operator;
         begin
            Lookup (Spelling (Code), Back, Found);
            Assert (Found and then Back = Code, "lookup of " & Spelling (Code));
         end;
      end loop;
      --  Contexts and operand rules beyond the inventory.
      Assert (Build_Status ("BT 0 0 m ET") = Invalid_Document, "path inside text object accepted");
      Assert (Build_Status ("0 0 m 1 0 0 1 0 0 cm") = Invalid_Document, "cm inside path accepted");
      Assert (Build_Status ("BT q ET") = Invalid_Document, "q inside text accepted");
      Assert (Build_Status ("BT BT ET ET") = Invalid_Document, "nested BT accepted");
      Assert (Build_Status ("1 0 R w") = Invalid_Document, "indirect reference operand accepted");
      Assert (Build_Status ("1 2") = Invalid_Document, "trailing operands accepted");
      Assert (Build_Status ("q BT Q ET") = Invalid_Document, "Q inside text accepted");
      Assert (Build_Status ("/T BMC q EMC Q") = Success, "marked content and q need not nest");
      Assert (Build_Status ("/G1 gs") = Success, "ExtGState accepted");
      Assert (Build_Status ("BT /F1 1 Tf 7 Tr (a) Tj ET", DL.Best_Effort) = Unsupported_Feature,
              "clipping text mode omitted although it changes the clip");
      Assert (Build_Status ("/T4 gs") = Unsupported_Feature, "transfer function used");
      --  Unknown operators.
      Assert (Build_Status ("foo") = Unsupported_Feature, "unknown operator outside BX accepted");
      Assert (Build_Status ("0 0 1 1 r e f") = Unsupported_Feature, "unknown r");
      declare
         List : DL.Display_List;
         R    : Status;
      begin
         Build (Page_File ([S ("BX 9 9 9 foo 0 0 1 1 re f EX")]), List, R);
         Assert (R = Success and then Kinds (List) = [1 => DC.Fill_Path], "unknown inside BX discarded");
         Build (Page_File ([S ("BX 0.5 setgray foo EX 0 0 1 1 re f")]), List, R);
         Assert (R = Success and then DL.Element (List, 1).Fill_Colour.Components (1) = 0.0,
                 "unknown operator did not change state");
      end;
      --  Limits.
      declare
         P    : Limits.Limit_Profile := Limits.Default_Profile;
         List : DL.Display_List;
         R    : Status;
      begin
         P.Graphics_State_Depth := 2;
         Build (Page_File ([S ("q q q Q Q Q")]), List, R, Profile => P);
         Assert (R = Resource_Limit_Exceeded, "q depth limit");
         P := Limits.Default_Profile;
         P.Content_Operations := 3;
         Build (Page_File ([S ("q Q q Q")]), List, R, Profile => P);
         Assert (R = Resource_Limit_Exceeded, "operation limit");
         P := Limits.Default_Profile;
         P.Content_Operands := 3;
         Build (Page_File ([S ("1 2 3 4 5 6 cm")]), List, R, Profile => P);
         Assert (R = Resource_Limit_Exceeded, "operand limit");
         P := Limits.Default_Profile;
         P.Path_Segments := 4;
         Build (Page_File ([S ("0 0 1 1 re f")]), List, R, Profile => P);
         Assert (R = Resource_Limit_Exceeded, "segment limit");
      end;
      --  SPECIFICATION D11: 'n' at page level (PGF/TikZ) is a no-op with a
      --  warning in both modes; nothing else is relaxed.
      for Mode in DL.Build_Mode loop
         declare
            With_N, Without : DL.Display_List;
            Doc      : Documents.Document;
            Messages : Diagnostics.Diagnostic_List;
            R        : Status;
         begin
            Build (Page_File ([S ("0 0 1 1 re f")]), Without, R, Mode);
            Documents.Open_Memory (Doc, Page_File ([S ("n 0 0 1 1 re f n q n Q")]), Limits.Default_Profile, R);
            DL.Build (With_N, Doc, 1, Messages, R, Mode);
            Assert (R = Success, "page-level n accepted in " & Mode'Image & ": " & R'Image);
            Assert (Kinds (With_N) = Kinds (Without), "page-level n adds no command");
            Assert (Messages.Contains (Diagnostics.Operator_Context_Invalid) and then not Messages.Has_Error,
                    "page-level n is a warning, not an error");
         end;
      end loop;
      for Content of String_Access_Array'[S ("S"), S ("f"), S ("B*"), S ("1 n"), S ("BT n ET"),
                                          S ("BT 0 0 1 1 re n ET")]
      loop
         Assert (Build_Status (Content.all) = Invalid_Document, "still invalid: " & Content.all);
         Assert (Build_Status (Content.all, DL.Best_Effort) = Invalid_Document,
                 "still invalid in Best_Effort: " & Content.all);
      end loop;
   end Operator_Rules;

   procedure Streams_And_Forms (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R : Status;
   begin
      declare
         List : DL.Display_List;
      begin
         Build (Page_File ([S ("q 1 0 0 rg 0 0 m"), S ("10 10 l 0 10 l f Q")]), List, R);
         Assert (R = Success and then Kinds (List) = [1 => DC.Fill_Path], "path across streams");
         Assert (DL.Element (List, 1).Fill_Colour.Components (1) = 1.0, "colour across streams");
         Assert (DL.Element (List, 1).Offset > 18, "offsets in the concatenated content");
      end;
      Assert (Build_Status ("0 0 1 1 r") = Unsupported_Feature, "precondition");
      declare
         List : DL.Display_List;
      begin
         --  Streams are separated: "r" + "e" never become "re".
         Build (Page_File ([S ("0 0 1 1 r"), S ("e f")]), List, R);
         Assert (R = Unsupported_Feature, "tokens joined across streams");
         Build (Page_File ([S ("BT /F1 9 Tf 10 20 Td"), S ("(x) Tj ET")]), List, R, DL.Best_Effort);
         Assert (R = Incomplete_Rendering and then Kinds (List) = [1 => DC.Text_Run], "text across streams");
         declare
            Run : constant DC.Text_Parameters := DL.Element (List, 1).Text;
         begin
            Assert (Run.Size = 9.0 and then DL.Name (List, Run.Font) = "F1"
                    and then Near (Run.Text_Matrix, (1.0, 0.0, 0.0, 1.0, 10.0, 20.0)), "text state");
            Assert (DL.Text_Bytes (List, Run.Bytes) = [Character'Pos ('x')], "text bytes");
         end;
      end;
      declare
         List : DL.Display_List;
      begin
         Build (Page_File ([S ("1 0 0 1 3 4 cm /Fm1 Do 0 0 1 1 re f")]), List, R);
         Assert (R = Success, "nested forms: " & R'Image);
         Assert (Kinds (List) = [DC.Begin_Form, DC.Push_Clip, DC.Begin_Form, DC.Push_Clip, DC.Fill_Path, DC.Pop_Clip,
                                 DC.End_Form, DC.Pop_Clip, DC.End_Form, DC.Fill_Path], "form command sequence");
         Assert (DL.Element (List, 1).Form = 20 and then DL.Element (List, 3).Form = 21, "form numbers");
         Assert (Near (DL.Element (List, 2).Transform, (2.0, 0.0, 0.0, 2.0, 3.0, 4.0)), "outer BBox clip transform");
         Assert (Near (DL.Element (List, 5).Transform, (2.0, 0.0, 0.0, 2.0, 13.0, 14.0)), "nested form transform");
         Assert (DL.Element (List, 5).Form = 21, "command attributed to its form");
         Assert (Near (DL.Element (List, 10).Transform, (1.0, 0.0, 0.0, 1.0, 3.0, 4.0)), "state restored after form");
         declare
            Clip : constant DL.Segment_Array := DL.Segments (List, DL.Element (List, 2).Path);
         begin
            Assert (Clip (3).P1 = (50.0, 50.0), "BBox clip path in form space");
         end;
         Build (Page_File ([S ("/Fm1 Do /Fm1 Do")]), List, R);
         Assert (R = Success and then DL.Length (List) = 18, "shared form drawn twice");
      end;
      declare
         Self_Ref : constant String :=
           "<< /XObject << /Me 22 0 R /Open 23 0 R /Close 24 0 R /Fm1 20 0 R >> /Font << >> >>";
         P        : Limits.Limit_Profile := Limits.Default_Profile;
         List     : DL.Display_List;
      begin
         Build (Page_File ([S ("/Me Do")], Self_Ref), List, R);
         Assert (R = Invalid_Document, "form cycle accepted");
         Build (Page_File ([S ("/Open Do")], Self_Ref), List, R);
         Assert (R = Invalid_Document, "unbalanced q in a form accepted");
         Build (Page_File ([S ("q /Close Do Q")], Self_Ref), List, R);
         Assert (R = Invalid_Document, "form popped its caller's state");
         P.Nested_Forms := 1;
         Build (Page_File ([S ("/Fm1 Do")]), List, R, Profile => P);
         Assert (R = Resource_Limit_Exceeded, "form depth limit");
      end;
   end Streams_And_Forms;

   procedure No_Execution (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data : constant Byte_Array :=
        Page_File ([S ("/Ps Do 0 0 1 1 re f")],
                   Catalog => "/OpenAction << /S /JavaScript /JS (app.alert(1)) >>"
                              & " /Names << /JavaScript << /Names [(a) << /S /JavaScript /JS (x) >>] >> >>",
                   Page => "/AA << /O << /S /Launch /F (calc.exe) >> >>");
      Doc      : Documents.Document;
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      R        : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, R);
      Assert (R = Success, "open: " & R'Image);
      Assert (Documents.Open_Diagnostics (Doc).Contains (Diag.Active_Content_Present)
              and then Documents.Open_Diagnostics (Doc).Flags (Diag.Active_Content_Ignored), "catalog actions noted");
      DL.Build (List, Doc, 1, Messages, R);
      Assert (R = Success and then DL.Is_Complete (List), "static content complete: " & R'Image);
      Assert (Kinds (List) = [1 => DC.Fill_Path], "PostScript XObject not executed, rectangle kept");
      Assert (Messages.Flags (Diag.Active_Content_Ignored), "active content flag");
      --  A Type 4 transfer function is never evaluated.
      Assert (Build_Status ("/T4 gs 0 0 1 1 re f") = Unsupported_Feature, "Type 4 function evaluated");
      --  An external stream reference is never read.
      declare
         W : Writer.Writer;
      begin
         W.Header;
         W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
         W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
         W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 1 1] /Contents 4 0 R >>");
         W.Stream (4, "/F (/etc/passwd)", "");
         W.Classic_Xref ("<< /Size 5 /Root 1 0 R >>");
         Build (W.Bytes, List, R);
         Assert (R = Unsupported_Feature, "external content stream: " & R'Image);
      end;
   end No_Execution;

   type Counting_Visitor is new DL.Visitor with record
      Seen   : Natural := 0;
      Fills  : Natural := 0;
      Last   : Natural := 0;
      Ordered : Boolean := True;
   end record;

   overriding procedure Visit_Command
     (Self : in out Counting_Visitor; List : DL.Display_List'Class; Index : Positive; Item : DC.Command)
   is
      pragma Unreferenced (List);
   begin
      Self.Ordered := Self.Ordered and then Index = Self.Last + 1;
      Self.Last := Index;
      Self.Seen := Self.Seen + 1;
      if Item.Kind = DC.Fill_Path then
         Self.Fills := Self.Fills + 1;
      end if;
   end Visit_Command;

   procedure Snapshots (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data     : constant Byte_Array := Page_File ([S ("/Fm1 Do 0 0 1 1 re f 1 0 0 rg 2 2 3 3 re B")]);
      Ctx      : Contexts.Context;
      Doc      : Documents.Document;
      First    : DL.Display_List;
      Second   : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      R        : Status;
      Before   : Byte_Count;
   begin
      Contexts.Create (Ctx, Limits.Default_Profile, R);
      Documents.Open_Memory (Doc, Data, Ctx, R);
      Before := Contexts.Live_Bytes (Ctx);
      DL.Build (First, Doc, 1, Messages, R);
      DL.Build (Second, Doc, 1, Messages, R);
      Assert (R = Success and then DL.Length (First) = DL.Length (Second), "deterministic length");
      for K in 1 .. DL.Length (First) loop
         Assert (DL.Element (First, K) = DL.Element (Second, K), "deterministic command" & K'Image);
      end loop;
      Assert (Contexts.Live_Bytes (Ctx) > Before, "snapshots are accounted");
      Documents.Close (Doc);
      --  The snapshot is detached: it survives the document.
      declare
         V : Counting_Visitor;
      begin
         DL.Visit (First, V);
         Assert (V.Seen = DL.Length (First) and then V.Fills = 2 and then V.Ordered, "visitor after close");
         Assert (DL.Segments (First, DL.Element (First, DL.Length (First)).Path)'Length = 5, "segments after close");
      end;
      DL.Clear (First);
      DL.Clear (Second);
      Assert (Contexts.Live_Bytes (Ctx) = 0, "clear released everything");
      --  A failed build leaves the list empty and releases its reservations.
      Documents.Open_Memory (Doc, Page_File ([S ("0 0 1 1 re f /Missing gs")]), Ctx, R);
      DL.Build (First, Doc, 1, Messages, R);   --  warms the object cache, which is document state
      Before := Contexts.Live_Bytes (Ctx);
      DL.Build (First, Doc, 1, Messages, R);
      Assert (R = Invalid_Document and then not DL.Is_Built (First), "failed build is empty");
      Assert (Contexts.Live_Bytes (Ctx) = Before, "failed build released its reservations");
      Assert (Messages.Has_Error and then Messages.Primary_Failure.Id = Diag.Resource_Missing, "failure diagnostic");
      Documents.Close (Doc);
      --  Snapshot memory obeys the document limit.
      declare
         P   : Limits.Limit_Profile := Limits.Default_Profile;
         Big : Unbounded_String;
      begin
         for K in 1 .. 200 loop
            Append (Big, "0 0 1 1 re f ");
         end loop;
         P.Document_Live_Bytes := 80_000;
         P.Cache_Bytes := 8_000;
         P.Memory_Source_Bytes := 40_000;
         Documents.Open_Memory (Doc, Page_File ([S (To_String (Big))]), P, R);
         Assert (R = Success, "open small: " & R'Image);
         DL.Build (First, Doc, 1, Messages, R);
         Assert (R = Resource_Limit_Exceeded and then not DL.Is_Built (First), "snapshot limit: " & R'Image);
      end;
   end Snapshots;

   --  Malformed operands, graphics state entries and resources: each case
   --  fails (or warns) with its exact status and diagnostic code.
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

   --  Every snapshot reservation and every path segment of a rich page can be
   --  the one that exceeds its limit: each budget either builds the page or
   --  fails with Resource_Limit_Exceeded and Limit_Exceeded, leaving no list.
   procedure Budget_Sweeps (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      package FF renames Pdflib.Testing.Font_Files;
      use type FF.Extra_List;
      Form : constant String := "/Type /XObject /Subtype /Form /BBox [0 0 50 50]";
      Objects : constant FF.Extra_List :=
        FF.TrueType_Objects
        & FF.Extra_List'[FF.Str (10, Form & " /Group << /S /Transparency >>", "0 0 1 rg 0 0 5 5 re f"),
                         FF.Str (11, "/PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 4 4] /XStep 4"
                                 & " /YStep 4", "0 0 2 2 re f"),
                         FF.Str (12, "/Type /XObject /Subtype /Image /Width 2 /Height 1 /ColorSpace /DeviceGray"
                                 & " /BitsPerComponent 8", "AB"),
                         FF.Str (13, Form & " /Group << /S /Transparency /CS /DeviceRGB >>", "0.5 g 0 0 50 50 re f")];
      Resources : constant String :=
        "/XObject << /Fm 10 0 R /Im 12 0 R >> /Pattern << /P 11 0 R /S << /PatternType 2 /Shading << /ShadingType 2"
        & " /ColorSpace /DeviceRGB /Coords [0 0 10 0] /Function << /FunctionType 2 /Domain [0 1] /C0 [1 0 0]"
        & " /C1 [0 0 1] /N 1 >> >> >> >> /ExtGState << /M << /SMask << /S /Luminosity /G 13 0 R >> /BM /Multiply"
        & " /D [[2 1] 0] >> >> /ColorSpace << /I [/Indexed /DeviceRGB 1 <000000FFFFFF>] >>";
      Content : constant String :=
        "q /M gs 0 0 20 20 re W n /Fm Do Q q 10 0 0 10 30 30 cm /Im Do Q /Pattern cs /P scn 0 0 9 9 re f"
        & " /Pattern cs /S scn 10 10 9 9 re f /I cs 1 sc 20 20 5 5 re B 0 0 m 5 5 10 0 20 20 c S"
        & " /Tag << /MCID 0 /ActualText (alt) >> BDC BT /F1 12 Tf 10 50 Td (AB) Tj [(C) -20 (D)] TJ"
        & " 7 Tr (A) Tj ET 0 0 50 50 re f EMC /Mark MP BI /W 2 /H 1 /BPC 8 /CS /G ID xy EI";
      Data : constant Byte_Array := FF.File (Content, "/F1 5 0 R", Objects, Resources);

      --  Builds Data under Profile: Success, or the limit with no list.
      function Outcome (Profile : Limits.Limit_Profile; Label : String) return Status is
         Doc      : Documents.Document;
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         R        : Status;
      begin
         Documents.Open_Memory (Doc, Data, Profile, R);
         if R /= Success then
            return R;
         end if;
         DL.Build (List, Doc, 1, Messages, R);
         Assert (R in Success | Resource_Limit_Exceeded, Label & ": " & R'Image & " "
                 & Messages.Primary_Failure.Id'Image);
         Assert (DL.Is_Built (List) = (R = Success), Label & ": list state");
         Assert (R = Success or else Messages.Contains (Diagnostics.Limit_Exceeded), Label & ": diagnostic");
         return R;
      end Outcome;

      Base    : constant Limits.Limit_Profile := Limits.Default_Profile;
      P       : Limits.Limit_Profile := Base;
      Built   : Boolean := False;
      Exceeded : Natural := 0;
   begin
      Assert (Outcome (Base, "default") = Success, "the page builds");
      --  Path segments: every segment count below the page's total fails.
      for N in 1 .. 200 loop
         P := Base;
         P.Path_Segments := Limits.Count_Limit (N);
         exit when Outcome (P, "segments" & N'Image) = Success;
         Exceeded := Exceeded + 1;
      end loop;
      Assert (Exceeded > 10, "segment budgets exceeded:" & Exceeded'Image);
      --  Snapshot bytes: budgets between the smallest that opens and the
      --  smallest that builds.
      declare
         function Opens (Budget : Byte_Count) return Boolean is
            Doc : Documents.Document;
            R   : Status;
            Q   : Limits.Limit_Profile := Base;
         begin
            Q.Document_Live_Bytes := Budget;
            Q.Cache_Bytes := 1_024;
            Q.Memory_Source_Bytes := Byte_Count (Data'Length);
            Documents.Open_Memory (Doc, Data, Q, R);
            return R = Success;
         end Opens;
         function Builds (Budget : Byte_Count) return Boolean is
            Q : Limits.Limit_Profile := Base;
         begin
            Q.Document_Live_Bytes := Budget;
            Q.Cache_Bytes := 1_024;
            Q.Memory_Source_Bytes := Byte_Count (Data'Length);
            return Outcome (Q, "live bytes" & Budget'Image) = Success;
         end Builds;
         Low, High : Byte_Count;
         Open_At, Build_At : Byte_Count;
      begin
         Low := 1;
         High := 64 * 1_024 * 1_024;
         while Low < High loop
            if Opens ((Low + High) / 2) then
               High := (Low + High) / 2;
            else
               Low := (Low + High) / 2 + 1;
            end if;
         end loop;
         Open_At := Low;
         High := 64 * 1_024 * 1_024;
         while Low < High loop
            if Builds ((Low + High) / 2) then
               High := (Low + High) / 2;
            else
               Low := (Low + High) / 2 + 1;
            end if;
         end loop;
         Build_At := Low;
         --  Budgets four bytes apart.
         for Step in 0 .. (Build_At - 1 - Open_At) / 4 loop
            Built := Builds (Open_At + 4 * Step);
            Assert (not Built, "a smaller budget built:" & Byte_Count'Image (Open_At + 4 * Step));
         end loop;
         Assert (Build_At > Open_At + 1_000, "the page needs snapshot memory");
      end;
   end Budget_Sweeps;

   --  A stencil mask painted with a pattern (a later phase), a pattern whose
   --  matrix in a scaled form passes the matrix ceiling, a pattern cell past
   --  Nested_Forms, and an image drawn under a /ColorSpace resource given by
   --  reference.
   procedure Rare_Paints (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      package FF renames Pdflib.Testing.Font_Files;
      Cell    : constant String := "/PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 1 1] /XStep 1 /YStep 1";
      Objects : constant FF.Extra_List :=
        [FF.Str (10, Cell, "0 0 1 1 re f"),
         FF.Str (11, Cell & " /Matrix [10000000 0 0 10000000 0 0]", "0 0 1 1 re f"),
         FF.Str (12, "/Type /XObject /Subtype /Form /BBox [0 0 1 1] /Resources << /Pattern << /P 11 0 R >> >>",
                 "/Pattern cs /P scn 0 0 1 1 re f"),
         FF.Str (13, "/Type /XObject /Subtype /Image /Width 1 /Height 1 /ImageMask true", "" & Character'Val (0)),
         FF.Str (14, "/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray"
                 & " /BitsPerComponent 8", "" & Character'Val (0)),
         FF.Str (15, "/Type /XObject /Subtype /Form /BBox [0 0 1 1] /Resources << /Pattern << /P 10 0 R >> >>",
                 "/Pattern cs /P scn 0 0 1 1 re f"),
         FF.Obj (16, "<< /Spot [/Separation /Spot /DeviceGray << /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0]"
                 & " /N 1 >>] >>")];
      Resources : constant String :=
        "/Pattern << /P 10 0 R >> /XObject << /Scaled 12 0 R /Mask 13 0 R /Grey 14 0 R /Cell 15 0 R >>"
        & " /ColorSpace 16 0 R";
      Scale : constant String := "10000000 0 0 10000000 0 0 cm ";

      procedure Expect (Content : String; Mode : DL.Build_Mode; Want : Status; Code : Diagnostics.Code;
                        Label : String; Profile : Limits.Limit_Profile := Limits.Default_Profile) is
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         R        : Status;
      begin
         FF.Build (FF.File (Content, "", Objects, Resources), List, Messages, R, Mode, Profile);
         Assert (R = Want, Label & ": " & R'Image);
         Assert (Messages.Contains (Code), Label & ": " & Code'Image & " missing");
      end Expect;

      P : Limits.Limit_Profile := Limits.Default_Profile;
   begin
      Expect ("/Pattern cs /P scn /Mask Do", DL.Strict, Unsupported_Feature, Diagnostics.Feature_Unsupported,
              "stencil mask with a pattern, Strict");
      Expect ("/Pattern cs /P scn /Mask Do 0 0 1 1 re f", DL.Best_Effort, Incomplete_Rendering,
              Diagnostics.Feature_Unsupported, "stencil mask with a pattern, Best_Effort");
      Expect (Scale & Scale & Scale & Scale & "/Scaled Do", DL.Strict, Resource_Limit_Exceeded,
              Diagnostics.Limit_Exceeded, "pattern matrix past the ceiling");
      P.Nested_Forms := 1;
      Expect ("/Cell Do", DL.Strict, Resource_Limit_Exceeded, Diagnostics.Limit_Exceeded,
              "a pattern cell inside a form past Nested_Forms", P);
      declare
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         R        : Status;
      begin
         FF.Build (FF.File ("/Spot cs 1 sc 0 0 1 1 re f /Grey Do", "", Objects, Resources), List, Messages, R);
         Assert (R = Success, "an image under /ColorSpace by reference: " & R'Image);
      end;
   end Rare_Paints;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Paths_And_Order'Access, "P06-01 paths, transforms, paint order and clip pending state");
      Register_Routine (T, Operator_Rules'Access,
                        "P06-02 operator inventory, arity, types, contexts, BX/EX and limits");
      Register_Routine (T, Streams_And_Forms'Access, "P06-03 concatenated streams, nested and shared forms, cycles");
      Register_Routine (T, No_Execution'Access, "P06-04 actions, PostScript, Type 4 and external streams never run");
      Register_Routine (T, Snapshots'Access, "P06-05 deterministic detached snapshots, accounting and cleanup");
      Register_Routine (T, Malformed_Operands_And_Resources'Access,
                        "P06-02 malformed operands, ExtGState entries, patterns, forms and masks: status and code");
      Register_Routine (T, Rare_Paints'Access,
                        "P06-02 stencil mask with a pattern, pattern matrix ceiling, cell nesting, "
                        & "/ColorSpace by reference");
      Register_Routine (T, Budget_Sweeps'Access,
                        "P06-05 segment and snapshot budgets below a page's need fail cleanly with the limit");
   end Register_Tests;

end Pdflib.Testing.Test_Content;
