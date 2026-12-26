with Ada.Calendar.Formatting;
with Ada.Strings.Unbounded;
with Ada.Strings.Wide_Wide_Unbounded;
with Ada.Calendar.Time_Zones;
with Ada.Streams;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with CryptoLib.ASN1.DER;
with CryptoLib.ASN1.Errors;
with CryptoLib.ASN1.OIDs;
with CryptoLib.CMS;
with CryptoLib.Hashes;
with CryptoLib.OCSP;
with CryptoLib.RSA;
with CryptoLib.Timestamps;
with CryptoLib.X509.Certificates;
with CryptoLib.X509.CRLs;
with CryptoLib.X509.Extensions;
with CryptoLib.X509.Path_Building;
with CryptoLib.X509.Revocation;
with CryptoLib.X509.Signatures;
with CryptoLib.X509.Validation;

package body Pdflib.Internal.Signature_Checks is

   use Ada.Strings.Wide_Wide_Unbounded;

   use type Pdflib.Byte;
   use type Objects.Object_Kind;
   use type Metadata.Zone_Kind;
   use type Ada.Streams.Stream_Element_Offset;
   use type Ada.Streams.Stream_Element_Array;
   use type CryptoLib.ASN1.Errors.Decode_Status;
   use type CryptoLib.ASN1.Tag_Class;
   use type CryptoLib.CMS.Digest_Algorithm;
   use type CryptoLib.CMS.Verification_Result;
   use type CryptoLib.Timestamps.Verification_Result;
   use type CryptoLib.X509.Revocation.Revocation_Answer;
   use type CryptoLib.X509.Signatures.Verification_Result;

   package CMS renames CryptoLib.CMS;
   package DER renames CryptoLib.ASN1.DER;
   package Errors renames CryptoLib.ASN1.Errors;
   package OIDs renames CryptoLib.ASN1.OIDs;
   package TS renames CryptoLib.Timestamps;
   package X509C renames CryptoLib.X509.Certificates;
   package Paths renames CryptoLib.X509.Path_Building;
   package Valid renames CryptoLib.X509.Validation;

   subtype Offset is Ada.Streams.Stream_Element_Offset;
   subtype Certificate is X509C.Certificate;
   subtype Certificate_Time is CryptoLib.X509.Certificate_Time;

   --  Bounds for decoding signature values: deeper and wider than a lone
   --  certificate, since a SignedData nests certificates inside itself.
   Value_Limits : constant CryptoLib.ASN1.Decode_Limits :=
     (Maximum_Input_Size     => 16 * 1024 * 1024,
      Maximum_Nesting_Depth  => 32,
      Maximum_Sequence_Items => 4_096,
      Maximum_String_Length  => 4 * 1024 * 1024);

   --  The most certificates and revocation statements one validation uses.
   Maximum_Pool : constant := 256;

   Chunk_Bytes : constant := 65_536;

   function To_Octets (Data : Byte_Array) return Octets is
      Result : Octets (1 .. Offset (Data'Length));
   begin
      for Index in Data'Range loop
         Result (Offset (Index - Data'First + 1)) := Ada.Streams.Stream_Element (Data (Index));
      end loop;
      return Result;
   end To_Octets;

   function To_Bytes (Data : Octets) return Byte_Array is
      Result : Byte_Array (1 .. Data'Length);
   begin
      for Index in Data'Range loop
         Result (Natural (Index - Data'First) + 1) := Byte (Data (Index));
      end loop;
      return Result;
   end To_Bytes;

   function To_Date (Value : Certificate_Time) return Pdflib.Metadata.Date_Value is
     (if Value.Year = 0 or else Value.Month not in 1 .. 12 or else Value.Day not in 1 .. 31
         or else Value.Hour > 23 or else Value.Minute > 59 or else Value.Year > 9_999
      then (others => <>)
      else (Present => True, Valid => True, Raw => Null_Unbounded_Wide_Wide_String, Year => Value.Year,
            Month => Value.Month, Day => Value.Day, Hour => Value.Hour, Minute => Value.Minute,
            Second => Natural'Min (Value.Second, 59), Precision => Metadata.Seconds,
            Zone => Metadata.Universal, Offset_Minutes => 0));

   function From_Calendar (Moment : Ada.Calendar.Time) return Certificate_Time is
      Year    : Ada.Calendar.Year_Number;
      Month   : Ada.Calendar.Month_Number;
      Day     : Ada.Calendar.Day_Number;
      Hour    : Ada.Calendar.Formatting.Hour_Number;
      Minute  : Ada.Calendar.Formatting.Minute_Number;
      Second  : Ada.Calendar.Formatting.Second_Number;
      Sub     : Ada.Calendar.Formatting.Second_Duration;
   begin
      Ada.Calendar.Formatting.Split (Moment, Year, Month, Day, Hour, Minute, Second, Sub, Time_Zone => 0);
      return (Year => Year, Month => Month, Day => Day, Hour => Hour, Minute => Minute, Second => Second);
   end From_Calendar;

   function Now return Certificate_Time is (From_Calendar (Ada.Calendar.Clock));

   function To_Time (Value : Pdflib.Metadata.Date_Value) return Certificate_Time is
   begin
      if not Value.Valid or else Value.Year not in 1901 .. 2399 then
         return Now;
      end if;
      return From_Calendar
        (Ada.Calendar.Formatting.Time_Of
           (Value.Year, Value.Month, Value.Day, Value.Hour, Value.Minute, Value.Second,
            Time_Zone => Ada.Calendar.Time_Zones.Time_Offset
              (if Value.Zone = Metadata.Offset then Value.Offset_Minutes else 0)));
   end To_Time;

   --  A certificate's common name as text: UTF-8 when it is valid UTF-8,
   --  else read as Latin-1.
   function Name_Text (Value : String) return Unbounded_Wide_Wide_String is
   begin
      return To_Unbounded_Wide_Wide_String (Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Decode (Value));
   exception
      when Ada.Strings.UTF_Encoding.Encoding_Error =>
         return To_Unbounded_Wide_Wide_String
           ([for C of Value => Wide_Wide_Character'Val (Character'Pos (C))]);
   end Name_Text;

   function Kind_Of (Value : CMS.Digest_Algorithm) return Digest_Kind is
     (case Value is
         when CMS.SHA1           => SHA1,
         when CMS.SHA256         => SHA256,
         when CMS.SHA384         => SHA384,
         when CMS.SHA512         => SHA512,
         when CMS.Unknown_Digest => Unknown_Digest);

   function Decode (Data : Byte_Array) return Certificate is
      Status : Errors.Decode_Status;
   begin
      return X509C.Decode_DER (To_Octets (Data), CryptoLib.ASN1.Default_Limits, Status);
   end Decode;

   procedure Keep (Into : in out Blob_Vectors.Vector; Data : Octets) is
   begin
      if Data'Length > 0 and then Natural (Into.Length) < Maximum_Pool then
         Into.Append (To_Bytes (Data));
      end if;
   end Keep;

   ---------------------------------------------------------------------------
   --  Byte ranges
   ---------------------------------------------------------------------------

   type Byte_Range is record
      First  : Byte_Count := 0;
      Length : Byte_Count := 0;
   end record;

   type Range_Pair is array (1 .. 2) of Byte_Range;

   function Is_Hex (Value : Byte) return Boolean is
     (Value in Character'Pos ('0') .. Character'Pos ('9') | Character'Pos ('a') .. Character'Pos ('f')
                | Character'Pos ('A') .. Character'Pos ('F'));

   function Hex_Value (Value : Byte) return Byte is
     (if Value <= Character'Pos ('9') then Value - Character'Pos ('0')
      elsif Value >= Character'Pos ('a') then Value - Character'Pos ('a') + 10
      else Value - Character'Pos ('A') + 10);

   --  /ByteRange as two ranges: from the file's start to the /Contents
   --  string, and from after it onwards.
   procedure Read_Ranges
     (Signature   : Objects.Object;
      File_Length : Byte_Count;
      Ranges      : out Range_Pair;
      Usable      : out Boolean)
   is
      Value : constant Objects.Object := Objects.Get (Signature, "ByteRange");
      Parts : array (1 .. 4) of Long_Long_Integer := [others => -1];
   begin
      Ranges := [others => <>];
      Usable := False;
      if Objects.Kind (Value) /= Objects.Array_Object or else Objects.Length (Value) /= 4 then
         return;
      end if;
      for Index in Parts'Range loop
         declare
            Item : constant Objects.Object := Objects.Element (Value, Index);
         begin
            if Objects.Kind (Item) /= Objects.Integer_Object or else Objects.Integer_Value (Item) < 0
              or else Objects.Integer_Value (Item) > Long_Long_Integer (File_Length)
            then
               return;
            end if;
            Parts (Index) := Objects.Integer_Value (Item);
         end;
      end loop;
      Ranges := [(Byte_Count (Parts (1)), Byte_Count (Parts (2))), (Byte_Count (Parts (3)), Byte_Count (Parts (4)))];
      Usable := Parts (1) = 0 and then Parts (2) > 0
        and then Parts (3) >= Parts (2) + 2
        and then Parts (3) + Parts (4) <= Long_Long_Integer (File_Length);
   end Read_Ranges;

   --  The gap between the ranges, which must be exactly a hexadecimal
   --  string, decoded: what is excluded from the digest is what is checked.
   procedure Read_Contents
     (Op       : in out Pdflib.Internal.Budgets.Operation;
      Source   : in out Pdflib.Internal.Sources.Source;
      Ranges   : Range_Pair;
      Contents : out Blob_Vectors.Vector;
      Usable   : out Boolean;
      Result   : out Status)
   is
      First : constant Byte_Count := Ranges (1).Length;
      Last  : constant Byte_Count := Ranges (2).First - 1;
      Size  : constant Byte_Count := Last - First + 1;
   begin
      Contents.Clear;
      Usable := False;
      Result := Success;
      if Size > Op.Profile.Encoded_Stream_Bytes or else Size mod 2 /= 0 then
         return;
      end if;
      declare
         Text   : Byte_Array (1 .. Natural (Size));
         Value  : Byte_Array (1 .. Natural (Size / 2 - 1));
         Offset : Byte_Count := First;
         Next   : Positive := 1;
      begin
         Op.Reserve_Work (Size + Size / 2, Result);
         if Result /= Success then
            return;
         end if;
         while Next <= Text'Last loop
            declare
               Part : constant Natural := Natural'Min (Pdflib.Internal.Sources.Max_Read, Text'Last - Next + 1);
            begin
               Source.Read_At (Offset, Text (Next .. Next + Part - 1), Result);
               if Result /= Success then
                  return;
               end if;
               Offset := Offset + Byte_Count (Part);
               Next := Next + Part;
            end;
         end loop;
         if Text (Text'First) /= Character'Pos ('<') or else Text (Text'Last) /= Character'Pos ('>') then
            return;
         end if;
         for Index in Value'Range loop
            declare
               High : constant Byte := Text (2 * Index);
               Low  : constant Byte := Text (2 * Index + 1);
            begin
               if not Is_Hex (High) or else not Is_Hex (Low) then
                  return;
               end if;
               Value (Index) := Hex_Value (High) * 16 + Hex_Value (Low);
            end;
         end loop;
         Contents.Append (Value);
         Usable := True;
      end;
   end Read_Contents;

   --  Whether only PDF whitespace follows the signed bytes.
   procedure Covers_All
     (Source : in out Pdflib.Internal.Sources.Source;
      Last   : Byte_Count;
      Whole  : out Boolean;
      Result : out Status)
   is
      Rest : constant Byte_Count := Source.Length - Last;
   begin
      Whole := Rest = 0;
      Result := Success;
      if Rest = 0 or else Rest > 1_024 then
         return;
      end if;
      declare
         Tail : Byte_Array (1 .. Natural (Rest));
      begin
         Source.Read_At (Last, Tail, Result);
         Whole := Result = Success
           and then (for all B of Tail => B in 0 | 9 | 10 | 12 | 13 | 32);
      end;
   end Covers_All;

   --  One running digest of the kind a signer names.
   type Running_Digest is record
      Kind : CMS.Digest_Algorithm := CMS.Unknown_Digest;
      C1   : CryptoLib.Hashes.SHA1_Context;
      C256 : CryptoLib.Hashes.SHA256_Context;
      C384 : CryptoLib.Hashes.SHA384_Context;
      C512 : CryptoLib.Hashes.SHA512_Context;
   end record;

   procedure Start (Item : in out Running_Digest; Kind : CMS.Digest_Algorithm) is
   begin
      Item.Kind := Kind;
      case Kind is
         when CMS.SHA1           => CryptoLib.Hashes.Initialize_SHA1 (Item.C1);
         when CMS.SHA256         => CryptoLib.Hashes.Initialize_SHA256 (Item.C256);
         when CMS.SHA384         => CryptoLib.Hashes.Initialize_SHA384 (Item.C384);
         when CMS.SHA512         => CryptoLib.Hashes.Initialize_SHA512 (Item.C512);
         when CMS.Unknown_Digest => null;
      end case;
   end Start;

   procedure Feed (Item : in out Running_Digest; Data : Octets) is
   begin
      case Item.Kind is
         when CMS.SHA1           => CryptoLib.Hashes.Update (Item.C1, Data);
         when CMS.SHA256         => CryptoLib.Hashes.Update (Item.C256, Data);
         when CMS.SHA384         => CryptoLib.Hashes.Update (Item.C384, Data);
         when CMS.SHA512         => CryptoLib.Hashes.Update (Item.C512, Data);
         when CMS.Unknown_Digest => null;
      end case;
   end Feed;

   function Finish (Item : in out Running_Digest) return Byte_Array is
     (case Item.Kind is
         when CMS.SHA1           => To_Bytes (Octets (CryptoLib.Hashes.Finalize (Item.C1))),
         when CMS.SHA256         => To_Bytes (Octets (CryptoLib.Hashes.Finalize (Item.C256))),
         when CMS.SHA384         => To_Bytes (Octets (CryptoLib.Hashes.Finalize (Item.C384))),
         when CMS.SHA512         => To_Bytes (Octets (CryptoLib.Hashes.Finalize (Item.C512))),
         when CMS.Unknown_Digest => [1 .. 0 => 0]);

   --  Feeds one byte range, read in bounded chunks, charged and cancellable.
   procedure Feed_Range
     (Op     : in out Pdflib.Internal.Budgets.Operation;
      Source : in out Pdflib.Internal.Sources.Source;
      Part   : Byte_Range;
      Item   : in out Running_Digest;
      Result : out Status)
   is
      Chunk  : Byte_Array (1 .. Chunk_Bytes);
      Offset : Byte_Count := Part.First;
      Stop   : constant Byte_Count := Part.First + Part.Length;
   begin
      Result := Success;
      while Offset < Stop loop
         declare
            Size : constant Natural := Natural (Byte_Count'Min (Chunk_Bytes, Stop - Offset));
         begin
            Op.Charge (Byte_Count (Size + 63) / 64, Result);
            if Result = Success then
               Result := Op.Poll;
            end if;
            if Result = Success then
               Source.Read_At (Offset, Chunk (1 .. Size), Result);
            end if;
            exit when Result /= Success;
            Feed (Item, To_Octets (Chunk (1 .. Size)));
            Offset := Offset + Byte_Count (Size);
         end;
      end loop;
   end Feed_Range;

   --  The digest of the two ranges; empty for an unknown digest.
   procedure Hash_Ranges
     (Op     : in out Pdflib.Internal.Budgets.Operation;
      Source : in out Pdflib.Internal.Sources.Source;
      Ranges : Range_Pair;
      Kind   : CMS.Digest_Algorithm;
      Digest : out Blob_Vectors.Vector;
      Result : out Status)
   is
      Item : Running_Digest;
   begin
      Digest.Clear;
      Result := Success;
      if Kind = CMS.Unknown_Digest then
         return;
      end if;
      Start (Item, Kind);
      for Part of Ranges loop
         Feed_Range (Op, Source, Part, Item, Result);
         exit when Result /= Success;
      end loop;
      if Result = Success then
         Digest.Append (Finish (Item));
      end if;
   end Hash_Ranges;

   ---------------------------------------------------------------------------
   --  Certification paths
   ---------------------------------------------------------------------------

   type Pool_Source is limited new Paths.Candidate_Source with record
      Items   : Blob_Vectors.Vector;
      Anchors : Blob_Vectors.Vector;
   end record;

   overriding function Count (Source : Pool_Source) return Natural is (Natural (Source.Items.Length));

   overriding function Candidate (Source : Pool_Source; Index : Positive) return Certificate is
     (Decode (Source.Items (Index)));

   overriding function Is_Trust_Anchor (Source : Pool_Source; Item : Certificate) return Boolean is
     (X509C.Is_Present (Item)
      and then (for some Anchor of Source.Anchors => To_Bytes (X509C.DER_Bytes (Item)) = Anchor));

   type Chain (Pool : not null access constant Pool_Source) is limited new Valid.Path_Source with record
      Leaf  : Blob_Vectors.Vector;
      Found : Paths.Build_Result;
   end record;

   overriding function Length (Source : Chain) return Positive is (1 + Source.Found.Length);

   overriding function Certificate_At (Source : Chain; Index : Positive) return Certificate is
     (if Index = 1 then Decode (Source.Leaf (1)) else Source.Pool.Candidate (Source.Found.Indices (Index - 1)));

   overriding function Is_Trust_Anchor (Source : Chain; Item : Certificate) return Boolean is
     (Source.Pool.Is_Trust_Anchor (Item));

   --  Finds and checks a path from the leaf in Path.Leaf to an anchor.
   procedure Evaluate_Trust
     (Path    : in out Chain;
      At_Time : Certificate_Time;
      Options : Validation_Options;
      Trust   : out Trust_Result;
      Detail  : out Unbounded_Wide_Wide_String)
   is
      Leaf : constant Certificate := Decode (Path.Leaf (1));
   begin
      Detail := Null_Unbounded_Wide_Wide_String;
      Path.Found := (others => <>);
      if Path.Pool.Anchors.Is_Empty then
         Trust := Unknown;
         return;
      end if;
      if Path.Pool.Is_Trust_Anchor (Leaf) then
         Path.Found := (Found => True, Length => 0, others => <>);
      else
         Path.Found := Paths.Build_Path (Leaf, Path.Pool.all);
         if not Path.Found.Found then
            Trust := Not_Trusted;
            Detail := To_Unbounded_Wide_Wide_String
              ((if Path.Found.Exhausted then "no certification path found within the search limits"
                else "no certification path to a trust anchor"));
            return;
         end if;
      end if;
      declare
         Policy : Valid.Validation_Policy := Valid.Default_Policy;
         Outcome : Valid.Validation_Result;
      begin
         Policy.Minimum_RSA_Bits := Options.Minimum_RSA_Bits;
         Outcome := Valid.Validate_Path (Path, At_Time, Policy);
         if Outcome.Valid then
            Trust := Trusted;
         else
            Trust := Not_Trusted;
            Detail := Name_Text (Valid.Failure_Image (Outcome.Failure));
         end if;
      end;
   end Evaluate_Trust;

   --  What the revocation statements say about the path below its anchor.
   function Evaluate_Revocation
     (Path      : Chain;
      At_Time   : Certificate_Time;
      CRLs      : Blob_Vectors.Vector;
      Responses : Blob_Vectors.Vector) return Revocation_Result
   is
      Missing : Boolean := False;
   begin
      for Index in 1 .. Path.Length - 1 loop
         declare
            Item    : constant Certificate := Path.Certificate_At (Index);
            Issuer  : constant Certificate := Path.Certificate_At (Index + 1);
            Covered : Boolean := False;
            Status  : Errors.Decode_Status;
         begin
            for Data of CRLs loop
               declare
                  List : constant CryptoLib.X509.CRLs.Revocation_List :=
                    CryptoLib.X509.CRLs.Decode_DER (To_Octets (Data), Value_Limits, Status);
                  Answer : CryptoLib.X509.Revocation.Revocation_Answer;
               begin
                  if CryptoLib.X509.CRLs.Is_Present (List) then
                     Answer := CryptoLib.X509.Revocation.Check_Against_CRL (Item, Issuer, List, At_Time);
                     if Answer = CryptoLib.X509.Revocation.Revoked then
                        return Revoked;
                     end if;
                     Covered := Covered or else Answer = CryptoLib.X509.Revocation.Not_Revoked;
                  end if;
               end;
            end loop;
            for Data of Responses loop
               declare
                  Response : CryptoLib.OCSP.Response :=
                    CryptoLib.OCSP.Decode_Response (To_Octets (Data), Value_Limits, Status);
                  Answer : CryptoLib.X509.Revocation.Revocation_Answer;
               begin
                  if CryptoLib.OCSP.Is_Present (Response) then
                     Answer := CryptoLib.X509.Revocation.Check_Against_OCSP (Item, Issuer, Response, At_Time);
                     if Answer = CryptoLib.X509.Revocation.Revoked then
                        return Revoked;
                     end if;
                     Covered := Covered or else Answer = CryptoLib.X509.Revocation.Not_Revoked;
                  end if;
               end;
            end loop;
            Missing := Missing or else not Covered;
         end;
      end loop;
      return (if Missing then Unknown else Good);
   end Evaluate_Revocation;

   --  Where the path's certificates say revocation data about them is: each
   --  one's first OCSP responder, with the request to send it, and its CRL
   --  locations. Only http and https URLs of printable ASCII are kept.
   procedure Collect_Sources (Path : Chain; Sources : in out Revocation_Source_Vectors.Vector) is
      package Ext renames CryptoLib.X509.Extensions;
      function Fetchable (URL : String) return Boolean is
        (URL'Length in 8 .. 2_048
         and then (URL (URL'First .. URL'First + 6) = "http://"
                   or else (URL'Length > 8 and then URL (URL'First .. URL'First + 7) = "https://"))
         and then (for all C of URL => C in '!' .. '~'));
      procedure Add (Kind : Revocation_Source_Kind; URL : String; Request : Byte_Array) is
      begin
         if Natural (Sources.Length) < Most_Revocation_Sources and then Fetchable (URL) then
            Sources.Append
              (Revocation_Source'
                 (Kind    => Kind,
                  URL     => Ada.Strings.Unbounded.To_Unbounded_String (URL),
                  Request => (if Kind = OCSP_Source then Request_Holders.To_Holder (Request)
                              else Request_Holders.Empty_Holder)));
         end if;
      end Add;
   begin
      for Index in 1 .. Path.Length - 1 loop
         declare
            Item      : constant Certificate := Path.Certificate_At (Index);
            Issuer    : constant Certificate := Path.Certificate_At (Index + 1);
            Responder : constant String := Ext.OCSP_Responder_URI (Item);
         begin
            if Responder /= "" then
               declare
                  Output : Octets (1 .. Ada.Streams.Stream_Element_Offset (CryptoLib.OCSP.Maximum_Request_Length));
                  Last   : CryptoLib.ASN1.Offset;
                  Status : Errors.Decode_Status;
               begin
                  CryptoLib.OCSP.Build_Request (Item, Issuer, Output, Last, Status);
                  if Status = Errors.Ok then
                     Add (OCSP_Source, Responder, To_Bytes (Output (Output'First .. Last)));
                  end if;
               end;
            end if;
            for Point in 1 .. Ext.CRL_Distribution_Point_Count (Item) loop
               Add (CRL_Source, Ext.CRL_Distribution_Point_URI (Item, Point), [1 .. 0 => 0]);
            end loop;
         end;
      end loop;
   end Collect_Sources;

   --  The CRLs and OCSP responses in an adbe-revocationInfoArchival value.
   procedure Read_Archive (Value : Octets; CRLs, Responses : in out Blob_Vectors.Vector) is
      Limits : constant CryptoLib.ASN1.Decode_Limits := Value_Limits;
      Cursor : Offset := Value'First;
      Outer, Part, List, Item : CryptoLib.ASN1.Element;
      Status : Errors.Decode_Status;
   begin
      if Value'Length = 0 then
         return;
      end if;
      DER.Read_Sequence (Value, Cursor, Value'Last, 0, Limits, Outer, Status);
      if Status /= Errors.Ok then
         return;
      end if;
      Cursor := Outer.First;
      while not DER.At_End (Cursor, Outer.Last) loop
         DER.Read (Value, Cursor, Outer.Last, 1, Limits, Part, Status);
         exit when Status /= Errors.Ok;
         if Part.Class = CryptoLib.ASN1.Context_Specific and then Part.Number in 0 | 1 then
            declare
               Inner : Offset := Part.First;
               Within : Offset;
            begin
               DER.Read_Sequence (Value, Inner, Part.Last, 2, Limits, List, Status);
               if Status = Errors.Ok then
                  Within := List.First;
                  while not DER.At_End (Within, List.Last) loop
                     DER.Read (Value, Within, List.Last, 3, Limits, Item, Status);
                     exit when Status /= Errors.Ok;
                     if Part.Number = 0 then
                        Keep (CRLs, Value (Item.Header_First .. Item.Last));
                     else
                        Keep (Responses, Value (Item.Header_First .. Item.Last));
                     end if;
                  end loop;
               end if;
            end;
         end if;
      end loop;
   end Read_Archive;

   ---------------------------------------------------------------------------
   --  Signature formats
   ---------------------------------------------------------------------------

   function Format_Of (Signature : Objects.Object) return Signature_Format is
      Name : constant Objects.Object := Objects.Get (Signature, "SubFilter");
   begin
      return
        (if Objects.Is_Name (Name, "adbe.pkcs7.detached") then PKCS7_Detached
         elsif Objects.Is_Name (Name, "ETSI.CAdES.detached") then CAdES_Detached
         elsif Objects.Is_Name (Name, "ETSI.RFC3161") then RFC3161_Timestamp
         elsif Objects.Is_Name (Name, "adbe.pkcs7.sha1") then PKCS7_SHA1
         elsif Objects.Is_Name (Name, "adbe.x509.rsa_sha1") then X509_RSA_SHA1
         else Unknown_Format);
   end Format_Of;

   function Map (Value : CMS.Verification_Result) return Integrity_Result is
     (case Value is
         when CMS.Valid                 => Intact,
         when CMS.Digest_Mismatch       => Altered,
         when CMS.Invalid_Signature     => Invalid_Signature,
         when CMS.Algorithm_Mismatch    => Invalid_Signature,
         when CMS.Unsupported_Algorithm => Unsupported,
         when CMS.Content_Type_Mismatch | CMS.Malformed_Signature | CMS.Missing_Input => Malformed);

   --  What one check works with besides the document.
   type Context is record
      Pool      : aliased Pool_Source;
      CRLs      : Blob_Vectors.Vector;
      Responses : Blob_Vectors.Vector;
      Leaf      : Blob_Vectors.Vector;   --  the signer's (or authority's) certificate
      Signed_At : Certificate_Time;      --  the time stamp's time, when one verifies
      Stamped   : Boolean := False;
   end record;

   --  The certificate a SignedData's first signer names, from its own
   --  certificates or from the pool.
   procedure Find_Signer (Signed : CMS.Signed_Data; Work : in out Context) is
      Index : constant Natural := CMS.Find_Signer_Certificate (Signed, 1);
   begin
      Work.Leaf.Clear;
      if Index > 0 then
         Work.Leaf.Append (To_Bytes (CMS.Certificate_Bytes (Signed, Index)));
         return;
      end if;
      for Data of Work.Pool.Items loop
         if CMS.Matches_Signer (Signed, 1, Decode (Data)) then
            Work.Leaf.Append (Data);
            return;
         end if;
      end loop;
   end Find_Signer;

   procedure Add_Certificates (Signed : CMS.Signed_Data; Work : in out Context) is
   begin
      for Index in 1 .. CMS.Certificate_Count (Signed) loop
         Keep (Work.Pool.Items, CMS.Certificate_Bytes (Signed, Index));
      end loop;
   end Add_Certificates;

   --  Verifies a decoded time-stamp token against Digest and records its
   --  authority's certificate in Work.Leaf.
   function Verify_Token (Token : TS.Token; Digest : Octets; Work : in out Context) return Integrity_Result is
      Signed : constant CMS.Signed_Data := TS.Signed (Token);
   begin
      Add_Certificates (Signed, Work);
      Find_Signer (Signed, Work);
      if Work.Leaf.Is_Empty then
         return Malformed;
      end if;
      declare
         Outcome : constant TS.Verification := TS.Verify (Token, Digest, Decode (Work.Leaf (1)));
      begin
         case Outcome.Result is
            when TS.Valid                         => return Intact;
            when TS.Imprint_Mismatch              => return Altered;
            when TS.Not_Time_Stamping_Certificate => return Invalid_Signature;
            when TS.Signature_Not_Valid           => return Map (Outcome.Signature);
         end case;
      end;
   end Verify_Token;

   procedure Name_Signer (Work : Context; Info : in out Signature_Info) is
   begin
      if not Work.Leaf.Is_Empty then
         declare
            Leaf : constant Certificate := Decode (Work.Leaf (1));
         begin
            Info.Signer := Name_Text (X509C.Subject_Common_Name (Leaf));
            Info.Issuer := Name_Text (X509C.Issuer_Common_Name (Leaf));
         end;
      end if;
   end Name_Signer;

   --  The time stamp in a signer's unsigned attributes, over its signature.
   procedure Check_Signature_Stamp
     (Signed  : CMS.Signed_Data;
      Options : Validation_Options;
      Work    : in out Context;
      Info    : in out Signature_Info)
   is
      Value : constant Octets := CMS.Unsigned_Attribute (Signed, 1, OIDs.Time_Stamp_Token_Attribute);
      Status : Errors.Decode_Status;
   begin
      if Value'Length = 0 then
         return;
      end if;
      Info.Has_Timestamp := True;
      declare
         Token : constant TS.Token := TS.Decode (Value, Value_Limits, Status);
         Saved : constant Blob_Vectors.Vector := Work.Leaf;
         Path  : Chain (Work.Pool'Access);
         Detail : Unbounded_Wide_Wide_String;
      begin
         if Status /= Errors.Ok then
            Info.Timestamp_Integrity := Malformed;
            return;
         end if;
         Info.Timestamp_Integrity := Verify_Token
           (Token, CMS.Digest_Of (TS.Imprint_Algorithm (Token), CMS.Signature_Value (Signed, 1)), Work);
         if Info.Timestamp_Integrity = Intact then
            Work.Signed_At := TS.Generation_Time (Token);
            Work.Stamped := True;
            Path.Leaf := Work.Leaf;
            Evaluate_Trust (Path, Work.Signed_At, Options, Info.Timestamp_Trust, Detail);
         end if;
         Work.Leaf := Saved;
      end;
   end Check_Signature_Stamp;

   --  adbe.pkcs7.detached, ETSI.CAdES.detached and adbe.pkcs7.sha1.
   procedure Check_CMS
     (Op       : in out Pdflib.Internal.Budgets.Operation;
      Source   : in out Pdflib.Internal.Sources.Source;
      Ranges   : Range_Pair;
      Contents : Byte_Array;
      Options  : Validation_Options;
      Work     : in out Context;
      Info     : in out Signature_Info;
      Result   : out Status)
   is separate;

   --  adbe.x509.rsa_sha1: a bare PKCS#1 signature over SHA-1, with the
   --  signer's certificate in /Cert.
   procedure Check_X509
     (Op        : in out Pdflib.Internal.Budgets.Operation;
      Source    : in out Pdflib.Internal.Sources.Source;
      Signature : Objects.Object;
      Ranges    : Range_Pair;
      Contents  : Byte_Array;
      Work      : in out Context;
      Info      : in out Signature_Info;
      Result    : out Status)
   is separate;

   --  ETSI.RFC3161: a document time stamp over the byte ranges.
   procedure Check_Document_Stamp
     (Op       : in out Pdflib.Internal.Budgets.Operation;
      Source   : in out Pdflib.Internal.Sources.Source;
      Ranges   : Range_Pair;
      Contents : Byte_Array;
      Work     : in out Context;
      Info     : in out Signature_Info;
      Result   : out Status)
   is separate;

   function Text_Of (Value : Objects.Object) return Unbounded_Wide_Wide_String is
     (if Objects.Kind (Value) = Objects.String_Object then Metadata.Decode_Text (Objects.Bytes (Value)).Text
      else Null_Unbounded_Wide_Wide_String);

   --  The time certificates and revocation data are judged at.
   function Judged_At (Options : Validation_Options; Work : Context; Info : Signature_Info) return Certificate_Time is
   begin
      case Options.Validation_Time is
         when Given_Time =>
            return To_Time (Options.Time);
         when Current_Time =>
            return Now;
         when Signing_Time =>
            if Work.Stamped then
               return Work.Signed_At;
            elsif Info.Signing_Time.Valid then
               return To_Time (Info.Signing_Time);
            end if;
            return Now;
      end case;
   end Judged_At;

   --  What the signature dictionary states without any cryptography.
   procedure Describe (Signature : Objects.Object; Info : in out Signature_Info) is
   begin
      Info.Format := Format_Of (Signature);
      Info.Weak := Info.Format in PKCS7_SHA1 | X509_RSA_SHA1;
      Info.Reason := Text_Of (Objects.Get (Signature, "Reason"));
      Info.Location := Text_Of (Objects.Get (Signature, "Location"));
      if Objects.Kind (Objects.Get (Signature, "M")) = Objects.String_Object then
         Info.Signing_Time := Metadata.Parse_Date (To_Wide_Wide_String (Text_Of (Objects.Get (Signature, "M"))));
         Info.Time_Of := (if Info.Signing_Time.Valid then Signature_Dictionary else No_Time);
      end if;
      if Info.Format = RFC3161_Timestamp or else Objects.Is_Name (Objects.Get (Signature, "Type"), "DocTimeStamp")
      then
         Info.Kind := Document_Timestamp;
      end if;
   end Describe;

   --  The certificates and revocation data validation may use.
   procedure Fill_Pool
     (Trust : Stores.Store_Data; Found : Stores.Document_Data; Options : Validation_Options; Work : in out Context)
   is
   begin
      for Data of Trust.Anchors loop
         Work.Pool.Anchors.Append (Data);
         Work.Pool.Items.Append (Data);
      end loop;
      for Data of Trust.Certificates loop
         Keep (Work.Pool.Items, To_Octets (Data));
      end loop;
      for Data of Found.Certificates loop
         Keep (Work.Pool.Items, To_Octets (Data));
      end loop;
      Work.CRLs := Trust.CRLs;
      Work.Responses := Trust.Responses;
      if Options.Use_Document_Revocation then
         Work.CRLs.Append_Vector (Found.CRLs);
         Work.Responses.Append_Vector (Found.Responses);
      end if;
   end Fill_Pool;

   --  The byte ranges and /Contents; Usable is False when they are not a
   --  valid pair around the value.
   procedure Read_Signed_Bytes
     (Op        : in out Pdflib.Internal.Budgets.Operation;
      Source    : in out Pdflib.Internal.Sources.Source;
      Signature : Objects.Object;
      Ranges    : out Range_Pair;
      Contents  : out Blob_Vectors.Vector;
      Usable    : out Boolean;
      Result    : out Status)
   is
   begin
      Result := Success;
      Contents.Clear;
      Read_Ranges (Signature, Source.Length, Ranges, Usable);
      if Usable then
         Read_Contents (Op, Source, Ranges, Contents, Usable, Result);
      end if;
   end Read_Signed_Bytes;

   --  Trust and revocation for the signer Work found.
   procedure Judge_Signer (Options : Validation_Options; Work : in out Context; Info : in out Signature_Info) is
      At_Time : constant Certificate_Time := Judged_At (Options, Work, Info);
      Path    : Chain (Work.Pool'Access);
   begin
      Info.Validation_Time := To_Date (At_Time);
      if Work.Leaf.Is_Empty or else not X509C.Is_Present (Decode (Work.Leaf (1))) then
         Info.Trust := Unknown;
         return;
      end if;
      Path.Leaf := Work.Leaf;
      Evaluate_Trust (Path, At_Time, Options, Info.Trust, Info.Trust_Detail);
      if Info.Trust = Trusted then
         Info.Revocation := Evaluate_Revocation (Path, At_Time, Work.CRLs, Work.Responses);
         if Info.Revocation = Unknown then
            Collect_Sources (Path, Info.Revocation_Sources);
         end if;
      end if;
   end Judge_Signer;

   procedure Check
     (Op        : in out Pdflib.Internal.Budgets.Operation;
      Source    : in out Pdflib.Internal.Sources.Source;
      Signature : Objects.Object;
      Trust     : Stores.Store_Data;
      Options   : Validation_Options;
      Found     : Stores.Document_Data;
      Info      : in out Signature_Info;
      Result    : out Status)
   is
      Work     : Context;
      Ranges   : Range_Pair;
      Usable   : Boolean;
      Contents : Blob_Vectors.Vector;
      Whole    : Boolean;
   begin
      Describe (Signature, Info);
      Fill_Pool (Trust, Found, Options, Work);
      Read_Signed_Bytes (Op, Source, Signature, Ranges, Contents, Usable, Result);
      if Result /= Success then
         return;
      elsif not Usable then
         Info.Integrity := Invalid_Byte_Range;
         return;
      end if;
      Info.Signed_Bytes := Ranges (2).First + Ranges (2).Length;
      Covers_All (Source, Info.Signed_Bytes, Whole, Result);
      if Result /= Success then
         return;
      end if;
      Info.Coverage := (if Whole then Whole_Document else Earlier_Revision);

      case Info.Format is
         when PKCS7_Detached | CAdES_Detached | PKCS7_SHA1 =>
            Check_CMS (Op, Source, Ranges, Contents (1), Options, Work, Info, Result);
         when X509_RSA_SHA1 =>
            Check_X509 (Op, Source, Signature, Ranges, Contents (1), Work, Info, Result);
         when RFC3161_Timestamp =>
            Check_Document_Stamp (Op, Source, Ranges, Contents (1), Work, Info, Result);
         when Unknown_Format =>
            Info.Integrity := Unsupported;
      end case;
      if Result /= Success then
         return;
      end if;
      if Work.Stamped then
         Info.Signing_Time := To_Date (Work.Signed_At);
         Info.Time_Of := Timestamp;
      end if;
      Judge_Signer (Options, Work, Info);
   end Check;

end Pdflib.Internal.Signature_Checks;
