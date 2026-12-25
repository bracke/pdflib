with Ada.Containers.Ordered_Sets;
with CryptoLib.ASN1;
with CryptoLib.ASN1.Errors;
with CryptoLib.OCSP;
with CryptoLib.X509.Certificates;
with CryptoLib.X509.CRLs;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Name_Trees;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;
with Pdflib.Internal.Sources;
with Pdflib.Internal.Signature_Changes;
with Pdflib.Internal.Signature_Checks;

package body Pdflib.Signatures is

   use type Ada.Containers.Count_Type;
   use type CryptoLib.ASN1.Errors.Decode_Status;

   package Diag renames Pdflib.Diagnostics;
   package Changes renames Pdflib.Internal.Signature_Changes;
   package Checks renames Pdflib.Internal.Signature_Checks;
   package Stores renames Pdflib.Internal.Signature_Stores;
   package Blob_Vectors renames Stores.Blob_Vectors;
   package Objects renames Pdflib.Internal.Objects;
   use type Objects.Object_Kind;
   use type Objects.Object_Number;

   package Number_Sets is new Ada.Containers.Ordered_Sets (Objects.Object_Number, Objects."<", Objects."=");

   --  The most signatures and /DSS entries one call reads.
   Maximum_Signatures : constant := 256;
   Maximum_Entries    : constant := 256;

   ---------------------------------------------------------------------------
   --  Trust stores
   ---------------------------------------------------------------------------

   procedure Add_Checked
     (Into : in out Blob_Vectors.Vector; DER : Byte_Array; Usable : Boolean; Result : out Status) is
   begin
      if Usable then
         Into.Append (DER);
         Result := Success;
      else
         Result := Invalid_Argument;
      end if;
   end Add_Checked;

   function Is_Certificate (DER : Byte_Array) return Boolean is
      Status : CryptoLib.ASN1.Errors.Decode_Status;
      Item   : constant CryptoLib.X509.Certificates.Certificate :=
        CryptoLib.X509.Certificates.Decode_DER (Checks.To_Octets (DER), CryptoLib.ASN1.Default_Limits, Status);
   begin
      return Status = CryptoLib.ASN1.Errors.Ok and then CryptoLib.X509.Certificates.Is_Present (Item);
   end Is_Certificate;

   procedure Add_Trust_Anchor (Store : in out Trust_Store; DER : Byte_Array; Result : out Status) is
   begin
      Add_Checked (Store.Data.Anchors, DER, Is_Certificate (DER), Result);
   end Add_Trust_Anchor;

   procedure Add_Certificate (Store : in out Trust_Store; DER : Byte_Array; Result : out Status) is
   begin
      Add_Checked (Store.Data.Certificates, DER, Is_Certificate (DER), Result);
   end Add_Certificate;

   procedure Add_CRL (Store : in out Trust_Store; DER : Byte_Array; Result : out Status) is
      Status : CryptoLib.ASN1.Errors.Decode_Status;
      List   : constant CryptoLib.X509.CRLs.Revocation_List :=
        CryptoLib.X509.CRLs.Decode_DER (Checks.To_Octets (DER), CryptoLib.ASN1.Default_Limits, Status);
   begin
      Add_Checked
        (Store.Data.CRLs, DER, Status = CryptoLib.ASN1.Errors.Ok and then CryptoLib.X509.CRLs.Is_Present (List),
         Result);
   end Add_CRL;

   procedure Add_OCSP_Response (Store : in out Trust_Store; DER : Byte_Array; Result : out Status) is
      Status : CryptoLib.ASN1.Errors.Decode_Status;
      Item   : constant CryptoLib.OCSP.Response :=
        CryptoLib.OCSP.Decode_Response (Checks.To_Octets (DER), CryptoLib.ASN1.Default_Limits, Status);
   begin
      Add_Checked
        (Store.Data.Responses, DER, Status = CryptoLib.ASN1.Errors.Ok and then CryptoLib.OCSP.Is_Present (Item),
         Result);
   end Add_OCSP_Response;

   function Empty_Store return Trust_Store is (others => <>);

   function Length (List : Signature_List) return Natural is (Natural (List.Items.Length));

   function Element (List : Signature_List; Index : Positive) return Signature_Info is (List.Items (Index));

   ---------------------------------------------------------------------------
   --  Get_Signatures
   ---------------------------------------------------------------------------

   --  A signed signature field found in the form.
   type Found_Field is record
      Name      : Unbounded_Wide_Wide_String;
      Signature : Objects.Object;   --  the resolved /V dictionary
      Number    : Objects.Object_Number := 0;   --  its object number, 0 when direct
      Lock      : Objects.Object;   --  the field's /Lock, resolved
   end record;

   package Field_Vectors is new Ada.Containers.Vectors (Positive, Found_Field);

   procedure Get_Signatures
     (Doc        : Documents.Document;
      Trust      : Trust_Store'Class;
      Options    : Validation_Options;
      Signatures : out Signature_List;
      Messages   : out Diagnostics.Diagnostic_List;
      Result     : out Status;
      Cancel     : Cancellation.Token_Access := null)
   is
      State  : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Op     : aliased Internal.Budgets.Operation;
   begin
      Signatures := (others => <>);
      Messages.Clear;
      Internal.Document_State.Begin_Query (State, Op, Cancel, Result);
      if Result /= Success then
         Messages := Op.Messages.all;
         return;
      end if;
      declare
         Walk    : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
         Source  : constant not null access Internal.Sources.Source := Internal.Resolver.Source (State.Store'Access);
         Visited : Number_Sets.Set;
         Budget  : Internal.Name_Trees.Entry_Budget;
         Fields  : Field_Vectors.Vector;
         Found   : Stores.Document_Data;
         Certifier : Objects.Object_Number := 0;   --  /Perms /DocMDP's signature
         Permission : Natural := 3;

         function Get (Dict : Objects.Object; Key : String) return Objects.Object is
            Value : Objects.Object;
         begin
            if Result /= Success or else Objects.Kind (Dict) /= Objects.Dictionary_Object then
               return Objects.Make_Integer (0);
            end if;
            Walk.Direct (Objects.Get (Dict, Key), Value, Result);
            return Value;
         end Get;

         --  Resolves a field once: False at a cycle, past the depth limit,
         --  or for something that is not a dictionary.
         function Enter (Ref : Objects.Object; Level : Positive; Dict : out Objects.Object) return Boolean is
         begin
            Dict := Objects.Make_Integer (0);
            if Level > Natural (Op.Profile.Outline_Depth) then
               Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
               return False;
            end if;
            if Objects.Kind (Ref) = Objects.Reference_Object then
               if Visited.Contains (Objects.Reference_Value (Ref).Number) then
                  Op.Messages.Add
                    (Diag.Object_Cycle, Diag.Warning, Long_Long_Integer (Objects.Reference_Value (Ref).Number));
                  return False;
               end if;
               Visited.Insert (Objects.Reference_Value (Ref).Number);
            end if;
            Internal.Name_Trees.Count_Entry (Walk, Budget, Result);
            if Result = Success then
               Walk.Direct (Ref, Dict, Result);
            end if;
            return Result = Success and then Objects.Kind (Dict) = Objects.Dictionary_Object;
         end Enter;

         --  A signature field's value; one that does not parse spoils only
         --  itself, and is reported as Malformed.
         procedure Note_Signature (Dict : Objects.Object; Name : Unbounded_Wide_Wide_String) is
            Raw   : constant Objects.Object := Objects.Get (Dict, "V");
            Value : Objects.Object := Get (Dict, "V");
         begin
            if Result not in Success | Resource_Limit_Exceeded | Cancelled | IO_Error | Invalid_State then
               Op.Note (Diag.Object_Malformed, Diag.Warning);
               Result := Success;
               Value := Objects.Make_Integer (0);
            end if;
            if Result = Success and then Fields.Length < Maximum_Signatures
              and then (Objects.Kind (Value) = Objects.Dictionary_Object
                        or else Objects.Kind (Raw) = Objects.Reference_Object)
            then
               Fields.Append
                 (Found_Field'(Name      => Name,
                   Signature => Value,
                   Number    => (if Objects.Kind (Raw) = Objects.Reference_Object
                                 then Objects.Reference_Value (Raw).Number else 0),
                   Lock      => Get (Dict, "Lock")));
            end if;
         end Note_Signature;

         --  Walks one field and its kids; signed signature fields go to Fields.
         procedure Visit
           (Ref : Objects.Object; Prefix : Unbounded_Wide_Wide_String; Above : Objects.Object; Level : Positive)
         is
            Dict : Objects.Object;
            Name : Unbounded_Wide_Wide_String := Prefix;
            Kind : Objects.Object;
         begin
            if not Enter (Ref, Level, Dict) then
               return;
            end if;
            declare
               Partial : constant Objects.Object := Get (Dict, "T");
            begin
               if Objects.Kind (Partial) = Objects.String_Object then
                  if Length (Name) > 0 then
                     Append (Name, '.');
                  end if;
                  Append (Name, Metadata.Decode_Text (Objects.Bytes (Partial)).Text);
               end if;
            end;
            Kind := (if Objects.Has_Key (Dict, "FT") then Get (Dict, "FT") else Above);
            if Objects.Is_Name (Kind, "Sig") and then Objects.Has_Key (Dict, "V") then
               Note_Signature (Dict, Name);
            end if;
            declare
               Kids : constant Objects.Object := Get (Dict, "Kids");
            begin
               if Objects.Kind (Kids) = Objects.Array_Object then
                  for Index in 1 .. Objects.Length (Kids) loop
                     exit when Result /= Success;
                     Visit (Objects.Element (Kids, Index), Name, Kind, Level + 1);
                  end loop;
               end if;
            end;
         end Visit;

         --  Decodes the streams of a /DSS array into Into.
         procedure Read_Streams (List : Objects.Object; Into : in out Blob_Vectors.Vector) is
         begin
            if Objects.Kind (List) /= Objects.Array_Object then
               return;
            end if;
            for Index in 1 .. Natural'Min (Objects.Length (List), Maximum_Entries) loop
               declare
                  Stream : Objects.Object;
                  Data   : Internal.Byte_Buffers.Owned;
               begin
                  Walk.Direct (Objects.Element (List, Index), Stream, Result);
                  exit when Result /= Success;
                  if Objects.Kind (Stream) = Objects.Stream_Object then
                     Internal.Filters.Decode_Stream (Op, Source.all, Stream, Data, Result);
                     if Result = Success and then not Data.Is_Empty then
                        Into.Append (Internal.Byte_Buffers.Data (Data) (1 .. Internal.Byte_Buffers.Length (Data)));
                     elsif Result /= Success and then Result not in Resource_Limit_Exceeded | Cancelled | IO_Error
                     then
                        --  An undecodable entry loses only itself.
                        Op.Note (Diag.Object_Malformed, Diag.Warning);
                        Result := Success;
                     end if;
                  end if;
               end;
               exit when Result /= Success;
            end loop;
         end Read_Streams;

         --  The DocMDP level and FieldMDP lock a signature dictionary's
         --  /Reference array states.
         procedure Read_Transforms
           (Signature : Objects.Object; Level : out Natural; Lock : out Changes.Field_Lock)
         is
            References : constant Objects.Object := Get (Signature, "Reference");
         begin
            Level := 0;
            Changes.Read_Lock (Walk, Objects.Make_Integer (0), Lock, Result);
            if Objects.Kind (References) /= Objects.Array_Object then
               return;
            end if;
            for Index in 1 .. Objects.Length (References) loop
               declare
                  Item : Objects.Object;
                  Parameters : Objects.Object;
               begin
                  Walk.Direct (Objects.Element (References, Index), Item, Result);
                  exit when Result /= Success;
                  Parameters := Get (Item, "TransformParams");
                  if Objects.Is_Name (Get (Item, "TransformMethod"), "DocMDP") then
                     declare
                        P : constant Objects.Object := Get (Parameters, "P");
                     begin
                        Level := (if Objects.Kind (P) = Objects.Integer_Object
                                    and then Objects.Integer_Value (P) in 1 .. 3
                                  then Natural (Objects.Integer_Value (P)) else 2);
                     end;
                  elsif Objects.Is_Name (Get (Item, "TransformMethod"), "FieldMDP") then
                     Changes.Read_Lock (Walk, Parameters, Lock, Result);
                  end if;
               end;
            end loop;
         end Read_Transforms;

         --  Every signed signature field of /AcroForm /Fields, in order.
         procedure Collect_Fields is
            Fields_Array : constant Objects.Object := Get (Get (State.Catalog, "AcroForm"), "Fields");
         begin
            if Result = Success and then Objects.Kind (Fields_Array) = Objects.Array_Object then
               for Index in 1 .. Objects.Length (Fields_Array) loop
                  exit when Result /= Success;
                  Visit (Objects.Element (Fields_Array, Index), Null_Unbounded_Wide_Wide_String,
                         Objects.Make_Integer (0), 1);
               end loop;
            end if;
         end Collect_Fields;

         --  The signature /Perms /DocMDP names, if any.
         procedure Read_Perms is
            Perms : constant Objects.Object := Get (State.Catalog, "Perms");
         begin
            if Result = Success and then Objects.Kind (Perms) = Objects.Dictionary_Object
              and then Objects.Kind (Objects.Get (Perms, "DocMDP")) = Objects.Reference_Object
            then
               Certifier := Objects.Reference_Value (Objects.Get (Perms, "DocMDP")).Number;
            end if;
         end Read_Perms;

         --  The certificates and revocation data of /DSS.
         procedure Read_Security_Store is
            Security_Store : constant Objects.Object := Get (State.Catalog, "DSS");
         begin
            if Result = Success and then Objects.Kind (Security_Store) = Objects.Dictionary_Object then
               Read_Streams (Get (Security_Store, "Certs"), Found.Certificates);
               Read_Streams (Get (Security_Store, "CRLs"), Found.CRLs);
               Read_Streams (Get (Security_Store, "OCSPs"), Found.Responses);
            end if;
         end Read_Security_Store;

         --  The certification signature's level governs every signature.
         procedure Find_Permission is
         begin
            for Field of Fields loop
               exit when Result /= Success;
               declare
                  Level : Natural;
                  Lock  : Changes.Field_Lock;
               begin
                  Read_Transforms (Field.Signature, Level, Lock);
                  if Level > 0 and then (Certifier = 0 or else Field.Number = Certifier) then
                     Certifier := Field.Number;
                     Permission := Level;
                  end if;
               end;
            end loop;
         end Find_Permission;

         --  The lock that applies to changes after Field's signature: its
         --  FieldMDP transform, else the field's /Lock.
         procedure Read_Field_Lock (Field : Found_Field; Lock : out Changes.Field_Lock) is
            Level : Natural;
         begin
            Read_Transforms (Field.Signature, Level, Lock);
            if Result = Success and then Objects.Kind (Field.Lock) = Objects.Dictionary_Object
              and then not Changes.Is_Locking (Lock)
            then
               Changes.Read_Lock (Walk, Field.Lock, Lock, Result);
            end if;
         end Read_Field_Lock;

         --  Validates one field's signature and appends it.
         procedure Check_Field (Field : Found_Field) is
            Info : Signature_Info;
            Lock : Changes.Field_Lock;
         begin
            Info.Field_Name := Field.Name;
            Info.Permission := Permission;
            Read_Field_Lock (Field, Lock);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Field.Signature) /= Objects.Dictionary_Object then
               Info.Integrity := Malformed;
            else
               Checks.Check (Op, Source.all, Field.Signature, Trust.Data, Options, Found, Info, Result);
            end if;
            if Result /= Success then
               return;
            end if;
            if Info.Kind /= Document_Timestamp and then Field.Number /= 0 and then Field.Number = Certifier then
               Info.Kind := Certification;
            end if;
            if Info.Integrity /= Intact then
               Info.Modifications := Not_Checked;
            elsif Info.Coverage = Whole_Document then
               Info.Modifications := No_Changes;
            else
               Changes.Analyse (State, Walk, Op'Access, Lock, Info, Result);
            end if;
            if Result = Success then
               Signatures.Items.Append (Info);
            end if;
         end Check_Field;
      begin
         Collect_Fields;
         Read_Perms;
         Read_Security_Store;
         Find_Permission;
         for Field of Fields loop
            exit when Result /= Success;
            Check_Field (Field);
         end loop;
      end;
      if Result = Success and then not Signatures.Items.Is_Empty then
         Op.Note (Diag.Signature_Present, Diag.Information,
                  Arguments => [1 => Long_Long_Integer (Signatures.Items.Length)]);
      end if;
      Messages := Op.Messages.all;
      if Result /= Success then
         Signatures := (others => <>);
      end if;
   end Get_Signatures;

end Pdflib.Signatures;
