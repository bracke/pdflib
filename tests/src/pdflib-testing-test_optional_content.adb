with Ada.Strings.Fixed;
with Pdflib.Annotation_Copies;
with Ada.Strings.Unbounded;
with Ada.Strings.Wide_Wide_Unbounded;
with Interfaces;
with AUnit.Assertions;
with Pdflib.Diagnostics;
with Pdflib.Display_Commands;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Layers;
with Pdflib.Limits;
with Pdflib.Optional_Content;
with Pdflib.Rendering;
with Pdflib.Testing.Writer;
with Pdflib.Text;

package body Pdflib.Testing.Test_Optional_Content is
   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Pdflib.Display_Commands.Command_Kind;
   use type Interfaces.Unsigned_8;

   package DC renames Pdflib.Display_Commands;
   package DL renames Pdflib.Display_Lists;
   package OC renames Pdflib.Optional_Content;
   package R renames Pdflib.Rendering;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D34 optional-content visibility expressions and usage application");
   end Name;

   ------------------------------------------------------------------
   --  Helpers

   --  An object of a document; Stream holds Data as its stream.
   type Item is record
      Dict   : Unbounded_String;
      Data   : Unbounded_String;
      Stream : Boolean := False;
   end record;

   type Item_List is array (Positive range <>) of Item;

   function O (Dict : String) return Item is ((To_Unbounded_String (Dict), Null_Unbounded_String, False));

   function S (Dict, Data : String) return Item is ((To_Unbounded_String (Dict), To_Unbounded_String (Data), True));

   No_Items : constant Item_List (1 .. 0) := [others => <>];

   --  Square K (from 1) of a page: canonical [20 K - 15, 20 K - 5] x [10, 20].
   function Square (K : Positive) return String is
     (" 1 0 0 rg" & Natural'Image (20 * K - 15) & " 10 10 10 re f ");

   --  Content that shows square K inside "/OC /T<K> BDC .. EMC" for K in 1 .. Count.
   function Squares (Count : Natural) return String is
     (if Count = 0 then "" else Squares (Count - 1) & "/OC /T" & Natural'Image (Count) (2 .. Natural'Image (Count)'Last)
                                   & " BDC" & Square (Count) & "EMC ");

   --  Properties T1 .. Tn naming the objects First .. First + Count - 1.
   function Properties (First, Count : Positive) return String is
     (if Count = 1 then "/T1" & Natural'Image (First) & " 0 R"
      else Properties (First, Count - 1) & " /T" & Natural'Image (Count) (2 .. Natural'Image (Count)'Last)
           & Natural'Image (First + Count - 1) & " 0 R");

   --  A one-page document Width (default 20 Count + 10) wide and 30 high: catalog /OCProperties
   --  OCProps, the page's properties T1 .. Tn the objects First .. First + Count - 1, its content
   --  Content (default: the squares), Page_Extra in its dictionary, and Objects numbered from 10.
   function File
     (OCProps  : String;
      Count    : Positive;
      Objects  : Item_List;
      First    : Positive := 10;
      Content  : String := "";
      Page_Res : String := "";
      Page_Extra : String := "";
      Width    : Natural := 0) return Byte_Array
   is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R /OCProperties " & OCProps & " >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0"
                & Natural'Image (if Width = 0 then 20 * Count + 10 else Width) & " 30]"
                & " /Resources << /Properties << " & Properties (First, Count) & " >> " & Page_Res
                & " >> /Contents 4 0 R " & Page_Extra & " >>");
      W.Stream (4, "", (if Content = "" then Squares (Count) else Content));
      for K in Objects'Range loop
         if Objects (K).Stream then
            W.Stream (10 + K - Objects'First, To_String (Objects (K).Dict), To_String (Objects (K).Data));
         elsif Length (Objects (K).Dict) > 0 then
            W.Object (10 + K - Objects'First, To_String (Objects (K).Dict));
         end if;
      end loop;
      W.Classic_Xref ("<< /Size" & Natural'Image (10 + Objects'Length) & " /Root 1 0 R >>");
      return W.Bytes;
   end File;

   procedure Build
     (Data     : Byte_Array;
      List     : in out DL.Display_List;
      Messages : in out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Mode     : DL.Build_Mode := DL.Strict;
      Intent   : DL.Render_Intent := DL.View;
      Layers   : OC.Layer_Choices := OC.No_Layer_Choices)
   is
      Doc : Documents.Document;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
      DL.Build (List, Doc, 1, Messages, Result, Mode, Intent => Intent, Layers => Layers);
   end Build;

   --  'r' where square K of Count is red, 'w' where it is white, '?' otherwise.
   function Squares_Of (Target : R.Surface; Count : Positive; Scale : Long_Float) return String is
   begin
      return Text : String (1 .. Count) do
         for K in 1 .. Count loop
            declare
               P : constant R.Pixel_Value :=
                 R.Pixel (Target, Natural (Long_Float (20 * K - 10) * Scale), Natural (15.0 * Scale));
            begin
               Text (K) := (if P.R = 255 and then P.G = 0 and then P.B = 0 then 'r'
                            elsif P.R = 255 and then P.G = 255 and then P.B = 255 then 'w' else '?');
            end;
         end loop;
      end return;
   end Squares_Of;

   --  The squares of a list rendered at DPI.
   function Rendered (List : DL.Display_List; Count : Positive; DPI : Long_Float := 72.0;
                      Options : R.Render_Options := R.Default_Options) return String
   is
      Surface  : R.Surface;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      R.Render (List, DPI, Surface, Messages, Result, Options);
      Assert (Result = Success, "render: " & Result'Image);
      return Squares_Of (Surface, Count, DPI / 72.0);
   end Rendered;

   --  The squares of Data built for Intent and rendered at DPI.
   function Shown
     (Data    : Byte_Array;
      Count   : Positive;
      DPI     : Long_Float := 72.0;
      Options : R.Render_Options := R.Default_Options;
      Intent  : DL.Render_Intent := DL.View;
      Layers  : OC.Layer_Choices := OC.No_Layer_Choices) return String
   is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Data, List, Messages, Result, Intent => Intent, Layers => Layers);
      Assert (Result = Success and then DL.Is_Complete (List),
              "build: " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
      return Rendered (List, Count, DPI, Options);
   end Shown;

   --  The build status of Data in Mode, and whether Messages contain Id.
   procedure Expect_Build
     (Data : Byte_Array; Mode : DL.Build_Mode; Expected : Status; Id : Diagnostics.Code; Label : String)
   is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Data, List, Messages, Result, Mode);
      Assert (Result = Expected, Label & ": " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
      Assert (Messages.Contains (Id), Label & ": no " & Id'Image);
   end Expect_Build;

   --  Render options with the given usage settings.
   function With_Usage (Settings : OC.Usage_Settings) return R.Render_Options is
     ((R.Default_Options with delta Optional_Content => Settings));

   --  Settings with Event.
   function For_Event (Event : OC.Usage_Event) return OC.Usage_Settings is
     ((OC.Default_Settings with delta Event => Event));

   ------------------------------------------------------------------
   --  D34-01 visibility expressions

   --  Groups 10 (A, ON), 11 (B, OFF) and 12 (C, ON).
   Groups_ABC : constant String := "<< /OCGs [10 0 R 11 0 R 12 0 R] /D << /OFF [11 0 R] >> >>";

   function ABC return Item_List is
     ([O ("<< /Type /OCG /Name (A) >>"), O ("<< /Type /OCG /Name (B) >>"), O ("<< /Type /OCG /Name (C) >>")]);

   --  Memberships (objects from 13), the first Count of them shown as squares.
   function Expression_File (Count : Positive; Expressions : Item_List) return Byte_Array is
     (File (Groups_ABC, Count, ABC & Expressions, First => 13));

   function VE (Expression : String) return Item is (O ("<< /Type /OCMD /VE " & Expression & " >>"));

   procedure Expressions (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data : constant Byte_Array :=
        Expression_File
          (13,
            [VE ("[/And 10 0 R 12 0 R]"),
            VE ("[/And 10 0 R 11 0 R]"),
            VE ("[/Or 11 0 R 10 0 R]"),
            VE ("[/Not 11 0 R]"),
            VE ("[/Not 10 0 R]"),
            VE ("[/Or [/And 10 0 R 11 0 R] [/Not [/Or 11 0 R [/And 11 0 R 12 0 R]]]]"),   --  F or not (F or F)
            O ("<< /Type /OCMD /OCGs [10 0 R] /P /AllOn /VE [/Not 10 0 R] >>"),           --  VE over OCGs and P
            VE ("[/And 10 0 R null]"),                                                       --  null ignored
            VE ("[/And 11 0 R 99 0 R]"),                                                     --  missing ignored
            VE ("[/Or 11 0 R 99 0 R]"),
            VE ("[/Not null]"),                                                              --  no groups: no effect
            VE ("26 0 R"),                                                                   --  indirect arrays
            O ("<< /Type /OCMD /OCGs [11 0 R] /VE null >>"),                                 --  null VE: P applies
            O ("[/Or 11 0 R 27 0 R]"),
            O ("[/Not 11 0 R]")]);
   begin
      Assert (Shown (Data, 13) = "rwrrwrwrwwrrw", "expressions: " & Shown (Data, 13));
   end Expressions;

   ------------------------------------------------------------------
   --  D34-02 malformed expressions, cycles and nesting bounds

   procedure Expression_Bounds (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure Invalid (Expression : String; Label : String; More : Item_List := No_Items) is
         Data : constant Byte_Array := File (Groups_ABC, 1, ABC & VE (Expression) & More, First => 13);
      begin
         Expect_Build (Data, DL.Strict, Invalid_Document, Diagnostics.Optional_Content_Unsupported, Label);
         Expect_Build (Data, DL.Best_Effort, Invalid_Document, Diagnostics.Optional_Content_Unsupported,
                       Label & " (best effort)");
      end Invalid;

      procedure Cycle (Expression : String; More : Item_List; Label : String) is
         Data : constant Byte_Array := File (Groups_ABC, 1, ABC & VE (Expression) & More, First => 13);
      begin
         Expect_Build (Data, DL.Strict, Invalid_Document, Diagnostics.Object_Cycle, Label);
         Expect_Build (Data, DL.Best_Effort, Invalid_Document, Diagnostics.Object_Cycle, Label & " (best effort)");
      end Cycle;

      --  [/Not [/Not ... 10 0 R]] nested Depth deep.
      function Nested (Depth : Positive) return String is
        (if Depth = 1 then "[/Not 10 0 R]" else "[/Not " & Nested (Depth - 1) & "]");
   begin
      Invalid ("[/Xor 10 0 R]", "unknown operator");
      Invalid ("[]", "empty expression");
      Invalid ("[/And]", "And without operands");
      Invalid ("[/Not 10 0 R 12 0 R]", "Not with two operands");
      Invalid ("[10 0 R]", "no operator");
      Invalid ("[/Or 10 0 R 5]", "a number operand");
      Invalid ("/And", "not an array");
      Cycle ("14 0 R", [1 => O ("[/Not 14 0 R]")], "an expression containing itself");
      Cycle ("14 0 R", [O ("[/And 10 0 R 15 0 R]"), O ("[/Or 14 0 R]")], "a cycle through two arrays");
      --  Max_Expression_Depth (32) levels decide; one more is a limit.
      Assert (Shown (File (Groups_ABC, 1, ABC & VE (Nested (32)), First => 13), 1) = "r", "32 levels");
      Assert (Shown (File (Groups_ABC, 1, ABC & VE (Nested (31)), First => 13), 1) = "w", "31 levels");
      Expect_Build (File (Groups_ABC, 1, ABC & VE (Nested (33)), First => 13), DL.Strict,
                    Resource_Limit_Exceeded, Diagnostics.Limit_Exceeded, "33 levels");
      --  A membership used twice.
      Assert (Shown (File (Groups_ABC, 2, ABC & VE ("[/Not 11 0 R]"), First => 13,
                           Content => "/OC /T1 BDC" & Square (1) & "EMC /OC /T1 BDC" & Square (2) & "EMC"), 2) = "rr",
              "shared membership");
   end Expression_Bounds;

   ------------------------------------------------------------------
   --  D34-03 View, Print and Export usage for each event

   --  Groups: 10 V (ViewState OFF), 11 P (PrintState OFF), 12 E (ExportState OFF), 13 X (ViewState OFF,
   --  listed for Print with category View), 14 N (Print without PrintState), 15 Q (initially OFF,
   --  PrintState ON).
   function Event_File return Byte_Array is
     (File ("<< /OCGs [10 0 R 11 0 R 12 0 R 13 0 R 14 0 R 15 0 R] /D << /OFF [15 0 R] /AS ["
            & "<< /Event /View /Category [/View] /OCGs [10 0 R 11 0 R 12 0 R] >>"
            & "<< /Event /Print /Category [/Print] /OCGs [10 0 R 11 0 R 12 0 R 14 0 R 15 0 R] >>"
            & "<< /Event /Print /Category [/View] /OCGs [13 0 R] >>"
            & "<< /Event /Export /Category [/Export] /OCGs [10 0 R 11 0 R 12 0 R] >>] >> >>",
            6,
            [O ("<< /Type /OCG /Name (V) /Usage << /View << /ViewState /OFF >> >> >>"),
             O ("<< /Type /OCG /Name (P) /Usage << /Print << /Subtype /Watermark /PrintState /OFF >> >> >>"),
             O ("<< /Type /OCG /Name (E) /Usage << /Export << /ExportState /OFF >> >> >>"),
             O ("<< /Type /OCG /Name (X) /Usage << /View << /ViewState /OFF >> >> >>"),
             O ("<< /Type /OCG /Name (N) /Usage << /Print << /Subtype /Trapping >> >> >>"),
             O ("<< /Type /OCG /Name (Q) /Usage << /Print << /PrintState /ON >> >> >>")]));

   procedure Events (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data : constant Byte_Array := Event_File;
   begin
      Assert (Shown (Data, 6) = "wrrrrw", "default: the View event " & Shown (Data, 6));
      Assert (Shown (Data, 6, Options => With_Usage (For_Event (OC.View))) = "wrrrrw", "View");
      Assert (Shown (Data, 6, Options => With_Usage (For_Event (OC.Print))) = "rwrwrr",
              "Print " & Shown (Data, 6, Options => With_Usage (For_Event (OC.Print))));
      Assert (Shown (Data, 6, Options => With_Usage (For_Event (OC.Export))) = "rrwrrw", "Export");
      Assert (Shown (Data, 6, Intent => DL.Print) = "rwrwrr", "a list built for printing: the Print event");
      Assert (Shown (Data, 6, Intent => DL.Print, Options => With_Usage (For_Event (OC.View))) = "wrrrrw",
              "a list built for printing, rendered for the View event");
   end Events;

   ------------------------------------------------------------------
   --  D34-04 zoom from the render scale

   --  Groups 10 (max 1.5), 11 (min 1.5, max 3), 12 (no Zoom entry, initially OFF).
   function Zoom_File (Event : String := "View") return Byte_Array is
     (File ("<< /OCGs [10 0 R 11 0 R 12 0 R] /D << /OFF [12 0 R] /AS [<< /Event /" & Event
            & " /Category [/Zoom] /OCGs [10 0 R 11 0 R 12 0 R] >>] >> >>", 3,
            [O ("<< /Type /OCG /Name (far) /Usage << /Zoom << /max 1.5 >> >> >>"),
             O ("<< /Type /OCG /Name (near) /Usage << /Zoom << /min 1.5 /max 3 >> >> >>"),
             O ("<< /Type /OCG /Name (none) >>")]));

   procedure Zoom (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data     : constant Byte_Array := Zoom_File;
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      Surface  : R.Surface;
   begin
      Build (Data, List, Messages, Result);
      Assert (Result = Success, "build " & Result'Image);
      Assert (Rendered (List, 3, 72.0) = "rww", "72 dpi: zoom 1");
      Assert (Rendered (List, 3, 108.0) = "wrw", "108 dpi: zoom 1.5 is at least min and not below max");
      Assert (Rendered (List, 3, 144.0) = "wrw", "144 dpi: zoom 2");
      Assert (Rendered (List, 3, 216.0) = "www", "216 dpi: zoom 3 is not below max");
      Assert (Rendered (List, 3, 72.0, With_Usage ((OC.Default_Settings with delta Zoom => 2.0))) = "wrw",
              "an explicit zoom");
      --  A tile under a caller matrix: the zoom is the square root of its determinant.
      R.Render_Tile (List, (2.0, 0.0, 0.0, -2.0, 0.0, 60.0), (0, 0, 140, 60), Surface, Messages, Result);
      Assert (Result = Success and then Squares_Of (Surface, 3, 2.0) = "wrw", "a tile at scale 2");
      --  The Print event ignores the View zoom application; extraction's default zoom is 1.0.
      Assert (Rendered (List, 3, 144.0, With_Usage (For_Event (OC.Print))) = "rrw", "zoom applies to View only");
      Assert (Shown (Zoom_File ("Print"), 3, 144.0, Options => With_Usage (For_Event (OC.Print))) = "wrw",
              "a Print zoom application");
      R.Render (List, 72.0, Surface, Messages, Result, With_Usage ((OC.Default_Settings with delta Zoom => -1.0)));
      Assert (Result = Invalid_Argument and then Surface.Is_Empty, "a negative zoom");
   end Zoom;

   ------------------------------------------------------------------
   --  D34-05 user

   function User_File return Byte_Array is
     (File ("<< /OCGs [10 0 R 11 0 R 12 0 R 13 0 R] /D << /AS [<< /Event /View /Category [/User]"
            & " /OCGs [10 0 R 11 0 R 12 0 R 13 0 R] >>] >> >>", 4,
            [O ("<< /Type /OCG /Name (u1) /Usage << /User << /Type /Ind /Name (Alice) >> >> >>"),
             O ("<< /Type /OCG /Name (u2) /Usage << /User << /Type /Org /Name [(ACME) (Initech)] >> >> >>"),
             O ("<< /Type /OCG /Name (u3) /Usage << /User << /Type /Ttl /Name <FEFF00C9006400690074006F0072> >>"
                & " >> >>"),
             O ("<< /Type /OCG /Name (u4) /Usage << /User << /Type /Other /Name (Alice) >> >> >>")]));

   function Users (Kind : OC.User_Kind; Name : String; Kind_2 : OC.User_Kind := OC.Individual; Name_2 : String := "")
     return R.Render_Options is
     (With_Usage ((OC.Default_Settings with delta
                   Users => [1 => (Kind, OC.To_Text (Name)), 2 => (Kind_2, OC.To_Text (Name_2)),
                             others => (others => <>)])));

   procedure User (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data : constant Byte_Array := User_File;
   begin
      Assert (Shown (Data, 4) = "rrrr", "no user: no recommendation");
      Assert (Shown (Data, 4, Options => Users (OC.Individual, "Alice")) = "rwwr", "an individual");
      Assert (Shown (Data, 4, Options => Users (OC.Organisation, "Initech")) = "wrwr", "one of the organisations");
      Assert (Shown (Data, 4, Options => Users (OC.Title, "Alice")) = "wwwr", "the kind must match");
      Assert (Shown (Data, 4, Options => Users (OC.Title, Character'Val (16#C3#) & Character'Val (16#89#) & "ditor"))
              = "wwrr", "a UTF-16 title");
      Assert (Shown (Data, 4, Options => Users (OC.Individual, "alice")) = "wwwr", "names match exactly");
      Assert (Shown (Data, 4, Options => Users (OC.Individual, "Alice", OC.Organisation, "ACME")) = "rrwr",
              "two identifications");
   end User;

   ------------------------------------------------------------------
   --  D34-06 language

   function Language_File return Byte_Array is
     (File ("<< /OCGs [10 0 R 11 0 R 12 0 R 13 0 R 14 0 R] /D << /AS ["
            & "<< /Event /View /Category [/Language] /OCGs [10 0 R 11 0 R 12 0 R 13 0 R] >>"
            & "<< /Event /View /Category [/Language] /OCGs [14 0 R] >>] >> >>", 5,
            [O ("<< /Type /OCG /Name (us) /Usage << /Language << /Lang (en-US) >> >> >>"),
             O ("<< /Type /OCG /Name (gb) /Usage << /Language << /Lang (en-GB) /Preferred /ON >> >> >>"),
             O ("<< /Type /OCG /Name (en) /Usage << /Language << /Lang (en) >> >> >>"),
             O ("<< /Type /OCG /Name (de) /Usage << /Language << /Lang (de-DE) /Preferred /ON >> >> >>"),
             O ("<< /Type /OCG /Name (ca) /Usage << /Language << /Lang (en-CA) /Preferred /ON >> >> >>")]));

   function Language (Tag : String) return R.Render_Options is
     (With_Usage ((OC.Default_Settings with delta Language => OC.To_Text (Tag))));

   procedure Language_Usage (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data : constant Byte_Array := Language_File;
   begin
      Assert (Shown (Data, 5) = "rrrrr", "no language: no recommendation");
      --  The second application has no exact match for en-US, so its preferred partial match is ON.
      Assert (Shown (Data, 5, Options => Language ("en-US")) = "rwwwr", "exact match");
      Assert (Shown (Data, 5, Options => Language ("EN-gb")) = "wrwwr", "exact match ignores case");
      Assert (Shown (Data, 5, Options => Language ("en-AU")) = "wrwwr", "partial matches that are preferred");
      Assert (Shown (Data, 5, Options => Language ("en")) = "wwrwr", "the language alone matches exactly");
      Assert (Shown (Data, 5, Options => Language ("de")) = "wwwrw", "a preferred partial match");
      Assert (Shown (Data, 5, Options => Language ("fr")) = "wwwww", "no match");
   end Language_Usage;

   ------------------------------------------------------------------
   --  D34-07 usage application off; D34-08 only /D's AS; D34-09 categories combine

   procedure Usage_Off (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Off : constant R.Render_Options := With_Usage ((OC.Default_Settings with delta Apply_Usage => False));
   begin
      Assert (Shown (Event_File, 6, Options => Off) = "rrrrrw", "events: the default configuration's states");
      Assert (Shown (Event_File, 6, Intent => DL.Print, Options => Off) = "rrrrrw", "printing: the same");
      Assert (Shown (Zoom_File, 3, 144.0, Options => Off) = "rrw", "zoom not applied");
      Assert (Shown (User_File, 4, Options => With_Usage ((OC.Default_Settings with delta Apply_Usage => False,
                                                            Users => [1 => (OC.Individual, OC.To_Text ("Bob")),
                                                                      others => (others => <>)]))) = "rrrr",
              "user not applied");
   end Usage_Off;

   procedure Configurations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data : constant Byte_Array :=
        File ("<< /OCGs [10 0 R 11 0 R] /D << /AS [<< /Event /View /Category [/View] /OCGs [11 0 R] >>] >>"
              & " /Configs [<< /Name (alt) /AS [<< /Event /View /Category [/View] /OCGs [10 0 R 11 0 R] >>]"
              & " /OFF [11 0 R] >>] >>", 2,
              [O ("<< /Type /OCG /Name (a) /Usage << /View << /ViewState /OFF >> >> >>"),
               O ("<< /Type /OCG /Name (b) /Usage << /View << /ViewState /OFF >> >> >>")]);
   begin
      Assert (Shown (Data, 2) = "rw", "only the default configuration's AS applies");
   end Configurations;

   procedure Combined (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      --  10: Zoom ON and View OFF in one application: OFF. 11: Zoom ON in one, ViewState ON in another,
      --  initially OFF: ON. 12: listed with a category it has no entry for, initially OFF: unchanged.
      --  13: in two applications, one of them OFF: OFF. 14: a category name that is not one: ignored.
      Data : constant Byte_Array :=
        File ("<< /OCGs [10 0 R 11 0 R 12 0 R 13 0 R 14 0 R] /D << /OFF [11 0 R 12 0 R] /AS ["
              & "<< /Event /View /Category [/Zoom /View] /OCGs [10 0 R 12 0 R] >>"
              & "<< /Event /View /Category [/Zoom] /OCGs [11 0 R 13 0 R] >>"
              & "<< /Event /View /Category [/View] /OCGs [11 0 R 13 0 R] >>"
              & "<< /Event /View /Category [/CreatorInfo /PageElement] /OCGs [14 0 R] >>"
              & "<< /Event /Unknown /Category [/View] /OCGs [14 0 R] >>] >> >>", 5,
              [O ("<< /Type /OCG /Usage << /Zoom << /min 0 >> /View << /ViewState /OFF >> >> >>"),
               O ("<< /Type /OCG /Usage << /Zoom << /max 100 >> /View << /ViewState /ON >> >> >>"),
               O ("<< /Type /OCG /Usage << /Print << /PrintState /ON >> >> >>"),
               O ("<< /Type /OCG /Usage << /Zoom << /min 0 >> /View << /ViewState /OFF >> >> >>"),
               O ("<< /Type /OCG /Usage << /View << /ViewState /OFF >> /PageElement << /Subtype /HF >> >> >>")]);
   begin
      Assert (Shown (Data, 5) = "wrwwr", "combined recommendations: " & Shown (Data, 5));
   end Combined;

   ------------------------------------------------------------------
   --  D34-10 extraction, forms, images, annotations, nesting and visitors follow the settings

   type Shown_Counter is new DL.Visitor with record
      Settings : OC.Usage_Settings;
      Painted  : Natural := 0;
      Shown    : Natural := 0;
   end record;

   overriding procedure Visit_Command
     (Self : in out Shown_Counter; List : DL.Display_List'Class; Index : Positive; Item : DC.Command);

   overriding procedure Visit_Command
     (Self : in out Shown_Counter; List : DL.Display_List'Class; Index : Positive; Item : DC.Command)
   is
      pragma Unreferenced (Index);
   begin
      if Item.Kind = DC.Fill_Path then
         Self.Painted := Self.Painted + 1;
         if DL.Is_Shown (DL.Display_List (List), Item, Self.Settings) then
            Self.Shown := Self.Shown + 1;
         end if;
      end if;
   end Visit_Command;

   procedure Followers (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Font : constant String := "/Font << /F1 30 0 R >>";
      --  Groups 10 V (ViewState OFF), 11 P (PrintState OFF), 12 Z (Zoom min 1.5); text "A" in V, "B" in P;
      --  a form in Z (square 1), an image in Z (square 2), V nested in Z (square 3), an annotation in V
      --  (square 4).
      Content : constant String :=
        "/OC /T1 BDC BT 3 Tr /F1 10 Tf 10 20 Td (A) Tj ET EMC /OC /T2 BDC BT 3 Tr /F1 10 Tf 30 20 Td (B) Tj ET EMC"
        & " /Fm Do q 10 0 0 10 25 10 cm /Im Do Q /OC /T3 BDC /OC /T1 BDC" & Square (3) & "EMC EMC";
      Items : Item_List (10 .. 30) := [others => O ("")];
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
      Text     : Pdflib.Text.Extracted_Text;
      Counter  : Shown_Counter;
   begin
      Items (10) := O ("<< /Type /OCG /Name (V) /Usage << /View << /ViewState /OFF >> >> >>");
      Items (11) := O ("<< /Type /OCG /Name (P) /Usage << /Print << /PrintState /OFF >> >> >>");
      Items (12) := O ("<< /Type /OCG /Name (Z) /Usage << /Zoom << /min 1.5 >> >> >>");
      Items (13) := S ("/Type /XObject /Subtype /Form /BBox [0 0 100 30] /OC 12 0 R", Square (1));
      Items (14) := S ("/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceRGB"
                       & " /OC 12 0 R", [Character'Val (255), Character'Val (0), Character'Val (0)]);
      Items (15) := O ("<< /Type /Annot /Subtype /Square /Rect [65 10 75 20] /OC 10 0 R /AP << /N 16 0 R >> >>");
      Items (16) := S ("/Type /XObject /Subtype /Form /BBox [0 0 10 10]", "1 0 0 rg 0 0 10 10 re f");
      Items (30) := O ("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>");
      declare
         Base : constant String :=
           "<< /OCGs [10 0 R 11 0 R 12 0 R] /D << /AS [<< /Event /View /Category [/View /Zoom] /OCGs [10 0 R 12 0 R]"
           & " >> << /Event /Print /Category [/Print] /OCGs [11 0 R] >>] >> >>";
         Data : constant Byte_Array := File (Base, 3, Items, Content => Content, Width => 90,
                                             Page_Res => Font & " /XObject << /Fm 13 0 R /Im 14 0 R >>",
                                             Page_Extra => "/Annots [15 0 R]");
         Doc  : Documents.Document;
      begin
         Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
         Assert (Result = Success, "open " & Result'Image);
         DL.Build (List, Doc, 1, Messages, Result);
         Assert (Result = Success, "build " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
      end;
      Pdflib.Text.Extract (List, Text, Messages, Result);
      Assert (Result = Success and then Pdflib.Text.Text (Text) = "B", "view: only B");
      Pdflib.Text.Extract (List, Text, Messages, Result,
                           (Pdflib.Text.Default_Options with delta Optional_Content => For_Event (OC.Print)));
      Assert (Result = Success and then Pdflib.Text.Text (Text) = "A", "print: only A");
      Assert (Rendered (List, 4, 72.0) = "wwww", "zoom 1: form, image, nested content and annotation hidden");
      Assert (Rendered (List, 4, 144.0) = "rrww", "zoom 2: form and image shown, V hides the rest");
      Assert (Rendered (List, 4, 144.0, With_Usage (For_Event (OC.Print))) = "rrrr", "print: no View usage");
      Counter.Settings := OC.Default_Settings;
      DL.Visit (List, Counter);
      Assert (Counter.Painted >= 2 and then Counter.Shown = 0, "visitor, zoom 1:" & Counter.Shown'Image);
      Counter := (DL.Visitor with Settings => For_Event (OC.Print), Painted => 0, Shown => 0);
      DL.Visit (List, Counter);
      Assert (Counter.Shown = Counter.Painted, "visitor, print:" & Counter.Shown'Image & Counter.Painted'Image);
      Pdflib.Text.Extract (List, Text, Messages, Result,
                           (Pdflib.Text.Default_Options with delta
                              Optional_Content => (OC.Default_Settings with delta Zoom => -0.5)));
      Assert (Result = Invalid_Argument, "extraction with a negative zoom");
   end Followers;

   ------------------------------------------------------------------
   --  D69-01 the layer list; D69-02 the user's layer choices

   --  The layers of Data, and the call's status.
   procedure List_Of (Data : Byte_Array; Layers : out Pdflib.Layers.Layer_List; Result : out Status) is
      Doc      : Documents.Document;
      Messages : Diagnostics.Diagnostic_List;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
      Pdflib.Layers.Get_Layers (Doc, Layers, Messages, Result);
   end List_Of;

   --  An entry as "<id>:<name>:<level>:<on/off><L when locked><radio group>".
   function Image (Info : Pdflib.Layers.Layer_Info) return String is
     (Info.Layer'Image & ":"
      & Ada.Strings.Unbounded.To_String
          (Ada.Strings.Unbounded.To_Unbounded_String
             (String'([for C of Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String (Info.Name)
                       => Character'Val (Wide_Wide_Character'Pos (C))])))
      & ":" & Info.Level'Image & ":" & (if Info.Initially_On then "on" else "off")
      & (if Info.Locked then "L" else "") & Info.Radio_Group'Image);

   --  All entries, separated by "|".
   function Image (List : Pdflib.Layers.Layer_List) return String is
      Text : Unbounded_String;
   begin
      for K in 1 .. List.Length loop
         Append (Text, (if K > 1 then "|" else "") & Image (List.Element (K)));
      end loop;
      return To_String (Text);
   end Image;

   procedure Layer_List (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Groups : constant Item_List :=
        [O ("<< /Type /OCG /Name (A) >>"), O ("<< /Type /OCG /Name (B) >>"),
         O ("<< /Type /OCG /Name (C) >>"), O ("<< /Type /OCG /Name (D) >>")];
      All_Of : constant String := "/OCGs [10 0 R 11 0 R 12 0 R 13 0 R] ";
      List   : Pdflib.Layers.Layer_List;
      Result : Status;
      Deep   : Unbounded_String;
   begin
      List_Of (File ("<< " & All_Of & "/D << /OFF [11 0 R] /Locked [12 0 R] /RBGroups [[12 0 R 13 0 R]]"
                     & " /Order [10 0 R [11 0 R] [(Maps) 12 0 R 13 0 R]] >> >>", 4, Groups), List, Result);
      Assert (Result = Success, "order: " & Result'Image);
      Assert (Image (List) = " 10:A: 0:on 0| 11:B: 1:off 0| 0:Maps: 0:on 0| 12:C: 1:onL 1| 13:D: 1:on 1",
              "order: " & Image (List));
      List_Of (File ("<< " & All_Of & "/D << /BaseState /OFF /ON [13 0 R] /Order [13 0 R 99 0 R] >> >>",
                     4, Groups), List, Result);
      Assert (Result = Success and then Image (List) = " 13:D: 0:on 0",
              "only the groups /Order lists, and only groups of /OCGs: " & Image (List));
      List_Of (File ("<< " & All_Of & "/D << /BaseState /OFF >> >>", 4, Groups), List, Result);
      Assert (Result = Success and then Image (List) = " 10:A: 0:off 0| 11:B: 0:off 0| 12:C: 0:off 0| 13:D: 0:off 0",
              "no /Order: every group of /OCGs: " & Image (List));
      for K in 1 .. Pdflib.Layers.Max_Order_Depth + 1 loop
         Append (Deep, "[");
      end loop;
      Append (Deep, "10 0 R");
      for K in 1 .. Pdflib.Layers.Max_Order_Depth + 1 loop
         Append (Deep, "]");
      end loop;
      List_Of (File ("<< " & All_Of & "/D << /Order " & To_String (Deep) & " >> >>", 4, Groups), List, Result);
      Assert (Result = Invalid_Document, "an /Order nested too deep: " & Result'Image);
      List_Of (File ("<< " & All_Of & "/D 5 >>", 4, Groups), List, Result);
      Assert (Result = Invalid_Document, "a /D that is no dictionary: " & Result'Image);
   end Layer_List;

   procedure Layer_Choices (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data    : constant Byte_Array := Event_File;
      Choices : OC.Layer_Choices := OC.No_Layer_Choices;
   begin
      Assert (Shown (Data, 6, Layers => Choices) = "wrrrrw", "no choices: the document's states");
      Choices (1) := (10, True);    --  hidden by its View usage: the choice wins
      Choices (2) := (15, True);    --  OFF in /D
      Choices (3) := (11, False);
      Choices (4) := (99, False);   --  no group of the document: ignored
      Assert (Shown (Data, 6, Layers => Choices) = "rwrrrr", "choices: " & Shown (Data, 6, Layers => Choices));
      Choices (5) := (15, False);   --  the later choice of a group wins
      Assert (Shown (Data, 6, Layers => Choices) = "rwrrrw", "a later choice: " & Shown (Data, 6, Layers => Choices));
      Assert (Shown (Data, 6, Intent => DL.Print, Layers => Choices) = "rwrwrw",
              "printing: chosen groups keep their choice, X its Print usage "
              & Shown (Data, 6, Intent => DL.Print, Layers => Choices));
   end Layer_Choices;

   --  The copy writer's layer choices (D72): a copy without choices shows what the source shows with them.
   procedure Copied_Choices (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data    : constant Byte_Array := Event_File;
      Choices : OC.Layer_Choices := OC.No_Layer_Choices;
      Doc     : Documents.Document;
      Result  : Status;
      Copy    : Ada.Strings.Unbounded.Unbounded_String;
      procedure Collect (Part : Byte_Array) is
      begin
         for B of Part loop
            Ada.Strings.Unbounded.Append (Copy, Character'Val (B));
         end loop;
      end Collect;
   begin
      Choices (1) := (10, True);    --  hidden by its View usage
      Choices (2) := (15, True);    --  OFF in /D
      Choices (3) := (11, False);
      Choices (4) := (99, False);   --  no group of the document: ignored
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
      Pdflib.Annotation_Copies.Write
        (Doc, Pdflib.Annotation_Copies.Markup_Vectors.Empty_Vector, Pdflib.Annotation_Copies.Fill_Vectors.Empty_Vector,
         Pdflib.Annotation_Copies.Edit_Vectors.Empty_Vector, Collect'Access, Result, Layers => Choices);
      Assert (Result = Success, "a copy with layer choices: " & Result'Image);
      declare
         Text : constant String := Ada.Strings.Unbounded.To_String (Copy);
         Bytes : constant Byte_Array := [for C of Text => Byte (Character'Pos (C))];
      begin
         Assert (Bytes (1 .. Data'Length) = Data, "the source's bytes come first, unchanged");
         for Intent in DL.Render_Intent loop
            Assert (Shown (Bytes, 6, Intent => Intent) = Shown (Data, 6, Intent => Intent, Layers => Choices),
                    Intent'Image & ": the copy " & Shown (Bytes, 6, Intent => Intent) & ", the source with the choices "
                    & Shown (Data, 6, Intent => Intent, Layers => Choices));
         end loop;
      end;
      Received_Nothing :
      declare
         function Plain return Byte_Array is
            W : Writer.Writer;
         begin
            W.Header;
            W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
            W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
            W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 20 20] >>");
            W.Classic_Xref ("<< /Size 4 /Root 1 0 R >>");
            return W.Bytes;
         end Plain;
         Other : Documents.Document;
      begin
         --  A document without layers keeps none; the copy is still written.
         Documents.Open_Memory (Other, Plain, Limits.Default_Profile, Result);
         Copy := Ada.Strings.Unbounded.Null_Unbounded_String;
         Pdflib.Annotation_Copies.Write
           (Other, Pdflib.Annotation_Copies.Markup_Vectors.Empty_Vector,
            Pdflib.Annotation_Copies.Fill_Vectors.Empty_Vector, Pdflib.Annotation_Copies.Edit_Vectors.Empty_Vector,
            Collect'Access, Result, Layers => Choices);
         Assert (Result = Success and then Ada.Strings.Fixed.Index (Ada.Strings.Unbounded.To_String (Copy),
                                                                    "/OCProperties") = 0,
                 "no layers, none added: " & Result'Image);
      end Received_Nothing;
   end Copied_Choices;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Expressions'Access,
                        "D34-01 visibility expressions And, Or, Not, nested, over OCGs and P, null and missing groups");
      Register_Routine (T, Expression_Bounds'Access,
                        "D34-02 malformed expressions, reference cycles and the nesting bound, both modes");
      Register_Routine (T, Events'Access, "D34-03 View, Print and Export categories for each event");
      Register_Routine (T, Zoom'Access, "D34-04 zoom from the render scale at several scales, explicit and per tile");
      Register_Routine (T, User'Access, "D34-05 user names by kind");
      Register_Routine (T, Language_Usage'Access, "D34-06 language: exact, preferred partial, per application");
      Register_Routine (T, Usage_Off'Access, "D34-07 Apply_Usage False keeps the default configuration's states");
      Register_Routine (T, Configurations'Access, "D34-08 only the default configuration's AS applies");
      Register_Routine (T, Combined'Access, "D34-09 categories and applications combine: ON only when all are ON");
      Register_Routine (T, Followers'Access,
                        "D34-10 extraction, forms, images, nesting and visitors follow the usage settings");
      Register_Routine (T, Layer_List'Access,
                        "D69-01 the layer list: /Order nesting and labels, states, /Locked, /RBGroups, limits");
      Register_Routine (T, Layer_Choices'Access,
                        "D69-02 the user's layer choices replace /D and usage application; the later one wins");
      Register_Routine (T, Copied_Choices'Access,
                        "D72-01 a copy with layer choices shows, viewed and printed, what the source shows with them");
   end Register_Tests;

end Pdflib.Testing.Test_Optional_Content;
