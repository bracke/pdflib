with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Ada.Strings.Wide_Wide_Unbounded;
with AUnit.Assertions;
with Pdflib.Annotations;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Geometry;
with Pdflib.Limits;
with Pdflib.Page_Copies;
with Pdflib.Page_Copies.Compactions;
with Pdflib.Page_Copies.Redactions;
with Pdflib.Pages;
with Pdflib.Security;
with Pdflib.Testing.Encryptor;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Protected_Copies is

   use AUnit.Assertions;
   use type Byte;
   use type Pdflib.Security.Cipher;

   package Copies renames Pdflib.Page_Copies;
   package Enc renames Pdflib.Testing.Encryptor;
   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte);

   Received : Byte_Vectors.Vector;

   procedure Collect (Data : Byte_Array) is
   begin
      for B of Data loop
         Received.Append (B);
      end loop;
   end Collect;

   function Bytes_Of (V : Byte_Vectors.Vector) return Byte_Array is ([for I in 1 .. Natural (V.Length) => V (I)]);

   function Has (Part : String) return Boolean is
     (Ada.Strings.Fixed.Index ([for B of Bytes_Of (Received) => Character'Val (B)], Part) > 0);

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D60 protected copies");
   end Name;

   ID : constant String := "0123456789abcdef";

   RC4_40 : constant Enc.Config :=
     (Version => 1, Revision => 2, Key_Bytes => 5, Strings => Enc.RC4, Streams => Enc.RC4, others => <>);
   AES_128 : constant Enc.Config := (others => <>);
   AES_256 : constant Enc.Config :=
     (Version => 5, Revision => 6, Key_Bytes => 32, Strings => Enc.AESV3, Streams => Enc.AESV3, others => <>);

   --  Two pages, 100 and 200 wide, encrypted with Settings for the password "u": page 1 fills a square
   --  ("% one") and holds a note "Secret note", page 2 draws nothing ("% two").
   function Encrypted (Settings : Enc.Config) return Byte_Array is
      E : constant Enc.Encryption := Enc.Make (Settings, "u", "owner", ID);
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /MediaBox [0 0 100 50] >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /Contents 5 0 R /Annots [7 0 R] >>");
      W.Object (4, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 50] /Contents 6 0 R >>");
      W.Stream (5, "", Enc.Encrypt (E, Settings.Streams, 5, "0 0 10 10 re f % one"));
      W.Stream (6, "", Enc.Encrypt (E, Settings.Streams, 6, "% two"));
      W.Object (7, "<< /Type /Annot /Subtype /Text /Rect [1 1 21 21] /Contents " & Enc.Literal (E, 7, "Secret note")
                & " >>");
      W.Object (8, Enc.Dictionary (E));
      W.Classic_Xref ("<< /Size 9 /Root 1 0 R /Encrypt 8 0 R /ID [" & Enc.Hex (ID) & " " & Enc.Hex (ID) & "] >>");
      return W.Bytes;
   end Encrypted;

   --  One plain page, 300 wide.
   function Plain return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 60] /Contents 4 0 R >>");
      W.Stream (4, "", "% plain page");
      W.Classic_Xref ("<< /Size 5 /Root 1 0 R >>");
      return W.Bytes;
   end Plain;

   function Choice (Page : Positive; Source : Copies.Source_Number := 1) return Copies.Page_Choice is
     ((Source => Source, Page => Page, others => <>));

   --  Opens Data with Password, strictly; Expect is what opening gives.
   procedure Open
     (Doc : in out Documents.Document; Data : Byte_Array; Password : String := ""; Expect : Status := Success)
   is
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Repair => False, Password => Password);
      Assert (Result = Expect, "opening with """ & Password & """ gave " & Result'Image & ", not " & Expect'Image);
   end Open;

   function Note_Of (Doc : Documents.Document; Page : Positive) return String is
      List : Annotations.Annotation_List;
      Messages : Diagnostics.Diagnostic_List;
      Result : Status;
   begin
      Annotations.Get_Annotations (Doc, Page, List, Messages, Result);
      Assert (Result = Success, "annotations of page" & Page'Image & ": " & Result'Image);
      if List.Length = 0 then
         return "";
      end if;
      return Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode
        (Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String (List.Element (1).Contents.Text));
   end Note_Of;

   function Drawn (Doc : Documents.Document; Page : Positive) return Natural is
      List : Display_Lists.Display_List;
      Messages : Diagnostics.Diagnostic_List;
      Result : Status;
   begin
      Display_Lists.Build (List, Doc, Page, Messages, Result);
      Assert (Result = Success, "page" & Page'Image & " draws: " & Result'Image);
      return Display_Lists.Length (List);
   end Drawn;

   function Width (Doc : Documents.Document; Page : Positive) return Long_Float is
      Descriptor : Pages.Page_Descriptor;
      Result : Status;
   begin
      Pages.Get (Doc, Page, Descriptor, Result);
      Assert (Result = Success, "page" & Page'Image & ": " & Result'Image);
      return Descriptor.Width;
   end Width;

   --  An encrypted source of each kind is copied as it was decrypted: its streams and strings are clear in a
   --  copy given no password, which opens without one and draws and reads as the source did.
   procedure Test_Encrypted_Sources (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Kinds : constant array (1 .. 3) of Enc.Config := [RC4_40, AES_128, AES_256];
   begin
      for Settings of Kinds loop
         declare
            Label : constant String := "revision" & Settings.Revision'Image;
            Doc, Copy : Documents.Document;
            Result : Status;
         begin
            Open (Doc, Encrypted (Settings), "u");
            Received.Clear;
            Copies.Write (Doc, [Choice (2), Choice (1)], Collect'Access, Result);
            Assert (Result = Success, Label & ": write " & Result'Image);
            Assert (Has ("% one") and then Has ("% two") and then not Has ("/Encrypt"),
                    Label & ": the streams are written decrypted, and no encryption");
            Open (Copy, Bytes_Of (Received));
            Assert (not Security.Info (Copy).Encrypted, Label & ": the copy is not encrypted");
            Assert (Width (Copy, 1) = 200.0 and then Width (Copy, 2) = 100.0, Label & ": the pages in their order");
            Assert (Note_Of (Copy, 2) = "Secret note", Label & ": the note reads " & Note_Of (Copy, 2));
            Assert (Drawn (Copy, 2) > 0 and then Drawn (Copy, 1) = 0, Label & ": the square is drawn");
         end;
      end loop;
   end Test_Encrypted_Sources;

   --  A protected copy is AES-256, revision 6: nothing of it is in the clear, it does not open without a
   --  password, the user password opens it with what was allowed and the owner password with everything.
   --  An empty user password opens it for anyone with what was allowed; a cleared protection writes it plain.
   procedure Test_Protected (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc, Other : Documents.Document;
      Result : Status;
      Lock : aliased Security.Protection;
      Allowed : constant Security.Permissions :=
        (Copy => False, Modify => False, Assemble => False, Print_High_Quality => False, others => True);
   begin
      Open (Doc, Encrypted (AES_128), "u");
      Open (Other, Plain);
      Security.Protect (Lock, "user", "owner", Allowed);
      Received.Clear;
      Copies.Write
        (Doc, Other, [Choice (1), Choice (1, 2), Choice (2)], Collect'Access, Result, Protect => Lock'Access);
      Assert (Result = Success, "protected write " & Result'Image);
      Assert (Has ("/Encrypt") and then Has ("/V 5/R 6") and then Has ("/ExtensionLevel 8"),
              "an AES-256 encryption dictionary, extension level 8");
      Assert (not Has ("% one") and then not Has ("% plain page"), "no stream is in the clear");
      declare
         Data : constant Byte_Array := Bytes_Of (Received);
         Locked, As_User, As_Owner : Documents.Document;
      begin
         Open (Locked, Data, "", Password_Required);
         Open (Locked, Data, "guess", Password_Required);
         Open (As_User, Data, "user");
         declare
            Info : constant Security.Security_Info := Security.Info (As_User);
         begin
            Assert (Info.Encrypted and then Info.Revision = 6 and then Info.Key_Bits = 256
                    and then Info.Streams = Security.AES_256 and then Info.Strings = Security.AES_256
                    and then Info.Metadata_Encrypted, "revision 6, AES-256 throughout");
            Assert (not Info.Owner_Access, "the user password gives no owner access");
            Assert (Info.Allowed.Print and then Info.Allowed.Annotate and then Info.Allowed.Fill_Forms
                    and then not Info.Allowed.Copy and then not Info.Allowed.Modify and then not Info.Allowed.Assemble
                    and then not Info.Allowed.Print_High_Quality, "what was allowed, and no more");
         end;
         Assert (Width (As_User, 1) = 100.0 and then Width (As_User, 2) = 300.0 and then Width (As_User, 3) = 200.0,
                 "three pages from two sources");
         Assert (Note_Of (As_User, 1) = "Secret note", "the note decrypts: " & Note_Of (As_User, 1));
         Assert (Drawn (As_User, 1) > 0, "the square decrypts and is drawn");
         Open (As_Owner, Data, "owner");
         Assert (Security.Info (As_Owner).Owner_Access, "the owner password gives owner access");
      end;
      Security.Protect (Lock, "", "owner", Allowed);
      Received.Clear;
      Copies.Write (Other, [Choice (1)], Collect'Access, Result, Protect => Lock'Access);
      Assert (Result = Success, "write with only an owner password " & Result'Image);
      declare
         Anyone : Documents.Document;
      begin
         Open (Anyone, Bytes_Of (Received));
         Assert (Security.Info (Anyone).Encrypted and then not Security.Info (Anyone).Allowed.Copy
                 and then not Security.Info (Anyone).Owner_Access, "anyone opens it, with what was allowed");
      end;
      Security.Clear (Lock);
      Received.Clear;
      Copies.Write (Other, [Choice (1)], Collect'Access, Result, Protect => Lock'Access);
      Assert (Result = Success and then not Has ("/Encrypt") and then Has ("% plain page"),
              "a cleared protection writes the copy plain");
   end Test_Protected;

   --  Each copy gets a key of its own: two protected copies of one page differ in every encrypted byte run.
   procedure Test_Fresh_Keys (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc : Documents.Document;
      Result : Status;
      Lock : aliased Security.Protection;
   begin
      Open (Doc, Plain);
      Security.Protect (Lock, "same", "");
      Received.Clear;
      Copies.Write (Doc, [Choice (1)], Collect'Access, Result, Protect => Lock'Access);
      declare
         First : constant Byte_Array := Bytes_Of (Received);
      begin
         Received.Clear;
         Copies.Write (Doc, [Choice (1)], Collect'Access, Result, Protect => Lock'Access);
         Assert (Result = Success and then First /= Bytes_Of (Received), "two copies are encrypted differently");
         declare
            One_Copy, Owner_Copy : Documents.Document;
         begin
            Open (One_Copy, First, "same");
            Assert (Security.Info (One_Copy).Owner_Access, "with no owner password the user password is the owner's");
            Open (Owner_Copy, Bytes_Of (Received), "same");
         end;
      end;
   end Test_Fresh_Keys;

   --  An encrypted document is redacted and made smaller as it was decrypted, plain or protected.
   procedure Test_Redact_And_Compact (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Doc : Documents.Document;
      Result : Status;
      Removed : Copies.Redactions.Report;
      Done : Copies.Compactions.Report;
      Lock : aliased Security.Protection;
   begin
      Open (Doc, Encrypted (AES_256), "u");
      Received.Clear;
      Copies.Redactions.Write
        (Doc, [(Page => 1, Box => (Geometry.Point'(0.0, 0.0), Geometry.Point'(30.0, 30.0)))], Collect'Access, Result,
         Removed);
      Assert (Result = Success, "redact " & Result'Image);
      declare
         Copy : Documents.Document;
      begin
         Open (Copy, Bytes_Of (Received));
         --  The square is kept and painted over, as vector graphics are (D55); the note is removed.
         Assert (Note_Of (Copy, 1) = "" and then Removed.Annotations = 1, "the note is removed");
         Assert (Drawn (Copy, 1) >= 2, "the square and the black area are drawn");
      end;
      Received.Clear;
      Copies.Compactions.Write (Doc, (others => <>), Collect'Access, Result, Done);
      Assert (Result = Success, "compact " & Result'Image);
      declare
         Copy : Documents.Document;
      begin
         Open (Copy, Bytes_Of (Received));
         Assert (Note_Of (Copy, 1) = "Secret note" and then Drawn (Copy, 1) > 0, "the smaller copy reads as before");
      end;
      Security.Protect (Lock, "user", "");
      Received.Clear;
      Copies.Compactions.Write (Doc, (others => <>), Collect'Access, Result, Done, Protect => Lock'Access);
      Assert (Result = Success and then Has ("/R 6"), "a protected smaller copy " & Result'Image);
      declare
         Copy : Documents.Document;
      begin
         Open (Copy, Bytes_Of (Received), "user");
         Assert (Note_Of (Copy, 1) = "Secret note" and then Drawn (Copy, 1) > 0, "it opens with its password");
      end;
   end Test_Redact_And_Compact;

   --  A stream naming a crypt filter of its own is refused rather than copied with its filter (D60).
   procedure Test_Own_Crypt_Filter (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      E : constant Enc.Encryption := Enc.Make (AES_128, "u", "owner", ID);
      W : Writer.Writer;
      Doc : Documents.Document;
      Result : Status;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 100 50] >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /Contents 4 0 R >>");
      W.Stream (4, "/Filter /Crypt /DecodeParms << /Name /Identity >>", "% own filter");
      W.Object (5, Enc.Dictionary (E));
      W.Classic_Xref ("<< /Size 6 /Root 1 0 R /Encrypt 5 0 R /ID [" & Enc.Hex (ID) & " " & Enc.Hex (ID) & "] >>");
      Open (Doc, W.Bytes, "u");
      Received.Clear;
      Copies.Write (Doc, [Choice (1)], Collect'Access, Result);
      Assert (Result = Unsupported_Feature, "a crypt filter of its own " & Result'Image);
   end Test_Own_Crypt_Filter;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Encrypted_Sources'Access, "D60-01 encrypted sources are copied decrypted");
      Register_Routine (T, Test_Protected'Access, "D60-02 a protected copy opens with its passwords");
      Register_Routine (T, Test_Fresh_Keys'Access, "D60-03 every protected copy has a key of its own");
      Register_Routine (T, Test_Redact_And_Compact'Access, "D60-05 encrypted documents redacted and made smaller");
      Register_Routine (T, Test_Own_Crypt_Filter'Access, "D60-06 a stream's own crypt filter is refused");
   end Register_Tests;

end Pdflib.Testing.Test_Protected_Copies;
