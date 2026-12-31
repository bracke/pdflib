with Ada.Containers.Ordered_Sets;
with Ada.Containers.Vectors;
with Pdflib.Diagnostics;
with Ada.Strings.Wide_Wide_Unbounded;
with Pdflib.Inputs;
with Pdflib.Internal.Cross_References;
with Pdflib.Internal.Security;
with Pdflib.Internal.Sources;
with Pdflib.Metadata;

package body Pdflib.Internal.Signature_Changes is

   use Ada.Strings.Wide_Wide_Unbounded;

   package XRef renames Pdflib.Internal.Cross_References;
   package Sources renames Pdflib.Internal.Sources;
   package Number_Sets is new Ada.Containers.Ordered_Sets (Objects.Object_Number, Objects."<", Objects."=");

   use type XRef.Entry_Kind;
   use type Objects.Object_Kind;
   use type Objects.Object_Number;
   use type XRef.Xref_Entry;

   --  Bounds: how deep names and reachability are followed, and how many
   --  objects reachability collects.
   Maximum_Depth   : constant := 32;
   Maximum_Reached : constant := 4_096;

   ---------------------------------------------------------------------------
   --  The signed revision as a file of its own
   ---------------------------------------------------------------------------

   type Prefix_Reader (Source : not null access Sources.Source) is limited new Inputs.Reader with record
      Size : Byte_Count := 0;
   end record;

   overriding function Length (Item : Prefix_Reader) return Byte_Count is (Item.Size);

   overriding function Current (Item : Prefix_Reader) return Boolean is (Item.Source.Current);

   overriding procedure Read_At
     (Item : in out Prefix_Reader; Offset : Byte_Count; Buffer : out Byte_Array; OK : out Boolean)
   is
      Next   : Positive := Buffer'First;
      At_Off : Byte_Count := Offset;
      Result : Status := Success;
   begin
      Buffer := [others => 0];
      OK := Offset <= Item.Size and then Byte_Count (Buffer'Length) <= Item.Size - Offset;
      if not OK then
         return;
      end if;
      while Next <= Buffer'Last loop
         declare
            Part : constant Natural := Natural'Min (Sources.Max_Read, Buffer'Last - Next + 1);
         begin
            Item.Source.Read_At (At_Off, Buffer (Next .. Next + Part - 1), Result);
            if Result /= Success then
               OK := False;
               return;
            end if;
            Next := Next + Part;
            At_Off := At_Off + Byte_Count (Part);
         end;
      end loop;
   end Read_At;

   ---------------------------------------------------------------------------
   --  Locks
   ---------------------------------------------------------------------------

   procedure Read_Lock
     (Walk       : in out Pdflib.Internal.Resolver.Traversal;
      Parameters : Objects.Object;
      Lock       : out Field_Lock;
      Result     : out Status)
   is
      Action : Objects.Object;
      Names  : Objects.Object;
   begin
      Lock := (others => <>);
      Result := Success;
      if Objects.Kind (Parameters) /= Objects.Dictionary_Object then
         return;
      end if;
      Walk.Direct (Objects.Get (Parameters, "Action"), Action, Result);
      if Result = Success then
         Walk.Direct (Objects.Get (Parameters, "Fields"), Names, Result);
      end if;
      if Result /= Success then
         return;
      end if;
      Lock.Action :=
        (if Objects.Is_Name (Action, "All") then All_Fields
         elsif Objects.Is_Name (Action, "Include") then Include
         elsif Objects.Is_Name (Action, "Exclude") then Exclude
         else No_Lock);
      if Objects.Kind (Names) = Objects.Array_Object then
         for Index in 1 .. Natural'Min (Objects.Length (Names), Maximum_Reached) loop
            declare
               Name : Objects.Object;
            begin
               Walk.Direct (Objects.Element (Names, Index), Name, Result);
               exit when Result /= Success;
               if Objects.Kind (Name) = Objects.String_Object then
                  Lock.Names.Append (To_Wide_Wide_String (Metadata.Decode_Text (Objects.Bytes (Name)).Text));
               end if;
            end;
         end loop;
      end if;
   end Read_Lock;

   function Is_Locking (Lock : Field_Lock) return Boolean is (Lock.Action /= No_Lock);

   --  Whether a field of this full name, or one it belongs to, is named.
   function Named (Lock : Field_Lock; Name : Wide_Wide_String) return Boolean is
   begin
      for Locked of Lock.Names loop
         if Name = Locked
           or else (Name'Length > Locked'Length
                    and then Name (Name'First .. Name'First + Locked'Length - 1) = Locked
                    and then Name (Name'First + Locked'Length) = '.')
         then
            return True;
         end if;
      end loop;
      return False;
   end Named;

   function Is_Locked (Lock : Field_Lock; Name : Wide_Wide_String) return Boolean is
     (case Lock.Action is
         when No_Lock    => False,
         when All_Fields => True,
         when Include    => Named (Lock, Name),
         when Exclude    => not Named (Lock, Name));

   ---------------------------------------------------------------------------
   --  Analysis
   ---------------------------------------------------------------------------

   procedure Analyse
     (State  : Pdflib.Internal.Document_State.State_Access;
      Walk   : in out Pdflib.Internal.Resolver.Traversal;
      Op     : not null access Pdflib.Internal.Budgets.Operation;
      Lock   : Field_Lock;
      Info   : in out Signature_Info;
      Result : out Status)
   is
      Current_Source : constant not null access Sources.Source :=
        Pdflib.Internal.Resolver.Source (State.Store'Access);
      Current_Index  : constant not null access XRef.Index := Pdflib.Internal.Resolver.Index (State.Store'Access);
      Reader : aliased Prefix_Reader (Current_Source);
      Old    : aliased Pdflib.Internal.Resolver.Store;
      Found  : Change_Set := [others => False];

      function Fatal (Value : Status) return Boolean is
        (Value in Resource_Limit_Exceeded | Cancelled | IO_Error | Invalid_State);

      --  Opens the signed revision; Usable is False when it does not load.
      procedure Open_Old (Usable : out Boolean) is
         Before : constant Diagnostics.Diagnostic_List := Op.Messages.all;
      begin
         Usable := False;
         Reader.Size := Info.Signed_Bytes;
         Old.Initialize (State.Session, State.Settings.Document_Live_Bytes, State.Settings.Cache_Bytes);
         Pdflib.Internal.Resolver.Source (Old'Access).Attach
           (Reader'Unchecked_Access, State.Settings.Input_File_Bytes, Result);
         if Result = Success then
            Pdflib.Internal.Resolver.Index (Old'Access).Load (Op.all, Pdflib.Internal.Resolver.Source (Old'Access).all,
                                                           Result);
         end if;
         if Result = Success then
            Usable := True;
         elsif not Fatal (Result) then
            --  An unreadable signed revision is reported, not a failure.
            Op.Messages.all := Before;
            Result := Success;
         end if;
      end Open_Old;

      Old_Walk : Pdflib.Internal.Resolver.Traversal (Old'Access, Op);

      --  A looked-at object of the current revision repeats a key (D67): other readers may show another
      --  of its values, so what it changes is not known.
      Unclear : Boolean := False;

      function Resolved (Ref : Objects.Reference; Previous : Boolean := False) return Objects.Object is
         Value : Objects.Object := Objects.Make_Integer (0);
      begin
         if Result = Success then
            if Previous then
               Old_Walk.Resolve (Ref, Value, Result);
            else
               Walk.Resolve (Ref, Value, Result);
            end if;
            if Result /= Success and then not Fatal (Result) then
               --  An object that does not parse cannot be classified.
               Result := Success;
               Value := Objects.Make_Integer (0);
            end if;
            Unclear := Unclear or else (not Previous and then Objects.Has_Repeated_Key (Value));
         end if;
         return Value;
      end Resolved;

      function Direct (Value : Objects.Object; Previous : Boolean := False) return Objects.Object is
        (if Objects.Kind (Value) = Objects.Reference_Object then Resolved (Objects.Reference_Value (Value), Previous)
         else Value);

      function Dictionary_Of (Value : Objects.Object) return Objects.Object is
        (if Objects.Kind (Value) = Objects.Stream_Object then Objects.Stream_Dictionary (Value) else Value);

      --  The object numbers reachable from Value through references.
      procedure Reach (Value : Objects.Object; Depth : Natural; Into : in out Number_Sets.Set) is
         Item : constant Objects.Object := Dictionary_Of (Value);
      begin
         if Result /= Success or else Natural (Into.Length) >= Maximum_Reached then
            return;
         end if;
         case Objects.Kind (Item) is
            when Objects.Reference_Object =>
               if not Into.Contains (Objects.Reference_Value (Item).Number) then
                  Into.Insert (Objects.Reference_Value (Item).Number);
                  if Depth > 0 then
                     Reach (Resolved (Objects.Reference_Value (Item)), Depth - 1, Into);
                  end if;
               end if;
            when Objects.Array_Object =>
               for Index in 1 .. Objects.Length (Item) loop
                  Reach (Objects.Element (Item, Index), Depth, Into);
               end loop;
            when Objects.Dictionary_Object =>
               for Index in 1 .. Objects.Length (Item) loop
                  Reach (Objects.Value_At (Item, Index), Depth, Into);
               end loop;
            when others =>
               null;
         end case;
      end Reach;

      --  A field's full name, following /Parent.
      function Field_Name (Dict : Objects.Object) return Wide_Wide_String is
         Name : Unbounded_Wide_Wide_String;
         Here : Objects.Object := Dict;
      begin
         for Level in 1 .. Maximum_Depth loop
            exit when Objects.Kind (Here) /= Objects.Dictionary_Object;
            declare
               Partial : constant Objects.Object := Direct (Objects.Get (Here, "T"));
            begin
               if Objects.Kind (Partial) = Objects.String_Object then
                  Name := Metadata.Decode_Text (Objects.Bytes (Partial)).Text
                    & (if Length (Name) > 0 then "." else "") & Name;
               end if;
            end;
            exit when not Objects.Has_Key (Here, "Parent");
            Here := Direct (Objects.Get (Here, "Parent"));
         end loop;
         return To_Wide_Wide_String (Name);
      end Field_Name;

      --  A field's own or inherited key.
      function Inherited (Dict : Objects.Object; Key : String) return Objects.Object is
         Here : Objects.Object := Dict;
      begin
         for Level in 1 .. Maximum_Depth loop
            exit when Objects.Kind (Here) /= Objects.Dictionary_Object;
            if Objects.Has_Key (Here, Key) then
               return Direct (Objects.Get (Here, Key));
            end if;
            exit when not Objects.Has_Key (Here, "Parent");
            Here := Direct (Objects.Get (Here, "Parent"));
         end loop;
         return Objects.Make_Integer (0);
      end Inherited;

      function Is_Signature_Value (Dict : Objects.Object) return Boolean is
        (Objects.Kind (Dict) = Objects.Dictionary_Object
         and then (Objects.Is_Name (Objects.Get (Dict, "Type"), "Sig")
                   or else Objects.Is_Name (Objects.Get (Dict, "Type"), "DocTimeStamp")
                   or else (Objects.Has_Key (Dict, "ByteRange") and then Objects.Has_Key (Dict, "Contents"))));

      function Is_Timestamp_Value (Dict : Objects.Object) return Boolean is
        (Objects.Is_Name (Objects.Get (Dict, "Type"), "DocTimeStamp")
         or else Objects.Is_Name (Objects.Get (Dict, "SubFilter"), "ETSI.RFC3161"));

      function Is_Field (Dict : Objects.Object) return Boolean is
        (Objects.Has_Key (Dict, "FT") or else Objects.Has_Key (Dict, "T")
         or else Objects.Is_Name (Objects.Get (Dict, "Subtype"), "Widget"));

      function Is_Annotation (Dict : Objects.Object) return Boolean is
        (Objects.Has_Key (Dict, "Subtype") and then Objects.Has_Key (Dict, "Rect")
         and then not Objects.Is_Name (Objects.Get (Dict, "Type"), "XObject"));

      --  A form field or widget: form filling or signing, and a lock check.
      procedure Classify_Field (Dict : Objects.Object) is
         Kind  : constant Objects.Object := Inherited (Dict, "FT");
         Value : constant Objects.Object := Inherited (Dict, "V");
      begin
         if Objects.Is_Name (Kind, "Sig") then
            if Objects.Kind (Value) = Objects.Dictionary_Object and then Is_Timestamp_Value (Value) then
               Found (Timestamp_Added) := True;
            else
               Found (Signature_Added) := True;
            end if;
         else
            Found (Form_Filled) := True;
            if Is_Locked (Lock, Field_Name (Dict)) then
               Found (Locked_Field_Changed) := True;
            end if;
         end if;
      end Classify_Field;

      --  Whether Current and Previous differ only in the keys Allowed.
      function Same_Except (Current, Previous : Objects.Object; Allowed : String) return Boolean is
         function Free (Key : String) return Boolean is
           (for some Index in Allowed'First .. Allowed'Last - Key'Length + 1 =>
              Allowed (Index .. Index + Key'Length - 1) = Key
              and then (Index = Allowed'First or else Allowed (Index - 1) = ' ')
              and then (Index + Key'Length - 1 = Allowed'Last or else Allowed (Index + Key'Length) = ' '));
      begin
         if Objects.Kind (Current) /= Objects.Dictionary_Object
           or else Objects.Kind (Previous) /= Objects.Dictionary_Object
         then
            return False;
         end if;
         for Index in 1 .. Objects.Length (Current) loop
            declare
               Key : constant String := Objects.Key_At (Current, Index);
            begin
               if not Free (Key) and then
                 (not Objects.Has_Key (Previous, Key)
                  or else not Objects."=" (Objects.Value_At (Current, Index), Objects.Get (Previous, Key)))
               then
                  return False;
               end if;
            end;
         end loop;
         for Index in 1 .. Objects.Length (Previous) loop
            if not Free (Objects.Key_At (Previous, Index))
              and then not Objects.Has_Key (Current, Objects.Key_At (Previous, Index))
            then
               return False;
            end if;
         end loop;
         return True;
      end Same_Except;

      --  An array that only gained annotations or fields, as /Annots and
      --  /Fields do when a form is filled or signed.
      function Only_Appended (Current, Previous : Objects.Object) return Boolean is
      begin
         if Objects.Kind (Current) /= Objects.Array_Object or else Objects.Kind (Previous) /= Objects.Array_Object
           or else Objects.Length (Current) < Objects.Length (Previous)
         then
            return False;
         end if;
         for Index in 1 .. Objects.Length (Previous) loop
            if not Objects."=" (Objects.Element (Current, Index), Objects.Element (Previous, Index)) then
               return False;
            end if;
         end loop;
         for Index in Objects.Length (Previous) + 1 .. Objects.Length (Current) loop
            declare
               Item : constant Objects.Object := Direct (Objects.Element (Current, Index));
            begin
               if Objects.Kind (Objects.Element (Current, Index)) /= Objects.Reference_Object
                 or else Objects.Kind (Item) /= Objects.Dictionary_Object
                 or else not (Is_Annotation (Item) or else Is_Field (Item))
               then
                  return False;
               end if;
            end;
         end loop;
         return True;
      end Only_Appended;

      Catalog_Number : Objects.Object_Number := 0;
      Old_Catalog    : Objects.Object;
      Security_Data  : Number_Sets.Set;
      Appearances    : Number_Sets.Set;
      Neutral        : Number_Sets.Set;   --  the form dictionary and similar
      Usable         : Boolean;

      function Is_Structure (Dict : Objects.Object) return Boolean is
        (Objects.Kind (Dict) = Objects.Dictionary_Object
         and then (Objects.Is_Name (Objects.Get (Dict, "Type"), "XRef")
                   or else Objects.Is_Name (Objects.Get (Dict, "Type"), "ObjStm")));

      function Is_Page (Dict : Objects.Object) return Boolean is
        (Objects.Kind (Dict) = Objects.Dictionary_Object and then Objects.Is_Name (Objects.Get (Dict, "Type"), "Page"));

      --  The catalog may change only /AcroForm and /DSS.
      procedure Classify_Catalog (Value : Objects.Object) is
      begin
         if not Objects."=" (Objects.Get (Value, "DSS"), Objects.Get (Old_Catalog, "DSS")) then
            Found (Security_Data_Added) := True;
         end if;
         if not Same_Except (Value, Old_Catalog, "AcroForm DSS") then
            Found (Other_Changes) := True;
         end if;
      end Classify_Catalog;

      --  A signature dictionary: a new one is signing or time-stamping, a
      --  replaced one is not permitted.
      procedure Classify_Signature (Dict : Objects.Object; Is_New : Boolean) is
      begin
         if not Is_New then
            Found (Other_Changes) := True;
         elsif Is_Timestamp_Value (Dict) then
            Found (Timestamp_Added) := True;
         else
            Found (Signature_Added) := True;
         end if;
      end Classify_Signature;

      --  An object that existed before and is none of the known kinds: a
      --  page may change /Annots, an array may gain annotations or fields.
      procedure Classify_Other (Ref : Objects.Reference; Value, Dict : Objects.Object) is
         Same : Boolean;
      begin
         if Is_Page (Dict) then
            Same := Same_Except (Value, Resolved (Ref, Previous => True), "Annots");
         elsif Objects.Kind (Value) = Objects.Array_Object then
            Same := Only_Appended (Value, Resolved (Ref, Previous => True));
         else
            Same := False;
         end if;
         if not Same then
            Found (Other_Changes) := True;
         end if;
      end Classify_Other;

      --  Classifies one object the later revisions replaced or added.
      procedure Classify (Ref : Objects.Reference; Is_New : Boolean) is
         Value : constant Objects.Object := Resolved (Ref);
         Dict  : constant Objects.Object := Dictionary_Of (Value);
         Is_Dictionary : constant Boolean := Objects.Kind (Dict) = Objects.Dictionary_Object;
      begin
         if Result /= Success or else Is_Structure (Dict) then
            return;
         elsif Ref.Number = Catalog_Number then
            Classify_Catalog (Value);
         elsif Security_Data.Contains (Ref.Number) then
            Found (Security_Data_Added) := True;
         elsif Neutral.Contains (Ref.Number) then
            null;
         elsif Is_Signature_Value (Dict) then
            Classify_Signature (Dict, Is_New);
         elsif Is_Dictionary and then Is_Field (Dict) then
            Classify_Field (Dict);
         elsif Is_Dictionary and then Is_Annotation (Dict) then
            Found (Annotations_Changed) := True;
         elsif not (Appearances.Contains (Ref.Number) or else Is_New) then
            --  Appearance streams of changed annotations, and objects that
            --  did not exist, are neutral: only what references them can
            --  matter.
            Classify_Other (Ref, Value, Dict);
         end if;
      end Classify;

      type Change is record
         Ref    : Objects.Reference;
         Is_New : Boolean;
      end record;
      package Change_Vectors is new Ada.Containers.Vectors (Positive, Change);
      Changed : Change_Vectors.Vector;

      function Old_Index return not null access XRef.Index is (Pdflib.Internal.Resolver.Index (Old'Access));

      --  What changed: entries that differ from the signed revision's, and
      --  objects of the signed revision that are gone.
      procedure Find_Changed is
      begin
         for Ref of Current_Index.In_File_Order loop
            declare
               Now_Entry, Old_Entry : XRef.Xref_Entry;
               In_New, In_Old       : Boolean;
            begin
               Current_Index.Find (Ref.Number, Now_Entry, In_New);
               Old_Index.Find (Ref.Number, Old_Entry, In_Old);
               if not In_Old or else Old_Entry.Kind = XRef.Free_Entry then
                  Changed.Append (Change'(Ref, True));
               elsif Now_Entry /= Old_Entry then
                  Changed.Append (Change'(Ref, False));
               end if;
            end;
         end loop;
         for Ref of Old_Index.In_File_Order loop
            declare
               Now_Entry : XRef.Xref_Entry;
               In_New    : Boolean;
            begin
               Current_Index.Find (Ref.Number, Now_Entry, In_New);
               if not In_New or else Now_Entry.Kind = XRef.Free_Entry then
                  Found (Other_Changes) := True;
               end if;
            end;
         end loop;
      end Find_Changed;

      --  The form dictionary and its /Fields array are neutral.
      procedure Note_Form is
         Form : constant Objects.Object := Direct (Objects.Get (State.Catalog, "AcroForm"));
      begin
         if Objects.Kind (Objects.Get (State.Catalog, "AcroForm")) = Objects.Reference_Object then
            Neutral.Include (Objects.Reference_Value (Objects.Get (State.Catalog, "AcroForm")).Number);
         end if;
         if Objects.Kind (Form) = Objects.Dictionary_Object
           and then Objects.Kind (Objects.Get (Form, "Fields")) = Objects.Reference_Object
         then
            Neutral.Include (Objects.Reference_Value (Objects.Get (Form, "Fields")).Number);
         end if;
      end Note_Form;

      --  The trailers: the same catalog and /Info, the security data and
      --  the neutral form objects.
      procedure Compare_Trailers is
         Root     : constant Objects.Object := Objects.Get (XRef.Trailer (Current_Index.all), "Root");
         Old_Root : constant Objects.Object := Objects.Get (XRef.Trailer (Old_Index.all), "Root");
      begin
         if Objects.Kind (Root) /= Objects.Reference_Object or else not Objects."=" (Root, Old_Root) then
            Found (Other_Changes) := True;
         else
            Catalog_Number := Objects.Reference_Value (Root).Number;
            Old_Catalog := Resolved (Objects.Reference_Value (Root), Previous => True);
            Reach (Objects.Get (State.Catalog, "DSS"), 4, Security_Data);
            Note_Form;
         end if;
         if not Objects."=" (Objects.Get (XRef.Trailer (Current_Index.all), "Info"),
                             Objects.Get (XRef.Trailer (Old_Index.all), "Info"))
         then
            Found (Other_Changes) := True;
         end if;
      end Compare_Trailers;

      --  The appearances of changed annotations and fields.
      procedure Find_Appearances is
      begin
         for Item of Changed loop
            exit when Result /= Success;
            declare
               Dict : constant Objects.Object := Dictionary_Of (Resolved (Item.Ref));
            begin
               if Objects.Kind (Dict) = Objects.Dictionary_Object and then Objects.Has_Key (Dict, "AP")
                 and then (Is_Annotation (Dict) or else Is_Field (Dict))
               then
                  Reach (Objects.Get (Dict, "AP"), 3, Appearances);
               end if;
            end;
         end loop;
      end Find_Appearances;

      procedure Classify_All is
      begin
         for Item of Changed loop
            exit when Result /= Success;
            Op.Charge (1, Result);
            if Result = Success then
               Result := Op.Poll;
            end if;
            exit when Result /= Success;
            Classify (Item.Ref, Item.Is_New);
         end loop;
      end Classify_All;

      --  Whether what was found is permitted at the certification level.
      function Judged return Modification_Result is
        (if Found (Other_Changes) or else Found (Locked_Field_Changed)
            or else (Info.Permission < 2 and then (Found (Form_Filled) or else Found (Signature_Added)))
            or else (Info.Permission < 3 and then Found (Annotations_Changed))
         then Not_Permitted
         elsif Unclear then Not_Checked
         else Permitted);
   begin
      Result := Success;
      Info.Later_Revisions := Natural'Max (0, Current_Index.Revisions - 1);
      if State.Repaired or else Sources.Security (Current_Source).Active then
         Info.Modifications := Not_Checked;
         return;
      end if;
      Open_Old (Usable);
      if Result /= Success then
         return;
      end if;
      if not Usable then
         Info.Modifications := Not_Checked;
         return;
      end if;
      Info.Later_Revisions := Natural'Max (0, Current_Index.Revisions - Old_Index.Revisions);
      Find_Changed;
      Compare_Trailers;
      Find_Appearances;
      Classify_All;
      if Result /= Success then
         return;
      end if;
      Info.Changes := Found;
      if Changed.Is_Empty and then not Found (Other_Changes) then
         Info.Modifications := (if Info.Later_Revisions = 0 then No_Changes else Permitted);
      else
         Info.Modifications := Judged;
      end if;
   end Analyse;

end Pdflib.Internal.Signature_Changes;
