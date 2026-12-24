with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with AUnit.Assertions;
with Jpeglib.Encoding;
with Jpeglib.Images;
with Jpeglib.Results;
with Jpeglib.Streams;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Image_Cache;
with Pdflib.Internal.Output_Intents;
with Pdflib.Limits;
with Pdflib.Rendering;
with Pdflib.Testing.ICC_Builder;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Output_Intents is
   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Pdflib.Display_Commands.Colour_Space_Kind;
   use type Pdflib.Display_Commands.Command_Kind;
   use type Pdflib.Diagnostics.Severity;

   package DC renames Pdflib.Display_Commands;
   package DL renames Pdflib.Display_Lists;
   package IB renames Pdflib.Testing.ICC_Builder;
   package R renames Pdflib.Rendering;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D30 DeviceCMYK through the OutputIntent profile");
   end Name;

   ------------------------------------------------------------------
   --  Helpers

   --  An extra object, numbered from 5 in list order.
   type Extra is record
      Dict   : Unbounded_String;
      Data   : Unbounded_String;
      Stream : Boolean := False;
   end record;

   type Extra_List is array (Positive range <>) of Extra;

   function Obj (Dict : String) return Extra is ((To_Unbounded_String (Dict), Null_Unbounded_String, False));

   function Str (Dict, Data : String) return Extra is
     ((To_Unbounded_String (Dict), To_Unbounded_String (Data), True));

   No_Extra : constant Extra_List (1 .. 0) := [others => <>];

   --  An output intent dictionary whose profile is object Number.
   function Intent (Number : Positive; Subtype_Name : String := "GTS_PDFX") return String is
     ("<< /Type /OutputIntent /S /" & Subtype_Name & " /OutputConditionIdentifier (Test) /DestOutputProfile"
      & Number'Image & " 0 R >>");

   --  A 10 x 10 page; Intents is the catalog's /OutputIntents value ("" for none).
   function File
     (Content   : String;
      Intents   : String;
      Resources : String := "";
      Objects   : Extra_List := No_Extra;
      Width     : Positive := 10) return Byte_Array
   is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R" & (if Intents = "" then "" else " /OutputIntents " & Intents)
                & " >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0" & Width'Image & " 10]"
                & " /Resources << " & Resources & " >> /Contents 4 0 R >>");
      W.Stream (4, "", Content);
      for K in Objects'Range loop
         if Objects (K).Stream then
            W.Stream (5 + K - Objects'First, To_String (Objects (K).Dict), To_String (Objects (K).Data));
         else
            W.Object (5 + K - Objects'First, To_String (Objects (K).Dict));
         end if;
      end loop;
      W.Classic_Xref ("<< /Size" & Natural'Image (5 + Objects'Length) & " /Root 1 0 R >>");
      return W.Bytes;
   end File;

   --  The usual case: one GTS_PDFX intent with CMYK_Press as object 5.
   function Press_File (Content : String; Resources : String := ""; Tags : String := "1";
                        More : Extra_List := No_Extra) return Byte_Array is
     (File (Content, "[" & Intent (5) & "]", Resources, Extra_List'[Str ("/N 4", IB.CMYK_Press (Tags))] & More));

   type Outcome is record
      Pixel    : R.Pixel_Value;
      Messages : Diagnostics.Diagnostic_List;
      Fill     : DC.Colour;   --  the first filled path's colour
   end record;

   --  Opens, builds and renders Data; the pixel at (X, 5).
   function Run
     (Data    : Byte_Array;
      Use_OI  : Boolean := True;
      X       : Natural := 5;
      Profile : Limits.Limit_Profile := Limits.Default_Profile) return Outcome
   is
      Doc    : Documents.Document;
      List   : DL.Display_List;
      S      : R.Surface;
      Render : Diagnostics.Diagnostic_List;
      Result : Status;
      Item   : Outcome;
   begin
      Documents.Open_Memory (Doc, Data, Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
      DL.Build (List, Doc, 1, Item.Messages, Result, Use_Output_Intent => Use_OI);
      Assert (Result = Success, "build: " & Result'Image & " " & Item.Messages.Primary_Failure.Id'Image);
      for K in 1 .. DL.Length (List) loop
         if DL.Element (List, K).Kind = DC.Fill_Path then
            Item.Fill := DL.Element (List, K).Fill_Colour;
            exit;
         end if;
      end loop;
      R.Render (List, 72.0, S, Render, Result);
      Assert (Result = Success, "render: " & Result'Image);
      Item.Messages.Append (Render);
      Item.Pixel := R.Pixel (S, X, 5);
      return Item;
   end Run;

   procedure Check (Item : Outcome; Red, Green, Blue : Natural; Label : String; Tolerance : Natural := 1) is
      P : constant R.Pixel_Value := Item.Pixel;
   begin
      Assert (abs (Natural (P.R) - Red) <= Tolerance and then abs (Natural (P.G) - Green) <= Tolerance
              and then abs (Natural (P.B) - Blue) <= Tolerance,
              Label & ":" & P.R'Image & P.G'Image & P.B'Image & ", expected" & Red'Image & Green'Image & Blue'Image);
   end Check;

   function Approximate (Item : Outcome) return Boolean is (Item.Messages.Flags (Diagnostics.Approximate_Colour));

   --  Whether Item has a warning Id.
   function Warned (Item : Outcome; Id : Diagnostics.Code) return Boolean is
   begin
      for K in 1 .. Item.Messages.Length loop
         if Diagnostics."=" (Item.Messages.Element (K).Id, Id)
           and then Item.Messages.Element (K).Level = Diagnostics.Warning
         then
            return True;
         end if;
      end loop;
      return False;
   end Warned;

   --  Whether Item has any warning or error.
   function Quiet (Item : Outcome) return Boolean is
   begin
      for K in 1 .. Item.Messages.Length loop
         if Item.Messages.Element (K).Level /= Diagnostics.Information then
            return False;
         end if;
      end loop;
      return True;
   end Quiet;

   --  Expected colours: CMYK_Press converted to sRGB, relative colorimetric
   --  (A2B1) and perceptual (A2B0, L* 20 lower). LittleCMS 2.14 (transicc -i
   --  the profile -o *sRGB) gives cyan 0 151.1 218.0, K 0.5 132.3 132.9 134.6,
   --  C = M = 0.5 137.0 112.6 168.5, paper 239.2 240.7 244.4, perceptual cyan
   --  0 99.4 162.6 and perceptual K 0.5 87.7 88.3 89.8 (SPECIFICATION D30).
   Naive_Cyan : constant array (1 .. 3) of Natural := [0, 255, 255];

   ------------------------------------------------------------------
   --  D30-01 selection

   procedure Selection (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Item : Outcome;
   begin
      --  A CMYK intent converts DeviceCMYK; its colours arrive as DeviceRGB and are not approximate.
      Item := Run (Press_File ("1 0 0 0 k 0 0 10 10 re f"));
      Check (Item, 0, 151, 218, "cyan through the profile");
      Assert (not Approximate (Item), "not flagged approximate");
      Assert (Quiet (Item), "no warning");
      Assert (Item.Fill.Space = DC.Device_RGB, "display colour DeviceRGB");
      Check (Run (Press_File ("0 0 0 0.5 k 0 0 10 10 re f")), 132, 133, 135, "K 0.5");
      Check (Run (Press_File ("0.5 0.5 0 0 k 0 0 10 10 re f")), 137, 113, 168, "C = M = 0.5");
      Check (Run (Press_File ("0 0 0 0 k 0 0 10 10 re f")), 239, 241, 244, "paper");
      Check (Run (Press_File ("1 0 0 0 K 4 w 0 5 m 10 5 l S")), 0, 151, 218, "stroke");
      Check (Run (Press_File ("0 0 10 10 re f")), 0, 0, 0, "the initial colour is gray black", Tolerance => 0);
      Check (Run (Press_File ("/DeviceCMYK cs 0 0 10 10 re f")), 40, 40, 40, "the initial DeviceCMYK colour K 1");

      --  Use_Output_Intent => False keeps the naive conversion.
      Item := Run (Press_File ("1 0 0 0 k 0 0 10 10 re f"), Use_OI => False);
      Check (Item, Naive_Cyan (1), Naive_Cyan (2), Naive_Cyan (3), "naive when off", Tolerance => 0);
      Assert (Approximate (Item), "naive is approximate");
      Assert (Item.Fill.Space = DC.Device_CMYK, "display colour DeviceCMYK when off");

      --  No intent: naive, as before.
      Item := Run (File ("1 0 0 0 k 0 0 10 10 re f", ""));
      Check (Item, 0, 255, 255, "no OutputIntents", Tolerance => 0);
      Assert (Approximate (Item), "no OutputIntents: approximate");

      --  An RGB intent first is skipped silently; the CMYK one after it is used; DeviceRGB is unchanged.
      Item := Run (File ("1 0 0 0 k 0 0 5 10 re f 1 0 0 rg 5 0 5 10 re f", "[" & Intent (5) & Intent (6, "GTS_PDFA1")
                         & "]", Objects => [Str ("/N 3", IB.RGB_Matrix), Str ("/N 4", IB.CMYK_Press)]), X => 2);
      Check (Item, 0, 151, 218, "the first CMYK intent");
      Assert (Quiet (Item), "an RGB intent is no warning");
      Item := Run (File ("1 0 0 0 k 0 0 5 10 re f 1 0 0 rg 5 0 5 10 re f", "[" & Intent (5) & Intent (6, "GTS_PDFA1")
                         & "]", Objects => [Str ("/N 3", IB.RGB_Matrix), Str ("/N 4", IB.CMYK_Press)]), X => 7);
      Check (Item, 255, 0, 0, "DeviceRGB keeps its meaning", Tolerance => 0);
      Item := Run (File ("0.5 g 0 0 10 10 re f", "[" & Intent (5) & "]", Objects => [Str ("/N 1", IB.Gray)]));
      Check (Item, 128, 128, 128, "a gray intent leaves DeviceGray", Tolerance => 0);

      --  Only an RGB intent: DeviceCMYK stays naive, silently.
      Item := Run (File ("1 0 0 0 k 0 0 10 10 re f", "[" & Intent (5) & "]", Objects => [Str ("/N 3", IB.RGB_Matrix)]));
      Check (Item, 0, 255, 255, "only an RGB intent", Tolerance => 0);
      Assert (Quiet (Item), "only an RGB intent: no warning");

      --  Without /N the profile says what it is.
      Check (Run (File ("1 0 0 0 k 0 0 10 10 re f", "[" & Intent (5) & "]", Objects => [Str ("", IB.CMYK_Press)])),
             0, 151, 218, "a CMYK profile without /N");
      Item := Run (File ("1 0 0 0 k 0 0 10 10 re f", "[" & Intent (5) & Intent (6) & "]",
                         Objects => [Str ("", IB.RGB_Matrix), Str ("/N 4", IB.CMYK_Press)]));
      Check (Item, 0, 151, 218, "an RGB profile without /N is skipped");
      Assert (Quiet (Item), "an RGB profile without /N: no warning");

      --  The subtype does not matter; entries without an embedded profile, and malformed entries, are skipped.
      Check (Run (File ("1 0 0 0 k 0 0 10 10 re f", "[" & Intent (5, "ISO_PDFE1") & "]",
                        Objects => [Str ("/N 4", IB.CMYK_Press)])), 0, 151, 218, "any subtype");
      Item := Run (File ("1 0 0 0 k 0 0 10 10 re f",
                         "[<< /S /GTS_PDFX /OutputConditionIdentifier (CGATS TR 001) >> 7 " & Intent (5) & "]",
                         Objects => [Str ("/N 4", IB.CMYK_Press)]));
      Check (Item, 0, 151, 218, "after a registry-only entry and a number");
      Assert (Warned (Item, Diagnostics.Object_Malformed), "a non-dictionary entry is a warning");
      Item := Run (File ("1 0 0 0 k 0 0 10 10 re f", "5 0 R", Objects => [Str ("/N 4", IB.CMYK_Press)]));
      Check (Item, 0, 255, 255, "OutputIntents not an array", Tolerance => 0);
      Assert (Warned (Item, Diagnostics.Object_Malformed), "OutputIntents not an array: a warning");
      Check (Run (File ("1 0 0 0 k 0 0 10 10 re f", "5 0 R",
                        Objects => [Obj ("[" & Intent (6) & "]"), Str ("/N 4", IB.CMYK_Press)])),
             0, 151, 218, "an indirect OutputIntents array");
   end Selection;

   ------------------------------------------------------------------
   --  D30-02 unusable profiles

   procedure Fallbacks (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Press     : constant String := IB.CMYK_Press;
      Truncated : constant String := Press (Press'First .. Press'First + 199);
      Link      : constant String := Ada.Strings.Fixed.Overwrite (Press, Press'First + 12, "link");
      Item      : Outcome;

      procedure Falls_Back (Profile : String; Warning : Diagnostics.Code; Label : String;
                            Dict : String := "/N 4"; Limit : Limits.Limit_Profile := Limits.Default_Profile) is
      begin
         Item := Run (File ("1 0 0 0 k 0 0 10 10 re f", "[" & Intent (5) & "]", Objects => [Str (Dict, Profile)]),
                      Profile => Limit);
         Check (Item, 0, 255, 255, Label & ": naive", Tolerance => 0);
         Assert (Approximate (Item), Label & ": approximate");
         Assert (Warned (Item, Warning), Label & ": warning " & Warning'Image);
      end Falls_Back;

      Tight : Limits.Limit_Profile := Limits.Default_Profile;
   begin
      Falls_Back (Truncated, Diagnostics.Resource_Invalid, "truncated");
      Falls_Back ("", Diagnostics.Resource_Invalid, "empty");
      Falls_Back (IB.RGB_Matrix, Diagnostics.Resource_Invalid, "/N 4 over an RGB profile");
      Falls_Back (Link, Diagnostics.Colour_Space_Unsupported, "a device link");
      Falls_Back ("not flate", Diagnostics.Resource_Invalid, "undecodable", Dict => "/N 4 /Filter /FlateDecode");
      Tight.Function_Samples := 40;   --  the 2-point CMYK grid has 48 entries
      Falls_Back (Press, Diagnostics.Limit_Exceeded, "over Function_Samples", Limit => Tight);

      --  A usable profile after an unusable one is used; the warning stays.
      Item := Run (File ("1 0 0 0 k 0 0 10 10 re f", "[" & Intent (5) & Intent (6) & "]",
                         Objects => [Str ("/N 4", Truncated), Str ("/N 4", Press)]));
      Check (Item, 0, 151, 218, "the next usable intent");
      Assert (Warned (Item, Diagnostics.Resource_Invalid), "the unusable one is warned");
      Assert (not Approximate (Item), "converted: not approximate");
   end Fallbacks;

   ------------------------------------------------------------------
   --  D30-03 DefaultCMYK and rendering intents

   procedure Defaults_And_Intents (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      --  DefaultCMYK takes precedence: CMYK_AtoB gives Y = 1 - K ** 2 = 0.75 at K 0.5 (sRGB 225).
      Check (Run (Press_File ("0 0 0 0.5 k 0 0 10 10 re f", "/ColorSpace << /DefaultCMYK [/ICCBased 6 0 R] >>",
                              More => [Str ("/N 4", IB.CMYK_AtoB)])), 225, 225, 225, "DefaultCMYK wins", 2);
      --  A DefaultCMYK that falls back to DeviceCMYK meets the OutputIntent.
      Check (Run (Press_File ("1 0 0 0 k 0 0 10 10 re f", "/ColorSpace << /DefaultCMYK [/ICCBased 6 0 R] >>",
                              More => [Str ("/N 4", "")])), 0, 151, 218, "an unusable DefaultCMYK profile");
      --  Rendering intents choose the OutputIntent profile's tags.
      Check (Run (Press_File ("/Perceptual ri 1 0 0 0 k 0 0 10 10 re f", Tags => "01")), 0, 99, 163, "perceptual");
      Check (Run (Press_File ("/Perceptual ri 0 0 0 0.5 k 0 0 10 10 re f", Tags => "01")), 88, 88, 90,
             "perceptual K 0.5");
      Check (Run (Press_File ("/RelativeColorimetric ri 1 0 0 0 k 0 0 10 10 re f", Tags => "01")), 0, 151, 218,
             "relative colorimetric");
      Check (Run (Press_File ("1 0 0 0 k /Perceptual ri 0 0 10 10 re f", Tags => "01")), 0, 99, 163,
             "ri converts the current colour again");
      Check (Run (Press_File ("/G0 gs 1 0 0 0 k 0 0 10 10 re f", "/ExtGState << /G0 << /RI /Perceptual >> >>",
                              Tags => "01")), 0, 99, 163, "ExtGState /RI");
      --  An ICCBased space whose stream is the OutputIntent profile is the same profile.
      Check (Run (Press_File ("/C0 cs 1 0 0 0 sc 0 0 10 10 re f", "/ColorSpace << /C0 [/ICCBased 5 0 R] >>")),
             0, 151, 218, "ICCBased on the same stream");
   end Defaults_And_Intents;

   ------------------------------------------------------------------
   --  D30-04 spaces over DeviceCMYK, images and shadings

   procedure Everywhere (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Full_Cyan : constant String := [Character'Val (255), Character'Val (0), Character'Val (0), Character'Val (0)];
      Image     : constant Extra :=
        Str ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceCMYK /BitsPerComponent 8",
             Full_Cyan);
      Item      : Outcome;
   begin
      Check (Run (Press_File ("q 10 0 0 10 0 0 cm /Im0 Do Q", "/XObject << /Im0 6 0 R >>", More => [Image])),
             0, 151, 218, "a DeviceCMYK image");
      Item := Run (Press_File ("q 10 0 0 10 0 0 cm /Im0 Do Q", "/XObject << /Im0 6 0 R >>", More => [Image]),
                   Use_OI => False);
      Check (Item, 0, 255, 255, "the image when off", Tolerance => 0);
      Assert (Approximate (Item), "the naive image is approximate");
      Check (Run (Press_File ("q 10 0 0 10 0 0 cm BI /W 1 /H 1 /CS /CMYK /BPC 8 ID " & Full_Cyan & " EI Q")),
             0, 151, 218, "an inline image");
      Check (Run (Press_File ("q 10 0 0 10 0 0 cm BI /W 1 /H 1 /CS [/I /CMYK 0 <FF000000>] /BPC 8 ID "
                              & Character'Val (0) & " EI Q")), 0, 151, 218, "an inline Indexed image");
      Check (Run (Press_File ("/C0 cs 0 sc 0 0 10 10 re f",
                              "/ColorSpace << /C0 [/Indexed /DeviceCMYK 0 <FF000000>] >>")),
             0, 151, 218, "Indexed over DeviceCMYK");
      Item := Run (Press_File ("/C0 cs 1 sc 0 0 10 10 re f",
                               "/ColorSpace << /C0 [/Separation /Spot /DeviceCMYK"
                               & " << /FunctionType 2 /Domain [0 1] /C0 [0 0 0 0] /C1 [1 0 0 0] /N 1 >>] >>"));
      Check (Item, 0, 151, 218, "a Separation's DeviceCMYK alternate");
      Assert (Approximate (Item), "a spot colour stays approximate");
      Check (Run (Press_File ("/Pattern cs /P0 scn 0 0 10 10 re f",
                              "/Pattern << /P0 << /PatternType 2 /Shading << /ShadingType 2 /ColorSpace /DeviceCMYK"
                              & " /Coords [0 0 10 0] /Function << /FunctionType 2 /Domain [0 1] /C0 [1 0 0 0]"
                              & " /C1 [1 0 0 0] /N 1 >> >> >> >>")), 0, 151, 218, "an axial DeviceCMYK shading");
      Check (Run (Press_File ("/S0 sh", "/Shading << /S0 << /ShadingType 2 /ColorSpace /DeviceCMYK"
                              & " /Coords [0 0 10 0] /Function << /FunctionType 2 /Domain [0 1] /C0 [0 0 0 0.5]"
                              & " /C1 [0 0 0 0.5] /N 1 >> >> >>")), 132, 133, 135, "sh");
      Check (Run (Press_File ("/C0 cs 1 0 0 0 /P0 scn 0 0 10 10 re f",
                              "/ColorSpace << /C0 [/Pattern /DeviceCMYK] >> /Pattern << /P0 6 0 R >>",
                              More => [Str ("/PatternType 1 /PaintType 2 /TilingType 1 /BBox [0 0 10 10]"
                                            & " /XStep 10 /YStep 10 /Resources << >>", "0 0 10 10 re f")])),
             0, 151, 218, "an uncoloured pattern over DeviceCMYK");
   end Everywhere;

   ------------------------------------------------------------------
   --  D30-05 read once per document

   procedure Read_Once (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Press : constant String := IB.CMYK_Press;
      Data  : constant Byte_Array :=
        File ("1 0 0 0 k 0 0 10 10 re f", "[" & Intent (5) & Intent (6) & "]",
              Objects => [Str ("/N 4", Press (Press'First .. Press'First + 99)), Str ("/N 4", Press)]);
      Doc      : Documents.Document;
      List     : DL.Display_List;
      First    : Diagnostics.Diagnostic_List;
      Second   : Diagnostics.Diagnostic_List;
      Result   : Status;
      State    : Internal.Document_State.State_Access;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
      Assert (Result = Success, "open");
      State := Internal.Document_State.Get (Doc);
      Assert (not State.Output_Intent.Is_Kept, "not read at open");
      DL.Build (List, Doc, 1, First, Result, Use_Output_Intent => False);
      Assert (Result = Success and then not State.Output_Intent.Is_Kept, "not read when not used");
      DL.Build (List, Doc, 1, First, Result);
      Assert (Result = Success and then State.Output_Intent.Is_Kept, "read by the first build");
      DL.Build (List, Doc, 1, Second, Result);
      Assert (Result = Success, "second build");
      Assert (First.Contains (Diagnostics.Resource_Invalid) and then Second.Contains (Diagnostics.Resource_Invalid),
              "both builds report the unusable profile");
      Assert (First.Length = Second.Length, "the same diagnostics");
   end Read_Once;

   ------------------------------------------------------------------
   --  Page-level /OutputIntents (PDF 2.0)

   type Text_List is array (Positive range <>) of Unbounded_String;

   function "+" (Item : String) return Unbounded_String renames To_Unbounded_String;

   --  Pages sharing content stream 3 and the same resources; Page_Keys (K) is
   --  added to page K's dictionary (object 5 + Objects'Length + K - 1); Tree_Keys
   --  to the page tree node. Extra objects are numbered from 5 as for File.
   function Paged
     (Content   : String;
      Intents   : String;
      Page_Keys : Text_List;
      Resources : String := "";
      Objects   : Extra_List := No_Extra;
      Tree_Keys : String := "") return Byte_Array
   is
      W     : Writer.Writer;
      First : constant Positive := 5 + Objects'Length;
      Kids  : Unbounded_String;
   begin
      for K in Page_Keys'Range loop
         Append (Kids, Natural'Image (First + K - Page_Keys'First) & " 0 R");
      end loop;
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R" & (if Intents = "" then "" else " /OutputIntents " & Intents)
                & " >>");
      W.Object (2, "<< /Type /Pages /Kids [" & To_String (Kids) & " ] /Count" & Page_Keys'Length'Image & " "
                & Tree_Keys & " >>");
      W.Stream (3, "", Content);
      W.Object (4, "<< >>");
      for K in Objects'Range loop
         if Objects (K).Stream then
            W.Stream (5 + K - Objects'First, To_String (Objects (K).Dict), To_String (Objects (K).Data));
         else
            W.Object (5 + K - Objects'First, To_String (Objects (K).Dict));
         end if;
      end loop;
      for K in Page_Keys'Range loop
         W.Object (First + K - Page_Keys'First, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 10 10]"
                   & " /Resources << " & Resources & " >> /Contents 3 0 R " & To_String (Page_Keys (K)) & " >>");
      end loop;
      W.Classic_Xref ("<< /Size" & Natural'Image (First + Page_Keys'Length) & " /Root 1 0 R >>");
      return W.Bytes;
   end Paged;

   --  Builds and renders page Page of an open document; the pixel at (X, 5).
   function Run_Page (Doc : Documents.Document; Page : Positive; X : Natural := 5) return Outcome is
      List   : DL.Display_List;
      S      : R.Surface;
      Render : Diagnostics.Diagnostic_List;
      Result : Status;
      Item   : Outcome;
   begin
      DL.Build (List, Doc, Page, Item.Messages, Result);
      Assert (Result = Success, "build page" & Page'Image & ": " & Result'Image);
      R.Render (List, 72.0, S, Render, Result);
      Assert (Result = Success, "render: " & Result'Image);
      Item.Messages.Append (Render);
      Item.Pixel := R.Pixel (S, X, 5);
      return Item;
   end Run_Page;

   --  Opens Data; page Page's outcome.
   function Run_Paged (Data : Byte_Array; Page : Positive; X : Natural := 5) return Outcome is
      Doc    : Documents.Document;
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
      return Run_Page (Doc, Page, X);
   end Run_Paged;

   --  Page intents: CMYK_AtoB gives gray 225 at K 0.5 (sRGB of Y 0.75) and black at K 1;
   --  CMYK_Press 132 133 135 at K 0.5 and 40 40 40 at K 1.
   Half_K : constant String := "0 0 0 0.5 k 0 0 10 10 re f";

   ------------------------------------------------------------------
   --  D30-06 a page's /OutputIntents take precedence over the catalog's

   procedure Page_Intents (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      --  Objects: 5 Press (the catalog's), 6 AtoB, 7 the page intent dictionary.
      Profiles : constant Extra_List :=
        [Str ("/N 4", IB.CMYK_Press), Str ("/N 4", IB.CMYK_AtoB), Obj (Intent (6))];
      Item     : Outcome;
   begin
      --  Page 1 has its own intent, page 2 none: each page its own profile.
      Item := Run_Paged (Paged (Half_K, "[" & Intent (5) & "]", [+"/OutputIntents [7 0 R]", +""],
                                Objects => Profiles), 1);
      Check (Item, 225, 225, 225, "the page's own intent", 2);
      Assert (Quiet (Item), "the page's intent: no warning");
      Check (Run_Paged (Paged (Half_K, "[" & Intent (5) & "]", [+"/OutputIntents [7 0 R]", +""],
                               Objects => Profiles), 2), 132, 133, 135, "a page without the key: the catalog's");
      --  Without a catalog intent, and with a direct page array.
      Check (Run_Paged (Paged (Half_K, "", [+("/OutputIntents [" & Intent (6) & "]")], Objects => Profiles), 1),
             225, 225, 225, "a page intent without a catalog intent", 2);
      --  The key is not inherited from the page tree (ISO 32000-2 Table 31).
      Check (Run_Paged (Paged (Half_K, "[" & Intent (5) & "]", [+""], Objects => Profiles,
                               Tree_Keys => "/OutputIntents [7 0 R]"), 1),
             132, 133, 135, "not inherited from the page tree");
      Check (Run_Paged (Paged (Half_K, "", [+""], Objects => Profiles, Tree_Keys => "/OutputIntents [7 0 R]"), 1),
             128, 128, 128, "not inherited: naive without a catalog intent", 1);
      --  Forms, patterns and annotation appearances drawn on the page use the page's intent.
      declare
         --  8 a form, 9 an appearance stream, 10 a tiling pattern.
         More : constant Extra_List :=
           Profiles & Extra_List'[Str ("/Type /XObject /Subtype /Form /BBox [0 0 10 10]", Half_K),
                                  Str ("/Type /XObject /Subtype /Form /BBox [0 0 10 10]", Half_K),
                                  Str ("/PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 10 10]"
                                       & " /XStep 10 /YStep 10 /Resources << >>", Half_K)];
         Keys : constant Text_List :=
           [+"/OutputIntents [7 0 R] /Annots [<< /Type /Annot /Subtype /Square /Rect [6 0 9 10] /F 4"
             & " /AP << /N 9 0 R >> >>]"];
         Data : constant Byte_Array :=
           Paged ("q 0 0 3 10 re W n /Fm0 Do Q /Pattern cs /P0 scn 3 0 3 10 re f", "[" & Intent (5) & "]", Keys,
                  "/XObject << /Fm0 8 0 R >> /Pattern << /P0 10 0 R >>", More);
      begin
         Check (Run_Paged (Data, 1, X => 1), 225, 225, 225, "a form on the page", 2);
         Check (Run_Paged (Data, 1, X => 4), 225, 225, 225, "a pattern on the page", 2);
         Check (Run_Paged (Data, 1, X => 7), 225, 225, 225, "an annotation appearance on the page", 2);
      end;
   end Page_Intents;

   ------------------------------------------------------------------
   --  D30-07 a page array without a usable CMYK profile falls back to the catalog's

   procedure Page_Fallback (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Press     : constant String := IB.CMYK_Press;
      --  5 Press (the catalog's), 6 an RGB profile, 7 a truncated CMYK profile, 8 AtoB.
      Profiles  : constant Extra_List :=
        [Str ("/N 4", Press), Str ("/N 3", IB.RGB_Matrix), Str ("/N 4", Press (Press'First .. Press'First + 199)),
         Str ("/N 4", IB.CMYK_AtoB)];
      Catalog   : constant String := "[" & Intent (5) & "]";
      Item      : Outcome;
   begin
      Item := Run_Paged (Paged (Half_K, Catalog, [+("/OutputIntents [" & Intent (6, "GTS_PDFA1") & "]")],
                                Objects => Profiles), 1);
      Check (Item, 132, 133, 135, "only an RGB page intent: the catalog's");
      Assert (Quiet (Item), "only an RGB page intent: no warning");
      Item := Run_Paged (Paged (Half_K, Catalog, [+("/OutputIntents [" & Intent (7) & "]")], Objects => Profiles), 1);
      Check (Item, 132, 133, 135, "an unusable page profile: the catalog's");
      Assert (Warned (Item, Diagnostics.Resource_Invalid), "an unusable page profile is warned");
      Item := Run_Paged (Paged (Half_K, Catalog, [+"/OutputIntents []"], Objects => Profiles), 1);
      Check (Item, 132, 133, 135, "an empty page array: the catalog's");
      Item := Run_Paged (Paged (Half_K, Catalog, [+"/OutputIntents 5 0 R"], Objects => Profiles), 1);
      Check (Item, 132, 133, 135, "a page OutputIntents that is no array: the catalog's");
      Assert (Warned (Item, Diagnostics.Object_Malformed), "a page OutputIntents that is no array is warned");
      --  The page's entries keep array order: a usable profile after an unusable one is used.
      Item := Run_Paged (Paged (Half_K, Catalog, [+("/OutputIntents [" & Intent (7) & Intent (8) & "]")],
                                Objects => Profiles), 1);
      Check (Item, 225, 225, 225, "the page's next usable intent", 2);
      Assert (Warned (Item, Diagnostics.Resource_Invalid), "the page's unusable one is warned");
      --  No usable profile anywhere: naive.
      Item := Run_Paged (Paged (Half_K, "", [+("/OutputIntents [" & Intent (7) & "]")], Objects => Profiles), 1);
      Check (Item, 128, 128, 128, "no usable intent: naive", 1);
      Assert (Approximate (Item), "naive is approximate");
   end Page_Fallback;

   ------------------------------------------------------------------
   --  D30-08 decoded images and parsed profiles shared across pages

   procedure Shared_Across_Pages (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Black : constant String := [Character'Val (0), Character'Val (0), Character'Val (0), Character'Val (255)];
      --  5 Press, 6 AtoB, 7 the image, 8 and 9 two page intent dictionaries over AtoB.
      Objects : constant Extra_List :=
        [Str ("/N 4", IB.CMYK_Press), Str ("/N 4", IB.CMYK_AtoB),
         Str ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceCMYK /BitsPerComponent 8", Black),
         Obj (Intent (6)), Obj (Intent (6, "GTS_PDFA1"))];
      Content : constant String := "q 10 0 0 10 0 0 cm /Im0 Do Q";
      Res     : constant String := "/XObject << /Im0 7 0 R >>";

      procedure Two_Pages (Data : Byte_Array; First, Second : Natural; Images, Profiles : Natural; Label : String) is
         Doc    : Documents.Document;
         Result : Status;
         State  : Internal.Document_State.State_Access;
      begin
         Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
         Assert (Result = Success, Label & ": open");
         State := Internal.Document_State.Get (Doc);
         Check (Run_Page (Doc, 1), First, First, First, Label & ": page 1", 2);
         Check (Run_Page (Doc, 2), Second, Second, Second, Label & ": page 2", 2);
         Check (Run_Page (Doc, 1), First, First, First, Label & ": page 1 again", 2);
         Assert (Internal.Image_Cache.Length (State.Images) = Images,
                 Label & ": decoded images" & Internal.Image_Cache.Length (State.Images)'Image);
         Assert (State.Output_Intent.Profile_Count = Profiles,
                 Label & ": profiles kept" & State.Output_Intent.Profile_Count'Image);
      end Two_Pages;
   begin
      --  Different intents: the image is decoded for each.
      Two_Pages (Paged (Content, "[" & Intent (5) & "]", [+"/OutputIntents [8 0 R]", +""], Res, Objects), 0, 40, 2, 2,
             "page and catalog intents");
      --  The same profile through two intent dictionaries: one decode, one parse.
      Two_Pages (Paged (Content, "[" & Intent (5) & "]", [+"/OutputIntents [8 0 R]", +"/OutputIntents [9 0 R]"], Res,
                    Objects), 0, 0, 1, 1, "one profile on two pages");
      --  Both pages on the catalog's intent.
      Two_Pages (Paged (Content, "[" & Intent (5) & "]", [+"", +""], Res, Objects), 40, 40, 1, 1,
                 "the catalog's on both");
      --  A hostile file: more distinct page profiles than are kept. Each page still converts.
      declare
         Count : constant := Internal.Output_Intents.Max_Profiles + 2;
         Many  : Extra_List (1 .. Count);
         Keys  : Text_List (1 .. Count);
         Doc    : Documents.Document;
         Result : Status;
         State  : Internal.Document_State.State_Access;
      begin
         for K in 1 .. Count loop
            Many (K) := Str ("/N 4", IB.CMYK_AtoB);
            Keys (K) := +("/OutputIntents [" & Intent (4 + K) & "]");
         end loop;
         Documents.Open_Memory (Doc, Paged (Half_K, "", Keys, Objects => Many), Limits.Default_Profile, Result);
         Assert (Result = Success, "many: open");
         State := Internal.Document_State.Get (Doc);
         for K in 1 .. Count loop
            Check (Run_Page (Doc, K), 225, 225, 225, "many: page" & K'Image, 2);
         end loop;
         Check (Run_Page (Doc, Count), 225, 225, 225, "many: the last page again", 2);
         Assert (State.Output_Intent.Profile_Count = Internal.Output_Intents.Max_Profiles,
                 "many: at most Max_Profiles kept");
      end;
   end Shared_Across_Pages;

   ------------------------------------------------------------------
   --  D30-09 DCTDecode and JPXDecode CMYK images

   --  An 8 x 8 baseline JPEG of one CMYK colour (no Adobe marker: not inverted).
   function Flat_JPEG (C, M, Y, K : Natural) return String is
      Size    : constant := 8;
      Input   : aliased Jpeglib.Streams.Byte_Array := [1 .. Size * Size * 4 => 0];
      Storage : aliased Jpeglib.Streams.Byte_Array := [1 .. 16_384 => 0];
      Target  : aliased Jpeglib.Streams.Fixed_Buffer_Destination;
      Coder   : Jpeglib.Encoding.Encoder;
      Outcome : Jpeglib.Results.Result;
   begin
      for P in 0 .. Size * Size - 1 loop
         Input (1 + 4 * P) := Jpeglib.Byte (C);
         Input (2 + 4 * P) := Jpeglib.Byte (M);
         Input (3 + 4 * P) := Jpeglib.Byte (Y);
         Input (4 + 4 * P) := Jpeglib.Byte (K);
      end loop;
      Jpeglib.Streams.Open (Target, Storage'Unchecked_Access);
      Jpeglib.Encoding.Initialize
        (Coder, Target'Access, (Quality => 100, Subsampling => Jpeglib.Encoding.Subsampling_444, others => <>));
      Outcome := Jpeglib.Encoding.Encode_Image
        (Coder, (Descriptor => (Width => Size, Height => Size, Format => Jpeglib.Images.CMYK_32,
                                Stride => Jpeglib.Row_Stride (Size * 4),
                                Accessible_Bytes => Jpeglib.Byte_Count (Size * Size * 4)),
                 Storage => Input'Unchecked_Access));
      Assert (Jpeglib.Results.Succeeded (Outcome), "jpeg encode");
      declare
         Last : constant Natural := Natural (Jpeglib.Streams.Offset (Target));
         Text : String (1 .. Last);
      begin
         for K in 1 .. Last loop
            Text (K) := Character'Val (Natural (Storage (K)));
         end loop;
         return Text;
      end;
   end Flat_JPEG;

   --  Bytes from hexadecimal text.
   function From_Hex (Text : String) return String is
      Item : String (1 .. Text'Length / 2);
   begin
      for K in Item'Range loop
         Item (K) := Character'Val (Natural'Value ("16#" & Text (Text'First + 2 * K - 2 .. Text'First + 2 * K - 1)
                                    & "#"));
      end loop;
      return Item;
   end From_Hex;

   --  A JPEG 2000 codestream written by hand: 1 x 1, four unsigned 8-bit
   --  components, no wavelet levels, one layer, and four empty packets, so
   --  every sample is the DC level 128. Without a JP2 colour box four
   --  components are CMYK (SPECIFICATION D19).
   JPX_CMYK : constant String := From_Hex
     ("FF4F"                                                         --  SOC
      & "FF510032" & "0000" & "00000001" & "00000001" & "00000000" & "00000000"
      & "00000001" & "00000001" & "00000000" & "00000000" & "0004"
      & "070101" & "070101" & "070101" & "070101"                    --  SIZ
      & "FF52000C" & "00" & "00" & "0001" & "00" & "00" & "04" & "04" & "00" & "01"   --  COD: 5/3, no levels
      & "FF5C0004" & "40" & "40"                                     --  QCD: no quantization
      & "FF90000A" & "0000" & "00000012" & "00" & "01"               --  SOT
      & "FF93" & "00000000"                                          --  SOD, four empty packets
      & "FFD9");                                                     --  EOC

   procedure Coded_Images (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Item : Outcome;
      Half : Outcome;
   begin
      Item := Run (Press_File ("q 10 0 0 10 0 0 cm /Im0 Do Q", "/XObject << /Im0 6 0 R >>",
                               More => [Str ("/Type /XObject /Subtype /Image /Width 8 /Height 8 /ColorSpace /DeviceCMYK"
                                             & " /BitsPerComponent 8 /Filter /DCTDecode", Flat_JPEG (255, 0, 0, 0))]));
      Check (Item, 0, 151, 218, "a DCTDecode CMYK image", 3);
      Assert (not Approximate (Item), "the DCT image is not approximate");
      --  JPXDecode without /ColorSpace: the data's CMYK takes the same path.
      Half := Run (Press_File ("0.50196 0.50196 0.50196 0.50196 k 0 0 10 10 re f"));
      Item := Run (Press_File ("q 10 0 0 10 0 0 cm /Im0 Do Q", "/XObject << /Im0 6 0 R >>",
                               More => [Str ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /Filter /JPXDecode",
                                             JPX_CMYK)]));
      Check (Item, Natural (Half.Pixel.R), Natural (Half.Pixel.G), Natural (Half.Pixel.B),
             "a JPXDecode CMYK image without /ColorSpace");
      Assert (not Approximate (Item), "the JPX image is not approximate");
      Item := Run (Press_File ("q 10 0 0 10 0 0 cm /Im0 Do Q", "/XObject << /Im0 6 0 R >>",
                               More => [Str ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /Filter /JPXDecode",
                                             JPX_CMYK)]), Use_OI => False);
      Check (Item, 64, 64, 64, "the JPX image when off: naive", 1);
   end Coded_Images;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Selection'Access,
                        "D30-01 the first CMYK OutputIntent converts DeviceCMYK; RGB and gray intents skipped; option");
      Register_Routine (T, Fallbacks'Access,
                        "D30-02 malformed, unsupported, undecodable and oversized profiles fall back with warnings");
      Register_Routine (T, Defaults_And_Intents'Access,
                        "D30-03 DefaultCMYK takes precedence; ri and /RI choose the profile's tags");
      Register_Routine (T, Everywhere'Access,
                        "D30-04 images, inline images, Indexed, Separation, shadings and patterns over DeviceCMYK");
      Register_Routine (T, Read_Once'Access, "D30-05 the profile is read once per document, by the first build");
      Register_Routine (T, Page_Intents'Access,
                        "D30-06 a page's /OutputIntents take precedence over the catalog's, also for forms,"
                        & " patterns and annotations; not inherited");
      Register_Routine (T, Page_Fallback'Access,
                        "D30-07 a page array without a usable CMYK profile falls back to the catalog's");
      Register_Routine (T, Shared_Across_Pages'Access,
                        "D30-08 images shared by pages with different intents decode apart; shared profiles"
                        & " parse once, bounded");
      Register_Routine (T, Coded_Images'Access, "D30-09 DCTDecode and JPXDecode CMYK images through the intent");
   end Register_Tests;

end Pdflib.Testing.Test_Output_Intents;
