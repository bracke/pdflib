with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Wide_Wide_Fixed;
with AUnit.Assertions;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Limits;
with Pdflib.Linearized_Copies;
with Pdflib.Page_Copies;
with Pdflib.Pages;
with Pdflib.Security;
with Pdflib.Testing.Font_Files;
with Pdflib.Testing.Writer;
with Pdflib.Text;

package body Pdflib.Testing.Test_Linearized_Copies is

   use AUnit.Assertions;

   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte, Interfaces."=");

   Received : Byte_Vectors.Vector;

   procedure Collect (Data : Byte_Array) is
   begin
      for B of Data loop
         Received.Append (B);
      end loop;
   end Collect;

   function Received_Bytes return Byte_Array is ([for I in 1 .. Natural (Received.Length) => Received (I)]);

   function As_Text (Data : Byte_Array) return String is ([for B of Data => Character'Val (B)]);

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D74 linearized copies");
   end Name;

   Item : aliased constant String := "<< /Title (Chapter) /Parent 10 0 R /Dest [4 0 R /Fit] >>";
   Info : aliased constant String := "<< /Title (Linearized source) >>";

   --  Three 200 by 200 pages: the first inherits its media box and font from the page tree, the second and third
   --  draw image 9; an outline entry and the document information in an object stream; object 15, which nothing
   --  uses; a cross-reference stream with an /ID.
   function Source return Byte_Array is
      W : Writer.Writer;
      Own : constant String := " /Resources << /Font << /F1 6 0 R >> /XObject << /Im 9 0 R >> >>";
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R /Outlines 10 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 /MediaBox [0 0 200 200]"
                & " /Resources << /Font << /F1 6 0 R >> >> >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /Contents 7 0 R >>");
      W.Object (4, "<< /Type /Page /Parent 2 0 R /Contents 8 0 R" & Own & " >>");
      W.Object (5, "<< /Type /Page /Parent 2 0 R /Contents 11 0 R" & Own & " >>");
      W.Object (6, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>");
      W.Stream (7, "", "BT /F1 12 Tf 10 100 Td (Page one) Tj ET");
      W.Stream (8, "", "q 20 0 0 20 0 0 cm /Im Do Q BT /F1 12 Tf 10 100 Td (Page two) Tj ET");
      W.Stream (9, "/Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8",
                [1 .. 4 => Character'Val (90)]);
      W.Object (10, "<< /Type /Outlines /First 12 0 R /Last 12 0 R /Count 1 >>");
      W.Stream (11, "", "q 20 0 0 20 0 0 cm /Im Do Q BT /F1 12 Tf 10 100 Td (Page three) Tj ET");
      W.Object_Stream (14, 12, [Item'Access, Info'Access]);
      W.Stream (15, "", "OrphanMarker");
      W.Stream_Xref (16, "/Root 1 0 R /Info 13 0 R /ID [<00112233445566778899AABBCCDDEEFF>"
                     & " <00112233445566778899AABBCCDDEEFF>]");
      return W.Bytes;
   end Source;

   procedure Open (Doc : in out Documents.Document; Data : Byte_Array; Password : String := "") is
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Repair => False, Password => Password);
      Assert (Result = Success, "opening gave " & Result'Image);
      Documents.Set_Standard_Font_Directory (Doc, Pdflib.Testing.Font_Files.Fonts_Dir, Result);
      Assert (Result = Success, "font directory: " & Result'Image);
   end Open;

   function Text_Of (Doc : Documents.Document; Page : Positive) return String is
      List      : Display_Lists.Display_List;
      Messages  : Diagnostics.Diagnostic_List;
      Result    : Status;
      Extracted : Pdflib.Text.Extracted_Text;
   begin
      Display_Lists.Build (List, Doc, Page, Messages, Result);
      Assert (Result = Success, "build: " & Result'Image);
      Pdflib.Text.Extract (List, Extracted, Messages, Result);
      Assert (Result = Success, "extract: " & Result'Image);
      return Ada.Strings.Wide_Wide_Fixed.Trim (Pdflib.Text.Text (Extracted), Ada.Strings.Both)'Image;
   end Text_Of;

   --  The integer after Key in Text from From on, past spaces and an opening bracket.
   function Integer_After (Text : String; Key : String; From : Positive := 1) return Natural is
      At_Key : constant Natural := Ada.Strings.Fixed.Index (Text, Key, From);
      P : Natural;
      Value : Natural := 0;
   begin
      Assert (At_Key > 0, Key & " is there");
      P := At_Key + Key'Length;
      while Text (P) in ' ' | '[' | ASCII.LF loop
         P := P + 1;
      end loop;
      while Text (P) in '0' .. '9' loop
         Value := Value * 10 + Character'Pos (Text (P)) - Character'Pos ('0');
         P := P + 1;
      end loop;
      return Value;
   end Integer_After;

   function Starts (Text : String; Offset : Natural; Part : String) return Boolean is
     (Offset + Part'Length <= Text'Length and then Text (Offset + 1 .. Offset + Part'Length) = Part);

   function Decimal (N : Natural) return String is (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));

   --  The text of the object that starts at Offset, to its endobj.
   function Object_At (Text : String; Offset : Natural) return String is
     (Text (Offset + 1 .. Ada.Strings.Fixed.Index (Text, "endobj", Offset + 1)));

   --  Width bits of Data from bit At on, most significant first.
   function Bits_At (Data : String; At_Bit : Natural; Width : Natural) return Natural is
      Value : Natural := 0;
   begin
      for B in At_Bit .. At_Bit + Width - 1 loop
         Value := Value * 2 + (Character'Pos (Data (Data'First + B / 8)) / 2 ** (7 - B mod 8)) mod 2;
      end loop;
      return Value;
   end Bits_At;

   procedure Test_Layout (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc, Copy : Documents.Document;
      Result : Status;
   begin
      Open (Doc, Source);
      Received.Clear;
      Linearized_Copies.Write (Doc, Collect'Access, Result);
      Assert (Result = Success, "writing gave " & Result'Image);
      declare
         Data : constant Byte_Array := Received_Bytes;
         S : constant String := As_Text (Data);
         Lin : constant Natural := Ada.Strings.Fixed.Index (S, "/Linearized 1");
         L : constant Natural := Integer_After (S, "/L ", Lin);
         H_Offset : constant Natural := Integer_After (S, "/H ", Lin);
         H_Length : constant Natural := Integer_After (S, " ", Ada.Strings.Fixed.Index (S, "/H", Lin) + 4);
         O : constant Natural := Integer_After (S, "/O ", Lin);
         E : constant Natural := Integer_After (S, "/E ", Lin);
         N : constant Natural := Integer_After (S, "/N ", Lin);
         T_At : constant Natural := Integer_After (S, "/T ", Lin);
         Last_Start : constant Natural := Ada.Strings.Fixed.Index (S, "startxref", Going => Ada.Strings.Backward);
         First_Xref : constant Natural := Integer_After (S, "startxref", Last_Start);
         Main_Xref : constant Natural := Integer_After (S, "/Prev", First_Xref + 1);
         First_Number : constant Natural := Integer_After (S, "xref", First_Xref + 1);
         First_Count : constant Natural :=
           Integer_After (S, " ", Ada.Strings.Fixed.Index (S, [1 => ASCII.LF], First_Xref + 1));
         Page_One_At : Natural := 0;
         Hint_Data_At : Natural;
         Shared_Offset : Natural;
      begin
         Assert (Starts (S, 0, "%PDF-1.7") and then Lin in 1 .. 1_024, "the linearization dictionary comes first");
         Assert (L = S'Length, "/L is the file's length" & L'Image & S'Length'Image);
         Assert (N = 3, "/N gives the three pages");
         Assert (Starts (S, First_Xref, "xref" & ASCII.LF & Decimal (First_Number) & " "),
                 "the last startxref gives the first page's cross-reference section");
         Assert (First_Xref < E and then Main_Xref > E, "the main cross-reference section comes after the first page");
         Assert (Starts (S, T_At, ASCII.LF & "0000000000 65535 f ") and then T_At > Main_Xref,
                 "/T is the line end before the main section's first entry");
         --  Every entry of both sections gives its object, and the first page's objects come before /E.
         declare
            procedure Check_Section (Xref : Natural; First, Count : Natural; Before_E : Boolean) is
               Entries : constant Natural := Ada.Strings.Fixed.Index (S, [1 => ASCII.LF], Xref + 6) + 1;
            begin
               for K in 0 .. Count - 1 loop
                  declare
                     Line : constant String (1 .. 20) := S (Entries + 20 * K .. Entries + 20 * K + 19);
                     Offset : constant Natural := Natural'Value (Line (1 .. 10));
                  begin
                     Assert (Line (19 .. 20) = " " & ASCII.LF, "entry" & Natural'Image (First + K) & " is 20 bytes");
                     if Line (18) = 'n' then
                        Assert (Starts (S, Offset, Decimal (First + K) & " 0 obj"),
                                "entry" & Natural'Image (First + K) & " gives its object");
                        Assert (Before_E = (Offset < E), "object" & Natural'Image (First + K) & " on its side of /E");
                        if First + K = O then
                           Page_One_At := Offset;
                        end if;
                     end if;
                  end;
               end loop;
            end Check_Section;
         begin
            Check_Section (First_Xref, First_Number, First_Count, Before_E => True);
            Check_Section (Main_Xref, 0, First_Number, Before_E => False);
         end;
         Assert (Page_One_At > H_Offset, "/O is in the first page's section, after the hint stream");
         Assert (Ada.Strings.Fixed.Index (Object_At (S, Page_One_At), "/MediaBox [0 0 200 200]") > 0
                 and then Ada.Strings.Fixed.Index (Object_At (S, Page_One_At), "/Resources") > 0,
                 "the first page carries the attributes it inherited");
         declare
            Tree_At : constant Natural := Ada.Strings.Fixed.Index (S, "/Type /Pages");
         begin
            Assert (Tree_At > E and then Ada.Strings.Fixed.Index (Object_At (S, Tree_At), "/MediaBox") = 0
                    and then Ada.Strings.Fixed.Index (Object_At (S, Tree_At), "/Resources") = 0,
                    "the page tree node no longer gives them, after the pages:" & Tree_At'Image & E'Image & " "
                    & (if Tree_At > 0 then Object_At (S, Tree_At) else ""));
         end;
         Assert (Ada.Strings.Fixed.Index (S, "OrphanMarker") = 0, "what nothing uses is left out");
         Assert (Ada.Strings.Fixed.Index (S, "/ObjStm") = 0 and then Ada.Strings.Fixed.Index (S, "/XRef") = 0,
                 "no object or cross-reference streams");
         Assert (Ada.Strings.Fixed.Index (S, "/ID [<00112233445566778899aabbccddeeff>") > 0
                 or else Ada.Strings.Fixed.Index (S, "/ID [<00112233445566778899AABBCCDDEEFF>") > 0,
                 "the trailer keeps the /ID");
         --  The hint stream: its object ends where /H says; offsets after it are given as if it were not there.
         Assert (Starts (S, H_Offset, Decimal (First_Number + 2) & " 0 obj")
                 and then S (H_Offset + H_Length - 6 .. H_Offset + H_Length) = "endobj" & ASCII.LF,
                 "/H gives the hint stream object");
         Hint_Data_At := Ada.Strings.Fixed.Index (S, "stream" & ASCII.LF, H_Offset) + 7;
         Shared_Offset := Integer_After (S, "/S ", H_Offset);
         declare
            Hint : constant String := S (Hint_Data_At .. H_Offset + H_Length);
            Shared_Bit : constant Natural := 8 * Shared_Offset;
            First_Objects : constant Natural := First_Count - 3;
         begin
            Assert (Bits_At (Hint, 32, 32) = Page_One_At - H_Length, "the page table gives the first page's place");
            Assert (Bits_At (Hint, Shared_Bit + 64, 32) = First_Objects
                    and then Bits_At (Hint, Shared_Bit + 96, 32) = First_Objects + 1,
                    "the shared table gives the first page's objects and the image the later pages share");
            declare
               Image_Number : constant Natural := Bits_At (Hint, Shared_Bit, 32);
               Image_At : constant Natural := Bits_At (Hint, Shared_Bit + 32, 32) + H_Length;
            begin
               Assert (Starts (S, Image_At, Decimal (Image_Number) & " 0 obj")
                       and then Ada.Strings.Fixed.Index (Object_At (S, Image_At), "/Subtype /Image") > 0,
                       "the shared object is the image");
            end;
         end;
         --  The copy reads as the source does.
         Open (Copy, Data);
         Assert (Pdflib.Pages.Count (Copy) = 3, "three pages");
         Assert (Text_Of (Copy, 1) = Text_Of (Doc, 1) and then Text_Of (Copy, 2) = Text_Of (Doc, 2)
                 and then Text_Of (Copy, 3) = Text_Of (Doc, 3), "the pages read as before " & Text_Of (Copy, 3));
         Assert (Ada.Strings.Fixed.Index (S, "Chapter") > 0 or else Ada.Strings.Fixed.Index (S, "<43686170746572") > 0,
                 "the outline is kept");
      end;
   end Test_Layout;

   procedure Test_Refusals (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Closed : Documents.Document;
      Result : Status;
   begin
      Linearized_Copies.Write (Closed, Collect'Access, Result);
      Assert (Result = Invalid_State, "a closed document gave " & Result'Image);
   end Test_Refusals;

   --  An encrypted source, copied in the clear and sealed again (D75).
   procedure Test_Encrypted (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc, Locked : Documents.Document;
      Result : Status;
      Lock, Again : aliased Security.Protection;
      All_Pages : constant Page_Copies.Choice_Vectors.Vector :=
        [(Page => 1, others => <>), (Page => 2, others => <>), (Page => 3, others => <>)];

      --  The copy's linearization dictionary, its page count and where its last startxref points.
      procedure Check_Layout (Text : String; What : String) is
         Lin : constant Natural := Ada.Strings.Fixed.Index (Text, "<</Linearized 1/L ");
         Xref : constant Natural := Ada.Strings.Fixed.Index (Text, "xref" & ASCII.LF, Lin);
      begin
         Assert (Lin in 1 .. 1_024, What & ": the linearization dictionary first");
         Assert (Integer_After (Text, "/L ", Lin) = Text'Length, What & ": /L is the copy's length");
         Assert (Integer_After (Text, "/N ", Lin) = 3, What & ": three pages");
         Assert (Xref > Lin and then Integer_After (Text, "startxref" & ASCII.LF, Text'Length - 40) = Xref - 1,
                 What & ": the last startxref gives the first page's section");
      end Check_Layout;
   begin
      Open (Doc, Source);
      Security.Protect (Lock, "user", "owner");
      Received.Clear;
      Page_Copies.Write (Doc, All_Pages, Collect'Access, Result, Protect => Lock'Access);
      Assert (Result = Success, "the protected source " & Result'Image);
      Open (Locked, Received_Bytes, "user");
      --  In the clear: the copy opens without a password and reads as before.
      Received.Clear;
      Linearized_Copies.Write (Locked, Collect'Access, Result);
      Assert (Result = Success, "a copy in the clear gave " & Result'Image);
      declare
         Data : constant Byte_Array := Received_Bytes;
         Text : constant String := As_Text (Data);
         Plain : Documents.Document;
      begin
         Check_Layout (Text, "in the clear");
         Assert (Ada.Strings.Fixed.Index (Text, "/Encrypt") = 0, "no encryption dictionary in the clear copy");
         Assert (Ada.Strings.Fixed.Index (Text, "(Page one) Tj") > 0, "the content decrypted");
         Open (Plain, Data);
         for P in 1 .. 3 loop
            Assert (Text_Of (Plain, P) = Text_Of (Doc, P), "page" & P'Image & " in the clear " & Text_Of (Plain, P));
         end loop;
      end;
      --  Sealed again with other passwords.
      Security.Protect (Again, "reader", "keeper");
      Received.Clear;
      Linearized_Copies.Write (Locked, Collect'Access, Result, Protect => Again'Access);
      Assert (Result = Success, "a sealed copy gave " & Result'Image);
      declare
         Data : constant Byte_Array := Received_Bytes;
         Text : constant String := As_Text (Data);
         Lin : constant Natural := Ada.Strings.Fixed.Index (Text, "<</Linearized 1/L ");
         E : constant Natural := Integer_After (Text, "/E ", Lin);
         Size : constant Natural := Integer_After (Text, "/Size ", Lin);
         Encrypt : constant Natural := Integer_After (Text, "/Encrypt ", Lin);
         Dictionary : constant Natural := Ada.Strings.Fixed.Index (Text, Decimal (Encrypt) & " 0 obj" & ASCII.LF);
         Sealed, Wrong, Owned : Documents.Document;
      begin
         Check_Layout (Text, "sealed");
         Assert (Encrypt = Size - 1 and then Ada.Strings.Fixed.Index (Text, "/Encrypt ") < E,
                 "the first page's trailer names the encryption dictionary, the section's last object");
         Assert (Dictionary in Lin .. E
                 and then Ada.Strings.Fixed.Index (Text, "/Filter/Standard/V 5/R 6", Dictionary) = Dictionary
                   + Decimal (Encrypt)'Length + 9,
                 "the AES-256 encryption dictionary before the first page's end");
         Assert (Ada.Strings.Fixed.Index (Text, "/ID[<00112233") = 0, "a new identifier");
         Assert (Ada.Strings.Fixed.Index (Text, "Page one") = 0,
                 "no content in the clear: names are not encrypted, strings and streams are");
         Assert (Ada.Strings.Fixed.Index (Text, "/ExtensionLevel 8") > 0, "the catalog declares extension level 8");
         declare
            Hint_At : constant Natural := Integer_After (Text, "/H ", Lin);
            Hint_Length : constant Natural := Integer_After (Text, "/Length ", Hint_At + 1);
         begin
            Assert (Ada.Strings.Fixed.Index (Text, "<</S ", Hint_At + 1) in Hint_At + 1 .. Hint_At + 20,
                    "/H gives the hint stream");
            Assert (Hint_Length >= 32 and then Hint_Length mod 16 = 0 and then Integer_After (Text, "/S ", Hint_At + 1)
                    < Hint_Length - 16, "the hint stream encrypted, an IV and whole AES blocks:" & Hint_Length'Image);
         end;
         Documents.Open_Memory (Wrong, Data, Limits.Default_Profile, Result, Repair => False);
         Assert (Result = Password_Required, "without a password: " & Result'Image);
         Documents.Open_Memory (Wrong, Data, Limits.Default_Profile, Result, Repair => False, Password => "user");
         Assert (Result = Password_Required, "with the source's password: " & Result'Image);
         Open (Sealed, Data, "reader");
         Open (Owned, Data, "keeper");
         for P in 1 .. 3 loop
            Assert (Text_Of (Sealed, P) = Text_Of (Doc, P) and then Text_Of (Owned, P) = Text_Of (Doc, P),
                    "page" & P'Image & " sealed " & Text_Of (Sealed, P));
         end loop;
      end;
   end Test_Encrypted;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Layout'Access, "D74-01 a linearized copy laid out as Annex F says, reading as before");
      Register_Routine (T, Test_Refusals'Access, "D74-02 a closed document refused");
      Register_Routine (T, Test_Encrypted'Access,
                        "D75-01 an encrypted document linearized in the clear and sealed again, reading as before");
   end Register_Tests;

end Pdflib.Testing.Test_Linearized_Copies;
