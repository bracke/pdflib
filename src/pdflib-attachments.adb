with Ada.Containers.Ordered_Sets;
with Ada.Strings.Unbounded;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Name_Trees;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Page_Geometry;
with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Resolver;
with Pdflib.Pages;

package body Pdflib.Attachments is

   use type Internal.Objects.Object_Kind;
   use type Internal.Objects.Object_Number;

   package Objects renames Internal.Objects;
   package Diag renames Pdflib.Diagnostics;

   package Number_Sets is new Ada.Containers.Ordered_Sets (Objects.Object_Number, Objects."<", Objects."=");

   --  A listed attachment and its embedded file stream, resolved, or null.
   type Found is record
      Info   : Attachment_Info;
      Stream : Objects.Object;
      Number : Objects.Object_Number := 0;
   end record;

   package Found_Vectors is new Ada.Containers.Vectors (Positive, Found);

   function Length (List : Attachment_List) return Natural is (Natural (List.Items.Length));

   function Element (List : Attachment_List; Index : Positive) return Attachment_Info is (List.Items (Index));

   function Bytes_Of (Text : Ada.Strings.Unbounded.Unbounded_String) return Byte_Array is
      Value : constant String := Ada.Strings.Unbounded.To_String (Text);
      Data  : Byte_Array (1 .. Value'Length);
   begin
      for K in Data'Range loop
         Data (K) := Character'Pos (Value (Value'First + K - 1));
      end loop;
      return Data;
   end Bytes_Of;

   --  Every attachment of the document, in listing order.
   procedure Collect
     (State  : Internal.Document_State.State_Access;
      Walk   : in out Internal.Resolver.Traversal;
      Count  : Natural;
      List   : out Found_Vectors.Vector;
      Result : out Status)
   is
      Budget  : Internal.Name_Trees.Entry_Budget;
      Visited : Number_Sets.Set;

      function Text_Of (Item : Objects.Object) return Unbounded_Wide_Wide_String is
        (if Objects.Kind (Item) = Objects.String_Object then Metadata.Decode_Text (Objects.Bytes (Item)).Text
         else Null_Unbounded_Wide_Wide_String);

      --  The entry Key of Dict, resolved.
      function Entry_Of (Dict : Objects.Object; Key : String) return Objects.Object is
         Item : Objects.Object := Objects.Null_Value;
      begin
         if Result = Success and then Objects.Kind (Dict) = Objects.Dictionary_Object then
            Walk.Direct (Objects.Get (Dict, Key), Item, Result);
         end if;
         return Item;
      end Entry_Of;

      --  The embedded stream's /Subtype and /Params.
      procedure Read_Stream (Stream : Objects.Object; Info : in out Attachment_Info) is
         Dict   : constant Objects.Object := Objects.Stream_Dictionary (Stream);
         Kind   : constant Objects.Object := Entry_Of (Dict, "Subtype");
         Params : constant Objects.Object := Entry_Of (Dict, "Params");
         Size   : constant Objects.Object := Entry_Of (Params, "Size");
         Date   : constant Objects.Object := Entry_Of (Params, "ModDate");
      begin
         Info.Embedded := True;
         if Objects.Kind (Kind) = Objects.Name_Object then
            for C of Objects.Name_Text (Kind) loop
               Append (Info.Media_Type, Wide_Wide_Character'Val (Character'Pos (C)));
            end loop;
         end if;
         if Objects.Kind (Size) = Objects.Integer_Object and then Objects.Integer_Value (Size) >= 0 then
            Info.Size := Byte_Count (Objects.Integer_Value (Size));
            Info.Size_Known := True;
         end if;
         if Objects.Kind (Date) = Objects.String_Object then
            Info.Modified := Metadata.Parse_Date (To_Wide_Wide_String (Text_Of (Date)));
         end if;
      end Read_Stream;

      --  A file listed before that an annotation also shows: note where it is shown.
      procedure Place_Earlier (Item : Found) is
      begin
         for F of List loop
            if F.Number = Item.Number and then F.Info.Page = 0 and then Item.Info.Placed then
               F.Info.Page := Item.Info.Page;
               F.Info.Placed := True;
               F.Info.Rect := Item.Info.Rect;
            end if;
         end loop;
      end Place_Earlier;

      --  A file specification, once: its name, description and embedded stream.
      procedure Add
        (Spec_Ref : Objects.Object; Key : Unbounded_Wide_Wide_String; Source : Attachment_Source;
         Page : Natural; Contents : Unbounded_Wide_Wide_String; Placed : Boolean := False;
         Rect : Geometry.Rectangle := (others => <>))
      is
         Spec, Files : Objects.Object;
         Item : Found := ((Source => Source, Page => Page, Name => Key, Placed => Placed, Rect => Rect,
                           others => <>), Objects.Null_Value, 0);
      begin
         if Objects.Kind (Spec_Ref) = Objects.Reference_Object then
            Item.Number := Objects.Reference_Value (Spec_Ref).Number;
            if Visited.Contains (Item.Number) then
               Place_Earlier (Item);
               return;
            end if;
            Visited.Insert (Item.Number);
         end if;
         Internal.Name_Trees.Count_Entry (Walk, Budget, Result);
         if Result = Success then
            Walk.Direct (Spec_Ref, Spec, Result);
         end if;
         if Result /= Success then
            return;
         elsif Objects.Kind (Spec) = Objects.String_Object then
            Item.Info.Name := Text_Of (Spec);
         elsif Objects.Kind (Spec) /= Objects.Dictionary_Object then
            return;
         else
            declare
               Unicode : constant Objects.Object := Entry_Of (Spec, "UF");
               Plain   : constant Objects.Object := Entry_Of (Spec, "F");
               Desc    : constant Objects.Object := Entry_Of (Spec, "Desc");
            begin
               Item.Info.Name := (if Objects.Kind (Unicode) = Objects.String_Object then Text_Of (Unicode)
                                  elsif Objects.Kind (Plain) = Objects.String_Object then Text_Of (Plain) else Key);
               Item.Info.Description := (if Objects.Kind (Desc) = Objects.String_Object then Text_Of (Desc)
                                         else Contents);
               Files := Entry_Of (Spec, "EF");
               Item.Stream := Entry_Of (Files, "UF");
               if Objects.Kind (Item.Stream) /= Objects.Stream_Object then
                  Item.Stream := Entry_Of (Files, "F");
               end if;
            end;
            if Result = Success and then Objects.Kind (Item.Stream) = Objects.Stream_Object then
               Read_Stream (Item.Stream, Item.Info);
            else
               Item.Stream := Objects.Null_Value;
            end if;
         end if;
         if Result /= Success then
            return;
         elsif Natural (List.Length) >= Most_Attachments then
            Walk.Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         List.Append (Item);
      end Add;

      procedure Read_Tree is
         Names   : constant Objects.Object := Entry_Of (State.Catalog, "Names");
         Entries : Internal.Name_Trees.Name_Vectors.Vector;
      begin
         if Result = Success and then Objects.Kind (Names) = Objects.Dictionary_Object
           and then Objects.Has_Key (Names, "EmbeddedFiles")
         then
            Internal.Name_Trees.Read_Names (Walk, Objects.Get (Names, "EmbeddedFiles"), Budget, Entries, Result);
            for E of Entries loop
               exit when Result /= Success;
               Add (E.Value, Metadata.Decode_Text (Bytes_Of (E.Key)).Text, Document_Files, 0,
                    Null_Unbounded_Wide_Wide_String);
            end loop;
         end if;
      end Read_Tree;

      procedure Read_Associated is
         Files : constant Objects.Object := Entry_Of (State.Catalog, "AF");
      begin
         if Result = Success and then Objects.Kind (Files) = Objects.Array_Object then
            for K in 1 .. Objects.Length (Files) loop
               exit when Result /= Success;
               Add (Objects.Element (Files, K), Null_Unbounded_Wide_Wide_String, Associated_File, 0,
                    Null_Unbounded_Wide_Wide_String);
            end loop;
         end if;
      end Read_Associated;

      --  The /Rect of an annotation in canonical space, when it is four bounded numbers.
      procedure Read_Rect
        (Annot : Objects.Object; Place : Pages.Page_Descriptor; Placed : out Boolean; Rect : out Geometry.Rectangle)
      is
         Box : constant Objects.Object := Entry_Of (Annot, "Rect");
         N : array (1 .. 4) of Long_Float := [others => 0.0];
      begin
         Placed := False;
         Rect := (others => <>);
         if Objects.Kind (Box) /= Objects.Array_Object or else Objects.Length (Box) /= 4 then
            return;
         end if;
         for K in 1 .. 4 loop
            declare
               E : constant Objects.Object := Objects.Element (Box, K);
            begin
               if not Objects.Is_Number (E) or else not Geometry.Is_Finite (Objects.Number_Value (E))
                 or else abs Objects.Number_Value (E) > Long_Float (Walk.Op.Profile.Page_Coordinate_Magnitude)
               then
                  return;
               end if;
               N (K) := Objects.Number_Value (E);
            end;
         end loop;
         declare
            P : constant Geometry.Point := Geometry.Apply (Place.To_Canonical, (N (1), N (2)));
            Q : constant Geometry.Point := Geometry.Apply (Place.To_Canonical, (N (3), N (4)));
         begin
            Rect := Geometry.Normalize (P.X, P.Y, Q.X, Q.Y);
            Placed := True;
         end;
      end Read_Rect;

      procedure Read_Page (Page : Positive) is
         Data   : constant Internal.Page_Tree.Page_Entry := Internal.Page_Tree.Element (State.Pages, Page);
         Annots : constant Objects.Object := Entry_Of (Data.Dictionary, "Annots");
         Annot  : Objects.Object;
         Place  : Pages.Page_Descriptor;
         Placed : Boolean;
         Rect   : Geometry.Rectangle;
      begin
         if Objects.Kind (Annots) /= Objects.Array_Object then
            return;
         end if;
         Internal.Page_Geometry.Describe (Walk, Data, Page, Place, Result);
         for K in 1 .. Objects.Length (Annots) loop
            exit when Result /= Success;
            Internal.Name_Trees.Count_Entry (Walk, Budget, Result);
            if Result = Success then
               Walk.Direct (Objects.Element (Annots, K), Annot, Result);
            end if;
            exit when Result /= Success;
            if Objects.Kind (Annot) = Objects.Dictionary_Object
              and then Objects.Is_Name (Objects.Get (Annot, "Subtype"), "FileAttachment")
              and then Objects.Has_Key (Annot, "FS")
            then
               Read_Rect (Annot, Place, Placed, Rect);
               Add (Objects.Get (Annot, "FS"), Null_Unbounded_Wide_Wide_String, Page_Annotation, Page,
                    Text_Of (Entry_Of (Annot, "Contents")), Placed, Rect);
            end if;
         end loop;
      end Read_Page;
   begin
      List.Clear;
      Result := Success;
      Read_Tree;
      Read_Associated;
      for Page in 1 .. Count loop
         exit when Result /= Success;
         Read_Page (Page);
      end loop;
   end Collect;

   procedure Get_Attachments
     (Doc         : Documents.Document;
      Attachments : out Attachment_List;
      Messages    : out Diagnostics.Diagnostic_List;
      Result      : out Status;
      Cancel      : Cancellation.Token_Access := null)
   is
      State : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Op    : aliased Internal.Budgets.Operation;
      List  : Found_Vectors.Vector;
   begin
      Attachments := (others => <>);
      Messages.Clear;
      Internal.Document_State.Begin_Query (State, Op, Cancel, Result);
      if Result = Success then
         declare
            Walk : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
         begin
            Collect (State, Walk, Pages.Count (Doc), List, Result);
         end;
      end if;
      if Result = Success then
         for Item of List loop
            Attachments.Items.Append (Item.Info);
         end loop;
      end if;
      Messages := Op.Messages.all;
   end Get_Attachments;

   procedure Read_Attachment
     (Doc      : Documents.Document;
      Index    : Positive;
      Emit     : not null access procedure (Data : Byte_Array);
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   is
      State : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Op    : aliased Internal.Budgets.Operation;
      List  : Found_Vectors.Vector;
      Part  : constant := 65_536;
   begin
      Messages.Clear;
      Internal.Document_State.Begin_Query (State, Op, Cancel, Result);
      if Result /= Success then
         Messages := Op.Messages.all;
         return;
      end if;
      declare
         Walk   : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
         Output : Internal.Byte_Buffers.Owned;
      begin
         Collect (State, Walk, Pages.Count (Doc), List, Result);
         if Result = Success and then (Index > Natural (List.Length) or else not List (Index).Info.Embedded) then
            Result := Invalid_Argument;
         end if;
         if Result = Success then
            Internal.Filters.Decode_Stream (Op, Walk.Owner.Source.all, List (Index).Stream, Output, Result);
         end if;
         if Result = Success and then not Output.Is_Empty then
            declare
               Data : constant Internal.Byte_Array_Access := Output.Data;
               First : Natural := Data'First;
            begin
               while First <= Data'Last loop
                  Emit (Data (First .. Natural'Min (Data'Last, First + Part - 1)));
                  First := First + Part;
               end loop;
            end;
         end if;
      end;
      Messages := Op.Messages.all;
   end Read_Attachment;

end Pdflib.Attachments;
