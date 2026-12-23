with Ada.Directories;
with Ada.Unchecked_Deallocation;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Cross_References;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Image_Cache;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Resolver;
with Pdflib.Internal.Security;
with Pdflib.Internal.Sources;

package body Pdflib.Documents is

   use type Internal.Objects.Object_Kind;

   package Budgets renames Internal.Budgets;
   package Resolver renames Internal.Resolver;
   package Objects renames Internal.Objects;

   package State_Of renames Internal.Document_State;

   procedure Free is new Ada.Unchecked_Deallocation (Pdflib.Document_Core'Class, Pdflib.Document_Core_Access);

   --  Accounted size of one index entry (map node and record).
   Index_Entry_Bytes : constant := 96;

   type Input_Kind is (File_Input, Memory_Input);

   procedure Open
     (Item    : in out Document;
      Kind    : Input_Kind;
      Path    : String;
      Data    : Byte_Array;
      Session : Session_Handle;
      Profile : Limits.Limit_Profile;
      Cancel  : Cancellation.Token_Access;
      Password : String;
      Result  : out Status)
   is
      Op    : aliased Budgets.Operation;
      Core  : Pdflib.Document_Core_Access;
      Doc   : State_Of.State_Access;
      State : Resolver.Store_Access;

      procedure Abandon is
      begin
         Item.Messages := Op.Messages.all;
         Free (Core);
      end Abandon;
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
      Internal.Image_Cache.Configure (Doc.Images, Session, Profile.Cache_Bytes);
      case Kind is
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
      State.Index.Load (Op, State.Source.all, Result);
      if Result /= Success then
         Abandon;
         return;
      end if;
      State.Account.Reserve (Byte_Count (State.Index.Count) * Index_Entry_Bytes, Result);
      if Result /= Success then
         Op.Fail (Diagnostics.Limit_Exceeded, Result, Result);
         Abandon;
         return;
      end if;
      declare
         Walk       : Resolver.Traversal (State, Op'Access);
         Page_Bytes : Byte_Count;
      begin
         --  Encryption is authenticated before any ordinary object is parsed (§7.6.1).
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
         if Result = Success then
            Walk.Resolve (Objects.Reference_Value (Objects.Get (State.Index.Trailer, "Root")), Doc.Catalog, Result);
         end if;
         if Result = Success and then (Objects.Kind (Doc.Catalog) /= Objects.Dictionary_Object
                                       or else not Objects.Is_Name (Objects.Get (Doc.Catalog, "Type"), "Catalog"))
         then
            Op.Fail (Diagnostics.Catalog_Invalid, Invalid_Document, Result);
         end if;
         --  Actions and scripts are recognized and never run (§5).
         if Result = Success then
            declare
               Names : Objects.Object;
            begin
               Walk.Direct (Objects.Get (Doc.Catalog, "Names"), Names, Result);
               if Result = Success
                 and then (Objects.Has_Key (Doc.Catalog, "OpenAction") or else Objects.Has_Key (Doc.Catalog, "AA")
                           or else (Objects.Kind (Names) = Objects.Dictionary_Object
                                    and then Objects.Has_Key (Names, "JavaScript")))
               then
                  Op.Note (Diagnostics.Active_Content_Present, Diagnostics.Warning);
                  Op.Messages.Flag (Diagnostics.Active_Content_Ignored);
               end if;
            end;
         end if;
         if Result = Success then
            Internal.Page_Tree.Build (Walk, Doc.Catalog, Doc.Pages, Page_Bytes, Result);
         end if;
         if Result = Success then
            State.Account.Reserve (Page_Bytes, Result);
            if Result /= Success then
               Op.Fail (Diagnostics.Limit_Exceeded, Result, Result);
            end if;
         end if;
      end;
      if Result /= Success then
         Abandon;
         return;
      end if;
      Doc.Session := Session;
      Doc.Settings := Profile;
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
      Result  : out Status)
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
      Open (Item, Kind, Path, Data, Context.Session, Context.Profile, Cancel, Password, Result);
   end Shared_Open;

   procedure Private_Open
     (Item    : in out Document;
      Kind    : Input_Kind;
      Path    : String;
      Data    : Byte_Array;
      Profile : Limits.Limit_Profile;
      Cancel  : Cancellation.Token_Access;
      Password : String;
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
            Profile, Cancel, Password, Result);
   end Private_Open;

   procedure Open_File
     (Item    : in out Document;
      Path    : String;
      Context : Contexts.Context;
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null;
      Password : String := "")
   is
   begin
      Shared_Open (Item, File_Input, Path, [], Context, Cancel, Password, Result);
   end Open_File;

   procedure Open_File
     (Item    : in out Document;
      Path    : String;
      Profile : Limits.Limit_Profile;
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null;
      Password : String := "")
   is
   begin
      Private_Open (Item, File_Input, Path, [], Profile, Cancel, Password, Result);
   end Open_File;

   procedure Open_Memory
     (Item    : in out Document;
      Data    : Byte_Array;
      Context : Contexts.Context;
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null;
      Password : String := "")
   is
   begin
      Shared_Open (Item, Memory_Input, "", Data, Context, Cancel, Password, Result);
   end Open_Memory;

   procedure Open_Memory
     (Item    : in out Document;
      Data    : Byte_Array;
      Profile : Limits.Limit_Profile;
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null;
      Password : String := "")
   is
   begin
      Private_Open (Item, Memory_Input, "", Data, Profile, Cancel, Password, Result);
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

   function Store (Item : Document) return not null access Resolver.Store is
     (State_Of.Get (Item).Store'Access);

   function Major_Version (Item : Document) return Natural is (Store (Item).Index.Version.Major);

   function Minor_Version (Item : Document) return Natural is (Store (Item).Index.Version.Minor);

   function Revision_Count (Item : Document) return Positive is (Store (Item).Index.Revisions);

   function Indexed_Objects (Item : Document) return Natural is (Store (Item).Index.Count);

   function Open_Diagnostics (Item : Document) return Diagnostics.Diagnostic_List is (Item.Messages);

   function Live_Bytes (Item : Document) return Byte_Count is
     (Store (Item).Account.Reserved + Store (Item).Cached_Bytes);

   overriding procedure Finalize (Item : in out Document) is
   begin
      Close (Item);
   end Finalize;

end Pdflib.Documents;
