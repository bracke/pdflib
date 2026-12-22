with Ada.Strings.Unbounded;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Content;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Resolver;
with Pdflib.Pages;

package body Pdflib.Display_Lists is

   use type Internal.Display_Data.Snapshot_Access;
   use type Display_Commands.Name_Id;

   package DD renames Internal.Display_Data;

   procedure Build
     (List     : in out Display_List;
      Doc      : Documents.Document;
      Page     : Positive;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Mode     : Build_Mode := Strict;
      Cancel   : Cancellation.Token_Access := null)
   is
      State      : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Descriptor : Pages.Page_Descriptor;
      Op         : aliased Internal.Budgets.Operation;
      Snapshot   : DD.Snapshot_Access;
      Complete   : Boolean;
   begin
      Clear (List);
      Messages.Clear;
      if Page > Pages.Count (Doc) then
         Result := Invalid_Argument;
         return;
      end if;
      Pages.Get (Doc, Page, Descriptor, Messages, Result);
      if Result /= Success then
         return;
      end if;
      Internal.Document_State.Begin_Query (State, Op, Cancel, Result);
      if Result /= Success then
         return;
      end if;
      Op.Messages.Append (Messages);
      Snapshot := new DD.Snapshot;
      Snapshot.Pool.Bind (State.Session, State.Settings.Document_Live_Bytes);
      declare
         Walk  : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
         Entry_Value : constant Internal.Page_Tree.Page_Entry := Internal.Page_Tree.Element (State.Pages, Page);
      begin
         --  Additional actions are recognized and never run.
         if Internal.Objects.Has_Key (Entry_Value.Dictionary, "AA") then
            Op.Messages.Add (Diagnostics.Active_Content_Present, Diagnostics.Warning);
            Op.Messages.Flag (Diagnostics.Active_Content_Ignored);
         end if;
         Internal.Content.Compile_Page
           (Walk, Entry_Value.Dictionary, Entry_Value.Resources, Descriptor.To_Canonical,
            (if Mode = Strict then Internal.Content.Strict else Internal.Content.Best_Effort),
            Snapshot.all, Complete, Result);
      end;
      Messages := Op.Messages.all;
      if Result /= Success then
         DD.Free (Snapshot);   --  finalizing its pool releases every reservation
         return;
      end if;
      Snapshot.Complete := Complete;
      Snapshot.Page_Index := Page;
      Snapshot.Page_Width := Descriptor.Width;
      Snapshot.Page_Height := Descriptor.Height;
      List.Data := Snapshot;
      Result := (if Complete then Success else Incomplete_Rendering);
   end Build;

   procedure Clear (List : in out Display_List) is
   begin
      DD.Free (List.Data);
   end Clear;

   function Is_Built (List : Display_List) return Boolean is (List.Data /= null);

   function Is_Complete (List : Display_List) return Boolean is (List.Data.Complete);

   function Page_Index (List : Display_List) return Positive is (List.Data.Page_Index);

   function Page_Width (List : Display_List) return Long_Float is (List.Data.Page_Width);

   function Page_Height (List : Display_List) return Long_Float is (List.Data.Page_Height);

   function Length (List : Display_List) return Natural is (Natural (List.Data.Commands.Length));

   function Element (List : Display_List; Index : Positive) return DC.Command is (List.Data.Commands (Index));

   function Segments (List : Display_List; Path : DC.Item_Range) return Segment_Array is
      Result : Segment_Array (1 .. Path.Count);
   begin
      for K in Result'Range loop
         Result (K) := List.Data.Segments (Path.First + K - 1);
      end loop;
      return Result;
   end Segments;

   function Dash_Lengths (List : Display_List; Dash : DC.Item_Range) return Length_Array is
      Result : Length_Array (1 .. Dash.Count);
   begin
      for K in Result'Range loop
         Result (K) := List.Data.Dashes (Dash.First + K - 1);
      end loop;
      return Result;
   end Dash_Lengths;

   function Text_Bytes (List : Display_List; Bytes : DC.Item_Range) return Byte_Array is
      Result : Byte_Array (1 .. Bytes.Count);
   begin
      for K in Result'Range loop
         Result (K) := List.Data.Bytes (Bytes.First + K - 1);
      end loop;
      return Result;
   end Text_Bytes;

   function Name (List : Display_List; Name : DC.Name_Id) return String is
     (if Name = DC.No_Name then "" else Ada.Strings.Unbounded.To_String (List.Data.Names (Positive (Name))));

   procedure Visit (List : Display_List; Self : in out Visitor'Class) is
   begin
      for Index in 1 .. Length (List) loop
         Self.Visit_Command (List, Index, List.Data.Commands (Index));
      end loop;
   end Visit;

   overriding procedure Finalize (List : in out Display_List) is
   begin
      Clear (List);
   end Finalize;

end Pdflib.Display_Lists;
