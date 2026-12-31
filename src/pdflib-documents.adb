with Ada.Streams;
with CryptoLib.Hashes;
with Ada.Directories;
with Ada.Unchecked_Deallocation;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Cross_References;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Font_Substitutes;
with Pdflib.Internal.Image_Cache;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Resolver;
with Pdflib.Internal.Security;
with Pdflib.Internal.Sources;
with Textrender.Fonts;

package body Pdflib.Documents is

   use type Internal.Objects.Object_Kind;

   package Budgets renames Internal.Budgets;
   package Resolver renames Internal.Resolver;
   package Objects renames Internal.Objects;

   package State_Of renames Internal.Document_State;

   procedure Free is new Ada.Unchecked_Deallocation (Pdflib.Document_Core'Class, Pdflib.Document_Core_Access);

   --  Accounted size of one index entry (map node and record).
   Index_Entry_Bytes : constant := 96;

   type Input_Kind is (File_Input, Memory_Input, Reader_Input);

   procedure Open
     (Item     : in out Document;
      Kind     : Input_Kind;
      Path     : String;
      Data     : Byte_Array;
      Session  : Session_Handle;
      Profile  : Limits.Limit_Profile;
      Cancel   : Cancellation.Token_Access;
      Password : String;
      Repair   : Boolean;
      Result   : out Status;
      Input    : Inputs.Reader_Access := null)
   is
      use type Diagnostics.Code;
      package XRef renames Internal.Cross_References;

      Op    : aliased Budgets.Operation;
      Core  : Pdflib.Document_Core_Access;
      Doc   : State_Of.State_Access;
      State : Resolver.Store_Access;

      Repaired      : Boolean := False;
      Full_Rebuild  : Boolean := False;   --  the index comes from a Replace_All reconstruction
      Header_At     : Byte_Count := 0;
      Has_Header    : Boolean := False;
      Header_Known  : Boolean := False;   --  Find_Header has run
      Reserved_For  : Natural := 0;       --  index entries whose bytes are reserved

      procedure Abandon is
      begin
         Item.Messages := Op.Messages.all;
         Free (Core);
      end Abandon;

      --  Failures that end the operation; repair never hides them.
      function Fatal (Value : Status) return Boolean is
        (Value not in Success | Invalid_Document);

      --  After a failed attempt that repair replaces: the diagnostics are those
      --  before the attempt, plus its primary failure as a warning.
      procedure Forgive (Before : Diagnostics.Diagnostic_List) is
         Failure : Diagnostics.Diagnostic := Op.Messages.Primary_Failure;
      begin
         Op.Messages.all := Before;
         if Failure.Id /= Diagnostics.No_Code then
            Failure.Level := Diagnostics.Warning;
            Op.Messages.Add (Failure);
         end if;
      end Forgive;

      procedure Locate_Header is
      begin
         if not Header_Known then
            XRef.Find_Header (Op, State.Source.all, Header_At, Has_Header, Result);
            Header_Known := Result = Success;
         else
            Result := Success;
         end if;
      end Locate_Header;

      --  Rebuilds the whole index by scanning; Cause is the failure offset.
      procedure Rebuild_All (Cause : Long_Long_Integer) is
         Found : Natural;
      begin
         Locate_Header;
         if Result /= Success then
            return;
         end if;
         State.Index.Clear;
         XRef.Reconstruct (State.Index.all, Op, State.Source.all, XRef.Replace_All, Header_At, Has_Header, Found,
                           Result);
         if Result = Success then
            Op.Note (Diagnostics.Xref_Reconstructed, Diagnostics.Warning, Cause,
                     Arguments => [Long_Long_Integer (Found), 1]);
            if Has_Header and then Header_At > 0 then
               Op.Note (Diagnostics.Header_Offset_Applied, Diagnostics.Warning, Long_Long_Integer (Header_At),
                        Arguments => [1 => 0]);
            end if;
            Repaired := True;
            Full_Rebuild := True;
         end if;
      end Rebuild_All;

      --  B(1) and D: Load failed with a structure error (its diagnostics are
      --  already forgiven). A header after offset 0 is tried with offsets as
      --  written, then relative to it; else the index is rebuilt by scanning.
      procedure Repair_Index (Cause : Long_Long_Integer) is
         Consistent : Boolean;
      begin
         Locate_Header;
         if Result /= Success then
            return;
         end if;
         if Has_Header and then Header_At > 0 then
            for Attempt in 1 .. 2 loop
               declare
                  Before : constant Diagnostics.Diagnostic_List := Op.Messages.all;
                  Shift  : constant Byte_Count := (if Attempt = 1 then 0 else Header_At);
               begin
                  State.Index.Clear;
                  State.Index.Load (Op, State.Source.all, Result, Header_At => Header_At, Shift => Shift);
                  Consistent := False;
                  if Result = Success then
                     XRef.Verify (State.Index.all, Op, State.Source.all, Consistent, Result);
                  end if;
                  if Result = Success and then Consistent then
                     Op.Note (Diagnostics.Header_Offset_Applied, Diagnostics.Warning, Long_Long_Integer (Header_At),
                              Arguments => [1 => (if Shift > 0 then 1 else 0)]);
                     Repaired := True;
                     return;
                  end if;
                  if Fatal (Result) then
                     return;
                  end if;
                  Op.Messages.all := Before;
               end;
            end loop;
         end if;
         Rebuild_All (Cause);
      end Repair_Index;

      --  Reads the cross-reference data, repairing it when allowed.
      procedure Read_Index is
         Before : constant Diagnostics.Diagnostic_List := Op.Messages.all;
         Consistent : Boolean;
         Found      : Natural;
      begin
         State.Index.Load (Op, State.Source.all, Result);
         if not Repair then
            return;
         end if;
         if Result = Success then
            --  B(2): every offset entry must point at its object.
            XRef.Verify (State.Index.all, Op, State.Source.all, Consistent, Result);
            if Result /= Success or else Consistent then
               return;
            end if;
            declare
               Kept : constant Diagnostics.Diagnostic_List := Op.Messages.all;
            begin
               XRef.Reconstruct (State.Index.all, Op, State.Source.all, XRef.Replace_Inconsistent, 0, True, Found,
                                 Result);
               if Result = Invalid_Document then
                  Op.Messages.all := Kept;   --  nothing found: resolution reports the bad entries
                  Result := Success;
                  return;
               end if;
            end;
            if Result = Success then
               Op.Note (Diagnostics.Xref_Reconstructed, Diagnostics.Warning,
                        Arguments => [Long_Long_Integer (Found), 0]);
               Repaired := True;
            end if;
         elsif Result = Invalid_Document then
            declare
               Failed : constant Diagnostics.Diagnostic_List := Op.Messages.all;
               Cause  : constant Long_Long_Integer := Op.Messages.Primary_Failure.Offset;
            begin
               Forgive (Before);
               Repair_Index (Cause);
               if Result = Invalid_Document then
                  Op.Messages.all := Failed;   --  nothing usable: the original failure stands
               end if;
            end;
         end if;
      end Read_Index;

      --  Reserves the accounted bytes of index entries not yet reserved.
      procedure Reserve_Index is
      begin
         Result := Success;
         if State.Index.Count > Reserved_For then
            State.Account.Reserve (Byte_Count (State.Index.Count - Reserved_For) * Index_Entry_Bytes, Result);
            if Result /= Success then
               Op.Fail (Diagnostics.Limit_Exceeded, Result, Result);
               return;
            end if;
            Reserved_For := State.Index.Count;
         end if;
      end Reserve_Index;

      procedure Open_Objects is
         Walk       : Resolver.Traversal (State, Op'Access);
         Page_Bytes : Byte_Count;

         --  C: members of the object streams the scan found join the index.
         procedure Add_Members is
            Members : XRef.Number_Vectors.Vector;
            Probe   : Status;
         begin
            Result := Success;
            if not State.Index.Reconstructed then
               return;
            end if;
            for Number of State.Index.Object_Streams loop
               Op.Set_Quiet (True);
               Walk.Object_Stream_Members (Number, Members, Probe);
               Op.Set_Quiet (False);
               if Fatal (Probe) then
                  Result := Probe;
                  return;
               end if;
               if Probe = Success then
                  for K in 1 .. Natural (Members.Length) loop
                     State.Index.Add_Member (Op, Members (K), Number, K - 1, Result);
                     if Result /= Success then
                        return;
                     end if;
                  end loop;
               end if;
            end loop;
            Reserve_Index;
         end Add_Members;

         function Is_Catalog (Value : Objects.Object) return Boolean is
           (Objects.Kind (Value) = Objects.Dictionary_Object
            and then Objects.Is_Name (Objects.Get (Value, "Type"), "Catalog"));

         procedure Resolve_Catalog is
         begin
            Walk.Resolve (Objects.Reference_Value (Objects.Get (State.Index.Trailer, "Root")), Doc.Catalog, Result);
            if Result = Success and then not Is_Catalog (Doc.Catalog) then
               Op.Fail (Diagnostics.Catalog_Invalid, Invalid_Document, Result);
            end if;
         end Resolve_Catalog;

         --  B(3): the catalog cannot be used. The index is rebuilt by scanning
         --  unless it already was; the last /Type /Catalog object replaces a
         --  /Root that is still not one. Before: the diagnostics before the
         --  failed resolution.
         procedure Repair_Catalog (Before : Diagnostics.Diagnostic_List) is
            Original : constant Diagnostics.Diagnostic_List := Op.Messages.all;
            Ref      : Objects.Reference;
            Found    : Boolean;

            procedure Give_Up is
            begin
               Op.Messages.all := Original;
               Result := Invalid_Document;
            end Give_Up;
         begin
            Forgive (Before);
            if not Full_Rebuild then
               Rebuild_All (Diagnostics.No_Value);
               if Fatal (Result) then
                  return;
               elsif Result /= Success then
                  Give_Up;
                  return;
               end if;
               State.Reset_Cache;
               Add_Members;
               if Result /= Success then
                  return;
               end if;
               declare
                  Attempt : constant Diagnostics.Diagnostic_List := Op.Messages.all;
               begin
                  Op.Set_Quiet (True);
                  Resolve_Catalog;
                  Op.Set_Quiet (False);
                  if Result = Success or else Fatal (Result) then
                     return;
                  end if;
                  Op.Messages.all := Attempt;
               end;
            end if;
            State.Index.Catalog_Candidate (Ref, Found);
            if not Found then
               Give_Up;
               return;
            end if;
            Op.Set_Quiet (True);
            Walk.Resolve (Ref, Doc.Catalog, Result);
            Op.Set_Quiet (False);
            if Fatal (Result) then
               return;
            elsif Result /= Success or else not Is_Catalog (Doc.Catalog) then
               Give_Up;
               return;
            end if;
            Doc.Found_Catalog := Ref;
            Repaired := True;
         end Repair_Catalog;
         --  Authenticates encryption before any ordinary object is parsed (§7.6.1).
         procedure Authenticate is
         begin
            if Objects.Has_Key (State.Index.Trailer, "Encrypt") then
               declare
                  Link   : constant Objects.Object := Objects.Get (State.Index.Trailer, "Encrypt");
                  IDs    : constant Objects.Object := Objects.Get (State.Index.Trailer, "ID");
                  First  : constant Objects.Object :=
                    (if Objects.Kind (IDs) = Objects.Array_Object and then Objects.Length (IDs) >= 1
                     then Objects.Element (IDs, 1) else Objects.Null_Value);
                  Encrypt : Objects.Object;
               begin
                  Walk.Direct (Link, Encrypt, Result);
                  if Result = Success then
                     Internal.Sources.Security (State.Source).Setup
                       (Op, Encrypt,
                        (if Objects.Kind (Link) = Objects.Reference_Object then Objects.Reference_Value (Link).Number
                         else 0),
                        (if Objects.Kind (First) = Objects.String_Object then Objects.Bytes (First) else []),
                        Password, Result);
                  end if;
               end;
            end if;
         end Authenticate;

         --  Notes actions and scripts of the catalog: recognized and never run (§5).
         procedure Note_Active_Content is
            Names : Objects.Object;
         begin
            Walk.Direct (Objects.Get (Doc.Catalog, "Names"), Names, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Has_Key (Doc.Catalog, "OpenAction") or else Objects.Has_Key (Doc.Catalog, "AA")
              or else (Objects.Kind (Names) = Objects.Dictionary_Object and then Objects.Has_Key (Names, "JavaScript"))
            then
               Op.Note (Diagnostics.Active_Content_Present, Diagnostics.Warning);
               Op.Messages.Flag (Diagnostics.Active_Content_Ignored);
            end if;
         end Note_Active_Content;

         --  Builds the page list, rebuilding it from the page objects when repair is allowed (E).
         procedure Build_Pages is
            Before : constant Diagnostics.Diagnostic_List := Op.Messages.all;
         begin
            Internal.Page_Tree.Build (Walk, Doc.Catalog, Doc.Pages, Page_Bytes, Result);
            if Repair and then Result = Invalid_Document then
               --  E: the page list is rebuilt from the page objects; without
               --  any page object the page tree failure stands.
               declare
                  Failed : constant Diagnostics.Diagnostic_List := Op.Messages.all;
               begin
                  Forgive (Before);
                  Internal.Page_Tree.Rebuild (Walk, State.Index.In_File_Order, Doc.Pages, Page_Bytes, Result);
                  if Result = Success and then Internal.Page_Tree.Count (Doc.Pages) = 0 then
                     Op.Messages.all := Failed;
                     Result := Invalid_Document;
                  end if;
               end;
               if Result /= Success then
                  return;
               end if;
               --  Objects resolved quietly while looking for pages are dropped,
               --  so that the queries that use them report what they find.
               State.Reset_Cache;
               Doc.Pages_Rebuilt := True;
               Repaired := True;
            end if;
         end Build_Pages;
      begin
         Authenticate;
         if Result /= Success then
            return;
         end if;
         Add_Members;
         if Result /= Success then
            return;
         end if;
         declare
            Before : constant Diagnostics.Diagnostic_List := Op.Messages.all;
         begin
            Resolve_Catalog;
            if Repair and then Result = Invalid_Document then
               Repair_Catalog (Before);
            end if;
         end;
         if Result /= Success then
            return;
         end if;
         Note_Active_Content;
         if Result /= Success then
            return;
         end if;
         Build_Pages;
         if Result /= Success then
            return;
         end if;
         State.Account.Reserve (Page_Bytes, Result);
         if Result /= Success then
            Op.Fail (Diagnostics.Limit_Exceeded, Result, Result);
         end if;
      end Open_Objects;
   begin
      Op.Start (Session, Profile, Cancel, Result => Result);
      if Result /= Success then
         Item.Messages := Op.Messages.all;
         return;
      end if;
      Core := new State_Of.State;
      Doc := State_Of.State (Core.all)'Unchecked_Access;
      State := Doc.Store'Unchecked_Access;
      State.Initialize (Session, Profile.Document_Live_Bytes, Profile.Cache_Bytes);
      State.Set_Repair (Repair);
      Internal.Image_Cache.Configure (Doc.Images, Session, Profile.Cache_Bytes);
      case Kind is
         when Reader_Input =>
            State.Source.Attach (Input, Profile.Input_File_Bytes, Result);
            if Result /= Success then
               Op.Fail (Diagnostics.Source_Open_Failed, Result, Result);
            end if;
         when File_Input =>
            State.Source.Open_File (Path, Profile.Input_File_Bytes, Result);
            if Result /= Success then
               Op.Fail (Diagnostics.Source_Open_Failed, Result, Result);
            end if;
         when Memory_Input =>
            State.Source.Open_Memory (Data, State.Account.all, Profile.Memory_Source_Bytes, Result);
            if Result /= Success then
               Op.Fail (Diagnostics.Source_Too_Large, Result, Result);
            end if;
      end case;
      if Result /= Success then
         Abandon;
         return;
      end if;
      Read_Index;
      if Result /= Success then
         Abandon;
         return;
      end if;
      Reserve_Index;
      if Result /= Success then
         Abandon;
         return;
      end if;
      Open_Objects;
      if Result /= Success then
         Abandon;
         return;
      end if;
      if Kind = Reader_Input and then not State.Source.Current then
         Op.Fail (Diagnostics.Source_Open_Failed, IO_Error, Result);
         Abandon;
         return;
      end if;
      Doc.Session := Session;
      Doc.Settings := Profile;
      Doc.Repaired := Repaired or else Op.Messages.Contains (Diagnostics.Stream_Length_Repaired)
        or else Op.Messages.Contains (Diagnostics.Duplicate_Key_Repaired);
      Item.Messages := Op.Messages.all;
      Item.Core := Core;
   end Open;

   procedure Shared_Open
     (Item    : in out Document;
      Kind    : Input_Kind;
      Path    : String;
      Data    : Byte_Array;
      Context : Contexts.Context;
      Cancel  : Cancellation.Token_Access;
      Password : String;
      Repair   : Boolean;
      Result  : out Status;
      Input   : Inputs.Reader_Access := null)
   is
   begin
      Item.Messages.Clear;
      if Item.Is_Open then
         Result := Invalid_State;
         return;
      end if;
      if not Context.Is_Open then
         Result := Invalid_Argument;
         return;
      end if;
      Open (Item, Kind, Path, Data, Context.Session, Context.Profile, Cancel, Password, Repair, Result, Input);
   end Shared_Open;

   procedure Private_Open
     (Item    : in out Document;
      Kind    : Input_Kind;
      Path    : String;
      Data    : Byte_Array;
      Profile : Limits.Limit_Profile;
      Cancel  : Cancellation.Token_Access;
      Password : String;
      Repair   : Boolean;
      Result  : out Status)
   is
   begin
      Item.Messages.Clear;
      if Item.Is_Open then
         Result := Invalid_State;
         return;
      end if;
      Result := Limits.Validate (Profile);
      if Result /= Success then
         return;
      end if;
      Open (Item, Kind, Path, Data,
            New_Session (Profile.Total_Live_Bytes, Positive (Profile.Max_Concurrent_Operations)),
            Profile, Cancel, Password, Repair, Result);
   end Private_Open;

   procedure Open_File
     (Item    : in out Document;
      Path    : String;
      Context : Contexts.Context;
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null;
      Password : String := "";
      Repair   : Boolean := True)
   is
   begin
      Shared_Open (Item, File_Input, Path, [], Context, Cancel, Password, Repair, Result);
   end Open_File;

   procedure Open_File
     (Item    : in out Document;
      Path    : String;
      Profile : Limits.Limit_Profile;
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null;
      Password : String := "";
      Repair   : Boolean := True)
   is
   begin
      Private_Open (Item, File_Input, Path, [], Profile, Cancel, Password, Repair, Result);
   end Open_File;

   procedure Open_Memory
     (Item    : in out Document;
      Data    : Byte_Array;
      Context : Contexts.Context;
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null;
      Password : String := "";
      Repair   : Boolean := True)
   is
   begin
      Shared_Open (Item, Memory_Input, "", Data, Context, Cancel, Password, Repair, Result);
   end Open_Memory;

   procedure Open_Memory
     (Item    : in out Document;
      Data    : Byte_Array;
      Profile : Limits.Limit_Profile;
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null;
      Password : String := "";
      Repair   : Boolean := True)
   is
   begin
      Private_Open (Item, Memory_Input, "", Data, Profile, Cancel, Password, Repair, Result);
   end Open_Memory;

   procedure Close (Item : in out Document) is
   begin
      Free (Item.Core);
   end Close;

   function Is_Open (Item : Document) return Boolean is (Item.Core /= null);

   procedure Set_Standard_Font_Directory (Item : in out Document; Path : String; Result : out Status) is
      use type Ada.Directories.File_Kind;
   begin
      if Item.Core = null then
         Result := Invalid_State;
         return;
      end if;
      if Path'Length > 0 then
         begin
            if not Ada.Directories.Exists (Path) or else Ada.Directories.Kind (Path) /= Ada.Directories.Directory
            then
               Result := Invalid_Argument;
               return;
            end if;
         exception
            when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
               Result := Invalid_Argument;
               return;
         end;
      end if;
      State_Of.Get (Item).Fonts.Set (Path);
      Result := Success;
   end Set_Standard_Font_Directory;

   procedure Set_CJK_Font
     (Item       : in out Document;
      Collection : CJK_Collection;
      Style      : CJK_Style;
      Path       : String;
      Result     : out Status;
      Face_Index : Natural := 0)
   is
      use type Ada.Directories.File_Kind;
   begin
      if Item.Core = null then
         Result := Invalid_State;
         return;
      end if;
      if Path'Length > 0 then
         begin
            if not Ada.Directories.Exists (Path)
              or else Ada.Directories.Kind (Path) /= Ada.Directories.Ordinary_File
            then
               Result := Invalid_Argument;
               return;
            end if;
         exception
            when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
               Result := Invalid_Argument;
               return;
         end;
         --  Only the header: a collection's face count, 1 for a single font, 0 for no font.
         if Face_Index >= Textrender.Fonts.Face_Count (Path) then
            Result := Invalid_Argument;
            return;
         end if;
      end if;
      State_Of.Get (Item).Fonts.Set_CJK
        (Internal.Font_Substitutes.Collection'Val (CJK_Collection'Pos (Collection)),
         Internal.Font_Substitutes.Style'Val (CJK_Style'Pos (Style)), Path,
         (if Path'Length = 0 then 0 else Face_Index));
      Result := Success;
   end Set_CJK_Font;

   function Store (Item : Document) return not null access Resolver.Store is
     (State_Of.Get (Item).Store'Access);

   procedure Open_Source
     (Item     : in out Document;
      Input    : not null Inputs.Reader_Access;
      Context  : Contexts.Context;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null;
      Password : String := "";
      Repair   : Boolean := True)
   is
   begin
      Shared_Open (Item, Reader_Input, "", [], Context, Cancel, Password, Repair, Result, Input);
   end Open_Source;

   function Source_Current (Item : Document) return Boolean is
     (Item.Is_Open and then State_Of.Get (Item).Store.Source.Current);

   procedure Fingerprint
     (Item : Document; Digest : out Source_Digest; Result : out Status;
      Cancel : Cancellation.Token_Access := null)
   is
      package Hash renames CryptoLib.Hashes;
      Op : Budgets.Operation;
      Context : Hash.SHA256_Context;
      Offset : Byte_Count := 0;
      Chunk : Byte_Array (1 .. 4096);
      Source : access Internal.Sources.Source;
   begin
      Digest := [others => 0];
      if not Item.Is_Open then
         Result := Invalid_State;
         return;
      end if;
      Source := State_Of.Get (Item).Store.Source;
      if not Source.Tracked then
         Result := Invalid_State;
         return;
      end if;
      State_Of.Begin_Query (State_Of.Get (Item), Op, Cancel, Result);
      if Result /= Success then
         return;
      end if;
      Op.Reserve_Work (Chunk'Length + (Hash.SHA256_Context'Size + 7) / 8, Result);
      if Result /= Success then
         return;
      end if;
      Hash.Initialize_SHA256 (Context);
      while Offset < Source.Length loop
         declare
            Part : Byte_Array renames Chunk (1 .. Natural (Byte_Count'Min (Chunk'Length, Source.Length - Offset)));
            Raw : Ada.Streams.Stream_Element_Array (1 .. Part'Length) with Import, Address => Part'Address;
         begin
            --  One unit per SHA-256 block and an explicit poll at every read.
            Op.Charge ((Part'Length + 63) / 64, Result);
            if Result = Success then
               Result := Op.Poll;
            end if;
            if Result /= Success then
               return;
            end if;
            Source.Read_At (Offset, Part, Result);
            if Result /= Success then
               return;
            end if;
            Hash.Update (Context, Raw);
            Offset := Offset + Part'Length;
         end;
      end loop;
      if not Source.Current then
         Result := IO_Error;
      else
         Result := Op.Poll;
         if Result = Success then
            declare
               Value : constant Hash.SHA256_Digest := Hash.Finalize (Context);
            begin
               Digest := [for B of Value => Byte (B)];
            end;
         end if;
      end if;
   end Fingerprint;

   function Major_Version (Item : Document) return Natural is (Store (Item).Index.Version.Major);

   function Minor_Version (Item : Document) return Natural is (Store (Item).Index.Version.Minor);

   function Revision_Count (Item : Document) return Positive is (Store (Item).Index.Revisions);

   function Indexed_Objects (Item : Document) return Natural is (Store (Item).Index.Count);

   function Was_Repaired (Item : Document) return Boolean is (State_Of.Get (Item).Repaired);

   function Open_Diagnostics (Item : Document) return Diagnostics.Diagnostic_List is (Item.Messages);

   function Live_Bytes (Item : Document) return Byte_Count is
     (Store (Item).Account.Reserved + Store (Item).Cached_Bytes);

   overriding procedure Finalize (Item : in out Document) is
   begin
      Close (Item);
   end Finalize;

end Pdflib.Documents;
