with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Ada.Strings.Wide_Wide_Unbounded;
with AUnit.Assertions;
with Pdflib.Annotation_Copies;
with Pdflib.Annotations;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Forms;
with Pdflib.Internal.Test_Support;
with Pdflib.Limits;
with Pdflib.Testing.Font_Builder;
with Pdflib.Testing.Font_Files;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Form_Copies is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Ada.Strings.Wide_Wide_Unbounded;
   use type Pdflib.Forms.Field_Kind;
   use type Pdflib.Forms.Value_Kind;
   use type Byte;

   package Copies renames Pdflib.Annotation_Copies;
   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte);

   Received : Byte_Vectors.Vector;

   procedure Collect (Data : Byte_Array) is
   begin
      for B of Data loop
         Received.Append (B);
      end loop;
   end Collect;

   function Bytes_Of (V : Byte_Vectors.Vector) return Byte_Array is
     ([for I in 1 .. Natural (V.Length) => V (I)]);

   function UTF8 (Text : Wide_Wide_String) return String is
     (Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode (Text));

   Greeting : constant Wide_Wide_String := "Gr" & Wide_Wide_Character'Val (16#FC#) & Wide_Wide_Character'Val (16#DF#)
     & "e";

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D42 form copies");
   end Name;

   --  A page with a text field, a check box, a radio group of two, a combo box, a read-only
   --  and a password field, a signature field and a hidden widget. Form is the catalog's
   --  /AcroForm value; Extra goes into the form dictionary when it is written here.
   function Source (Streams : Boolean := False; Indirect_Form : Boolean := False) return Byte_Array is
      W : Writer.Writer;
      Look : constant String := "<< /N << /Off 9 0 R";
      Form : constant String :=
        "<< /Fields [4 0 R 5 0 R 6 0 R 10 0 R 11 0 R 12 0 R 13 0 R 14 0 R] /DA (/Helv 0 Tf 0 g) >>";
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R /AcroForm " & (if Indirect_Form then "15 0 R" else Form) & " >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 100] >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /Annots [4 0 R 5 0 R 7 0 R 8 0 R 10 0 R 11 0 R 12 0 R 13 0 R"
                & " 14 0 R] >>");
      W.Object (4, "<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /Rect [10 10 110 30] /MaxLen 20 /Q 1"
                & " /DA (/Helv 9 Tf 0 0 1 rg) /P 3 0 R >>");
      W.Object (5, "<< /Type /Annot /Subtype /Widget /FT /Btn /T (agree) /Rect [10 40 20 50] /AS /Off /AP "
                & Look & " /Yes 9 0 R >> >> >>");
      W.Object (6, "<< /FT /Btn /Ff 49152 /T (colour) /Kids [7 0 R 8 0 R] /V /Off >>");
      W.Object (7, "<< /Type /Annot /Subtype /Widget /Parent 6 0 R /Rect [10 60 20 70] /AS /Off /AP "
                & Look & " /Red 9 0 R >> >> >>");
      W.Object (8, "<< /Type /Annot /Subtype /Widget /Parent 6 0 R /Rect [30 60 40 70] /AS /Off /AP "
                & Look & " /Blue 9 0 R >> >> >>");
      W.Stream (9, "/Type /XObject /Subtype /Form /BBox [0 0 10 10]", "0 0 10 10 re f");
      W.Object (10, "<< /Type /Annot /Subtype /Widget /FT /Ch /Ff 131072 /T (size) /Rect [50 40 100 50]"
                & " /Opt [(S) [(M) (Medium)] (L)] /V (S) >>");
      W.Object (11, "<< /Type /Annot /Subtype /Widget /FT /Tx /Ff 1 /T (fixed) /Rect [120 10 190 30] >>");
      W.Object (12, "<< /Type /Annot /Subtype /Widget /FT /Tx /Ff 8192 /T (secret) /Rect [120 40 190 60]"
                & " /V (hunter2) >>");
      W.Object (13, "<< /Type /Annot /Subtype /Widget /FT /Sig /T (sign) /Rect [120 70 190 90] >>");
      W.Object (14, "<< /Type /Annot /Subtype /Widget /FT /Tx /T (hidden) /F 2 /Rect [0 0 5 5] >>");
      if Indirect_Form then
         W.Object (15, Form);
      end if;
      if Streams then
         W.Stream_Xref ((if Indirect_Form then 16 else 15), " /Root 1 0 R");
      else
         W.Classic_Xref ("<< /Size " & (if Indirect_Form then "16" else "15") & " /Root 1 0 R >>");
      end if;
      return W.Bytes;
   end Source;

   function Fill (Name : String; Value : String) return Copies.Field_Fill is
     ((To_Unbounded_String (Name), To_Unbounded_String (Value)));

   function Fills (Text : Wide_Wide_String := Greeting) return Copies.Fill_Vectors.Vector is
      Result : Copies.Fill_Vectors.Vector;
   begin
      Result.Append (Fill ("name", UTF8 (Text)));
      Result.Append (Fill ("agree", "Yes"));
      Result.Append (Fill ("colour", "Blue"));
      Result.Append (Fill ("size", "M"));
      return Result;
   end Fills;

   function Copy
     (Data : Byte_Array; Items : Copies.Fill_Vectors.Vector; Expect : Status := Success;
      Marks : Copies.Markup_Vectors.Vector := Copies.Markup_Vectors.Empty_Vector) return Byte_Array
   is
      Doc : Documents.Document;
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result);
      Assert (Result = Success, "open source " & Result'Image);
      Received.Clear;
      Copies.Write (Doc, Marks, Items, Collect'Access, Result);
      Assert (Result = Expect, "write " & Result'Image & ", expected " & Expect'Image);
      return Bytes_Of (Received);
   end Copy;

   procedure Open_Strictly (Doc : in out Documents.Document; Data : Byte_Array) is
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Repair => False);
      Assert (Result = Success and then not Doc.Was_Repaired, "copy opens without repair " & Result'Image);
   end Open_Strictly;

   function Widgets (Doc : Documents.Document) return Forms.Widget_List is
      List : Forms.Widget_List;
      Messages : Diagnostics.Diagnostic_List;
      Result : Status;
   begin
      Forms.Get_Widgets (Doc, 1, List, Messages, Result);
      Assert (Result = Success, "widgets " & Result'Image);
      return List;
   end Widgets;

   function Named (List : Forms.Widget_List; Field : Wide_Wide_String; Nth : Positive := 1) return Positive is
      Seen : Natural := 0;
   begin
      for I in 1 .. List.Length loop
         if To_Wide_Wide_String (List.Element (I).Field_Name) = Field then
            Seen := Seen + 1;
            if Seen = Nth then
               return I;
            end if;
         end if;
      end loop;
      Assert (False, "no widget of " & UTF8 (Field));
      return 1;
   end Named;

   procedure Test_Widgets (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc : Documents.Document;
   begin
      Open_Strictly (Doc, Source);
      declare
         List : constant Forms.Widget_List := Widgets (Doc);
         Name : constant Forms.Widget_Info := List.Element (Named (List, "name"));
         Size : constant Positive := Named (List, "size");
         Blue : constant Forms.Widget_Info := List.Element (Named (List, "colour", 2));
      begin
         Assert (List.Length = 8, "eight shown widgets, the hidden one left out, got" & List.Length'Image);
         Assert (Name.Kind = Forms.Text and then Name.Max_Length = 20 and then Name.Quadding = 1
                 and then Name.Position = 1, "text widget");
         Assert (abs (Name.Rect.Lower_Left.X - 10.0) < 0.01 and then abs (Name.Rect.Upper_Right.Y - 30.0) < 0.01,
                 "rectangle in canonical space");
         Assert (List.Element (Named (List, "agree")).On_State = "Yes"
                 and then List.Element (Named (List, "agree")).State = "Off", "check box states");
         Assert (Blue.Kind = Forms.Button and then Blue.On_State = "Blue"
                 and then (Blue.Flags / Forms.Radio_Flag) mod 2 = 1, "inherited radio type and flags");
         Assert (List.Element (Size).Options = 3 and then List.Option (Size, 2).Export = "M"
                 and then List.Option (Size, 2).Display = "Medium" and then List.Option (Size, 3).Display = "L",
                 "choice options");
         Assert (List.Element (Size).Value.Text = "S", "choice value");
         Assert (List.Element (Named (List, "fixed")).Read_Only, "read only");
         Assert (List.Element (Named (List, "secret")).Password
                 and then List.Element (Named (List, "secret")).Value.Kind = Forms.Withheld
                 and then Length (List.Element (Named (List, "secret")).Value.Text) = 0, "password withheld");
         Assert (List.Element (Named (List, "sign")).Kind = Forms.Signature, "signature field");
      end;
   end Test_Widgets;

   procedure Check_Filled (Original, Data : Byte_Array; Label : String; Need : Boolean := False) is
      Doc : Documents.Document;
      Form : Forms.Form_Info;
      Fields : Forms.Field_List;
      Messages : Diagnostics.Diagnostic_List;
      Result : Status;
   begin
      Assert (Data'Length > Original'Length and then Data (1 .. Original'Length) = Original,
              Label & ": the original bytes come first, unchanged");
      Open_Strictly (Doc, Data);
      declare
         List : constant Forms.Widget_List := Widgets (Doc);
      begin
         Assert (List.Element (Named (List, "agree")).State = "Yes", Label & ": check box on");
         Assert (List.Element (Named (List, "colour", 1)).State = "Off"
                 and then List.Element (Named (List, "colour", 2)).State = "Blue", Label & ": radio button on");
         Assert (List.Element (Named (List, "size")).Value.Text = "M", Label & ": choice value");
         Assert (List.Element (Named (List, "colour", 2)).Value.Text = "Blue", Label & ": radio value");
      end;
      Forms.Get_Fields (Doc, Form, Fields, Messages, Result);
      Assert (Result = Success and then Form.Need_Appearances = Need, Label & ": NeedAppearances");
      for I in 1 .. Fields.Length loop
         if Fields.Element (I).Full_Name = "name" then
            Assert (Fields.Element (I).Value.Kind = Forms.Text_Value, Label & ": text value kind");
         end if;
      end loop;
      declare
         Notes : Annotations.Annotation_List;
         List : Display_Lists.Display_List;
      begin
         Annotations.Get_Annotations (Doc, 1, Notes, Messages, Result);
         Assert (Result = Success and then Notes.Element (1).Has_Appearance, Label & ": text appearance");
         Documents.Set_Standard_Font_Directory (Doc, Font_Files.Fonts_Dir, Result);
         Assert (Result = Success, "font directory");
         List.Build (Doc, 1, Messages, Result);
         Assert (Result = Success and then List.Is_Complete, Label & ": the page draws " & Result'Image);
      end;
   end Check_Filled;

   procedure Test_Classic (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Original : constant Byte_Array := Source;
      Result : constant Byte_Array := Copy (Original, Fills);
      Doc : Documents.Document;
   begin
      Check_Filled (Original, Result, "classic");
      declare
         Text : constant String := [for B of Result => Character'Val (B)];
         function Has (Part : String) return Boolean is
           (for some I in Text'First .. Text'Last - Part'Length + 1 => Text (I .. I + Part'Length - 1) = Part);
      begin
         Assert (Has ("/Helv 9.00 Tf") and then Has ("0.00 0.00 1.00 rg"), "size and colour from /DA");
         Assert (Has ("Tm (Gr" & Character'Val (16#FC#) & Character'Val (16#DF#) & "e) Tj"), "WinAnsi text");
      end;
      Open_Strictly (Doc, Result);
      declare
         List : constant Forms.Widget_List := Widgets (Doc);
      begin
         Assert (To_Wide_Wide_String (List.Element (Named (List, "name")).Value.Text) = Greeting,
                 "text value round-trips");
      end;
   end Test_Classic;

   procedure Test_Stream (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Original : constant Byte_Array := Source (Streams => True, Indirect_Form => True);
   begin
      Check_Filled (Original, Copy (Original, Fills), "stream");
   end Test_Stream;

   procedure Test_Lossy (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Omega : constant Wide_Wide_String := "x" & Wide_Wide_Character'Val (16#3A9#);
      Direct : constant Byte_Array := Source;
      Indirect : constant Byte_Array := Source (Indirect_Form => True);
   begin
      Check_Filled (Direct, Copy (Direct, Fills (Omega)), "direct form", Need => True);
      Check_Filled (Indirect, Copy (Indirect, Fills (Omega)), "indirect form", Need => True);
   end Test_Lossy;

   procedure Test_Refusals (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Original : constant Byte_Array := Source;
      procedure Refused (Label : String; Items : Copies.Fill_Vectors.Vector) is
      begin
         Assert (Copy (Original, Items, Invalid_Argument)'Length = 0, Label & ": nothing emitted");
      end Refused;
      function One (Name, Value : String) return Copies.Fill_Vectors.Vector is
         Result : Copies.Fill_Vectors.Vector;
      begin
         Result.Append (Fill (Name, Value));
         return Result;
      end One;
      Twice : Copies.Fill_Vectors.Vector := One ("name", "a");
   begin
      Twice.Append (Fill ("name", "b"));
      Refused ("nothing", Copies.Fill_Vectors.Empty_Vector);
      Refused ("unknown field", One ("nobody", "x"));
      Refused ("read only", One ("fixed", "x"));
      Refused ("password", One ("secret", "x"));
      Refused ("signature", One ("sign", "x"));
      Refused ("no such state", One ("colour", "Green"));
      Refused ("not an option", One ("size", "XL"));
      Refused ("longer than MaxLen", One ("name", [1 .. 21 => 'x']));
      Refused ("not UTF-8", One ("name", [1 => Character'Val (16#FF#)]));
      Refused ("given twice", Twice);
   end Test_Refusals;

   procedure Test_With_Marks (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Original : constant Byte_Array := Source;
      Marks : Copies.Markup_Vectors.Vector;
      Doc : Documents.Document;
      Notes : Annotations.Annotation_List;
      Messages : Diagnostics.Diagnostic_List;
      Result : Status;
   begin
      Marks.Append (Copies.Markup'(Kind => Copies.Note, Anchor => (150.0, 50.0), others => <>));
      declare
         Data : constant Byte_Array := Copy (Original, Fills, Marks => Marks);
      begin
         Check_Filled (Original, Data, "with a note");
         Open_Strictly (Doc, Data);
         Annotations.Get_Annotations (Doc, 1, Notes, Messages, Result);
         Assert (Result = Success and then Notes.Length = 10, "nine widgets and the note, got" & Notes.Length'Image);
      end;
   end Test_With_Marks;

   --  Each line backwards, as a stand-in for putting right-to-left text in the order it is shown.
   function Backwards (Text : Wide_Wide_String) return Wide_Wide_String is
     ([for I in Text'Range => Text (Text'Last - (I - Text'First))]);

   --  Fields, a free text and a stamp drawn in a TrueType font the caller names, embedded (D65).
   procedure Test_Own_Font (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      package Support renames Pdflib.Internal.Test_Support;
      Font_Path : constant String := Support.Artifact_Dir & "/d65-font.ttf";
      Omega : constant Wide_Wide_Character := Wide_Wide_Character'Val (16#3A9#);
      Alef : constant Wide_Wide_Character := Wide_Wide_Character'Val (16#5D0#);
      Value : constant Wide_Wide_String := Omega & "1" & Alef;
      Original : constant Byte_Array := Source;
      Marks : Copies.Markup_Vectors.Vector;
      Doc : Documents.Document;
      Result : Status;
      function Written (Font : Copies.Appearance_Font; Expect : Status := Success) return Byte_Array is
         Source_Doc : Documents.Document;
      begin
         Open_Strictly (Source_Doc, Original);
         Received.Clear;
         Copies.Write (Source_Doc, Marks, Fills (Value), Copies.Edit_Vectors.Empty_Vector, Collect'Access, Result,
                       Font => Font);
         Assert (Result = Expect, "write " & Result'Image & ", expected " & Expect'Image);
         return Bytes_Of (Received);
      end Written;
   begin
      Support.Write_File (Font_Path, Font_Builder.TrueType (Font_Builder.Stamp_Unicode));
      Marks.Append (Copies.Markup'(Kind => Copies.Free_Text, Box => ((10.0, 50.0), (190.0, 90.0)), Font_Size => 14.0,
                                   Contents => To_Unbounded_String (UTF8 (Omega & Alef)), others => <>));
      Marks.Append (Copies.Markup'(Kind => Copies.Stamp, Box => ((150.0, 5.0), (195.0, 30.0)), Line_Width => 2.0,
                                   Contents => To_Unbounded_String (UTF8 ([1 => Alef])), others => <>));
      declare
         Data : constant Byte_Array :=
           Written ((Font_File => To_Unbounded_String (Font_Path), Display => Backwards'Access));
         Text : constant String := [for B of Data => Character'Val (B)];
         function Has (Part : String) return Boolean is
           (for some I in Text'First .. Text'Last - Part'Length + 1 => Text (I .. I + Part'Length - 1) = Part);
      begin
         --  The font has no "M" for the choice field, which other readers are asked to draw.
         Check_Filled (Original, Data, "own font", Need => True);
         Assert (Has ("/Subtype/Type0") and then Has ("/FontFile2") and then Has ("/ToUnicode"),
                 "the font embedded");
         Assert (Has ("<000300010002> Tj"), "the field's value drawn in the order shown");
         Assert (Has ("<00030002> Tj"), "the free text drawn in the order shown");
         Assert (Has ("<0003> Tj"), "the stamp drawn in the font");
         Open_Strictly (Doc, Data);
         declare
            List : constant Forms.Widget_List := Widgets (Doc);
         begin
            Assert (To_Wide_Wide_String (List.Element (Named (List, "name")).Value.Text) = Value,
                    "the value kept in reading order");
         end;
      end;
      Assert (Written ((Font_File => To_Unbounded_String (Support.Artifact_Dir & "/d65-missing.ttf"),
                        Display => null), Unsupported_Feature)'Length = 0, "a missing font refused");
   end Test_Own_Font;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Widgets'Access, "D42-01 widgets with their fields, states and options");
      Register_Routine (T, Test_Classic'Access, "D42-02 fields filled in a classic update");
      Register_Routine (T, Test_Stream'Access, "D42-03 a stream update and an indirect form dictionary");
      Register_Routine (T, Test_Lossy'Access, "D42-04 text WinAnsi cannot show asks for appearances");
      Register_Routine (T, Test_Refusals'Access, "D42-05 refusals emit nothing");
      Register_Routine (T, Test_With_Marks'Access, "D42-06 annotations and fields in one update");
      Register_Routine (T, Test_Own_Font'Access, "D65-01 fields, free text and stamps in an embedded font");
   end Register_Tests;

end Pdflib.Testing.Test_Form_Copies;
