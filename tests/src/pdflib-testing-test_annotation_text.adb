with Ada.Strings.Unbounded;
with Ada.Strings.Wide_Wide_Fixed;
with Ada.Strings.Wide_Wide_Unbounded;
with AUnit.Assertions;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Internal.Appearance_Text;
with Pdflib.Limits;
with Pdflib.Rendering;
with Pdflib.Testing.Font_Files;
with Pdflib.Testing.Writer;
with Pdflib.Text;

package body Pdflib.Testing.Test_Annotation_Text is
   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Ada.Strings.Wide_Wide_Unbounded;
   use type Pdflib.Byte;

   package DL renames Pdflib.Display_Lists;
   package R renames Pdflib.Rendering;
   package FF renames Pdflib.Testing.Font_Files;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P12 text, icon, stamp and field appearances drawn from entries (D21)");
   end Name;

   ------------------------------------------------------------------
   --  Helpers

   type Text_List is array (Positive range <>) of Unbounded_String;

   function "+" (Item : String) return Unbounded_String renames To_Unbounded_String;

   No_Extra : FF.Extra_List renames FF.No_Extra;

   --  A 200 x 100 page whose annotations Annots are objects 10, 11, ...;
   --  Form is the catalog's /AcroForm (none when ""), Extra more objects.
   function Page (Annots : Text_List; Form : String := ""; Extra : FF.Extra_List := No_Extra) return Byte_Array is
      W    : Writer.Writer;
      List : Unbounded_String;
      Size : Positive := 10 + Annots'Length;
   begin
      for K in Annots'Range loop
         Append (List, Natural'Image (9 + K) & " 0 R");
      end loop;
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R" & (if Form'Length > 0 then " /AcroForm " & Form else "") & " >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] /Annots [" & To_String (List) & " ] >>");
      for K in Annots'Range loop
         W.Object (9 + K, "<< /Type /Annot /F 4 " & To_String (Annots (K)) & " >>");
      end loop;
      for E of Extra loop
         if E.Is_Stream then
            W.Stream (E.Number, To_String (E.Dict), To_String (E.Data));
         else
            W.Object (E.Number, To_String (E.Dict));
         end if;
         Size := Positive'Max (Size, E.Number + 1);
      end loop;
      W.Classic_Xref ("<< /Size" & Size'Image & " /Root 1 0 R >>");
      return W.Bytes;
   end Page;

   function One (Annot : String; Form : String := ""; Extra : FF.Extra_List := No_Extra) return Byte_Array is
     (Page ([1 => +Annot], Form, Extra));

   procedure Build
     (Data     : Byte_Array;
      List     : in out DL.Display_List;
      Messages : in out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Mode     : DL.Build_Mode := DL.Strict;
      Fonts    : Boolean := True)
   is
      Doc : Documents.Document;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
      Assert (Result = Success, "open: " & Result'Image);
      if Fonts then
         Documents.Set_Standard_Font_Directory (Doc, FF.Fonts_Dir, Result);
         Assert (Result = Success, "font directory: " & Result'Image);
      end if;
      DL.Build (List, Doc, 1, Messages, Result, Mode);
   end Build;

   --  The last page drawn, its extracted text and its build diagnostics.
   Surface   : R.Surface;
   Page_Text : Unbounded_Wide_Wide_String;
   Notes     : Diagnostics.Diagnostic_List;

   procedure Draw (Data : Byte_Array; Label : String; Mode : DL.Build_Mode := DL.Strict;
                   Expected : Status := Success; Fonts : Boolean := True)
   is
      List      : DL.Display_List;
      Messages  : Diagnostics.Diagnostic_List;
      Result    : Status;
      Extracted : Pdflib.Text.Extracted_Text;
   begin
      Build (Data, List, Notes, Result, Mode, Fonts);
      Assert (Result = Expected, Label & " build: " & Result'Image & " " & Notes.Primary_Failure.Id'Image);
      R.Render (List, 72.0, Surface, Messages, Result);
      Assert (Result = (if Expected = Incomplete_Rendering then Incomplete_Rendering else Success),
              Label & " render: " & Result'Image);
      Pdflib.Text.Extract (List, Extracted, Messages, Result);
      Page_Text := To_Unbounded_Wide_Wide_String (Pdflib.Text.Text (Extracted));
   end Draw;

   procedure Expect (Data : Byte_Array; Expected : Status; Id : Diagnostics.Code; Label : String;
                     Mode : DL.Build_Mode := DL.Strict; Fonts : Boolean := True)
   is
      List     : DL.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result   : Status;
   begin
      Build (Data, List, Messages, Result, Mode, Fonts);
      Assert (Result = Expected, Label & ": " & Result'Image & " " & Messages.Primary_Failure.Id'Image);
      Assert (Messages.Contains (Id), Label & ": diagnostic " & Id'Image);
   end Expect;

   function Has (Part : Wide_Wide_String) return Boolean is
     (Ada.Strings.Wide_Wide_Fixed.Index (To_Wide_Wide_String (Page_Text), Part) > 0);

   type Colour is record
      R, G, B : Natural;
   end record;

   Red   : constant Colour := (255, 0, 0);
   Green : constant Colour := (0, 255, 0);
   Blue  : constant Colour := (0, 0, 255);
   Black : constant Colour := (0, 0, 0);
   White : constant Colour := (255, 255, 255);

   --  Whether the pixel at canonical (X, Y) is within 40 of Expected in each channel.
   function Is_At (X, Y : Natural; Expected : Colour) return Boolean is
      P : constant R.Pixel_Value := R.Pixel (Surface, X, 99 - Y);
   begin
      return abs (Natural (P.R) - Expected.R) <= 40 and then abs (Natural (P.G) - Expected.G) <= 40
        and then abs (Natural (P.B) - Expected.B) <= 40;
   end Is_At;

   --  Pixels of Expected in canonical X1 .. X2, Y1 .. Y2.
   function Count (X1, Y1, X2, Y2 : Natural; Expected : Colour) return Natural is
      N : Natural := 0;
   begin
      for Y in Y1 .. Y2 loop
         for X in X1 .. X2 loop
            if Is_At (X, Y, Expected) then
               N := N + 1;
            end if;
         end loop;
      end loop;
      return N;
   end Count;

   --  Pixels that are not white in canonical X1 .. X2, Y1 .. Y2.
   function Ink (X1, Y1, X2, Y2 : Natural) return Natural is
      N : Natural := 0;
   begin
      for Y in Y1 .. Y2 loop
         for X in X1 .. X2 loop
            declare
               P : constant R.Pixel_Value := R.Pixel (Surface, X, 99 - Y);
            begin
               if P.R < 250 or else P.G < 250 or else P.B < 250 then
                  N := N + 1;
               end if;
            end;
         end loop;
      end loop;
      return N;
   end Ink;

   procedure Check (X, Y : Natural; Expected : Colour; Label : String) is
      P : constant R.Pixel_Value := R.Pixel (Surface, X, 99 - Y);
   begin
      Assert (Is_At (X, Y, Expected), Label & " at" & X'Image & Y'Image & ":" & P.R'Image & P.G'Image & P.B'Image);
   end Check;

   ------------------------------------------------------------------
   --  P12-02 text and icon annotations

   procedure Free_Text (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Box : constant String := "/Subtype /FreeText /Rect [10 10 190 90] /BS << /W 0 >> /C [0 0 1]";
   begin
      --  /C is the background; DA font, size and colour; left aligned at the top by default.
      Draw (One (Box & " /DA (/Helv 20 Tf 1 0 0 rg) /Contents (Hi)"), "free text");
      Check (150, 20, Blue, "the /C background");
      Assert (Count (12, 60, 40, 88, Red) > 0, "text at the upper left in the DA colour");
      Assert (Count (60, 12, 188, 88, Red) = 0, "nothing else");
      Assert (Has ("Hi"), "the text is extracted");
      Draw (One (Box & " /DA (/Helv 20 Tf 1 0 0 rg) /Contents (Hi) /Q 2"), "right");
      Assert (Count (150, 60, 188, 88, Red) > 0 and then Count (12, 12, 140, 88, Red) = 0, "Q 2 aligns right");
      Draw (One (Box & " /DA (/Helv 20 Tf 1 0 0 rg) /Contents (Hi) /Q 1"), "centre");
      Assert (Count (85, 60, 115, 88, Red) > 0 and then Count (12, 12, 75, 88, Red) = 0
              and then Count (125, 12, 188, 88, Red) = 0, "Q 1 centres");
      --  Lines wrap at word boundaries.
      Draw (One ("/Subtype /FreeText /Rect [10 10 110 90] /BS << /W 0 >> /DA (/Helv 20 Tf 1 0 0 rg)"
                 & " /Contents (Hello world again)"), "wrapping");
      Assert (Count (65, 70, 108, 88, Red) = 0, "the first line holds one word");
      Assert (Count (12, 45, 108, 63, Red) > 0 and then Count (12, 22, 108, 40, Red) > 0, "three lines");
      Assert (Has ("Hello") and then Has ("world") and then Has ("again"), "every word extracted");
      --  Clipped to the rectangle.
      Draw (One ("/Subtype /FreeText /Rect [10 10 60 60] /BS << /W 0 >> /DA (/Helv 80 Tf 1 0 0 rg) /Contents (WWW)"),
            "clipping");
      Assert (Count (10, 10, 60, 60, Red) > 0, "large text inside");
      Assert (Count (61, 0, 199, 99, Red) = 0 and then Count (0, 61, 60, 99, Red) = 0, "clipped to the rectangle");
      --  Size 0 shrinks the text until it fits.
      Draw (One ("/Subtype /FreeText /Rect [10 10 110 50] /BS << /W 0 >> /DA (/Helv 0 Tf 1 0 0 rg)"
                 & " /Contents (one two three four five six seven eight nine ten eleven twelve)"), "auto size");
      Assert (Has ("one") and then Has ("twelve"), "automatic size fits every line");
      Assert (Count (111, 0, 199, 99, Red) = 0 and then Count (0, 51, 199, 99, Red) = 0, "inside the box");
      --  The border is drawn in the DA colour; RD insets it.
      Draw (One ("/Subtype /FreeText /Rect [10 10 190 90] /BS << /W 2 >> /DA (/Helv 12 Tf 1 0 0 rg)"
                 & " /Contents (x)"), "border");
      Check (11, 50, Red, "border in the DA colour");
      Draw (One ("/Subtype /FreeText /Rect [10 10 190 90] /RD [10 10 10 10] /BS << /W 2 >> /DA (/Helv 12 Tf 1 0 0 rg)"
                 & " /C [0 0 1] /Contents (x)"), "RD");
      Check (15, 50, White, "RD leaves the margin");
      Check (21, 50, Red, "RD insets the border");
      Check (100, 50, Blue, "and the background");
      --  Rich text gives its character data when there is no Contents.
      Draw (One (Box & " /DA (/Helv 12 Tf 1 0 0 rg) /RC (<?xml version=""1.0""?><body xmlns=""x""><p>Rich &amp;"
                 & " <b>plain</b></p></body>)"), "rich text");
      Assert (Has ("Rich & plain") and then not Has ("body"), "markup stripped");
      --  Callout lines in the DA colour.
      Draw (One ("/Subtype /FreeText /Rect [100 50 190 90] /IT /FreeTextCallout /CL [20 20 60 30 100 60]"
                 & " /LE /ClosedArrow /BS << /W 2 >> /DA (/Helv 12 Tf 1 0 0 rg) /Contents (x)"), "callout");
      Check (80, 45, Red, "the callout's second segment");
      Check (40, 25, Red, "its first segment");
      Assert (Count (15, 15, 25, 25, Red) > 4, "its closed arrow ending");
      --  A character the font cannot encode becomes '?', with a warning.
      Draw (One (Box & " /DA (/Helv 12 Tf 1 0 0 rg) /Contents <FEFF004126030042>"), "unencodable");
      Assert (Has ("A?B"), "shown as '?'");
      Assert (Notes.Contains (Diagnostics.Glyph_Missing), "reported");
      --  The /DR font of the form is used; else the standard 14 font of the name (a substitute).
      Draw (One (Box & " /DA (/F0 12 Tf 1 0 0 rg) /Contents (AB)", Form => "<< /DR << /Font << /F0 5 0 R >> >> >>",
                 Extra => FF.TrueType_Objects), "DR font");
      Assert (Has ("AB") and then not Notes.Flags (Diagnostics.Font_Substituted), "the embedded /DR font");
      Draw (One (Box & " /DA (/Helv 12 Tf 1 0 0 rg) /Contents (AB)"), "standard font");
      Assert (Has ("AB") and then Notes.Flags (Diagnostics.Font_Substituted), "Helv: Helvetica's substitute");
      --  Refused: Type0 /DR fonts and malformed DA strings.
      Expect (One (Box & " /DA (/F0 12 Tf) /Contents (AB)", Form => "<< /DR << /Font << /F0 5 0 R >> >> >>",
                   Extra => FF.CID_Objects), Unsupported_Feature, Diagnostics.Annotation_Appearance_Missing,
              "a Type0 /DR font");
      Expect (One (Box & " /DA (/Helv 12 Tf [1] 0 rg) /Contents (AB)"), Success, Diagnostics.Object_Malformed,
              "a malformed DA");
      --  Without a standard font directory: Strict fails, Best_Effort omits the text.
      Expect (One (Box & " /DA (/Helv 12 Tf 1 0 0 rg) /Contents (AB)"), Unsupported_Feature,
              Diagnostics.Font_Unsupported, "no font directory", Fonts => False);
      Draw (One (Box & " /DA (/Helv 12 Tf 1 0 0 rg) /Contents (AB)"), "no font directory, best effort",
            Mode => DL.Best_Effort, Expected => Incomplete_Rendering, Fonts => False);
      Assert (Count (12, 12, 188, 88, Red) = 0, "no text drawn without a font");
   end Free_Text;

   procedure Captions_Icons_Stamps (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Note_Bytes : Byte_Array (1 .. 200 * 100 * 4);
   begin
      --  Line captions: inline, interrupting the line, or on top of it.
      Draw (One ("/Subtype /Line /Rect [0 0 200 100] /L [10 50 190 50] /BS << /W 2 >> /C [0 0 1] /Cap true"
                 & " /Contents (Cap)"),
            "inline caption");
      Check (20, 50, Blue, "the line");
      Assert (Has ("Cap"), "caption extracted");
      Assert (Count (90, 47, 110, 54, Blue) > 0 and then Count (90, 56, 110, 70, Blue) = 0, "inline on the line");
      Check (89, 52, White, "the line is interrupted");
      Draw (One ("/Subtype /Line /Rect [0 0 200 100] /L [10 50 190 50] /BS << /W 2 >> /C [0 0 1] /Cap true /CP /Top"
                 & " /Contents (Cap)"), "top caption");
      Assert (Count (90, 53, 110, 62, Blue) > 0, "the caption above the line");
      Check (100, 50, Blue, "the line is whole");
      --  Text annotations: a 20 x 20 icon at the upper left, filled with /C.
      Draw (One ("/Subtype /Text /Rect [10 10 90 90] /C [1 0 0]"), "note");
      Check (16, 85, Red, "the note icon filled with /C");
      Assert (Ink (31, 0, 199, 99) = 0 and then Ink (0, 0, 199, 69) = 0, "only the 20 x 20 icon");
      Note_Bytes := R.Bytes (Surface);
      Draw (One ("/Subtype /Text /Rect [10 10 90 90] /C [1 0 0] /Name /Bogus"), "unknown icon");
      Assert (R.Bytes (Surface) = Note_Bytes, "unknown names draw the Note icon");
      for Name of Text_List'[+"Comment", +"Key", +"Help", +"NewParagraph", +"Paragraph", +"Insert"] loop
         Draw (One ("/Subtype /Text /Rect [10 10 90 90] /C [1 0 0] /Name /" & To_String (Name)), To_String (Name));
         Assert (R.Bytes (Surface) /= Note_Bytes and then Count (10, 70, 30, 90, Red) > 0,
                 To_String (Name) & " has its own icon");
      end loop;
      Draw (One ("/Subtype /Text /Rect [10 10 90 90]"), "default colour");
      Check (16, 85, White, "white without /C");
      Assert (Count (10, 70, 30, 90, Black) > 0, "black outline");
      Draw (One ("/Subtype /Text /Rect [10 10 20 20] /C [1 0 0]"), "small rectangle");
      Assert (Ink (0, 21, 199, 99) = 0 and then Ink (21, 0, 199, 99) = 0 and then Ink (10, 10, 20, 20) > 0,
              "scaled into a smaller rectangle");
      --  Caret, FileAttachment and Sound.
      Draw (One ("/Subtype /Caret /Rect [10 10 50 50] /C [0 0 1]"), "caret");
      Check (25, 30, Blue, "caret");
      Check (30, 14, White, "caret notch");
      Draw (One ("/Subtype /FileAttachment /Rect [10 10 90 90]"), "push pin");
      Check (20, 87, Black, "push pin head, black by default");
      Note_Bytes := R.Bytes (Surface);
      Draw (One ("/Subtype /FileAttachment /Rect [10 10 90 90] /Name /Paperclip /C [0 1 0]"), "paperclip");
      Assert (R.Bytes (Surface) /= Note_Bytes and then Count (10, 70, 30, 90, Green) > 0, "paperclip in /C");
      Draw (One ("/Subtype /Sound /Rect [10 10 90 90]"), "speaker");
      Check (14, 80, Black, "speaker");
      Draw (One ("/Subtype /Sound /Rect [10 10 90 90] /C []"), "transparent sound");
      Assert (Ink (0, 0, 199, 99) = 0, "an empty /C draws nothing");
      --  Stamps: a framed label in the colour of its name.
      Draw (One ("/Subtype /Stamp /Rect [10 10 190 90] /Name /Approved"), "approved");
      Check (12, 50, (0, 128, 0), "green frame");
      Assert (Has ("APPROVED"), "label");
      Assert (Count (30, 20, 170, 80, (0, 128, 0)) > 0, "label in the frame colour");
      Draw (One ("/Subtype /Stamp /Rect [10 10 190 90] /Name /NotApproved"), "not approved");
      Check (12, 50, (204, 0, 0), "red frame");
      Assert (Has ("NOT APPROVED"), "words of the name");
      Draw (One ("/Subtype /Stamp /Rect [10 10 190 90] /Name /Bogus"), "unknown stamp");
      Assert (Has ("Bogus") and then Is_At (12, 50, (0, 0, 204)), "unknown names show themselves");
      Draw (One ("/Subtype /Stamp /Rect [10 10 190 90]"), "default stamp");
      Assert (Has ("DRAFT"), "Draft by default");
      --  Still unavailable: Redact.
      Expect (One ("/Subtype /Redact /Rect [10 10 90 90]"), Unsupported_Feature,
              Diagnostics.Annotation_Appearance_Missing, "Redact");
   end Captions_Icons_Stamps;

   ------------------------------------------------------------------
   --  P12-03 form fields

   procedure Fields (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Field : constant String := "/Subtype /Widget /FT /Tx /T (f) /Rect [10 40 190 60] /DA (/Helv 12 Tf 0 0 1 rg)";
      Box   : constant String := "/Subtype /Widget /T (b) /Rect [10 10 50 50]";

      --  Text fields: alignment, multiline, comb, password, automatic size and inherited values.
      procedure Text_Fields is
      begin
         --  Text fields: one line, centred vertically, aligned by Q.
         Draw (One (Field & " /V (Hello)"), "text field");
         Assert (Count (12, 44, 60, 58, Blue) > 0 and then Count (70, 40, 190, 60, Blue) = 0, "left aligned value");
         Assert (Count (12, 40, 60, 42, Blue) = 0 and then Count (12, 57, 60, 60, Blue) = 0, "centred vertically");
         Assert (Has ("Hello"), "the value is extracted");
         Draw (One (Field & " /V (Hello) /Q 2"), "right");
         Assert (Count (140, 40, 188, 60, Blue) > 0 and then Count (12, 40, 130, 60, Blue) = 0, "Q 2");
         Draw (One (Field & " /V (Hello)", Form => "<< /Q 1 >>"), "form Q");
         Assert (Count (85, 40, 115, 60, Blue) > 0 and then Count (12, 40, 75, 60, Blue) = 0, "the form's Q");
         --  Multiline fields wrap; comb fields put one character in each cell.
         Draw (One ("/Subtype /Widget /FT /Tx /Ff 4096 /T (m) /Rect [10 10 110 90] /DA (/Helv 20 Tf 0 0 1 rg)"
                    & " /V (Hello world again)"), "multiline");
         Assert (Count (65, 70, 108, 88, Blue) = 0 and then Count (12, 22, 108, 40, Blue) > 0, "wrapped");
         Draw (One ("/Subtype /Widget /FT /Tx /Ff 16777216 /MaxLen 5 /T (c) /Rect [10 40 110 60]"
                    & " /DA (/Helv 12 Tf 0 0 1 rg) /V (12345)"), "comb");
         for K in 0 .. 4 loop
            Assert (Count (13 + 20 * K, 42, 27 + 20 * K, 58, Blue) > 0, "comb cell" & K'Image);
         end loop;
         --  A password field shows its background, never its value.
         Draw (One ("/Subtype /Widget /FT /Tx /Ff 8192 /T (p) /Rect [10 40 190 60] /DA (/Helv 12 Tf 0 0 1 rg)"
                    & " /V (secret) /MK << /BG [0 1 0] >>"), "password");
         Check (100, 50, Green, "password background");
         Assert (Count (0, 0, 199, 99, Blue) = 0 and then not Has ("secret"), "the password is not drawn");
         --  Size 0 fills the height; background and border; inherited values and the form's DA.
         Draw (One ("/Subtype /Widget /FT /Tx /T (a) /Rect [10 40 190 60] /DA (/Helv 0 Tf 0 0 1 rg) /V (Hi)"
                    & " /MK << /BG [0 1 0] /BC [1 0 0] >>"), "auto size");
         Assert (Count (12, 42, 60, 58, Blue) > 0 and then Count (0, 61, 199, 99, Blue) = 0, "automatic size");
         Check (150, 50, Green, "background");
         Check (10, 50, Red, "border");
         Draw (Page ([1 => +"/Subtype /Widget /Parent 20 0 R /Rect [10 40 190 60]"],
                     Form => "<< /DA (/Helv 12 Tf 0 0 1 rg) >>",
                     Extra => [1 => FF.Obj (20, "<< /FT /Tx /T (parent) /V (Kid) /Kids [10 0 R] >>")]), "inherited");
         Assert (Has ("Kid") and then Count (12, 40, 60, 60, Blue) > 0, "inherited value, the form's DA");
      end Text_Fields;

      --  Choice fields, check boxes, radio buttons, push buttons and the missing font directory.
      procedure Choice_And_Button_Fields is
      begin
         --  Choice fields: a combo box shows its value's option; a list box its options from TI, selected ones
         --  highlighted.
         Draw (One ("/Subtype /Widget /FT /Ch /Ff 131072 /T (c) /Rect [10 40 190 60] /DA (/Helv 12 Tf 0 0 1 rg)"
                    & " /V (b) /Opt [[(a) (Apple)] [(b) (Banana)]]"), "combo");
         Assert (Has ("Banana") and then not Has ("Apple"), "the selected option's text");
         Draw (One ("/Subtype /Widget /FT /Ch /T (l) /Rect [10 10 110 90] /DA (/Helv 12 Tf 0 0 1 rg)"
                    & " /V (Two) /Opt [(One) (Two) (Three)]"), "list");
         Assert (Has ("One") and then Has ("Two") and then Has ("Three"), "every option");
         Check (100, 67, (153, 193, 218), "the selected option is highlighted");
         Check (100, 80, White, "the others are not");
         Draw (One ("/Subtype /Widget /FT /Ch /T (l) /Rect [10 10 110 90] /DA (/Helv 12 Tf 0 0 1 rg)"
                    & " /V (Two) /I [0] /TI 1 /Opt [(One) (Two) (Three)]"), "top index");
         Assert (not Has ("One") and then Has ("Three"), "TI is the first option shown");
         Draw (Page ([1 => +"/Subtype /Widget /Parent 20 0 R /Rect [10 10 110 90]"],
                     Extra => [1 => FF.Obj (20, "<< /FT /Ch /T (l) /Opt [(Uno) (Dos)] /DA (/Helv 12 Tf 0 0 1 rg)"
                                            & " /Kids [10 0 R] >>")]), "inherited options");
         Assert (Has ("Uno") and then Has ("Dos"), "options inherited from the field");
         Check (100, 80, White, "I selects option 0, which is above TI");
         --  Check boxes and radio buttons: the ZapfDingbats mark when on.
         Draw (One (Box & " /FT /Btn /AS /Yes /DA (/ZaDb 0 Tf 0 0 1 rg)"), "check box");
         Assert (Count (12, 12, 48, 48, Blue) > 20, "check mark");
         Note_Mark : declare
            Mark_Bytes : constant Byte_Array := R.Bytes (Surface);
         begin
            Draw (One (Box & " /FT /Btn /AS /Yes /DA (/ZaDb 0 Tf 0 0 1 rg) /MK << /CA (8) >>"), "cross");
            Assert (R.Bytes (Surface) /= Mark_Bytes and then Count (12, 12, 48, 48, Blue) > 20,
                    "MK CA chooses the mark");
         end Note_Mark;
         Draw (One (Box & " /FT /Btn /AS /Off /DA (/ZaDb 0 Tf 0 0 1 rg)"), "check box off");
         Assert (Count (0, 0, 199, 99, Blue) = 0, "no mark when off");
         Draw (One (Box & " /FT /Btn /V /Yes /DA (/ZaDb 0 Tf 0 0 1 rg)"), "check box by value");
         Assert (Count (12, 12, 48, 48, Blue) > 20, "V when there is no AS");
         Draw (One (Box & " /FT /Btn /Ff 32768 /AS /1 /DA (/ZaDb 0 Tf 0 0 1 rg) /MK << /BG [0 1 0] /BC [1 0 0] >>"),
               "radio");
         Check (30, 30, Blue, "the radio dot");
         Check (11, 11, White, "a round radio button");
         Check (30, 45, Green, "round background");
         --  Push buttons: the caption; an icon is not drawn.
         Draw (One (Box & " /FT /Btn /Ff 65536 /DA (/Helv 12 Tf 0 0 1 rg) /MK << /CA (OK) >>"), "push button");
         Assert (Has ("OK") and then Count (12, 12, 48, 48, Blue) > 0, "caption");
         Expect (One (Box & " /FT /Btn /Ff 65536 /MK << /CA (OK) /I 20 0 R >>",
                      Extra => [1 => FF.Str (20, "/Type /XObject /Subtype /Form /BBox [0 0 1 1]", "")]),
                 Unsupported_Feature, Diagnostics.Annotation_Appearance_Missing, "an icon");
         --  Without a standard font directory.
         Expect (One (Field & " /V (Hello)"), Unsupported_Feature, Diagnostics.Font_Unsupported, "no font directory",
                 Fonts => False);
      end Choice_And_Button_Fields;
   begin
      Text_Fields;
      Choice_And_Button_Fields;
   end Fields;

   ------------------------------------------------------------------
   --  P12-02 unusual and malformed entries of drawn appearances

   --  Draws Data and checks that the page stays blank without a malformation warning.
   procedure Blank (Data : Byte_Array; Label : String) is
   begin
      Draw (Data, Label);
      Assert (Ink (0, 0, 199, 99) = 0, Label & ": nothing is drawn");
      Assert (not Notes.Contains (Diagnostics.Object_Malformed), Label & ": not malformed");
   end Blank;

   procedure Malformed (Data : Byte_Array; Label : String) is
   begin
      Expect (Data, Success, Diagnostics.Object_Malformed, Label);
   end Malformed;

   procedure Entries (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Square : constant String := "/Subtype /Square /Rect [10 10 190 90] /IC [0 0 1] ";
      Link   : constant String := "/Subtype /Link /Rect [10 10 190 90] /C [1 0 0] ";
      Line   : constant String := "/Subtype /Line /Rect [0 0 200 100] /L [20 50 180 50] /BS << /W 2 >> ";
      Red_Line : constant String := Line & "/C [1 0 0] ";
      Free   : constant String := "/Subtype /FreeText /Rect [10 10 190 90] /BS << /W 0 >> ";
      Callout : constant String := "/Subtype /FreeText /Rect [10 10 190 90] /BS << /W 1 >> ";
      Solid  : Natural;
   begin
      --  Malformed colours, borders, rectangle differences and line endings: nothing drawn, a warning.
      Malformed (One (Square & "/C 5"), "a colour that is not an array");
      Malformed (One (Square & "/C [1 0]"), "a colour of two components");
      Malformed (One (Square & "/BS << /S /D /D [-1 2] >>"), "a negative dash");
      Malformed (One (Square & "/BS << /S 5 >>"), "a style that is not a name");
      Malformed (One (Square & "/BS 5"), "a border style that is not a dictionary");
      Malformed (One (Square & "/Border [0 0]"), "a short /Border");
      Malformed (One (Square & "/BS << /W -1 >>"), "a negative width");
      Malformed (One (Square & "/RD [-1 0 0 0]"), "a negative RD");
      Malformed (One (Red_Line & "/LE [/None 5]"), "an ending that is not a name");
      Malformed (One (Red_Line & "/LE [/None]"), "one ending");
      Malformed (One (Red_Line & "/LLE -1"), "a negative leader line extension");
      Malformed (One ("/Subtype /Ink /Rect [0 0 200 100] /InkList []"), "an empty InkList");
      Malformed (One ("/Subtype /Text /Rect [10 10 10 90]"), "an icon in an empty rectangle");
      Malformed (One (Free & "/DA 5 /Contents (x)"), "a DA that is not a string");
      Malformed (One (Callout & "/IT /FreeTextCallout /CL [1 1 2 2 3 3 4 4] /DA (/Helv 9 Tf) /Contents (x)"),
                 "a callout of four points");
      Malformed (One (Callout & "/IT /FreeTextCallout /CL [1 1 20 20] /LE 5 /DA (/Helv 9 Tf) /Contents (x)"),
                 "a callout ending that is not a name");
      --  Transparent colours, zero widths and empty shapes draw nothing.
      Blank (One ("/Subtype /Square /Rect [10 10 190 90] /C []"), "a transparent square");
      Blank (One (Line & "/C []"), "a transparent line");
      Blank (One ("/Subtype /Polygon /Rect [0 0 200 100] /Vertices [10 10 90 10 50 90] /C []"),
             "a transparent polygon");
      Blank (One ("/Subtype /Ink /Rect [0 0 200 100] /InkList [[10 50 90 50]] /C []"), "a transparent ink");
      Blank (One ("/Subtype /Highlight /Rect [0 0 200 100] /QuadPoints [10 80 90 80 10 10 90 10] /C []"),
             "a transparent highlight");
      Blank (One ("/Subtype /Underline /Rect [0 0 200 100] /QuadPoints [10 10 90 10 10 10 90 10]"),
             "a quadrilateral without height");
      Blank (One ("/Subtype /Caret /Rect [10 10 50 50] /C []"), "a transparent caret");
      Blank (One ("/Subtype /Stamp /Rect [10 10 12 12]"), "a stamp too small for its frame");
      Blank (One (Free), "a FreeText without text, background or border");
      --  Line endings: Butt and Slash cross the line, Square and Circle enclose its end.
      Draw (One (Red_Line), "no endings");
      Assert (Count (10, 54, 190, 60, Red) = 0, "a plain line");
      Draw (One (Red_Line & "/LE [/Butt /Square]"), "butt and square");
      Assert (Count (17, 53, 23, 57, Red) > 0, "the butt crosses the start");
      Assert (Count (175, 53, 185, 57, Red) > 0 and then Count (60, 53, 140, 60, Red) = 0, "the square at the end");
      Draw (One (Red_Line & "/LE [/Slash /Circle]"), "slash and circle");
      Assert (Count (20, 53, 25, 57, Red) > 0 and then Count (14, 53, 18, 57, Red) = 0, "the slash leans forward");
      Assert (Count (175, 53, 185, 57, Red) > 0, "the circle at the end");
      --  Dashes: /S /D without /D is [3]; all-zero dashes are solid; /Border's fourth element is a dash.
      Draw (One (Link & "/BS << /W 2 >>"), "solid link");
      Solid := Count (20, 11, 180, 11, Red);
      Assert (Solid > 150, "a solid border:" & Solid'Image);
      Draw (One (Link & "/BS << /W 2 /S /D >>"), "default dash");
      Assert (Count (20, 11, 180, 11, Red) in 40 .. 120, "the default dash [3]");
      Draw (One (Link & "/BS << /W 2 /S /D /D [0 0] >>"), "zero dash");
      Assert (Count (20, 11, 180, 11, Red) = Solid, "a dash of zeros is solid");
      Draw (One (Link & "/Border [0 0 2 [4 4]]"), "border dash");
      Assert (Count (20, 11, 180, 11, Red) in 40 .. 120, "/Border's dash array");
      --  A widget border in the underline style.
      Draw (One ("/Subtype /Widget /FT /Tx /T (u) /Rect [10 10 190 90] /MK << /BC [1 0 0] >> /BS << /W 2 /S /U >>"),
            "underlined widget");
      Check (100, 11, Red, "the bottom edge");
      Check (11, 50, White, "no sides");
      --  Icons: the Mic sound and the Tag attachment.
      Draw (One ("/Subtype /Sound /Rect [10 10 90 90]"), "speaker");
      declare
         Speaker : constant Byte_Array := R.Bytes (Surface);
      begin
         Draw (One ("/Subtype /Sound /Rect [10 10 90 90] /Name /Mic"), "microphone");
         Assert (R.Bytes (Surface) /= Speaker and then Count (10, 70, 30, 90, Black) > 0, "the Mic icon");
      end;
      Draw (One ("/Subtype /FileAttachment /Rect [10 10 90 90]"), "push pin");
      declare
         Pin : constant Byte_Array := R.Bytes (Surface);
      begin
         Draw (One ("/Subtype /FileAttachment /Rect [10 10 90 90] /Name /Tag"), "tag");
         Assert (R.Bytes (Surface) /= Pin and then Count (10, 70, 30, 90, Black) > 0, "the Tag icon");
      end;
      --  FreeText: a DA without Tf is Helvetica 10; control characters show nothing; CR LF breaks the line;
      --  spaces at a wrapped line's end are dropped.
      Draw (One (Free & "/DA (1 0 0 rg) /Contents (Hi)"), "no Tf");
      Assert (Has ("Hi") and then Count (12, 70, 40, 88, Red) > 0, "Helvetica 10 in the DA colour");
      Blank (One (Free & "/DA (/Helv 12 Tf 1 0 0 rg) /Contents <FEFF00010002>"), "only control characters");
      Draw (One (Free & "/DA (/Helv 12 Tf 1 0 0 rg) /Contents (up\r\ndown)"), "CR LF");
      Assert (Has ("up") and then Has ("down"), "both lines");
      Assert (Count (12, 74, 60, 88, Red) > 0 and then Count (12, 60, 60, 73, Red) > 0, "on two lines");
      Draw (One ("/Subtype /FreeText /Rect [10 10 110 90] /BS << /W 0 >> /DA (/Helv 20 Tf 1 0 0 rg)"
                 & " /Contents (Hello    world)"), "trailing spaces");
      Assert (Has ("Hello") and then Has ("world") and then Count (12, 45, 108, 63, Red) > 0, "wrapped at the spaces");
      --  A /DR font that cannot be used: the standard font of its name, with a warning.
      Draw (One (Free & "/DA (/F0 12 Tf 1 0 0 rg) /Contents (AB)", Form => "<< /DR << /Font << /F0 5 0 R >> >> >>",
                 Extra => [1 => FF.Obj (5, "<< /Type /Font /Subtype /Bogus /BaseFont /Helvetica >>")]),
            "unusable DR font");
      Assert (Has ("AB") and then Notes.Contains (Diagnostics.Font_Invalid), "replaced and reported");
      --  A no-break space in a font whose encoding has none is shown as its space.
      Draw (One (Free & "/DA (/F0 12 Tf 1 0 0 rg) /Contents <FEFF004100A00042>",
                 Form => "<< /DR << /Font << /F0 5 0 R >> >> >>",
                 Extra => FF.TrueType_Objects (Encoding => "/StandardEncoding")), "no-break space");
      Assert (Has ("A B") and then not Notes.Contains (Diagnostics.Glyph_Missing), "the space code, not '?'");
      --  An entry that cannot be read fails the page; a point count past Path_Segments is a limit.
      declare
         List     : DL.Display_List;
         Messages : Diagnostics.Diagnostic_List;
         Result   : Status;
         Profile  : Limits.Limit_Profile := Limits.Default_Profile;
      begin
         Build (One (Square & "/C 20 0 R", Extra => [1 => FF.Obj (20, "[1 0")]), List, Messages, Result);
         Assert (Result = Invalid_Document, "an unreadable colour: " & Result'Image);
         Profile.Path_Segments := 20;
         FF.Build (One ("/Subtype /Ink /Rect [0 0 200 100] /InkList [[1 1 2 2 3 3 4 4 5 5 6 6 7 7 8 8 9 9 10 10"
                        & " 11 11 12 12 13 13 14 14 15 15 16 16 17 17 18 18 19 19 20 20 21 21 22 22]]"),
                   List, Messages, Result, Profile => Profile);
         Assert (Result = Resource_Limit_Exceeded and then Messages.Contains (Diagnostics.Limit_Exceeded),
                 "more points than Path_Segments: " & Result'Image);
      end;
   end Entries;

   ------------------------------------------------------------------
   --  P12-03 unusual field values

   procedure Field_Values (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      DA     : constant String := " /DA (/Helv 12 Tf 0 0 1 rg)";
      List   : constant String := "/Subtype /Widget /FT /Ch /T (l) /Rect [10 10 110 90]" & DA;
      Combo  : constant String := "/Subtype /Widget /FT /Ch /Ff 131072 /T (c) /Rect [10 40 190 60]" & DA;
      Box    : constant String := "/Subtype /Widget /FT /Btn /T (b) /Rect [10 10 50 50] /DA (/ZaDb 0 Tf 0 0 1 rg)";
      Chosen : constant Colour := (153, 193, 218);
   begin
      --  Text fields: no room inside the padding, a value that is not text, a stream value.
      Blank (One ("/Subtype /Widget /FT /Tx /T (t) /Rect [10 10 13 13] /V (x)" & DA), "no room for the value");
      Blank (One ("/Subtype /Widget /FT /Tx /T (t) /Rect [10 40 190 60] /V 5" & DA), "a number value");
      Blank (One ("/Subtype /Widget /FT /Tx /T (t) /Rect [10 40 190 60] /RV (<p></p>)" & DA), "an empty rich value");
      Expect (One ("/Subtype /Widget /FT /Tx /T (t) /Rect [10 40 190 60] /V 20 0 R" & DA,
                   Extra => [1 => FF.Str (20, "", "text")]),
              Unsupported_Feature, Diagnostics.Annotation_Appearance_Missing, "a text stream value is not read");
      --  Choice fields: malformed options; several values; /I; no options; values without an option.
      Malformed (One (List & " /V (x) /Opt 5"), "options that are not an array");
      Malformed (One (List & " /V (x) /Opt [5]"), "an option that is neither text nor a pair");
      Draw (One (List & " /V [(Two) (Three)] /Opt [(One) (Two) (Three)]"), "two values");
      Check (100, 80, White, "One is not selected");
      Check (100, 67, Chosen, "Two is");
      Check (100, 53, Chosen, "and Three");
      Draw (One (List & " /V (One) /I [1] /Opt [(One) (Two) (Three)]"), "indices");
      Check (100, 80, White, "/I wins over /V");
      Check (100, 67, Chosen, "index 1 is selected");
      Blank (One (List & " /V (x)"), "a list box without options");
      Draw (One (Combo & " /V [(b)] /Opt [[(a) (Apple)] [(b) (Banana)]]"), "a combo box value array");
      Assert (Has ("Banana"), "the first value's option");
      Draw (One (Combo & " /V (zz) /Opt [(a)]"), "a value without its option");
      Assert (Has ("zz"), "the value itself");
      Blank (One (Combo & " /V [5]"), "a value that is not text");
      --  Buttons: an empty caption, a state that is not a name, a mark the font cannot show.
      Blank (One ("/Subtype /Widget /FT /Btn /Ff 65536 /T (p) /Rect [10 10 50 50] /MK << /CA <FEFF> >>" & DA),
             "an empty caption");
      Blank (One (Box & " /AS (Yes)"), "a state that is a string");
      Blank (One (Box & " /AS /Yes /MK << /CA <FEFF2603> >>"), "a mark outside ZapfDingbats' codes");
      Assert (Notes.Contains (Diagnostics.Glyph_Missing), "the missing mark is reported");
   end Field_Values;

   ------------------------------------------------------------------
   --  P12-02 the DA mini-parser, rich text and standard font names

   procedure Text_Rules (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      package Rules renames Pdflib.Internal.Appearance_Text;
      Value : Rules.Default_Appearance;
      Valid : Boolean;

      procedure Parse (Text : String) is
      begin
         Rules.Parse_DA ([for C of Text => Byte (Character'Pos (C))], Value, Valid);
      end Parse;

      function Name_Of (Base_Font : String) return String renames Rules.Standard_Name;

      Standard_14 : constant Text_List :=
        [+"Courier", +"Courier-Bold", +"Courier-Oblique", +"Courier-BoldOblique", +"Helvetica", +"Helvetica-Bold",
         +"Helvetica-Oblique", +"Helvetica-BoldOblique", +"Times-Roman", +"Times-Bold", +"Times-Italic",
         +"Times-BoldItalic", +"Symbol", +"ZapfDingbats"];
      Acrobat : constant Text_List :=
        [+"Cour", +"CoBo", +"CoOb", +"CoBO", +"Helv", +"HeBo", +"HeOb", +"HeBO", +"TiRo", +"TiBo", +"TiIt", +"TiBI",
         +"Symb", +"ZaDb"];
   begin
      --  Only the last operands count; comments; #xx escapes in names; CMYK; decimals.
      Parse ("1 2 3 4 5 6 7 8 9 0 0 1 rg");
      Assert (Valid and then To_String (Value.Fill) = "0.0000 0.0000 1.0000 rg", "the last three operands");
      Parse ("% a comment" & Character'Val (10) & "/He#6cv 9.5 Tf 0 0 0 1 k");
      Assert (Valid and then To_String (Value.Font_Name) = "Helv" and then Value.Size = 9.5,
              "escaped name, decimal size");
      Assert (To_String (Value.Stroke) = "0.0000 0.0000 0.0000 1.0000 K", "the CMYK stroke colour");
      Parse ("/A#zz 9 Tf");
      Assert (Valid and then To_String (Value.Font_Name) = "A#zz", "a # without two hexadecimal digits is kept");
      Parse ("/F 9 Tf /X g");
      Assert (Valid and then Length (Value.Fill) = 0, "a colour with a name operand is skipped");
      --  Refused: components and sizes out of range, signs, long numbers, glued tokens, strings.
      for Bad of Text_List'[+"2 g", +"-1 g", +"/Helv 20000 Tf", +"1234567890123 g", +"1a g", +"1.2.3 g",
                             +"/Helv 9 Tf#", +"(x) Tj"]
      loop
         Parse (To_String (Bad));
         Assert (not Valid, "refused: " & To_String (Bad));
      end loop;
      --  Standard font names: the Acrobat names, the 14 names, aliases, else Helvetica.
      for K in Standard_14'Range loop
         Assert (Name_Of (To_String (Acrobat (K))) = To_String (Standard_14 (K)), To_String (Acrobat (K)));
         Assert (Name_Of (To_String (Standard_14 (K))) = To_String (Standard_14 (K)), To_String (Standard_14 (K)));
      end loop;
      Assert (Name_Of ("Arial,Bold") = "Helvetica-Bold" and then Name_Of ("Bogus") = "Helvetica", "aliases");
      --  Rich text: the predefined entities, numeric references; anything else is kept.
      Assert (Rules.Plain_Text ("&lt;&gt;&quot;&apos;&#65;&#x42;&#X63;&#x4a;") = "<>""'ABcJ",
              "entities and references");
      Assert (Rules.Plain_Text ("&bogus; &#xZZ; &#0; &#1114112; & x") = "&bogus; &#xZZ; &#0; &#1114112; & x",
              "unknown entities, bad and out-of-range references");
   end Text_Rules;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Text_Rules'Access,
                        "P12-02 DA mini-parser limits, entities and references, standard 14 and Acrobat names (D21)");
      Register_Routine (T, Field_Values'Access,
                        "P12-03 widgets with unusual values: no room, numbers, streams, value arrays, /I, marks");
      Register_Routine (T, Entries'Access,
                        "P12-02 malformed, transparent and oversized entries; endings, dashes, icons, DA defaults");
      Register_Routine (T, Free_Text'Access,
                        "P12-02 FreeText from DA, Contents/RC, Q, RD, border, callout, wrap, clip, auto size (D21)");
      Register_Routine (T, Captions_Icons_Stamps'Access,
                        "P12-02 Line captions, Text/Caret/FileAttachment/Sound icons and Stamp labels (D21)");
      Register_Routine (T, Fields'Access,
                        "P12-03 text, comb, password, choice, check, radio and push-button widgets drawn (D21)");
   end Register_Tests;

end Pdflib.Testing.Test_Annotation_Text;
