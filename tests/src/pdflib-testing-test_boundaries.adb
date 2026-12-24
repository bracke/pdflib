with Ada.Strings.Unbounded;
with Ada.Strings.Wide_Wide_Unbounded;
with AUnit.Assertions;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Internal.Colour_Spaces;
with Pdflib.Internal.Text_Strings;
with Pdflib.Limits;
with Pdflib.Navigation;
with Pdflib.Rendering;
with Pdflib.Testing.Harness;
with Pdflib.Testing.Seeds;

package body Pdflib.Testing.Test_Boundaries is

   use AUnit.Assertions;

   package TS renames Pdflib.Internal.Text_Strings;
   package S renames Pdflib.Testing.Seeds;
   package Diag renames Pdflib.Diagnostics;

   use type TS.Text_Encoding;
   use Ada.Strings.Unbounded;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P15 boundary and failure paths");
   end Name;

   function W (Code : Natural) return Wide_Wide_Character is (Wide_Wide_Character'Val (Code));

   ---------------------------------------------------------------------------
   --  PDFDocEncoding (ISO 32000-1 Annex D, Table D.2)

   --  PDFDocEncoding codes 16#18# .. 16#1F# (Table D.2).
   Doc_Low : constant array (Natural range 16#18# .. 16#1F#) of Natural :=
     [16#02D8#, 16#02C7#, 16#02C6#, 16#02D9#, 16#02DD#, 16#02DB#, 16#02DA#, 16#02DC#];

   --  PDFDocEncoding codes 16#80# .. 16#A0# (Table D.2); 16#9F# is undefined.
   Doc_High : constant array (Natural range 16#80# .. 16#A0#) of Natural :=
     [16#2022#, 16#2020#, 16#2021#, 16#2026#, 16#2014#, 16#2013#, 16#0192#, 16#2044#,
      16#2039#, 16#203A#, 16#2212#, 16#2030#, 16#201E#, 16#201C#, 16#201D#, 16#2018#,
      16#2019#, 16#201A#, 16#2122#, 16#FB01#, 16#FB02#, 16#0141#, 16#0152#, 16#0160#,
      16#0178#, 16#017D#, 16#0131#, 16#0142#, 16#0153#, 16#0161#, 16#017E#, 16#FFFD#,
      16#20AC#];

   --  The scalar value Table D.2 gives Code, U+FFFD for undefined codes.
   function Expected_Doc (Code : Natural) return Natural is
     (if Code in 16#00# .. 16#08# | 16#0B# | 16#0C# | 16#0E# .. 16#17# | 16#7F# | 16#AD# then 16#FFFD#
      elsif Code in Doc_Low'Range then Doc_Low (Code)
      elsif Code in Doc_High'Range then Doc_High (Code)
      else Code);

   procedure Test_PDF_Doc (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for Code in 0 .. 255 loop
         Assert (Wide_Wide_Character'Pos (TS.PDF_Doc_Scalar (Byte (Code))) = Expected_Doc (Code),
                 "PDFDocEncoding" & Code'Image);
      end loop;
   end Test_PDF_Doc;

   ---------------------------------------------------------------------------
   --  Text strings

   procedure Check (Bytes : Byte_Array; Text : Wide_Wide_String; Encoding : TS.Text_Encoding; Valid : Boolean;
                    Label : String)
   is
      Got      : Ada.Strings.Wide_Wide_Unbounded.Unbounded_Wide_Wide_String;
      Detected : TS.Text_Encoding;
      Ok       : Boolean;
   begin
      TS.Decode (Bytes, Got, Detected, Ok);
      Assert (Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String (Got) = Text, Label & ": text");
      Assert (Detected = Encoding and then Ok = Valid, Label & ": encoding and validity");
   end Check;

   procedure Test_Text_Strings (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R : constant Wide_Wide_Character := TS.Replacement;
   begin
      --  UTF-16BE.
      Check ([16#FE#, 16#FF#, 0, 16#41#, 16#D8#, 16#3D#, 16#DE#, 16#00#], "A" & W (16#1F600#), TS.UTF_16BE, True,
             "surrogate pair");
      Check ([16#FE#, 16#FF#, 16#D8#, 16#3D#, 0, 16#41#], R & "A", TS.UTF_16BE, False, "unpaired high surrogate");
      Check ([16#FE#, 16#FF#, 16#DE#, 16#00#], [1 => R], TS.UTF_16BE, False, "lone low surrogate");
      Check ([16#FE#, 16#FF#, 16#D8#, 16#3D#], [1 => R], TS.UTF_16BE, False, "high surrogate at the end");
      Check ([16#FE#, 16#FF#, 0, 16#41#, 16#42#], "A" & R, TS.UTF_16BE, False, "odd trailing byte");
      Check ([16#FE#, 16#FF#, 0, 16#1B#, 0, 16#65#, 0, 16#6E#, 0, 16#1B#, 0, 16#42#], "B", TS.UTF_16BE, True,
             "language escape removed");
      Check ([16#FE#, 16#FF#, 0, 16#1B#, 0, 16#65#], "" & R, TS.UTF_16BE, False, "unterminated language escape");
      --  UTF-8 (PDF 2.0).
      Check ([16#EF#, 16#BB#, 16#BF#, 16#41#, 16#C3#, 16#A9#, 16#E2#, 16#82#, 16#AC#, 16#F0#, 16#9F#, 16#98#, 16#80#],
             "A" & W (16#E9#) & W (16#20AC#) & W (16#1F600#), TS.UTF_8, True, "one to four bytes");
      Check ([16#EF#, 16#BB#, 16#BF#, 16#1B#, 16#6A#, 16#61#, 16#4A#, 16#50#, 16#1B#, 16#42#], "B", TS.UTF_8, True,
             "UTF-8 language escape removed (ISO 32000-2 7.9.2.2.2)");
      Check ([16#EF#, 16#BB#, 16#BF#, 16#41#, 16#1B#, 16#6B#, 16#6F#], "A" & R, TS.UTF_8, False,
             "unterminated UTF-8 language escape");
      Check ([16#EF#, 16#BB#, 16#BF#, 16#C0#, 16#80#], R & R, TS.UTF_8, False, "invalid lead C0");
      Check ([16#EF#, 16#BB#, 16#BF#, 16#E0#, 16#80#, 16#80#], [1 => R], TS.UTF_8, False, "overlong three bytes");
      Check ([16#EF#, 16#BB#, 16#BF#, 16#ED#, 16#A0#, 16#80#], [1 => R], TS.UTF_8, False, "encoded surrogate");
      Check ([16#EF#, 16#BB#, 16#BF#, 16#F4#, 16#90#, 16#80#, 16#80#], [1 => R], TS.UTF_8, False, "beyond U+10FFFF");
      Check ([16#EF#, 16#BB#, 16#BF#, 16#E2#, 16#82#], [1 => R], TS.UTF_8, False, "truncated sequence");
      Check ([16#EF#, 16#BB#, 16#BF#, 16#E2#, 16#41#], R & "A", TS.UTF_8, False, "bad continuation byte");
      Check ([16#EF#, 16#BB#, 16#BF#, 16#F8#], [1 => R], TS.UTF_8, False, "five-byte lead");
      --  PDFDocEncoding.
      Check ([16#41#, 16#80#, 16#A0#], "A" & W (16#2022#) & W (16#20AC#), TS.PDF_Doc, True, "PDFDoc");
      Check ([16#41#, 16#7F#], "A" & R, TS.PDF_Doc, False, "undefined PDFDoc code");
      Check ([16#FE#], [1 => W (16#FE#)], TS.PDF_Doc, True, "a lone FE is PDFDoc");
   end Test_Text_Strings;

   ---------------------------------------------------------------------------
   --  Functions (through an axial shading)

   function Build_Status (Item : S.Model; Profile : Limits.Limit_Profile := Limits.Default_Profile;
                          Expect : Diag.Code := Diag.No_Code; Label : String := "") return Status
   is
      Data     : constant Byte_Array := Harness.To_Bytes (S.Emit (Item));
      Doc      : Documents.Document;
      Result   : Status;
      Messages : Diag.Diagnostic_List;
      List     : Display_Lists.Display_List;
      use type Diag.Code;
   begin
      Documents.Open_Memory (Doc, Data, Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
      Display_Lists.Build (List, Doc, 1, Messages, Result, Display_Lists.Strict);
      Assert (Expect = Diag.No_Code or else Messages.Contains (Expect),
              Label & ": reports " & Diag.Identifier (Expect) & ", got "
              & (if Messages.Length > 0 then Diag.Identifier (Messages.Primary_Failure.Id) else "nothing")
              & " " & Result'Image);
      Assert (Harness.Exercise (Data, Profile).Passed, "robustness invariants");
      return Result;
   end Build_Status;

   function Shading (Function_Text : String) return S.Model is
     (S.Page ("/Shading << /Sh << /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 100 0] /Function "
              & Function_Text & " >> >>", "/Sh sh"));

   function Sampled (Dict : String; Data : String) return S.Model is
      Item : S.Model := Shading ("5 0 R");
   begin
      S.Add_Stream (Item, 5, Dict, Data, Binary => True);
      return Item;
   end Sampled;

   F2 : constant String := "<< /FunctionType 2 /Domain [0 1] /C0 [0 0 0] /C1 [1 1 1] /N 1 >>";

   procedure Test_Functions (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure Invalid (Function_Text : String; Label : String) is
      begin
         Assert (Build_Status (Shading (Function_Text), Expect => Diag.Function_Invalid, Label => Label)
                 = Invalid_Document, Label);
      end Invalid;

      Samples : constant String := [1 .. 6 => Character'Val (128)];
   begin
      Assert (Build_Status (Shading (F2)) = Success, "a valid exponential function");
      Invalid ("<< /FunctionType 5 /Domain [0 1] >>", "unknown type");
      Invalid ("<< /FunctionType (2) /Domain [0 1] >>", "non-integer type");
      Invalid ("<< /FunctionType 3 /Domain [0 1] /Functions [(x)] /Bounds [] /Encode [0 1] >>",
               "a subfunction that is neither dictionary nor stream");
      Invalid ("<< /FunctionType 0 /Domain [0 1] /Range [0 1 0 1 0 1] /Size [2] /BitsPerSample 8 >>",
               "type 0 must be a stream");
      Invalid ("<< /FunctionType 2 /Domain [1 0] /C0 [0 0 0] /C1 [1 1 1] /N 1 >>", "reversed Domain");
      Invalid ("<< /FunctionType 2 /Domain [0 1 0 1] /C0 [0 0 0] /C1 [1 1 1] /N 1 >>", "two inputs");
      Invalid ("<< /FunctionType 2 /Domain [0 1] /Range [0 1 0] /N 1 >>", "odd Range");
      Invalid ("<< /FunctionType 2 /Domain [0 1] /Range [1 0 0 1 0 1] /N 1 >>", "reversed Range");
      Invalid ("<< /FunctionType 2 /Domain [0 1] /C0 (x) /N 1 >>", "C0 not an array");
      Invalid ("<< /FunctionType 2 /Domain [0 1] /C0 [0 0 0] /C1 [1 1 1] /N 5000 >>", "exponent out of range");
      Invalid ("<< /FunctionType 2 /Domain [0 1] /C0 [0 0 0] /C1 [1 1 1] /N (1) >>", "exponent not a number");
      Invalid ("<< /FunctionType 2 /Domain [-1 1] /C0 [0 0 0] /C1 [1 1 1] /N 0.5 >>",
               "fractional exponent of a negative input");
      Invalid ("<< /FunctionType 2 /Domain [0 1] /C0 [0 0 0] /C1 [1 1 1] /N -1 >>", "negative exponent at 0");
      Invalid ("<< /FunctionType 3 /Domain [0 1] /Functions [] /Bounds [] /Encode [] >>", "no subfunctions");
      Invalid ("<< /FunctionType 3 /Domain [0 1] /Functions [" & F2 & " " & F2 & "] /Bounds [] /Encode [0 1 0 1] >>",
               "Bounds length");
      Invalid ("<< /FunctionType 3 /Domain [0 1] /Functions [" & F2 & " " & F2 & "] /Bounds [(a)] /Encode [0 1 0 1]"
               & " >>", "Bounds not numbers");
      Invalid ("<< /FunctionType 3 /Domain [0 1] /Functions [" & F2 & " " & F2 & " " & F2 & "] /Bounds [0.7 0.3]"
               & " /Encode [0 1 0 1 0 1] >>", "decreasing Bounds");
      Assert (Build_Status (Shading ("<< /FunctionType 4 /Domain [0 1] /Range [0 1 0 1 0 1] >>"),
                            Expect => Diag.Function_Invalid) = Unsupported_Feature,
              "PostScript calculator functions are never run");
      --  Nesting beyond Function_Depth is a limit.
      Assert (Build_Status (Shading ("<< /FunctionType 3 /Domain [0 1] /Functions [<< /FunctionType 3 /Domain [0 1]"
                                     & " /Functions [" & F2 & "] /Bounds [] /Encode [0 1] >>] /Bounds [] /Encode [0 1]"
                                     & " >>"),
                            (Limits.Default_Profile with delta Function_Depth => 1), Diag.Limit_Exceeded)
              = Resource_Limit_Exceeded, "function depth limit");
      --  Sampled functions.
      Assert (Build_Status (Sampled ("/FunctionType 0 /Domain [0 1] /Range [0 1 0 1 0 1] /Size [2]"
                                     & " /BitsPerSample 8", Samples)) = Success, "a valid sampled function");
      Assert (Build_Status (Sampled ("/FunctionType 0 /Domain [0 1] /Size [2] /BitsPerSample 8", Samples),
                            Expect => Diag.Function_Invalid) = Invalid_Document, "sampled without Range");
      Assert (Build_Status (Sampled ("/FunctionType 0 /Domain [0 1] /Range [0 1 0 1 0 1] /Size [2]"
                                     & " /BitsPerSample 3", Samples), Expect => Diag.Function_Invalid)
              = Invalid_Document, "BitsPerSample 3");
      Assert (Build_Status (Sampled ("/FunctionType 0 /Domain [0 1] /Range [0 1 0 1 0 1] /Size [0]"
                                     & " /BitsPerSample 8", Samples), Expect => Diag.Function_Invalid)
              = Invalid_Document, "Size 0");
      Assert (Build_Status (Sampled ("/FunctionType 0 /Domain [0 1] /Range [0 1 0 1 0 1] /Size [2]"
                                     & " /BitsPerSample 8", Samples (1 .. 3)), Expect => Diag.Function_Invalid)
              = Invalid_Document, "too few samples");
      Assert (Build_Status (Sampled ("/FunctionType 0 /Domain [0 1] /Range [0 1 0 1 0 1] /Size [100000]"
                                     & " /BitsPerSample 8", Samples),
                            (Limits.Default_Profile with delta Function_Samples => 1_000), Diag.Limit_Exceeded)
              = Resource_Limit_Exceeded, "sample count limit");
   end Test_Functions;

   --  Object 9 of Item is malformed, so every reference to it fails to resolve.
   function With_Broken (Item : S.Model) return S.Model is
      Result : S.Model := Item;
   begin
      S.Add (Result, 9, "<< /A");
      return Result;
   end With_Broken;

   --  Status of a shading page whose function is Function_Text, with object 9 broken.
   function Broken_Status (Function_Text : String) return Status is
     (Build_Status (With_Broken (Shading (Function_Text))));

   ---------------------------------------------------------------------------
   --  Colour spaces and shadings: rendered values

   --  Renders page 1 (200 x 200 points) at 72 DPI and returns the pixel at
   --  page point (X, Y).
   function Pixel_At (Item : S.Model; X, Y : Natural; Label : String := "") return Rendering.Pixel_Value is
      Data     : constant Byte_Array := Harness.To_Bytes (S.Emit (Item));
      Doc      : Documents.Document;
      Result   : Status;
      Messages : Diag.Diagnostic_List;
      List     : Display_Lists.Display_List;
      Surface  : Rendering.Surface;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
      Display_Lists.Build (List, Doc, 1, Messages, Result, Display_Lists.Strict);
      Assert (Result = Success, Label & " build: " & Result'Image & " "
              & (if Messages.Has_Error then Diag.Identifier (Messages.Primary_Failure.Id) else ""));
      Rendering.Render (List, 72.0, Surface, Messages, Result);
      Assert (Result = Success, "render: " & Result'Image);
      return Surface.Pixel (X, 199 - Y);
   end Pixel_At;

   function Near (P : Rendering.Pixel_Value; R, G, B : Natural; Tolerance : Natural := 3) return Boolean is
     (abs (Integer (P.R) - R) <= Tolerance and then abs (Integer (P.G) - G) <= Tolerance
      and then abs (Integer (P.B) - B) <= Tolerance);

   function Image (P : Rendering.Pixel_Value) return String is (P.R'Image & P.G'Image & P.B'Image);

   procedure Test_Colour (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Lab : constant String := "/ColorSpace << /L [/Lab << /WhitePoint [0.9505 1 1.089] /Range [-100 100 -100 100] >>]"
        & " >>";
      P   : Rendering.Pixel_Value;
   begin
      --  CIE L* 50 (a* = b* = 0) is sRGB 119 grey; L* 100 white, L* 0 black.
      P := Pixel_At (S.Page (Lab, "/L cs 50 0 0 sc 0 0 200 200 re f"), 100, 100, "Lab");
      Assert (Near (P, 119, 119, 119), "Lab L*50:" & Image (P));
      P := Pixel_At (S.Page (Lab, "/L cs 100 0 0 sc 0 0 200 200 re f"), 100, 100);
      Assert (Near (P, 255, 255, 255), "Lab L*100:" & Image (P));
      P := Pixel_At (S.Page (Lab, "/L cs 0 0 0 sc 0 0 200 200 re f"), 100, 100);
      Assert (Near (P, 0, 0, 0), "Lab L*0:" & Image (P));
      --  Indexed with its lookup table in a stream.
      declare
         Item : S.Model := S.Page ("/ColorSpace << /I [/Indexed /DeviceRGB 1 5 0 R] >>", "/I cs 1 sc 0 0 200 200 re f");
      begin
         S.Add_Stream (Item, 5, "", Character'Val (255) & Character'Val (0) & Character'Val (0)
                       & Character'Val (0) & Character'Val (255) & Character'Val (0), Binary => True);
         P := Pixel_At (Item, 10, 10, "Indexed stream");
         Assert (Near (P, 0, 255, 0, 0), "Indexed lookup stream:" & Image (P));
      end;
      declare
         Item : S.Model := S.Page ("/ColorSpace << /I [/Indexed /DeviceRGB 1 5 0 R] >>", "/I cs 1 sc 0 0 200 200 re f");
      begin
         S.Add_Stream (Item, 5, "", "ab", Binary => True);
         Assert (Build_Status (Item, Expect => Diag.Resource_Invalid) = Invalid_Document, "short lookup stream");
      end;
      --  Default colour spaces replace a device space.
      --  (linear CalGray 0.9 is sRGB 243; DeviceGray 0.9 would be 230).
      P := Pixel_At (S.Page ("/ColorSpace << /DefaultGray [/CalGray << /WhitePoint [0.9505 1 1.089] /Gamma 1 >>] >>",
                             "0.9 g 0 0 200 200 re f"), 10, 10, "DefaultGray");
      Assert (Near (P, 243, 243, 243), "DefaultGray applied:" & Image (P));
      Assert (Build_Status (S.Page ("/ColorSpace << /DefaultGray [/Indexed /DeviceRGB 1 <0000FF FF0000>] >>",
                                    "0.9 g 0 0 1 1 re f"), Expect => Diag.Resource_Invalid) = Invalid_Document,
              "a Default space must be CIE-based or ICCBased (ISO 32000-1 8.6.5.6)");
      --  Malformed and unsupported spaces.
      Assert (Build_Status (S.Page ("/ColorSpace << /X [/CalRGB] >>", "/X cs 0 0 0 sc 0 0 1 1 re f"),
                            Expect => Diag.Resource_Invalid) = Invalid_Document, "CalRGB without parameters");
      Assert (Build_Status (S.Page ("/ColorSpace << /X [/Indexed /DeviceRGB 300 <00>] >>", "/X cs 0 sc 0 0 1 1 re f"),
                            Expect => Diag.Resource_Invalid) = Invalid_Document, "Indexed hival 300");
      Assert (Build_Status (S.Page ("/ColorSpace << /X [/Indexed [/Indexed /DeviceRGB 0 <000000>] 0 <00>] >>",
                                    "/X cs 0 sc 0 0 1 1 re f"), Expect => Diag.Resource_Invalid) = Invalid_Document,
              "nested Indexed");
      Assert (Build_Status (S.Page ("/ColorSpace << /X [/Unknown] >>", "/X cs 0 sc 0 0 1 1 re f"),
                            Expect => Diag.Resource_Invalid) = Invalid_Document, "unknown family");
      Assert (Build_Status (S.Page ("", "/X cs 0 sc 0 0 1 1 re f"), Expect => Diag.Resource_Missing)
              = Invalid_Document, "named space without resources");
      Assert (Build_Status (S.Page ("/ColorSpace << /X [/DeviceN [/A] /DeviceGray 5 0 R] >>",
                                    "/X cs 0 sc 0 0 1 1 re f"), Expect => Diag.Function_Invalid)
              = Invalid_Document, "DeviceN whose tint transform is missing");
   end Test_Colour;

   procedure Test_Function_Paths (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Samples : constant String := [1 .. 6 => Character'Val (128)];
      P       : Rendering.Pixel_Value;

      procedure Invalid (Item : S.Model; Label : String) is
      begin
         Assert (Build_Status (Item, Expect => Diag.Function_Invalid, Label => Label) = Invalid_Document, Label);
      end Invalid;

      function Sampled_Page (Dict : String; Data : String := Samples) return S.Model is
        (Sampled ("/FunctionType 0 /Domain [0 1] /Range [0 1 0 1 0 1] " & Dict, Data));

      function Ramp (Extra : String; Function_Text : String) return S.Model is
        (S.Page ("/Shading << /Sh << /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 200 0] " & Extra
                 & " /Function " & Function_Text & " >> >>", "/Sh sh"));
   begin
      --  A reference that does not resolve fails the function wherever it stands.
      Assert (Broken_Status ("<< /FunctionType 9 0 R /Domain [0 1] /C0 [0 0 0] /C1 [1 1 1] /N 1 >>")
              = Invalid_Document, "broken FunctionType");
      Assert (Broken_Status ("<< /FunctionType 2 /Domain 9 0 R /C0 [0 0 0] /C1 [1 1 1] /N 1 >>") = Invalid_Document,
              "broken Domain");
      Assert (Broken_Status ("<< /FunctionType 2 /Domain [0 1] /Range 9 0 R /N 1 >>") = Invalid_Document,
              "broken Range");
      Assert (Broken_Status ("<< /FunctionType 2 /Domain [0 1] /C0 9 0 R /N 1 >>") = Invalid_Document, "broken C0");
      Assert (Broken_Status ("<< /FunctionType 2 /Domain [0 1] /C0 [0 0 0] /C1 [1 1 1] /N 9 0 R >>")
              = Invalid_Document, "broken N");
      Assert (Broken_Status ("<< /FunctionType 3 /Domain [0 1] /Functions 9 0 R /Bounds [] /Encode [0 1] >>")
              = Invalid_Document, "broken Functions");
      Assert (Broken_Status ("<< /FunctionType 3 /Domain [0 1] /Functions [" & F2 & "] /Bounds 9 0 R /Encode [0 1] >>")
              = Invalid_Document, "broken Bounds");
      Assert (Broken_Status ("<< /FunctionType 3 /Domain [0 1] /Functions [" & F2 & "] /Bounds [] /Encode 9 0 R >>")
              = Invalid_Document, "broken Encode");
      Assert (Build_Status (With_Broken (Sampled_Page ("/Size [2] /BitsPerSample 9 0 R"))) = Invalid_Document,
              "broken BitsPerSample");
      Assert (Build_Status (With_Broken (Sampled_Page ("/Size [2] /BitsPerSample 8 /Order 9 0 R")))
              = Invalid_Document, "broken Order");
      Assert (Build_Status (Sampled_Page ("/Size [2] /BitsPerSample 8 /Filter /Frobnicate"),
                            Expect => Diag.Filter_Unknown) = Unsupported_Feature, "undecodable samples");
      --  Malformed entries.
      Invalid (Shading ("<< /FunctionType 2 /Domain [0 1] /Range [0 (x) 0 1 0 1] /N 1 >>"), "Range not numbers");
      Invalid (Shading ("<< /FunctionType 3 /Domain [0 1] /Functions [" & F2 & "] /Bounds [] /Encode [0 (x)] >>"),
               "Encode not numbers");
      Invalid (Sampled_Page ("/Size [(x)] /BitsPerSample 8"), "Size not numbers");
      Invalid (Sampled_Page ("/Size [2] /BitsPerSample 8 /Order 2"), "Order 2");
      Invalid (Sampled_Page ("/Size [2] /BitsPerSample 8 /Encode [0 (x)]"), "sampled Encode not numbers");
      Invalid (Sampled_Page ("/Size [2] /BitsPerSample 8 /Decode [0 1 0 1 0 (x)]"), "Decode not numbers");
      --  A function-based shading has two inputs, which only a sampled function takes.
      Invalid (S.Page ("/Shading << /Sh << /ShadingType 1 /ColorSpace /DeviceRGB /Function << /FunctionType 2"
                       & " /Domain [0 1 0 1] /C0 [0 0 0] /C1 [1 1 1] /N 1 >> >> >>", "/Sh sh"),
               "exponential function of two inputs");
      --  Each Size is within Function_Samples, but Size times the outputs is not.
      Assert (Build_Status (Sampled_Page ("/Size [400] /BitsPerSample 8", [1 .. 1_200 => 'a']),
                            (Limits.Default_Profile with delta Function_Samples => 1_000), Diag.Limit_Exceeded)
              = Resource_Limit_Exceeded, "samples times outputs over the limit");
      --  A single sample: the function is constant.
      P := Pixel_At (Sampled_Page ("/Size [1] /BitsPerSample 8",
                                   Character'Val (255) & Character'Val (0) & Character'Val (0)), 50, 100,
                     "one sample");
      Assert (Near (P, 255, 0, 0), "Size [1] is constant:" & Image (P));
      --  Integer exponents of negative inputs: N 2 is even, N 3 odd (and clipped to 0).
      P := Pixel_At (Ramp ("/Domain [-1 1]", "<< /FunctionType 2 /Domain [-1 1] /C0 [0 0 0] /C1 [1 1 1] /N 2 >>"),
                     10, 100, "even exponent");
      Assert (Natural (P.R) > 150, "(-0.9) ** 2 is positive:" & Image (P));
      P := Pixel_At (Ramp ("/Domain [-1 1]", "<< /FunctionType 2 /Domain [-1 1] /C0 [0 0 0] /C1 [1 1 1] /N 3 >>"),
                     10, 100, "odd exponent");
      Assert (Natural (P.R) < 10, "(-0.9) ** 3 is negative:" & Image (P));
      --  Stitching whose first bound equals Domain (0): the first function owns that point.
      P := Pixel_At (Ramp ("/Domain [-1 1]", "<< /FunctionType 3 /Domain [0 1] /Functions [<< /FunctionType 2"
                           & " /Domain [0 1] /C0 [1 0 0] /C1 [1 0 0] /N 1 >> << /FunctionType 2 /Domain [0 1]"
                           & " /C0 [0 0 1] /C1 [0 0 1] /N 1 >>] /Bounds [0] /Encode [0 1 0 1] >>"), 10, 100,
                     "degenerate first interval");
      Assert (Near (P, 255, 0, 0), "Domain (0) belongs to the first function:" & Image (P));
      P := Pixel_At (Ramp ("/Domain [-1 1]", "<< /FunctionType 3 /Domain [0 1] /Functions [<< /FunctionType 2"
                           & " /Domain [0 1] /C0 [1 0 0] /C1 [1 0 0] /N 1 >> << /FunctionType 2 /Domain [0 1]"
                           & " /C0 [0 0 1] /C1 [0 0 1] /N 1 >>] /Bounds [0] /Encode [0 1 0 1] >>"), 190, 100,
                     "after the degenerate interval");
      Assert (Near (P, 0, 0, 255), "inside the domain the second function:" & Image (P));
   end Test_Function_Paths;

   procedure Test_Colour_Paths (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Gray_Tint : constant String := "<< /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 1 >>";
      P         : Rendering.Pixel_Value;

      --  A page filling with colour space /X defined as Space_Text, object 9 broken.
      function Filled (Space_Text : String; Values : String := "0") return S.Model is
        (With_Broken (S.Page ("/ColorSpace << /X " & Space_Text & " >>", "/X cs " & Values & " sc 0 0 1 1 re f")));

      function Fails (Space_Text : String; Values : String := "0") return Boolean is
        (Build_Status (Filled (Space_Text, Values)) = Invalid_Document);

      --  A page drawing a 1 x 1 image XObject in colour space Space_Text.
      function Image_In (Space_Text : String) return S.Model is
         Item : S.Model := S.Page ("/XObject << /Im 5 0 R >>", "q 1 0 0 1 0 0 cm /Im Do Q");
      begin
         S.Add_Stream (Item, 5, "/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace "
                       & Space_Text, "x", Binary => True);
         return Item;
      end Image_In;

      Bare : S.Model := S.Page ("", "BI /W 1 /H 1 /CS /X /BPC 8 ID x EI");
   begin
      --  Calibrated spaces.
      Assert (Fails ("[/CalGray 9 0 R]"), "broken CalGray dictionary");
      Assert (Fails ("[/CalGray 5]"), "CalGray parameters not a dictionary");
      Assert (Fails ("[/CalGray << >>]"), "CalGray without WhitePoint");
      Assert (Fails ("[/CalGray << /WhitePoint 9 0 R >>]"), "broken WhitePoint");
      Assert (Fails ("[/CalGray << /WhitePoint [(a) 1 1] >>]"), "WhitePoint not numbers");
      Assert (Fails ("[/CalGray << /WhitePoint [0.9505 1 1.089] /BlackPoint [(a) 0 0] >>]"),
              "BlackPoint not numbers");
      Assert (Fails ("[/CalGray << /WhitePoint [0.9505 1 1.089] /BlackPoint [-1 0 0] >>]"), "negative BlackPoint");
      Assert (Fails ("[/CalRGB << /WhitePoint [0.9505 1 1.089] /Gamma [(a) 1 1] >>]", "0 0 0"),
              "CalRGB Gamma not numbers");
      Assert (Fails ("[/CalRGB << /WhitePoint [0.9505 1 1.089] /Gamma [0 1 1] >>]", "0 0 0"), "CalRGB Gamma 0");
      --  Array forms.
      Assert (Fails ("9 0 R"), "broken space");
      Assert (Fails ("[9 0 R]"), "broken family");
      Assert (Fails ("[(DeviceRGB) 1]"), "family not a name");
      P := Pixel_At (S.Page ("/ColorSpace << /X [/DeviceRGB] >>", "/X cs 0 0 1 sc 0 0 200 200 re f"), 10, 10,
                     "[/DeviceRGB]");
      Assert (Near (P, 0, 0, 255), "a device family in a one-element array:" & Image (P));
      P := Pixel_At (S.Page ("/ColorSpace << /X [/Indexed [/DeviceRGB] 0 <00FF00>] >>",
                             "/X cs 0 sc 0 0 200 200 re f"), 10, 10, "Indexed over [/DeviceRGB]");
      Assert (Near (P, 0, 255, 0), "an array base of Indexed:" & Image (P));
      Assert (Build_Status (S.Page ("/ColorSpace << /X [/Pattern] >> /Pattern << /P << /PatternType 2 /Shading"
                                    & " << /ShadingType 2 /ColorSpace /DeviceGray /Coords [0 0 1 0] /Function "
                                    & Gray_Tint & " >> >> >>", "/X cs /P scn 0 0 1 1 re f")) = Success,
              "[/Pattern] is the Pattern space");
      Assert (Fails ("[/Pattern 9 0 R]"), "broken underlying space");
      Assert (Fails ("[/Pattern [/Indexed /DeviceRGB 0 <000000>]]"), "Indexed under a pattern");
      --  Images take no pattern space.
      Assert (Build_Status (Image_In ("/Pattern")) = Invalid_Document, "an image in /Pattern");
      Assert (Build_Status (Image_In ("[/Pattern /DeviceRGB]")) = Invalid_Document, "an image in [/Pattern base]");
      --  Inline images: /I alone is no space, and a resource name needs resources.
      Assert (Build_Status (S.Page ("", "BI /W 1 /H 1 /CS /I /BPC 8 ID x EI")) = Invalid_Document, "inline /I");
      Bare.Objects (3).Dict := To_Unbounded_String ("<< /Type /Page /Parent 2 0 R /Contents 4 0 R >>");
      Assert (Build_Status (Bare) /= Success, "a named inline space on a page without resources");
      --  Resources whose /ColorSpace does not resolve.
      Assert (Build_Status (With_Broken (S.Page ("/ColorSpace 9 0 R", "0.5 g 0 0 1 1 re f"))) = Invalid_Document,
              "broken ColorSpace resources: device colour");
      Assert (Build_Status (With_Broken (S.Page ("/ColorSpace 9 0 R", "/X cs 0 sc 0 0 1 1 re f")))
              = Invalid_Document, "broken ColorSpace resources: named space");
      --  ICCBased.
      declare
         Item : S.Model := Filled ("[/ICCBased 5 0 R]");
      begin
         S.Add_Stream (Item, 5, "/N 9 0 R", "x", Binary => True);
         Assert (Build_Status (Item) = Invalid_Document, "broken /N");
      end;
      declare
         Item : S.Model := Filled ("[/ICCBased 5 0 R]");
      begin
         S.Add_Stream (Item, 5, "/N 1 /Filter /Frobnicate", "x", Binary => True);
         Assert (Build_Status (Item, Expect => Diag.Filter_Unknown) /= Success, "undecodable profile");
      end;
      --  Indexed.
      Assert (Fails ("[/Indexed /DeviceRGB 9 0 R <000000>]"), "broken hival");
      Assert (Fails ("[/Indexed /DeviceRGB 0 9 0 R]"), "broken lookup");
      Assert (Fails ("[/Indexed /DeviceRGB 0 5]"), "lookup neither string nor stream");
      declare
         Item : S.Model := Filled ("[/Indexed /DeviceRGB 0 5 0 R]");
      begin
         S.Add_Stream (Item, 5, "/Filter /Frobnicate", "abc", Binary => True);
         Assert (Build_Status (Item, Expect => Diag.Filter_Unknown) /= Success, "undecodable lookup stream");
      end;
      --  DeviceN.
      Assert (Fails ("[/DeviceN 9 0 R /DeviceGray " & Gray_Tint & "]"), "broken colorant names");
      Assert (Fails ("[/DeviceN [9 0 R] /DeviceGray " & Gray_Tint & "]"), "broken colorant name");
      Assert (Fails ("[/DeviceN [(A)] /DeviceGray " & Gray_Tint & "]"), "colorant not a name");
      Assert (Fails ("[/DeviceN [/A] /DeviceGray " & Gray_Tint & " 9 0 R]"), "broken attributes");
      --  Clamping a component to its decode range.
      declare
         Gray : constant Internal.Colour_Spaces.Space := (others => <>);
      begin
         Assert (Internal.Colour_Spaces.Clamp_Component (Gray, 1, 2.0) = 1.0
                 and then Internal.Colour_Spaces.Clamp_Component (Gray, 1, -1.0) = 0.0
                 and then Internal.Colour_Spaces.Clamp_Component (Gray, 1, 0.25) = 0.25, "Clamp_Component");
      end;
   end Test_Colour_Paths;

   procedure Test_Shading (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Red_Ramp : constant String := "[<< /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 1 >>"
        & " << /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [0] /N 1 >> << /FunctionType 2 /Domain [0 1] /C0 [0]"
        & " /C1 [0] /N 1 >>]";
      P, Q : Rendering.Pixel_Value;

      function Axial (Extra : String) return S.Model is
        (S.Page ("/Shading << /Sh << /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 200 0] " & Extra
                 & " >> >>", "/Sh sh"));

      procedure Invalid (Shading_Text : String; Label : String) is
      begin
         Assert (Build_Status (S.Page ("/Shading << /Sh " & Shading_Text & " >>", "/Sh sh"),
                               Expect => Diag.Pattern_Invalid, Label => Label) = Invalid_Document, Label);
      end Invalid;
   begin
      --  One function per colour component.
      P := Pixel_At (Axial ("/Function " & Red_Ramp), 5, 100);
      Q := Pixel_At (Axial ("/Function " & Red_Ramp), 195, 100);
      Assert (Natural (P.R) < 15 and then Natural (Q.R) > 240 and then Natural (Q.G) < 3 and then Natural (Q.B) < 3,
              "an array of functions:" & Image (P) & " /" & Image (Q));
      --  Domain maps t: [0.5 1] starts the ramp half way.
      P := Pixel_At (Axial ("/Domain [0.5 1] /Function << /FunctionType 2 /Domain [0 1] /C0 [0 0 0] /C1 [1 1 1]"
                            & " /N 1 >>"), 5, 100);
      Assert (Near (P, 128, 128, 128, 8), "Domain [0.5 1]:" & Image (P));
      --  A radial shading between circles of different radii.
      P := Pixel_At (S.Page ("/Shading << /Sh << /ShadingType 3 /ColorSpace /DeviceGray /Coords [100 100 10 100 100 90]"
                             & " /Function << /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 1 >> >> >>", "/Sh sh"),
                     150, 100);
      Assert (Near (P, 128, 128, 128, 10), "radial half way:" & Image (P));
      Invalid ("<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 1] /Function " & F2 & " >>", "short Coords");
      Invalid ("<< /ShadingType 2 /Coords [0 0 1 0] /Function " & F2 & " >>", "no ColorSpace");
      Invalid ("<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 1 0] >>", "no Function");
      Invalid ("<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 1 0] /Function " & F2
               & " /Extend [1 0] >>", "Extend not booleans");
      Invalid ("<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 1 0] /Function [" & F2 & "] >>",
               "function array of the wrong length");
      Invalid ("<< /ShadingType 2 /ColorSpace [/Indexed /DeviceRGB 0 <000000>] /Coords [0 0 1 0] /Function " & F2
               & " >>", "Indexed space with a shading function");
      Invalid ("<< /ShadingType 2 /ColorSpace /DeviceRGB /Coords [0 0 1 0] /Domain [1] /Function " & F2 & " >>",
               "short Domain");
      Invalid ("<< /ShadingType 9 /ColorSpace /DeviceRGB >>", "unknown shading type");
      Invalid ("(x)", "not a dictionary");
   end Test_Shading;

   ---------------------------------------------------------------------------
   --  Optional content configuration (ISO 32000-1 8.11.4.3, 8.11.2.2)

   --  Groups 10 (/Intent /Design), 11 (/Intent [/View /Design]) and 12 (no
   --  /Intent, so /View) are all listed and all OFF. Each square is red when
   --  its content is shown.
   OC_Tags : constant array (1 .. 6) of String (1 .. 2) := ["De", "VD", "No", "M1", "M3", "M4"];

   function Squares_Content (From : Positive) return String is
     (if From > OC_Tags'Last then ""
      else "/OC /" & OC_Tags (From) & " BDC 1 0 0 rg" & Natural'Image (20 * From) & " 10 10 10 re f EMC "
           & Squares_Content (From => From + 1));

   function OC_Model (Default : String; Content : String := "") return S.Model is
   begin
      return Item : S.Model := S.Page
        ("/Properties << /De 10 0 R /VD 11 0 R /No 12 0 R /M1 14 0 R /M3 15 0 R /M4 16 0 R /Bad 17 0 R"
         & " /Str 18 0 R /Typ 19 0 R >>",
         (if Content /= "" then Content else Squares_Content (OC_Tags'First)),
         Catalog_Extra => " /OCProperties << /OCGs [10 0 R 11 0 R 12 0 R] /D << /OFF [10 0 R 11 0 R 12 0 R] "
                          & Default & " >> >>")
      do
         S.Add (Item, 10, "<< /Type /OCG /Name (design) /Intent /Design >>");
         S.Add (Item, 11, "<< /Type /OCG /Name (both) /Intent [/View /Design] >>");
         S.Add (Item, 12, "<< /Type /OCG /Name (view) >>");
         S.Add (Item, 13, "[12 0 R]");
         S.Add (Item, 14, "<< /Type /OCMD /OCGs 12 0 R >>");          --  a single group by reference
         S.Add (Item, 15, "<< /Type /OCMD /OCGs 13 0 R >>");          --  an array by reference
         S.Add (Item, 16, "<< /Type /OCMD /OCGs [null] >>");          --  no groups: no effect
         S.Add (Item, 17, "<< /Type /OCMD /OCGs [12 0 R] /P /Some >>");
         S.Add (Item, 18, "(not a dictionary)");
         S.Add (Item, 19, "<< /Type /Other >>");
      end return;
   end OC_Model;

   procedure Test_Optional_Content (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      type Shown_Array is array (OC_Tags'Range) of Boolean;

      procedure Expect (Default : String; Shown : Shown_Array; Label : String) is
         Data     : constant Byte_Array := Harness.To_Bytes (S.Emit (OC_Model (Default)));
         Doc      : Documents.Document;
         Result   : Status;
         Messages : Diag.Diagnostic_List;
         List     : Display_Lists.Display_List;
         Surface  : Rendering.Surface;
      begin
         Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
         Display_Lists.Build (List, Doc, 1, Messages, Result, Display_Lists.Strict);
         Assert (Result = Success, Label & ": build " & Result'Image);
         Rendering.Render (List, 72.0, Surface, Messages, Result);
         for K in OC_Tags'Range loop
            declare
               P : constant Rendering.Pixel_Value := Surface.Pixel (20 * K + 5, 199 - 15);
            begin
               Assert (Near (P, 255, 0, 0) = Shown (K), Label & ": /" & OC_Tags (K) & Image (P));
            end;
         end loop;
      end Expect;

      procedure Invalid (Default : String; Content : String; Label : String) is
      begin
         Assert (Build_Status (OC_Model (Default, Content), Expect => Diag.Optional_Content_Unsupported,
                               Label => Label) = Invalid_Document, Label);
      end Invalid;
   begin
      --  Default /Intent /View: the design-only group is ignored (shown).
      Expect ("", [True, False, False, False, False, True], "default intent View");
      Expect ("/Intent /View", [True, False, False, False, False, True], "explicit View");
      Expect ("/Intent /Design", [False, False, True, True, True, True], "Design: view-only groups ignored");
      Expect ("/Intent [/Design]", [False, False, True, True, True, True], "Design as an array");
      Expect ("/Intent /All", [False, False, False, False, False, True], "All: every group applies");
      Expect ("/Intent [/View /Design]", [False, False, False, False, False, True], "View and Design");
      Expect ("/Intent /Unknown", [True, True, True, True, True, True], "an unknown intent: every group ignored");
      --  Malformed configurations and memberships.
      Invalid ("/Intent 5", "", "a non-name intent");
      Invalid ("/BaseState /Maybe", "", "BaseState");
      Invalid ("/ON (x)", "", "ON not an array");
      Invalid ("/ON [1]", "", "ON with a non-reference");
      Invalid ("/AS (x)", "", "AS not an array");
      Invalid ("/AS [1]", "", "AS with a non-dictionary");
      Invalid ("/AS [<< /Event /View /OCGs [12 0 R] >>]", "", "AS without Category");
      Invalid ("", "/OC /Bad BDC EMC", "unknown OCMD policy");
      Invalid ("", "/OC /Str BDC EMC", "membership not a dictionary");
      Invalid ("", "/OC /Typ BDC EMC", "membership of an unknown type");
      declare
         Item : S.Model := S.Page ("/Properties << /G 10 0 R >>", "/OC /G BDC EMC",
                                   Catalog_Extra => " /OCProperties (x)");
      begin
         S.Add (Item, 10, "<< /Type /OCG /Name (g) >>");
         Assert (Build_Status (Item, Expect => Diag.Optional_Content_Unsupported) = Invalid_Document,
                 "OCProperties not a dictionary");
      end;
      declare
         Item : S.Model := S.Page ("/Properties << /G 10 0 R >>", "/OC /G BDC EMC",
                                   Catalog_Extra => " /OCProperties << /OCGs [10 0 R] >>");
      begin
         S.Add (Item, 10, "<< /Type /OCG /Name (g) >>");
         Assert (Build_Status (Item, Expect => Diag.Optional_Content_Unsupported) = Invalid_Document,
                 "OCProperties without D");
      end;
      --  Without /OCProperties there is no configuration: shown, with a note.
      declare
         Item : S.Model := S.Page ("/Properties << /G 10 0 R >>", "/OC /G BDC 1 0 0 rg 0 0 200 200 re f EMC");
      begin
         S.Add (Item, 10, "<< /Type /OCG /Name (g) >>");
         Assert (Build_Status (Item, Expect => Diag.Optional_Content_Unsupported) = Success,
                 "no configuration: an information note, not a failure");
         Assert (Near (Pixel_At (Item, 100, 100), 255, 0, 0), "no configuration: content shown");
      end;
   end Test_Optional_Content;

   ---------------------------------------------------------------------------
   --  Name and number trees (ISO 32000-1 7.9.6, 7.9.7)

   --  Four pages (objects 3 .. 6); Trees holds objects numbered 20 and up.
   function Four_Pages (Catalog_Extra : String; Trees : String) return S.Model is
      Item : S.Model;
      Next : Positive := 20;
      From : Positive := Trees'First;
   begin
      S.Add (Item, 1, "<< /Type /Catalog /Pages 2 0 R " & Catalog_Extra & " >>");
      S.Add (Item, 2, "<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R 6 0 R] /Count 4 /MediaBox [0 0 100 100] >>");
      for P in 3 .. 6 loop
         S.Add (Item, P, "<< /Type /Page /Parent 2 0 R >>");
      end loop;
      --  Trees: objects separated by '|'.
      for K in Trees'Range loop
         if Trees (K) = '|' or else K = Trees'Last then
            S.Add (Item, Next, Trees (From .. (if Trees (K) = '|' then K - 1 else K)));
            Next := Next + 1;
            From := K + 1;
         end if;
      end loop;
      return Item;
   end Four_Pages;

   procedure Test_Trees (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Ada.Strings.Wide_Wide_Unbounded;

      function Open (Holder : S.Model; Profile : Limits.Limit_Profile := Limits.Default_Profile)
                     return Documents.Document is
         Result : Status;
      begin
         return Doc : Documents.Document do
            Documents.Open_Memory (Doc, Harness.To_Bytes (S.Emit (Holder)), Profile, Result);
            Assert (Result = Success, "open: " & Result'Image);
         end return;
      end Open;

      --  The destination page of Name, 0 when not found; Result and whether a warning was given.
      procedure Find (Holder : S.Model; Name : String; Page : out Natural; Result : out Status;
                      Warned : out Boolean; Profile : Limits.Limit_Profile := Limits.Default_Profile)
      is
         Doc      : constant Documents.Document := Open (Holder, Profile);
         Target   : Navigation.Destination;
         Messages : Diag.Diagnostic_List;
      begin
         Navigation.Find_Destination (Doc, Harness.To_Bytes (Name), Target, Messages, Result);
         Page := (if Target.Valid then Target.Page else 0);
         Warned := Messages.Contains (Diag.Object_Malformed);
         Assert (Result = Success or else Messages.Has_Error, Name & ": a failure carries an error");
      end Find;

      function Labels (Holder : S.Model; Warned : out Boolean; Result : out Status) return Wide_Wide_String is
         Doc      : constant Documents.Document := Open (Holder);
         Label    : Unbounded_Wide_Wide_String;
         All_Text : Unbounded_Wide_Wide_String;
         Has      : Boolean;
         Messages : Diag.Diagnostic_List;
      begin
         Warned := False;
         for P in 1 .. 4 loop
            Navigation.Get_Page_Label (Doc, P, Label, Has, Messages, Result);
            if Result /= Success then
               return "";
            end if;
            Warned := Warned or else Messages.Contains (Diag.Object_Malformed);
            Append (All_Text, (if Has then Label else To_Unbounded_Wide_Wide_String ("-")) & " ");
         end loop;
         return To_Wide_Wide_String (All_Text);
      end Labels;

      Leaves : constant String := "|<< /Limits [(a) (c)] /Names [(a) [3 0 R /Fit] (c) [4 0 R /Fit]] >>"
        & "|<< /Limits [(m) (z)] /Names [(m) [5 0 R /Fit] (z) [6 0 R /Fit]] >>";
      Dests  : constant String := "/Names << /Dests 20 0 R >>";
      Page   : Natural;
      Result : Status;
      Warned : Boolean;

      --  Name trees: Kids, Limits, malformed nodes and the entry budget.
      procedure Name_Trees is
      begin
         --  Name trees.
         Find (Four_Pages (Dests, "<< /Kids [21 0 R 22 0 R] >>" & Leaves), "z", Page, Result, Warned);
         Assert (Result = Success and then Page = 4 and then not Warned, "through Kids and Limits");
         Find (Four_Pages (Dests, "<< /Kids [21 0 R 22 0 R] >>" & Leaves), "c", Page, Result, Warned);
         Assert (Result = Success and then Page = 2, "first leaf");
         Find (Four_Pages (Dests, "<< /Kids [21 0 R 22 0 R] >>" & Leaves), "b", Page, Result, Warned);
         Assert (Result = Success and then Page = 0, "absent name: Success, not found");
         Find (Four_Pages (Dests, "<< /Kids [21 0 R] >>|<< /Limits [(x) (y)] /Names [(a) [5 0 R /Fit]] >>"), "a", Page,
               Result, Warned);
         Assert (Result = Success and then Page = 3 and then Warned, "wrong Limits never hide an entry (warning)");
         Find (Four_Pages (Dests, "<< /Names [1 [3 0 R /Fit] (a) [4 0 R /Fit]] >>"), "a", Page, Result, Warned);
         Assert (Result = Success and then Page = 2 and then Warned, "a non-string key is skipped with a warning");
         Find (Four_Pages (Dests, "<< /Names [(a) [3 0 R /Fit] (b)] >>"), "b", Page, Result, Warned);
         Assert (Result = Invalid_Document, "odd Names array");
         Find (Four_Pages (Dests, "<< /Names (a) >>"), "a", Page, Result, Warned);
         Assert (Result = Invalid_Document, "Names not an array");
         Find (Four_Pages (Dests, "<< /Kids (a) >>"), "a", Page, Result, Warned);
         Assert (Result = Invalid_Document, "Kids not an array");
         Find (Four_Pages (Dests, "<< /Kids [20 0 R] >>"), "a", Page, Result, Warned);
         Assert (Result = Invalid_Document, "a node that is its own kid");
         Find (Four_Pages (Dests, "<< /Kids [21 0 R 22 0 R] >>" & Leaves), "z", Page, Result, Warned,
               (Limits.Default_Profile with delta Navigation_Entries => 3));
         Assert (Result = Resource_Limit_Exceeded, "entry budget");
      end Name_Trees;

      --  Number trees: page labels through Kids, ordering and malformed nodes.
      procedure Number_Trees is
      begin
         --  Number trees: page labels.
         Assert (Labels (Four_Pages ("/PageLabels 20 0 R", "<< /Kids [21 0 R 22 0 R] >>|<< /Nums [0 << /S /r >>] >>"
                                     & "|<< /Nums [2 << /S /D /P (A-) /St 5 >>] >>"), Warned, Result)
                 = "i ii A-5 A-6 " and then Result = Success and then not Warned, "number tree with Kids");
         Assert (Labels (Four_Pages ("/PageLabels << /Nums [2 << /S /D >> 0 << /S /r >> 2 << /S /A >>] >>", ""), Warned,
                         Result) = "i ii 1 2 " and then Warned, "out of order: sorted, first duplicate kept, warning");
         Assert (Labels (Four_Pages ("/PageLabels << /Nums [(a) << /S /D >>] >>", ""), Warned, Result) = ""
                 and then Result = Invalid_Document, "a non-integer key");
         Assert (Labels (Four_Pages ("/PageLabels << /Nums [0] >>", ""), Warned, Result) = ""
                 and then Result = Invalid_Document, "odd Nums");
         Assert (Labels (Four_Pages ("/PageLabels << /Nums (a) >>", ""), Warned, Result) = ""
                 and then Result = Invalid_Document, "Nums not an array");
         Assert (Labels (Four_Pages ("/PageLabels << /Kids 5 >>", ""), Warned, Result) = ""
                 and then Result = Invalid_Document, "Kids not an array");
         Assert (Labels (Four_Pages ("/PageLabels 20 0 R", "<< /Kids [21 0 R 21 0 R] >>|<< /Nums [0 << /S /r >>] >>"),
                         Warned, Result) = "" and then Result = Invalid_Document, "a shared node is rejected");
      end Number_Trees;
   begin
      Name_Trees;
      Number_Trees;
   end Test_Trees;

   ---------------------------------------------------------------------------
   --  Banded rendering: a render over Band_Cells (1,048,576) cells works in
   --  bands of whole rows; the result equals small tiles assembled.

   procedure Test_Bands (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      DPI : constant := 400.0;   --  200 x 200 points: 1112 x 1112 pixels, two bands
      type Index_List is array (Positive range <>) of Positive;
      use type Rendering.Pixel_Value;
   begin
      for Index of Index_List'[2, 3, 5] loop   --  shadings and patterns, transparency, fonts
         declare
            Data     : constant Byte_Array := Harness.To_Bytes (S.Emit (S.Seed (Index)));
            Doc      : Documents.Document;
            List     : Display_Lists.Display_List;
            Whole    : Rendering.Surface;
            Tile     : Rendering.Surface;
            Messages : Diag.Diagnostic_List;
            Result   : Status;
            Region   : Rendering.Pixel_Rectangle;
            Label    : constant String := "seed" & Index'Image;
         begin
            Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
            Display_Lists.Build (List, Doc, 1, Messages, Result, Display_Lists.Best_Effort);
            Assert (Result in Success | Incomplete_Rendering, Label & ": build " & Result'Image);
            Rendering.Page_Region (List, DPI, Region, Result);
            Assert (Long_Long_Integer (Region.Width) * Long_Long_Integer (Region.Height) > 1_048_576,
                    Label & ": the render spans more than one band");
            Rendering.Render (List, DPI, Whole, Messages, Result);
            Assert (Result in Success | Incomplete_Rendering, Label & ": render " & Result'Image);
            declare
               Step : constant := 300;
               Y    : Natural := 0;
            begin
               while Y < Region.Height loop
                  declare
                     X : Natural := 0;
                  begin
                     while X < Region.Width loop
                        declare
                           Part : constant Rendering.Pixel_Rectangle :=
                             (Region.X + X, Region.Y + Y, Natural'Min (Step, Region.Width - X),
                              Natural'Min (Step, Region.Height - Y));
                        begin
                           Rendering.Render_Tile (List, Rendering.Page_Transform (List, DPI), Part, Tile, Messages,
                                                  Result);
                           Assert (Result in Success | Incomplete_Rendering, Label & ": tile " & Result'Image);
                           for TY in 0 .. Part.Height - 1 loop
                              for TX in 0 .. Part.Width - 1 loop
                                 if Tile.Pixel (TX, TY) /= Whole.Pixel (X + TX, Y + TY) then
                                    Assert (False, Label & ": pixel" & Natural'Image (X + TX) & ","
                                            & Natural'Image (Y + TY) & " differs from its tile");
                                 end if;
                              end loop;
                           end loop;
                        end;
                        X := X + Step;
                     end loop;
                  end;
                  Y := Y + Step;
               end loop;
            end;
         end;
      end loop;
   end Test_Bands;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_PDF_Doc'Access, "P15-03 PDFDocEncoding: all 256 codes against ISO 32000 Annex D");
      Register_Routine (T, Test_Text_Strings'Access,
                        "P15-03 text strings: malformed UTF-16 and UTF-8, language escapes, PDFDoc gaps");
      Register_Routine (T, Test_Functions'Access,
                        "P15-03 functions: every malformed form Invalid_Document, Type 4 unsupported, limits");
      Register_Routine (T, Test_Colour'Access,
                        "P15-03 colour: Lab and Indexed-stream values rendered, Default spaces, malformed spaces");
      Register_Routine (T, Test_Function_Paths'Access,
                        "P15-03 functions: unresolved entries, malformed arrays, two inputs, limits, edge values");
      Register_Routine (T, Test_Colour_Paths'Access,
                        "P15-03 colour: unresolved entries, malformed Cal, array, Pattern, ICC, Indexed, DeviceN");
      Register_Routine (T, Test_Shading'Access,
                        "P15-03 shadings: function arrays, Domain, radial radii rendered; malformed dictionaries");
      Register_Routine (T, Test_Optional_Content'Access,
                        "P15-03 optional content: View/Design/All intents, OCMD forms, malformed configurations");
      Register_Routine (T, Test_Bands'Access,
                        "P15-03 banded whole-page renders equal assembled tiles (shading, transparency, fonts)");
      Register_Routine (T, Test_Trees'Access,
                        "P15-03 name and number trees: Kids, Limits, wrong Limits, order, malformed, shared, budget");
   end Register_Tests;

end Pdflib.Testing.Test_Boundaries;
