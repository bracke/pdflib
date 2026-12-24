with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Ada.Strings.Wide_Wide_Unbounded;
with AUnit.Assertions;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Internal.Test_Support;
with Pdflib.Limits;
with Pdflib.Metadata;
with Pdflib.Rendering;
with Pdflib.Security;
with Pdflib.Testing.Encryptor;
with Pdflib.Testing.Writer;
with Pdflib.Text;

package body Pdflib.Testing.Test_Encryption is

   use AUnit.Assertions;

   package Diag renames Pdflib.Diagnostics;
   package DL renames Pdflib.Display_Lists;
   package Enc renames Pdflib.Testing.Encryptor;
   package Sec renames Pdflib.Security;
   package Support renames Pdflib.Internal.Test_Support;

   use type Enc.Cipher;
   use type Sec.Cipher;
   use type Sec.Permissions;
   use type Pdflib.Byte;

   type Text_Access is access constant String;
   type Body_List is array (Positive range <>) of Text_Access;
   subtype Name_List is Body_List;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P04 encrypted documents");
   end Name;

   function Fixture (File : String) return String is (Support.Fixture_Dir & "/encryption/" & File);

   function UTF8 (Text : Wide_Wide_String) return String is
     (Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode (Text));

   --  The text of page 1 (Best_Effort, so undrawable fonts still give text).
   function Page_Text (Doc : Documents.Document) return String is
      List     : DL.Display_List;
      Content  : Pdflib.Text.Extracted_Text;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
   begin
      DL.Build (List, Doc, 1, Messages, Result, DL.Best_Effort);
      Assert (Result in Success | Incomplete_Rendering, "build " & Result'Image);
      Pdflib.Text.Extract (List, Content, Messages, Result);
      Assert (Result in Success | Incomplete_Text, "extract " & Result'Image);
      return UTF8 (Pdflib.Text.Text (Content));
   end Page_Text;

   --  Page 1 rendered at 72 dpi, as R, G, B bytes.
   function Pixels (Doc : Documents.Document) return String is
      List     : DL.Display_List;
      Surface  : Rendering.Surface;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
      Options  : Rendering.Render_Options := Rendering.Default_Options;
   begin
      DL.Build (List, Doc, 1, Messages, Result, DL.Best_Effort);
      Assert (Result in Success | Incomplete_Rendering, "build " & Result'Image);
      Options.Format := Rendering.RGB8;
      Rendering.Render (List, 72.0, Surface, Messages, Result, Options);
      Assert (Result in Success | Incomplete_Rendering, "render " & Result'Image);
      declare
         Out_Text : String (1 .. 3 * Surface.Width * Surface.Height);
         K        : Positive := 1;
      begin
         for Y in 0 .. Surface.Height - 1 loop
            for X in 0 .. Surface.Width - 1 loop
               declare
                  P : constant Rendering.Pixel_Value := Surface.Pixel (X, Y);
               begin
                  Out_Text (K .. K + 2) := [Character'Val (P.R), Character'Val (P.G), Character'Val (P.B)];
                  K := K + 3;
               end;
            end loop;
         end loop;
         return Out_Text;
      end;
   end Pixels;

   function Pixel (Doc : Documents.Document; X, Y : Natural) return Rendering.Pixel_Value is
      List     : DL.Display_List;
      Surface  : Rendering.Surface;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
      Options  : Rendering.Render_Options := Rendering.Default_Options;
   begin
      DL.Build (List, Doc, 1, Messages, Result, DL.Best_Effort);
      Options.Format := Rendering.RGB8;
      Rendering.Render (List, 72.0, Surface, Messages, Result, Options);
      Assert (Result in Success | Incomplete_Rendering, "render " & Result'Image);
      return Surface.Pixel (X, Y);
   end Pixel;

   function Title (Doc : Documents.Document) return String is
      Info     : Metadata.Document_Info;
      Messages : Diag.Diagnostic_List;
      Result   : Status;
   begin
      Metadata.Get_Info (Doc, Info, Messages, Result);
      Assert (Result = Success, "info " & Result'Image);
      return UTF8 (Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String (Info.Texts (Metadata.Title).Text));
   end Title;

   function XMP (Doc : Documents.Document) return String is
      Present : Boolean;
      Result  : Status;
      Data    : constant Byte_Array := Metadata.XMP (Doc, Present, Result);
   begin
      Assert (Result = Success and then Present, "XMP " & Result'Image);
      return Support.To_String (Data);
   end XMP;

   ---------------------------------------------------------------------------
   --  MuPDF-encrypted fixtures
   ---------------------------------------------------------------------------

   procedure MuPDF_Fixtures (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Plain     : Documents.Document;
      Result    : Status;
      Nothing   : constant Sec.Permissions := (others => False);
      type Expectation is record
         File     : access constant String;
         Revision : Natural;
         Cipher   : Sec.Cipher;
         Bits     : Natural;
      end record;
      RC4_40  : aliased constant String := "office-calc-rc4-40.pdf";
      RC4_128 : aliased constant String := "office-calc-rc4-128.pdf";
      AES_128 : aliased constant String := "office-calc-aes-128.pdf";
      AES_256 : aliased constant String := "office-calc-aes-256.pdf";
      Cases   : constant array (1 .. 4) of Expectation :=
        [(RC4_40'Access, 2, Sec.RC4, 40), (RC4_128'Access, 3, Sec.RC4, 128),
         (AES_128'Access, 4, Sec.AES_128, 128), (AES_256'Access, 6, Sec.AES_256, 256)];
   begin
      Documents.Open_File (Plain, Fixture ("office-calc-plain.pdf"), Limits.Default_Profile, Result);
      Assert (Result = Success, "plain fixture " & Result'Image);
      Assert (not Sec.Info (Plain).Encrypted, "an unencrypted document reports no encryption");
      declare
         Text_Plain  : constant String := Page_Text (Plain);
         Image_Plain : constant String := Pixels (Plain);
      begin
         Assert (Text_Plain'Length > 50, "the plain fixture has text");
         for C of Cases loop
            declare
               Name : constant String := C.File.all;
            begin
               --  The user password: the same text and pixels as the plain file.
               declare
                  Doc : Documents.Document;
               begin
                  Documents.Open_File (Doc, Fixture (Name), Limits.Default_Profile, Result, Password => "user");
                  Assert (Result = Success, Name & ": user password " & Result'Image);
                  declare
                     Info : constant Sec.Security_Info := Sec.Info (Doc);
                  begin
                     Assert (Info.Encrypted and then Info.Revision = C.Revision and then Info.Strings = C.Cipher
                             and then Info.Streams = C.Cipher and then Info.Key_Bits = C.Bits,
                             Name & ": revision" & Info.Revision'Image & " " & Info.Strings'Image
                             & Info.Key_Bits'Image);
                     Assert (not Info.Owner_Access, Name & ": the user password gives no owner access");
                     Assert (Info.Allowed = Nothing, Name & ": /P -3904 allows nothing");
                     Assert (Info.Metadata_Encrypted, Name & ": metadata encrypted");
                  end;
                  Assert (Page_Text (Doc) = Text_Plain, Name & ": text differs from the plain file");
                  Assert (Pixels (Doc) = Image_Plain, Name & ": pixels differ from the plain file");
               end;
               --  The owner password opens it with owner access.
               declare
                  Doc : Documents.Document;
               begin
                  Documents.Open_File (Doc, Fixture (Name), Limits.Default_Profile, Result, Password => "owner");
                  Assert (Result = Success and then Sec.Info (Doc).Owner_Access, Name & ": owner " & Result'Image);
                  Assert (Page_Text (Doc) = Text_Plain, Name & ": owner text");
               end;
               --  No password, and a wrong one.
               declare
                  Doc : Documents.Document;
               begin
                  Documents.Open_File (Doc, Fixture (Name), Limits.Default_Profile, Result);
                  Assert (Result = Password_Required, Name & ": no password " & Result'Image);
                  Assert (Documents.Open_Diagnostics (Doc).Contains (Diag.Password_Missing), Name & ": missing");
                  Assert (not Documents.Is_Open (Doc), Name & ": left open");
                  Documents.Open_File (Doc, Fixture (Name), Limits.Default_Profile, Result, Password => "users");
                  Assert (Result = Password_Required, Name & ": wrong password " & Result'Image);
                  Assert (Documents.Open_Diagnostics (Doc).Contains (Diag.Password_Incorrect), Name & ": incorrect");
               end;
            end;
         end loop;
      end;
   end MuPDF_Fixtures;

   --  Two MuPDF AES-256 files whose salts put the revision 6 hash at its
   --  stopping rule's edges: one stops after exactly 63 + 1 rounds with a
   --  last byte that would also have stopped it at 63; the other stops when
   --  the last byte equals the round count minus 32.
   procedure Hash_Edges (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for Name of Name_List'(Text_Access'(new String'("aes-256-hash-round-63.pdf")),
                             Text_Access'(new String'("aes-256-hash-equal-stop.pdf")))
      loop
         for Password of Name_List'(Text_Access'(new String'("user")), Text_Access'(new String'("owner"))) loop
            declare
               Doc    : Documents.Document;
               Result : Status;
            begin
               Documents.Open_File (Doc, Fixture (Name.all), Limits.Default_Profile, Result,
                                    Password => Password.all);
               Assert (Result = Success, Name.all & " " & Password.all & ": " & Result'Image);
               Assert (Sec.Info (Doc).Owner_Access = (Password.all = "owner"), Name.all & ": owner access");
               Assert (Page_Text (Doc) = "Edge", Name.all & ": text '" & Page_Text (Doc) & "'");
            end;
         end loop;
      end loop;
   end Hash_Edges;

   ---------------------------------------------------------------------------
   --  Documents of the test encryptor
   ---------------------------------------------------------------------------

   type Variant is (Plain_Objects, In_Object_Stream, Crypt_Identity_Content, Xref_Stream);

   ID         : constant String := "0123456789abcdef";
   Content    : constant String := "BT /F1 24 Tf 10 60 Td (Hello) Tj ET q 20 0 0 20 150 10 cm /Im Do Q";
   Image_Data : constant String :=
     [Character'Val (255), Character'Val (0), Character'Val (0), Character'Val (0), Character'Val (255),
      Character'Val (0)];
   XMP_Text   : constant String := "<x:xmpmeta xmlns:x=""adobe:ns:meta/"">secret xmp</x:xmpmeta>";
   Title_Text : constant String := "Secret title";

   --  One page: "Hello" in Helvetica, a 2 x 1 red/green image at (150, 10)
   --  scaled to 20 x 20, /Info /Title and a /Metadata stream.
   function Build
     (Settings  : Enc.Config;
      User      : String;
      Owner     : String;
      Form      : Variant := Plain_Objects;
      Info_Body : String := "") return Byte_Array
   is
      E : constant Enc.Encryption := Enc.Make (Settings, User, Owner, ID);
      W : Writer.Writer;
      Keys : constant String :=
        " /Root 1 0 R /Info 8 0 R /Encrypt 9 0 R /ID [" & Enc.Hex (ID) & " " & Enc.Hex (ID) & "]";
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R /Metadata 7 0 R >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] /Resources << /Font << /F1 5 0 R >>"
                & " /XObject << /Im 6 0 R >> >> /Contents 4 0 R >>");
      if Form = Crypt_Identity_Content then
         W.Stream (4, "/Filter /Crypt /DecodeParms << /Name /Identity >>", Content);
      else
         W.Stream (4, "", Enc.Encrypt (E, Settings.Streams, 4, Content));
      end if;
      W.Object (5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>");
      W.Stream (6, "/Type /XObject /Subtype /Image /Width 2 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8",
                Enc.Encrypt (E, Settings.Streams, 6, Image_Data));
      W.Stream (7, "/Type /Metadata /Subtype /XML",
                (if Settings.Encrypt_Metadata then Enc.Encrypt (E, Settings.Streams, 7, XMP_Text) else XMP_Text));
      if Info_Body /= "" then
         W.Object (8, Info_Body);
      elsif Form = In_Object_Stream then
         --  Members of an object stream are not encrypted themselves; the stream is.
         declare
            Head : constant String := "8 0 ";
            Data : constant String := Head & "<< /Title " & Enc.Hex (Title_Text) & " >> ";
         begin
            W.Stream (10, "/Type /ObjStm /N 1 /First" & Natural'Image (Head'Length),
                      Enc.Encrypt (E, Settings.Streams, 10, Data));
            W.Mark_Compressed (8, 10, 0);
         end;
      else
         W.Object (8, "<< /Title " & Enc.Literal (E, 8, Title_Text) & " >>");
      end if;
      W.Object (9, Enc.Dictionary (E));
      --  Compressed entries need a cross-reference stream.
      if Form in Xref_Stream | In_Object_Stream then
         W.Stream_Xref (11, Keys);
      else
         W.Classic_Xref ("<< /Size 11" & Keys & " >>");
      end if;
      return W.Bytes;
   end Build;

   --  Opens Data with Password and checks every encrypted part reads back.
   procedure Check
     (Label : String; Data : Byte_Array; Password : String; Owner : Boolean; Metadata_Encrypted : Boolean := True)
   is
      Doc    : Documents.Document;
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Password => Password);
      Assert (Result = Success, Label & ": open " & Result'Image & " "
              & (if Result = Success then ""
                 else Diag.Identifier (Documents.Open_Diagnostics (Doc).Primary_Failure.Id)));
      Assert (Sec.Info (Doc).Encrypted, Label & ": encrypted");
      Assert (Sec.Info (Doc).Owner_Access = Owner, Label & ": owner access");
      Assert (Sec.Info (Doc).Metadata_Encrypted = Metadata_Encrypted, Label & ": metadata flag");
      Assert (Title (Doc) = Title_Text, Label & ": title '" & Title (Doc) & "'");
      declare
         Meta : constant String := XMP (Doc);
      begin
         Assert (Meta = XMP_Text, Label & ": XMP");
      end;
      Assert (Page_Text (Doc) = "Hello", Label & ": text '" & Page_Text (Doc) & "'");
      declare
         Red   : constant Rendering.Pixel_Value := Pixel (Doc, 155, 80);
         Green : constant Rendering.Pixel_Value := Pixel (Doc, 165, 80);
      begin
         Assert (Red.R = 255 and then Red.G = 0 and then Red.B = 0, Label & ": red image pixel");
         Assert (Green.R = 0 and then Green.G = 255 and then Green.B = 0, Label & ": green image pixel");
      end;
   end Check;

   procedure Refused (Label : String; Data : Byte_Array; Password : String; Expected : Status; Code : Diag.Code) is
      Doc    : Documents.Document;
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Password => Password);
      Assert (Result = Expected, Label & ": " & Result'Image);
      Assert (Documents.Open_Diagnostics (Doc).Contains (Code), Label & ": diagnostic " & Code'Image);
      Assert (not Documents.Is_Open (Doc), Label & ": left open");
   end Refused;

   type Named_Config is record
      Label    : access constant String;
      Settings : Enc.Config;
   end record;

   L1  : aliased constant String := "V1 R2 RC4-40";
   L2  : aliased constant String := "V2 R3 RC4-128";
   L3  : aliased constant String := "V2 R3 RC4-56";
   L4  : aliased constant String := "V4 R4 RC4 crypt filter";
   L5  : aliased constant String := "V4 R4 AESV2";
   L6  : aliased constant String := "V4 R4 identity strings, AESV2 streams";
   L7  : aliased constant String := "V4 R4 AESV2, metadata not encrypted";
   L8  : aliased constant String := "V5 R5 AESV3";
   L9  : aliased constant String := "V5 R6 AESV3";
   L10 : aliased constant String := "V5 R6 AESV3, metadata not encrypted";

   Matrix : constant array (1 .. 10) of Named_Config :=
     [(L1'Access, (Version => 1, Revision => 2, Key_Bytes => 5, Strings => Enc.RC4, Streams => Enc.RC4, others => <>)),
      (L2'Access, (Version => 2, Revision => 3, Key_Bytes => 16, Strings => Enc.RC4, Streams => Enc.RC4,
                   others => <>)),
      (L3'Access, (Version => 2, Revision => 3, Key_Bytes => 7, Strings => Enc.RC4, Streams => Enc.RC4,
                   others => <>)),
      (L4'Access, (Version => 4, Revision => 4, Key_Bytes => 16, Strings => Enc.RC4, Streams => Enc.RC4,
                   others => <>)),
      (L5'Access, (Version => 4, Revision => 4, others => <>)),
      (L6'Access, (Version => 4, Revision => 4, Strings => Enc.Identity, others => <>)),
      (L7'Access, (Version => 4, Revision => 4, Encrypt_Metadata => False, others => <>)),
      (L8'Access, (Version => 5, Revision => 5, Key_Bytes => 32, Strings => Enc.AESV3, Streams => Enc.AESV3,
                   others => <>)),
      (L9'Access, (Version => 5, Revision => 6, Key_Bytes => 32, Strings => Enc.AESV3, Streams => Enc.AESV3,
                   others => <>)),
      (L10'Access, (Version => 5, Revision => 6, Key_Bytes => 32, Strings => Enc.AESV3, Streams => Enc.AESV3,
                    Encrypt_Metadata => False, others => <>))];

   procedure Every_Revision (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for M of Matrix loop
         declare
            Label : constant String := M.Label.all;
            Data  : constant Byte_Array := Build (M.Settings, "u", "o");
         begin
            Check (Label & " user", Data, "u", Owner => False, Metadata_Encrypted => M.Settings.Encrypt_Metadata);
            Check (Label & " owner", Data, "o", Owner => True, Metadata_Encrypted => M.Settings.Encrypt_Metadata);
            Refused (Label & " no password", Data, "", Password_Required, Diag.Password_Missing);
            Refused (Label & " wrong password", Data, "uo", Password_Required, Diag.Password_Incorrect);
            declare
               Doc    : Documents.Document;
               Result : Status;
            begin
               Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Password => "u");
               declare
                  Info : constant Sec.Security_Info := Sec.Info (Doc);
               begin
                  Assert (Info.Revision = M.Settings.Revision
                          and then Info.Key_Bits = 8 * (if M.Settings.Revision = 2 then 5 else M.Settings.Key_Bytes),
                          Label & ": revision and key length");
                  Assert (Info.Strings = (case M.Settings.Strings is
                                             when Enc.Identity => Sec.None, when Enc.RC4 => Sec.RC4,
                                             when Enc.AESV2 => Sec.AES_128, when Enc.AESV3 => Sec.AES_256),
                          Label & ": string cipher");
                  Assert (Info.Allowed = (others => True), Label & ": /P -4 allows everything");
               end;
            end;
         end;
      end loop;
      --  Empty user passwords open without one.
      Check ("R3 empty user password", Build (Matrix (2).Settings, "", "o"), "", Owner => False);
      Check ("R6 empty user password", Build (Matrix (9).Settings, "", "o"), "", Owner => False);
      Check ("R6 empty user password, owner", Build (Matrix (9).Settings, "", "o"), "o", Owner => True);
   end Every_Revision;

   procedure Object_Forms (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for M of Matrix loop
         for Form in In_Object_Stream .. Xref_Stream loop
            if Form /= Crypt_Identity_Content or else M.Settings.Version >= 4 then
               Check (M.Label.all & " " & Form'Image, Build (M.Settings, "u", "o", Form), "u", Owner => False,
                      Metadata_Encrypted => M.Settings.Encrypt_Metadata);
            end if;
         end loop;
      end loop;
      --  A /Crypt filter in a document that is not encrypted is still unsupported.
      declare
         W      : Writer.Writer;
         Doc    : Documents.Document;
         List   : DL.Display_List;
         Msgs   : Diag.Diagnostic_List;
         Result : Status;
      begin
         W.Header;
         W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
         W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
         W.Object (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] /Contents 4 0 R >>");
         W.Stream (4, "/Filter /Crypt", "0 0 1 rg 0 0 10 10 re f");
         W.Classic_Xref ("<< /Size 5 /Root 1 0 R >>");
         Documents.Open_Memory (Doc, W.Bytes, Limits.Default_Profile, Result);
         Assert (Result = Success, "unencrypted /Crypt document opens");
         DL.Build (List, Doc, 1, Msgs, Result);
         Assert (Result = Unsupported_Feature and then Msgs.Contains (Diag.Filter_Unsupported),
                 "/Crypt without encryption: " & Result'Image);
      end;
   end Object_Forms;

   procedure Passwords (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R4 : constant Enc.Config := Matrix (5).Settings;
      R2 : constant Enc.Config := Matrix (1).Settings;
      R6 : constant Enc.Config := Matrix (9).Settings;
      E_Acute_Latin : constant String := [1 => Character'Val (16#E9#)];
      E_Acute_UTF8  : constant String := [Character'Val (16#C3#), Character'Val (16#A9#)];
      Combining     : constant String := "e" & [Character'Val (16#CC#), Character'Val (16#81#)];
      NBSP          : constant String := [Character'Val (16#C2#), Character'Val (16#A0#)];
      Long_40       : constant String := "0123456789012345678901234567890123456789";
      Long_130      : constant String (1 .. 130) := [others => 'p'];
   begin
      --  Revisions 2 to 4 hash the PDFDocEncoding bytes of a UTF-8 password.
      Check ("R4 PDFDocEncoding password", Build (R4, E_Acute_Latin, "o"), E_Acute_UTF8, Owner => False);
      Check ("R4 password that is not UTF-8", Build (R4, E_Acute_Latin, "o"), E_Acute_Latin, Owner => False);
      Check ("R4 owner in PDFDocEncoding", Build (R4, "u", E_Acute_Latin), E_Acute_UTF8, Owner => True);
      --  Only the first 32 bytes count.
      Check ("R2 long password", Build (R2, Long_40, "o"), Long_40, Owner => False);
      Check ("R2 long password, first 32 bytes", Build (R2, Long_40, "o"), Long_40 (1 .. 32), Owner => False);
      --  Revision 6: SASLprep maps non-ASCII spaces and composes; 127 bytes count.
      Check ("R6 NFC password", Build (R6, E_Acute_UTF8, "o"), Combining, Owner => False);
      Check ("R6 no-break space", Build (R6, "a b", "o"), "a" & NBSP & "b", Owner => False);
      Check ("R6 soft hyphen removed", Build (R6, "ab", "o"), "a" & [Character'Val (16#C2#), Character'Val (16#AD#)]
             & "b", Owner => False);
      Check ("R6 long password", Build (R6, Long_130 (1 .. 127), "o"), Long_130, Owner => False);
      Refused ("R6 truncated too far", Build (R6, Long_130 (1 .. 127), "o"), Long_130 (1 .. 126), Password_Required,
               Diag.Password_Incorrect);
      --  Owner and user passwords that are equal give owner access.
      Check ("R4 equal passwords", Build (R4, "same", "same"), "same", Owner => True);
      Check ("R6 equal passwords", Build (R6, "same", "same"), "same", Owner => True);
   end Passwords;

   procedure Permission_Flags (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R4 : Enc.Config := Matrix (5).Settings;
      R2 : Enc.Config := Matrix (1).Settings;
      Doc    : Documents.Document;
      Result : Status;
   begin
      --  -44: bits 4 (modify) and 6 (annotate) clear.
      R4.P := -44;
      R2.P := -44;
      Documents.Open_Memory (Doc, Build (R4, "u", "o"), Limits.Default_Profile, Result, Password => "u");
      Assert (Result = Success, "R4 -44 opens");
      Assert (Sec.Info (Doc).Allowed
              = (Print => True, Print_High_Quality => True, Modify => False, Copy => True, Annotate => False,
                 Fill_Forms => True, Extract_For_Accessibility => True, Assemble => True), "R4 /P -44");
      Documents.Close (Doc);
      Documents.Open_Memory (Doc, Build (R2, "u", "o"), Limits.Default_Profile, Result, Password => "u");
      Assert (Result = Success, "R2 -44 opens");
      Assert (Sec.Info (Doc).Allowed
              = (Print => True, Print_High_Quality => True, Modify => False, Copy => True, Annotate => False,
                 Fill_Forms => False, Extract_For_Accessibility => True, Assemble => False), "R2 /P -44");
      Documents.Close (Doc);
      --  Permissions are reported, not enforced: text still extracts.
      R4.P := -3904;
      Documents.Open_Memory (Doc, Build (R4, "u", "o"), Limits.Default_Profile, Result, Password => "u");
      Assert (not Sec.Info (Doc).Allowed.Copy and then Page_Text (Doc) = "Hello", "copy flag not enforced");
      Documents.Close (Doc);
      --  /Perms that does not repeat /P is a warning.
      declare
         R6 : Enc.Config := Matrix (9).Settings;
      begin
         R6.Corrupt_Perms := True;
         Documents.Open_Memory (Doc, Build (R6, "u", "o"), Limits.Default_Profile, Result, Password => "u");
         Assert (Result = Success, "inconsistent /Perms still opens");
         Assert (Documents.Open_Diagnostics (Doc).Contains (Diag.Permissions_Inconsistent), "/Perms warning");
         Documents.Close (Doc);
         R6.Corrupt_Perms := False;
         R6.Perms_Metadata := True;
         Documents.Open_Memory (Doc, Build (R6, "u", "o"), Limits.Default_Profile, Result, Password => "u");
         Assert (Result = Success, "/Perms with a contradicting metadata flag still opens");
         Assert (Documents.Open_Diagnostics (Doc).Contains (Diag.Permissions_Inconsistent), "/Perms metadata warning");
         Documents.Close (Doc);
         R6.Perms_Metadata := False;
         Documents.Open_Memory (Doc, Build (R6, "u", "o"), Limits.Default_Profile, Result, Password => "u");
         Assert (not Documents.Open_Diagnostics (Doc).Contains (Diag.Permissions_Inconsistent),
                 "consistent /Perms gives no warning");
      end;
   end Permission_Flags;


   --  Data with the first occurrence of From (which must exist) replaced by To, padded with spaces to its length.
   function Patched (Data : Byte_Array; From : String; To : String) return Byte_Array
   with Pre => To'Length <= From'Length
   is
      Text : String := Support.To_String (Data);
      Wide : constant String := To & [1 .. From'Length - To'Length => ' '];
   begin
      for K in Text'First .. Text'Last - From'Length + 1 loop
         if Text (K .. K + From'Length - 1) = From then
            Text (K .. K + From'Length - 1) := Wide;
            return Support.To_Bytes (Text);
         end if;
      end loop;
      raise Program_Error with "no " & From;
   end Patched;

   procedure Dictionary_Edges (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      RC4_Filter : constant Enc.Config := Matrix (4).Settings;
      AESV2      : constant Enc.Config := Matrix (5).Settings;
      R6         : constant Enc.Config := Matrix (9).Settings;

      --  The /Title of Doc, or the status of reading it.
      function Title_Or_Status (Doc : Documents.Document) return String is
         Info     : Metadata.Document_Info;
         Messages : Diag.Diagnostic_List;
         Result   : Status;
      begin
         Metadata.Get_Info (Doc, Info, Messages, Result);
         return (if Result = Success then Title (Doc) else Result'Image);
      end Title_Or_Status;
   begin
      --  A crypt filter /Length in bits (40 .. 128, a multiple of 8) is read as bytes.
      Check ("CF /Length 128 bits", Patched (Build (RC4_Filter, "u", "o"), " /Length 16 >>", "/Length 128 >>"),
             "u", Owner => False);
      --  Only strings are encrypted: the key length comes from the string filter.
      Check ("RC4 strings, identity streams",
             Build ((Version => 4, Revision => 4, Key_Bytes => 16, Strings => Enc.RC4, Streams => Enc.Identity,
                     others => <>), "u", "o"), "u", Owner => False);
      --  A stream whose filter array starts with /Crypt /Identity.
      Check ("filter array [/Crypt]",
             Patched (Build (AESV2, "u", "o", Crypt_Identity_Content),
                      "/Filter /Crypt /DecodeParms << /Name /Identity >>",
                      "/Filter[/Crypt]/DecodeParms[<</Name/Identity>>]"), "u", Owner => False);
      --  An AES string of the IV alone is the empty string.
      declare
         Doc    : Documents.Document;
         Result : Status;
      begin
         Documents.Open_Memory (Doc, Build (AESV2, "u", "o", Info_Body => "<< /Title <" & [1 .. 32 => 'A'] & "> >>"),
                                Limits.Default_Profile, Result, Password => "u");
         Assert (Result = Success and then Title_Or_Status (Doc) = "",
                 "an IV alone decrypts to the empty string: " & Title_Or_Status (Doc));
      end;
      --  /Contents of a signature dictionary is not encrypted (a 1-byte AES string would be malformed).
      declare
         Doc    : Documents.Document;
         Result : Status;
         E      : constant Enc.Encryption := Enc.Make (AESV2, "u", "o", ID);
      begin
         Documents.Open_Memory (Doc, Build (AESV2, "u", "o", Info_Body => "<< /Title " & Enc.Literal (E, 8, "plain")
                                            & " /ByteRange [0 1 2 3] /Contents <00> /Filter /Adobe.PPKLite >>"),
                                Limits.Default_Profile, Result, Password => "u");
         Assert (Result = Success and then Title_Or_Status (Doc) = "plain",
                 "signature strings stay as they are: " & Title_Or_Status (Doc));
      end;
      --  Revision 6 without /Perms: opened, with a warning.
      declare
         Doc    : Documents.Document;
         Result : Status;
      begin
         Documents.Open_Memory (Doc, Patched (Build (R6, "u", "o"), "/Perms", "/Xerms"), Limits.Default_Profile,
                                Result, Password => "u");
         Assert (Result = Success, "R6 without /Perms: " & Result'Image);
         Assert (Documents.Open_Diagnostics (Doc).Contains (Diag.Permissions_Inconsistent), "missing /Perms warned");
      end;
      --  Malformed dictionaries.
      Refused ("/P beyond 32 bits",
               Patched (Build ((AESV2 with delta P => 1_000_000_000), "u", "o"), " 1000000000", "99000000000"), "u",
               Invalid_Document, Diag.Encryption_Malformed);
      Refused ("V5 with an AESV2 crypt filter", Patched (Build (R6, "u", "o"), "/CFM /AESV3", "/CFM /AESV2"), "u",
               Invalid_Document, Diag.Encryption_Malformed);
      Refused ("V4 with an AESV3 crypt filter", Patched (Build (AESV2, "u", "o"), "/CFM /AESV2", "/CFM /AESV3"), "u",
               Invalid_Document, Diag.Encryption_Malformed);
      --  Passwords that are not valid UTF-8, or not PDFDocEncoding, are used as their bytes: here wrong.
      Refused ("R6, invalid UTF-8 password", Build (R6, "u", "o"), [1 => Character'Val (16#FF#)], Password_Required,
               Diag.Password_Incorrect);
      Refused ("R4, password outside PDFDocEncoding", Build (AESV2, "u", "o"),
               UTF8 ([1 => Wide_Wide_Character'Val (16#65E5#)]), Password_Required, Diag.Password_Incorrect);
   end Dictionary_Edges;

   procedure Refusals (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R4 : constant Enc.Config := Matrix (5).Settings;

      --  A document with an /Encrypt dictionary Text and objects that are never reached.
      function With_Dictionary (Text : String; Direct : Boolean := False) return Byte_Array is
         W : Writer.Writer;
      begin
         W.Header;
         W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
         W.Object (2, "<< /Type /Pages /Kids [] /Count 0 >>");
         if Direct then
            W.Classic_Xref ("<< /Size 3 /Root 1 0 R /Encrypt " & Text & " /ID [<00> <00>] >>");
         else
            W.Object (3, Text);
            W.Classic_Xref ("<< /Size 4 /Root 1 0 R /Encrypt 3 0 R /ID [<00> <00>] >>");
         end if;
         return W.Bytes;
      end With_Dictionary;

      Full : constant String := " /O <" & [1 .. 64 => '0'] & "> /U <" & [1 .. 64 => '0'] & "> /P -4";
   begin
      Refused ("public-key handler", With_Dictionary ("<< /Filter /Adobe.PubSec /V 4 /R 4" & Full & " >>"), "",
               Encrypted_Document, Diag.Encryption_Present);
      Refused ("version 3", With_Dictionary ("<< /Filter /Standard /V 3 /R 3" & Full & " >>"), "",
               Encrypted_Document, Diag.Encryption_Present);
      Refused ("revision 7", With_Dictionary ("<< /Filter /Standard /V 5 /R 7" & Full & " >>"), "",
               Encrypted_Document, Diag.Encryption_Present);
      Refused ("crypt filter /None",
               With_Dictionary ("<< /Filter /Standard /V 4 /R 4" & Full & " /CF << /X << /CFM /None >> >> /StmF /X"
                                & " /StrF /X >>"), "", Encrypted_Document, Diag.Encryption_Present);
      Refused ("unknown crypt filter name",
               With_Dictionary ("<< /Filter /Standard /V 4 /R 4" & Full & " /StmF /Missing >>"), "",
               Encrypted_Document, Diag.Encryption_Present);
      Refused ("no /O", With_Dictionary ("<< /Filter /Standard /V 2 /R 3 /U <" & [1 .. 64 => '0'] & "> /P -4 >>"),
               "", Invalid_Document, Diag.Encryption_Malformed);
      Refused ("short /U", With_Dictionary ("<< /Filter /Standard /V 1 /R 2 /O <00> /U <00> /P -4 >>"), "",
               Invalid_Document, Diag.Encryption_Malformed);
      Refused ("no /P", With_Dictionary ("<< /Filter /Standard /V 2 /R 3 /O <00> /U <00> >>"), "",
               Invalid_Document, Diag.Encryption_Malformed);
      Refused ("/Length 44", With_Dictionary ("<< /Filter /Standard /V 2 /R 3 /Length 44" & Full & " >>"), "",
               Invalid_Document, Diag.Encryption_Malformed);
      Refused ("V5 with short /OE",
               With_Dictionary ("<< /Filter /Standard /V 5 /R 6 /O <" & [1 .. 96 => '0'] & "> /U <" & [1 .. 96 => '0']
                                & "> /OE <00> /UE <00> /P -4 /CF << /A << /CFM /AESV3 >> >> /StmF /A /StrF /A >>"),
               "", Invalid_Document, Diag.Encryption_Malformed);
      Refused ("/Encrypt is a number", With_Dictionary ("5", Direct => True), "", Invalid_Document,
               Diag.Encryption_Malformed);
      Refused ("direct /Encrypt, wrong password",
               With_Dictionary ("<< /Filter /Standard /V 2 /R 3" & Full & " >>", Direct => True), "x",
               Password_Required, Diag.Password_Incorrect);
      --  Malformed AES data: a string that is not whole blocks, and bad padding.
      declare
         E : constant Enc.Encryption := Enc.Make (R4, "u", "o", ID);
         Good : constant String := Enc.Encrypt (E, Enc.AESV2, 8, "Secret title");
         Torn : constant String := Good (Good'First .. Good'Last - 4);
         Bad  : String := Good;
      begin
         Bad (Bad'Last) := Character'Val ((Character'Pos (Bad (Bad'Last)) + 1) mod 256);
         for Info_Body of Body_List'(Text_Access'(new String'("<< /Title " & Enc.Hex (Torn) & " >>")),
                                     Text_Access'(new String'("<< /Title " & Enc.Hex (Bad) & " >>")))
         loop
            declare
               Doc      : Documents.Document;
               Result   : Status;
               Info     : Metadata.Document_Info;
               Messages : Diag.Diagnostic_List;
            begin
               Documents.Open_Memory (Doc, Build (R4, "u", "o", Info_Body => Info_Body.all), Limits.Default_Profile,
                                      Result, Password => "u");
               Assert (Result = Success, "a bad string does not stop the open");
               Metadata.Get_Info (Doc, Info, Messages, Result);
               Assert (Result = Invalid_Document and then Messages.Contains (Diag.Decryption_Failed),
                       "malformed AES string: " & Result'Image);
            end;
         end loop;
      end;
   end Refusals;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, MuPDF_Fixtures'Access,
                        "P04-04 MuPDF fixtures: RC4-40, RC4-128, AES-128, AES-256 read as the plain file");
      Register_Routine (T, Hash_Edges'Access, "P04-04 revision 6 hash: both edges of the stopping rule");
      Register_Routine (T, Every_Revision'Access,
                        "P04-04 every revision and crypt filter: strings, streams, images, metadata, passwords");
      Register_Routine (T, Object_Forms'Access,
                        "P04-04 object streams, /Crypt /Identity streams and cross-reference streams");
      Register_Routine (T, Passwords'Access, "P04-04 passwords: PDFDocEncoding, SASLprep, truncation, owner access");
      Register_Routine (T, Permission_Flags'Access, "P04-04 permissions are reported, not enforced; /Perms check");
      Register_Routine (T, Dictionary_Edges'Access,
                        "P04-04 crypt filter forms, IV-only strings, signatures, missing /Perms, malformed V4/V5");
      Register_Routine (T, Refusals'Access,
                        "P04-04 refusals: unsupported handlers, malformed dictionaries, malformed AES data");
   end Register_Tests;

end Pdflib.Testing.Test_Encryption;
