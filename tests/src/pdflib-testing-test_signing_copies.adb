with Ada.Containers.Vectors;
with Ada.Streams;
with Ada.Strings.Unbounded;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Ada.Strings.Wide_Wide_Unbounded;
with AUnit.Assertions;
with CryptoLib.Certificates;
with CryptoLib.Errors;
with CryptoLib.RSA;
with CryptoLib.Random;
with Pdflib.Annotation_Copies;
with Pdflib.Diagnostics;
with Pdflib.Documents;
with Pdflib.Forms;
with Pdflib.Limits;
with Pdflib.Signatures;
with Pdflib.Testing.Encryptor;
with Pdflib.Testing.Writer;

package body Pdflib.Testing.Test_Signing_Copies is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Byte;
   use type CryptoLib.Certificates.Certificate_Status;
   use type CryptoLib.Errors.Status;
   use type Pdflib.Signatures.Integrity_Result;
   use type Pdflib.Signatures.Coverage_Result;
   use type Pdflib.Signatures.Signature_Format;
   use type Pdflib.Signatures.Digest_Kind;

   package Copies renames Pdflib.Annotation_Copies;
   package Sig renames Pdflib.Signatures;
   package Enc renames Pdflib.Testing.Encryptor;
   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte);

   Received : Byte_Vectors.Vector;

   procedure Collect (Data : Byte_Array) is
   begin
      for B of Data loop
         Received.Append (B);
      end loop;
   end Collect;

   function Text_Of (Data : Byte_Array) return String is ([for I in Data'Range => Character'Val (Data (I))]);

   function Wide (Text : Ada.Strings.Wide_Wide_Unbounded.Unbounded_Wide_Wide_String) return String is
     (Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode (Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String (Text)));

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("D57 signed copies");
   end Name;

   --  One page with a link, with an indirect form holding a text field "Name" when Form is set.
   function Source (Form : Boolean := False) return Byte_Array is
      W : Writer.Writer;
   begin
      W.Header;
      W.Object (1, "<< /Type /Catalog /Pages 2 0 R" & (if Form then " /AcroForm 6 0 R" else "") & " >>");
      W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 100] >>");
      W.Object (3, "<< /Type /Page /Parent 2 0 R /Annots [4 0 R" & (if Form then " 7 0 R" else "") & "] >>");
      W.Object (4, "<< /Type /Annot /Subtype /Link /Rect [0 0 10 10] >>");
      W.Object (5, "<< >>");
      if Form then
         W.Object (6, "<< /Fields [7 0 R] >>");
         W.Object (7, "<< /Type /Annot /Subtype /Widget /FT /Tx /T (Name) /V (Alice) /Rect [20 20 120 40]"
                   & " /P 3 0 R >>");
         W.Classic_Xref ("<< /Size 8 /Root 1 0 R >>");
      else
         W.Classic_Xref ("<< /Size 6 /Root 1 0 R >>");
      end if;
      return W.Bytes;
   end Source;

   type Key is (RSA, P256, P384, Ed25519);

   --  A PKCS#12 bundle, password "secret", of a self-signed certificate named after Kind and its key.
   function Bundle (Kind : Key) return Unbounded_String is
      Certificate, Private_Key, Data : Unbounded_String;
      Outcome : CryptoLib.Certificates.Certificate_Status;
   begin
      if Kind = RSA then
         declare
            Rng : CryptoLib.Random.Random_Source;
            N, D : Ada.Streams.Stream_Element_Array (1 .. 256);
            E : Ada.Streams.Stream_Element_Array (1 .. 3);
            P, Q, DP, DQ, QI : Ada.Streams.Stream_Element_Array (1 .. 128);
         begin
            CryptoLib.Random.Initialize_Production (Rng);
            Assert (CryptoLib.RSA.Generate_Keypair_With_Primes
                      (CryptoLib.RSA.RSA_2048, Rng, N, E, D, P, Q, DP, DQ, QI) = CryptoLib.Errors.Ok,
                    "an RSA key");
            Private_Key := To_Unbounded_String (CryptoLib.Certificates.RSA_Private_Key_PEM (N, E, D, P, Q, DP, DQ, QI));
            Outcome := CryptoLib.Certificates.Create_CA_For_Key ("signer-" & Kind'Image, To_String (Private_Key),
                                                                 Certificate);
         end;
      else
         Outcome := CryptoLib.Certificates.Create_Local_CA
           ("signer-" & Kind'Image, Certificate, Private_Key,
            (case Kind is when P256 => CryptoLib.Certificates.P256_Key, when P384 => CryptoLib.Certificates.P384_Key,
             when others => CryptoLib.Certificates.Ed25519_Key));
      end if;
      Assert (Outcome = CryptoLib.Certificates.Ok, "a certificate for " & Kind'Image & ": " & Outcome'Image);
      Assert (CryptoLib.Certificates.Generate_PKCS12
                (To_String (Certificate), To_String (Private_Key), "signer", "secret", Data, Iterations => 2_048)
              = CryptoLib.Certificates.Ok, "a bundle for " & Kind'Image);
      return Data;
   end Bundle;

   --  The copy of Data signed with Request; Expect is what writing returns, Password opens Data.
   function Signed
     (Data : Byte_Array; Request : Copies.Signature_Request; Expect : Status := Success; Password : String := "")
      return Byte_Array
   is
      Doc : Documents.Document;
      Result : Status;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Password => Password);
      Assert (Result = Success, "open " & Result'Image);
      Received.Clear;
      Copies.Write (Doc, Copies.Markup_Vectors.Empty_Vector, Copies.Fill_Vectors.Empty_Vector,
                    Copies.Edit_Vectors.Empty_Vector, Request, Collect'Access, Result);
      Assert (Result = Expect, "signing gave " & Result'Image & ", not " & Expect'Image);
      return [for I in 1 .. Natural (Received.Length) => Received (I)];
   end Signed;

   function Signatures_Of (Data : Byte_Array; Password : String := "") return Sig.Signature_List is
      Doc : Documents.Document;
      Result : Status;
      List : Sig.Signature_List;
      Messages : Diagnostics.Diagnostic_List;
   begin
      Documents.Open_Memory (Doc, Data, Limits.Default_Profile, Result, Repair => False, Password => Password);
      Assert (Result = Success, "the signed copy opens without repair: " & Result'Image);
      Sig.Get_Signatures (Doc, Sig.Empty_Store, (others => <>), List, Messages, Result);
      Assert (Result = Success, "its signatures are read: " & Result'Image);
      return List;
   end Signatures_Of;

   function Request (Kind : Key; Field : String := "") return Copies.Signature_Request is
     ((Bundle => Bundle (Kind), Password => To_Unbounded_String ("secret"),
       Field_Name => To_Unbounded_String (Field), Reason => To_Unbounded_String ("Approved"),
       Location => To_Unbounded_String ("K" & Character'Val (16#C3#) & Character'Val (16#B8#) & "benhavn"),
       Time => "20261228120000"));

   --  Every kind of key signs the whole copy, which keeps the source's bytes in front and reads as intact,
   --  with the reason, place, signer and digest it was made with; a changed byte is then seen.
   procedure Test_Keys (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Original : constant Byte_Array := Source;
   begin
      for Kind in Key loop
         declare
            Copy : constant Byte_Array := Signed (Original, Request (Kind));
            List : constant Sig.Signature_List := Signatures_Of (Copy);
         begin
            Assert (Copy'Length > Original'Length and then Copy (1 .. Original'Length) = Original,
                    Kind'Image & ": the source's bytes come first, unchanged");
            Assert (List.Length = 1, Kind'Image & ": one signature, not" & List.Length'Image);
            declare
               Info : constant Sig.Signature_Info := List.Element (1);
            begin
               Assert (Info.Integrity = Sig.Intact, Kind'Image & ": intact, not " & Info.Integrity'Image);
               Assert (Info.Coverage = Sig.Whole_Document, Kind'Image & ": covers the copy, " & Info.Coverage'Image);
               Assert (Info.Format = Sig.PKCS7_Detached, Kind'Image & ": detached, " & Info.Format'Image);
               Assert (Info.Digest = (case Kind is when P384 => Sig.SHA384, when Ed25519 => Sig.SHA512,
                                      when others => Sig.SHA256), Kind'Image & ": digest " & Info.Digest'Image);
               Assert (Wide (Info.Field_Name) = "Signature1", Kind'Image & ": field " & Wide (Info.Field_Name));
               Assert (Wide (Info.Signer) = "signer-" & Kind'Image, Kind'Image & ": signer " & Wide (Info.Signer));
               Assert (Wide (Info.Reason) = "Approved"
                       and then Wide (Info.Location) = To_String (Request (P256).Location),
                       Kind'Image & ": reason and place");
            end;
            if Kind = P256 then
               declare
                  Changed : Byte_Array := Copy;
                  At_Link : constant Natural := Ada.Strings.Unbounded.Index
                    (To_Unbounded_String (Text_Of (Copy)), "/Link");
               begin
                  Changed (At_Link + 1) := Character'Pos ('X');
                  Assert (Signatures_Of (Changed).Element (1).Integrity = Sig.Altered,
                          "a changed byte under the signature is seen");
               end;
            end if;
         end;
      end loop;
   end Test_Keys;

   --  In a document with a form the new field joins its fields under a free name; a second signature in a
   --  later update leaves the first intact over its own revision.
   procedure Test_Second_Signature (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Once : constant Byte_Array := Signed (Source (Form => True), Request (P256));
      Twice : constant Byte_Array := Signed (Once, Request (Ed25519));
      List : constant Sig.Signature_List := Signatures_Of (Twice);
      Doc : Documents.Document;
      Result : Status;
      Form : Forms.Form_Info;
      Fields : Forms.Field_List;
      Messages : Diagnostics.Diagnostic_List;
   begin
      Assert (List.Length = 2, "two signatures, not" & List.Length'Image);
      Assert (List.Element (1).Integrity = Sig.Intact and then List.Element (1).Coverage = Sig.Earlier_Revision,
              "the first is intact over its revision: " & List.Element (1).Integrity'Image & " "
              & List.Element (1).Coverage'Image);
      Assert (List.Element (2).Integrity = Sig.Intact and then List.Element (2).Coverage = Sig.Whole_Document,
              "the second covers the copy");
      Assert (Wide (List.Element (1).Field_Name) = "Signature1" and then Wide (List.Element (2).Field_Name)
              = "Signature2", "each gets the first free name");
      Documents.Open_Memory (Doc, Twice, Limits.Default_Profile, Result);
      Forms.Get_Fields (Doc, Form, Fields, Messages, Result);
      Assert (Result = Success and then Fields.Length = 3, "the form keeps Name and gains both fields:"
              & Fields.Length'Image);
      Assert (Ada.Strings.Unbounded.Index (To_Unbounded_String (Text_Of (Twice)), "/SigFlags 3") > 0,
              "the form says it is signed");
      declare
         Unused : constant Byte_Array := Signed (Source (Form => True), Request (P256, "Name"), Invalid_Argument);
      begin
         null;
      end;
      Assert (Wide (Signatures_Of (Signed (Source (Form => True), Request (P256, "Approval"))).Element (1).Field_Name)
              = "Approval", "a name asked for is used");
   end Test_Second_Signature;

   --  An encrypted document is signed (D60): the signature's strings are encrypted with the document's key and
   --  its /Contents is not, so the copy opens with the password and the signature reads as intact, with its
   --  reason and place, for AES-128 and AES-256.
   procedure Test_Encrypted (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      ID : constant String := "0123456789abcdef";
      Kinds : constant array (1 .. 2) of Enc.Config :=
        [(others => <>),
         (Version => 5, Revision => 6, Key_Bytes => 32, Strings => Enc.AESV3, Streams => Enc.AESV3, others => <>)];
   begin
      for Settings of Kinds loop
         declare
            E : constant Enc.Encryption := Enc.Make (Settings, "u", "owner", ID);
            W : Writer.Writer;
            Label : constant String := "revision" & Settings.Revision'Image;
         begin
            W.Header;
            W.Object (1, "<< /Type /Catalog /Pages 2 0 R >>");
            W.Object (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 100] >>");
            W.Object (3, "<< /Type /Page /Parent 2 0 R >>");
            W.Object (4, Enc.Dictionary (E));
            W.Classic_Xref ("<< /Size 5 /Root 1 0 R /Encrypt 4 0 R /ID [" & Enc.Hex (ID) & " " & Enc.Hex (ID)
                            & "] >>");
            declare
               Copy : constant Byte_Array := Signed (W.Bytes, Request (P256), Password => "u");
               List : constant Sig.Signature_List := Signatures_Of (Copy, Password => "u");
            begin
               Assert (List.Length = 1, Label & ": one signature, not" & List.Length'Image);
               Assert (List.Element (1).Integrity = Sig.Intact,
                       Label & ": intact, not " & List.Element (1).Integrity'Image);
               Assert (List.Element (1).Coverage = Sig.Whole_Document, Label & ": covers the copy");
               Assert (Wide (List.Element (1).Reason) = "Approved"
                       and then Wide (List.Element (1).Location) = To_String (Request (P256).Location),
                       Label & ": the reason and place decrypt");
               Assert (Ada.Strings.Unbounded.Index (To_Unbounded_String (Text_Of (Copy)), "Approved") = 0,
                       Label & ": the reason is not written in the clear");
            end;
         end;
      end loop;
   end Test_Encrypted;

   --  A wrong password, an empty bundle, a bad time and a name with a period are refused.
   procedure Test_Refusals (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Good : constant Copies.Signature_Request := Request (P256);
      Wrong : Copies.Signature_Request := Good;
   begin
      Wrong.Password := To_Unbounded_String ("guess");
      Assert (Signed (Source, Wrong, Invalid_Argument)'Length = 0, "a wrong password gives nothing");
      Wrong := Good;
      Wrong.Bundle := Null_Unbounded_String;
      Assert (Signed (Source, Wrong, Invalid_Argument)'Length = 0, "no bundle");
      Wrong := Good;
      Wrong.Time := "2026122812000x";
      Assert (Signed (Source, Wrong, Invalid_Argument)'Length = 0, "a time that is not digits");
      Wrong := Good;
      Wrong.Field_Name := To_Unbounded_String ("a.b");
      Assert (Signed (Source, Wrong, Invalid_Argument)'Length = 0, "a name with a period");
   end Test_Refusals;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Test_Keys'Access, "D57-01 every kind of key signs the whole copy");
      Register_Routine (T, Test_Second_Signature'Access, "D57-02 a later signature keeps the earlier one");
      Register_Routine (T, Test_Refusals'Access, "D57-03 what cannot be signed is refused");
      Register_Routine (T, Test_Encrypted'Access, "D60-04 an encrypted document is signed with its own key");
   end Register_Tests;

end Pdflib.Testing.Test_Signing_Copies;
