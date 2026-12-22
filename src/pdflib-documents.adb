with Ada.Unchecked_Deallocation;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Cross_References;
with Pdflib.Internal.Objects;

package body Pdflib.Documents is

   use type Internal.Resolver.Store_Access;
   use type Internal.Objects.Object_Kind;

   package Budgets renames Internal.Budgets;
   package Resolver renames Internal.Resolver;
   package Objects renames Internal.Objects;

   procedure Free is new Ada.Unchecked_Deallocation (Resolver.Store, Resolver.Store_Access);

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
      Result  : out Status)
   is
      Op    : aliased Budgets.Operation;
      State : Resolver.Store_Access;

      procedure Abandon is
      begin
         Item.Messages := Op.Messages.all;
         Free (State);
      end Abandon;
   begin
      Op.Start (Session, Profile, Cancel, Result => Result);
      if Result /= Success then
         Item.Messages := Op.Messages.all;
         return;
      end if;
      State := new Resolver.Store;
      State.Initialize (Session, Profile.Document_Live_Bytes, Profile.Cache_Bytes);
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
      --  The catalog must resolve to a dictionary (validated in depth by the
      --  page layer).
      declare
         Walk    : Resolver.Traversal (State, Op'Access);
         Catalog : Objects.Object;
      begin
         Walk.Resolve (Objects.Reference_Value (Objects.Get (State.Index.Trailer, "Root")), Catalog, Result);
         if Result = Success and then Objects.Kind (Catalog) /= Objects.Dictionary_Object then
            Op.Fail (Diagnostics.Catalog_Invalid, Invalid_Document, Result);
         end if;
      end;
      if Result /= Success then
         Abandon;
         return;
      end if;
      Item.Messages := Op.Messages.all;
      Item.State := State;
      Item.Session := Session;
      Item.Settings := Profile;
   end Open;

   procedure Shared_Open
     (Item    : in out Document;
      Kind    : Input_Kind;
      Path    : String;
      Data    : Byte_Array;
      Context : Contexts.Context;
      Cancel  : Cancellation.Token_Access;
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
      Open (Item, Kind, Path, Data, Context.Session, Context.Profile, Cancel, Result);
   end Shared_Open;

   procedure Private_Open
     (Item    : in out Document;
      Kind    : Input_Kind;
      Path    : String;
      Data    : Byte_Array;
      Profile : Limits.Limit_Profile;
      Cancel  : Cancellation.Token_Access;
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
            Profile, Cancel, Result);
   end Private_Open;

   procedure Open_File
     (Item    : in out Document;
      Path    : String;
      Context : Contexts.Context;
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null)
   is
   begin
      Shared_Open (Item, File_Input, Path, [], Context, Cancel, Result);
   end Open_File;

   procedure Open_File
     (Item    : in out Document;
      Path    : String;
      Profile : Limits.Limit_Profile;
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null)
   is
   begin
      Private_Open (Item, File_Input, Path, [], Profile, Cancel, Result);
   end Open_File;

   procedure Open_Memory
     (Item    : in out Document;
      Data    : Byte_Array;
      Context : Contexts.Context;
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null)
   is
   begin
      Shared_Open (Item, Memory_Input, "", Data, Context, Cancel, Result);
   end Open_Memory;

   procedure Open_Memory
     (Item    : in out Document;
      Data    : Byte_Array;
      Profile : Limits.Limit_Profile;
      Result  : out Status;
      Cancel  : Cancellation.Token_Access := null)
   is
   begin
      Private_Open (Item, Memory_Input, "", Data, Profile, Cancel, Result);
   end Open_Memory;

   procedure Close (Item : in out Document) is
   begin
      Free (Item.State);
      Item.Session := No_Session;
   end Close;

   function Is_Open (Item : Document) return Boolean is (Item.State /= null);

   function Major_Version (Item : Document) return Natural is (Item.State.Index.Version.Major);

   function Minor_Version (Item : Document) return Natural is (Item.State.Index.Version.Minor);

   function Revision_Count (Item : Document) return Positive is (Item.State.Index.Revisions);

   function Indexed_Objects (Item : Document) return Natural is (Item.State.Index.Count);

   function Open_Diagnostics (Item : Document) return Diagnostics.Diagnostic_List is (Item.Messages);

   function Live_Bytes (Item : Document) return Byte_Count is
     (Item.State.Account.Reserved + Item.State.Cached_Bytes);

   overriding procedure Finalize (Item : in out Document) is
   begin
      Close (Item);
   end Finalize;

end Pdflib.Documents;
