with Ada.Strings.Fixed;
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
with Pdflib.Metadata;
with Pdflib.Pages;

package body Pdflib.Media is

   use type Internal.Objects.Object_Kind;

   package Objects renames Internal.Objects;
   package Diag renames Pdflib.Diagnostics;

   --  A listed entry and its data stream, resolved, or null.
   type Found is record
      Info   : Media_Info;
      Stream : Objects.Object;
   end record;

   package Found_Vectors is new Ada.Containers.Vectors (Positive, Found);

   --  The deepest chain of selector renditions and media clip sections followed.
   Most_Depth : constant := 8;

   --  Action entries of /AA that can start a rendition.
   Triggers : constant array (1 .. 10) of String (1 .. 2) :=
     ["PO", "PV", "PC", "PI", "E ", "X ", "D ", "U ", "Fo", "Bl"];

   function Length (List : Media_List) return Natural is (Natural (List.Items.Length));

   function Element (List : Media_List; Index : Positive) return Media_Info is (List.Items (Index));

   function Bytes_Of (Text : Ada.Strings.Unbounded.Unbounded_String) return Byte_Array is
      Value : constant String := Ada.Strings.Unbounded.To_String (Text);
      Data  : Byte_Array (1 .. Value'Length);
   begin
      for K in Data'Range loop
         Data (K) := Character'Pos (Value (Value'First + K - 1));
      end loop;
      return Data;
   end Bytes_Of;

   function Wide_Of (Text : String) return Unbounded_Wide_Wide_String is
      Value : Unbounded_Wide_Wide_String;
   begin
      for C of Text loop
         Append (Value, Wide_Wide_Character'Val (Character'Pos (C)));
      end loop;
      return Value;
   end Wide_Of;

   --  Every sound and video of the document, in listing order.
   procedure Collect
     (State  : Internal.Document_State.State_Access;
      Walk   : in out Internal.Resolver.Traversal;
      Count  : Natural;
      List   : out Found_Vectors.Vector;
      Result : out Status)
   is
      Budget : Internal.Name_Trees.Entry_Budget;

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

      function Is_Dict (Item : Objects.Object) return Boolean is (Objects.Kind (Item) = Objects.Dictionary_Object);

      --  Counts one more object looked at against the entry budget.
      function Counted return Boolean is
      begin
         if Result = Success then
            Internal.Name_Trees.Count_Entry (Walk, Budget, Result);
         end if;
         return Result = Success;
      end Counted;

      procedure Append_Item (Item : Found) is
      begin
         if Result /= Success then
            return;
         elsif Natural (List.Length) >= Most_Media then
            Walk.Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
            return;
         end if;
         List.Append (Item);
      end Append_Item;

      --  An embedded file stream's /Subtype and /Params /Size.
      procedure Read_Stream (Stream : Objects.Object; Info : in out Media_Info) is
         Dict   : constant Objects.Object := Objects.Stream_Dictionary (Stream);
         Kind   : constant Objects.Object := Entry_Of (Dict, "Subtype");
         Params : constant Objects.Object := Entry_Of (Dict, "Params");
         Size   : constant Objects.Object := Entry_Of (Params, "Size");
      begin
         Info.Embedded := True;
         if Length (Info.Media_Type) = 0 and then Objects.Kind (Kind) = Objects.Name_Object then
            Info.Media_Type := Wide_Of (Objects.Name_Text (Kind));
         end if;
         if Objects.Kind (Size) = Objects.Integer_Object and then Objects.Integer_Value (Size) >= 0 then
            Info.Size := Byte_Count (Objects.Integer_Value (Size));
            Info.Size_Known := True;
         end if;
      end Read_Stream;

      --  A file specification: its name, and its embedded stream or its location.
      procedure Read_Spec (Spec_Ref : Objects.Object; Item : in out Found) is
         Spec : Objects.Object;
      begin
         if not Counted then
            return;
         end if;
         Walk.Direct (Spec_Ref, Spec, Result);
         if Result /= Success then
            return;
         elsif Objects.Kind (Spec) = Objects.String_Object then
            Item.Info.Location := Text_Of (Spec);
            if Length (Item.Info.Name) = 0 then
               Item.Info.Name := Item.Info.Location;
            end if;
            return;
         elsif not Is_Dict (Spec) then
            return;
         end if;
         declare
            Unicode : constant Objects.Object := Entry_Of (Spec, "UF");
            Plain   : constant Objects.Object := Entry_Of (Spec, "F");
            Files   : constant Objects.Object := Entry_Of (Spec, "EF");
            File    : constant Unbounded_Wide_Wide_String :=
              (if Objects.Kind (Unicode) = Objects.String_Object then Text_Of (Unicode) else Text_Of (Plain));
         begin
            if Length (Item.Info.Name) = 0 then
               Item.Info.Name := File;
            end if;
            Item.Stream := Entry_Of (Files, "UF");
            if Objects.Kind (Item.Stream) /= Objects.Stream_Object then
               Item.Stream := Entry_Of (Files, "F");
            end if;
            if Result = Success and then Objects.Kind (Item.Stream) = Objects.Stream_Object then
               Read_Stream (Item.Stream, Item.Info);
            else
               Item.Stream := Objects.Null_Value;
               Item.Info.Location := File;
            end if;
         end;
      end Read_Spec;

      --  A media clip: data, or a section of another clip. Found is set when it names data.
      procedure Read_Clip (Clip : Objects.Object; Item : in out Found; Depth : Natural; Done : out Boolean) is
         Kind : constant Objects.Object := Entry_Of (Clip, "S");
      begin
         Done := False;
         if Result /= Success or else not Is_Dict (Clip) or else Depth > Most_Depth or else not Counted then
            return;
         elsif Objects.Is_Name (Kind, "MCS") then
            Read_Clip (Entry_Of (Clip, "D"), Item, Depth + 1, Done);
            return;
         elsif not Objects.Is_Name (Kind, "MCD") or else not Objects.Has_Key (Clip, "D") then
            return;
         end if;
         declare
            Media_Type : constant Objects.Object := Entry_Of (Clip, "CT");
            Name       : constant Objects.Object := Entry_Of (Clip, "N");
         begin
            if Objects.Kind (Media_Type) = Objects.String_Object then
               Item.Info.Media_Type := Text_Of (Media_Type);
            end if;
            if Objects.Kind (Name) = Objects.String_Object then
               Item.Info.Name := Text_Of (Name);
            end if;
         end;
         Read_Spec (Objects.Get (Clip, "D"), Item);
         Done := Result = Success;
      end Read_Clip;

      --  A rendition: a media rendition's clip, or the first of a selector's renditions that names one.
      procedure Read_Rendition (Item_Ref : Objects.Object; Item : in out Found; Depth : Natural; Done : out Boolean)
      is
         Rendition : Objects.Object;
         Choices   : Objects.Object;
         Kind      : Objects.Object;
      begin
         Done := False;
         if Result /= Success or else Depth > Most_Depth or else not Counted then
            return;
         end if;
         Walk.Direct (Item_Ref, Rendition, Result);
         if Result /= Success or else not Is_Dict (Rendition) then
            return;
         end if;
         Kind := Entry_Of (Rendition, "S");
         if Objects.Is_Name (Kind, "MR") then
            Read_Clip (Entry_Of (Rendition, "C"), Item, Depth + 1, Done);
         elsif Objects.Is_Name (Kind, "SR") then
            Choices := Entry_Of (Rendition, "R");
            if Objects.Kind (Choices) = Objects.Array_Object then
               for K in 1 .. Objects.Length (Choices) loop
                  exit when Done or else Result /= Success;
                  Read_Rendition (Objects.Element (Choices, K), Item, Depth + 1, Done);
               end loop;
            elsif Is_Dict (Choices) then
               Read_Rendition (Objects.Get (Rendition, "R"), Item, Depth + 1, Done);
            end if;
         end if;
      end Read_Rendition;

      --  A Screen annotation: the first rendition action of /A, then of /AA, that names a clip.
      procedure Read_Screen (Annot : Objects.Object; Item : in out Found) is
         Done    : Boolean := False;
         Actions : constant Objects.Object := Entry_Of (Annot, "AA");

         procedure Try (Action : Objects.Object) is
         begin
            if not Done and then Result = Success and then Is_Dict (Action)
              and then Objects.Is_Name (Entry_Of (Action, "S"), "Rendition") and then Objects.Has_Key (Action, "R")
            then
               Read_Rendition (Objects.Get (Action, "R"), Item, 0, Done);
            end if;
         end Try;
      begin
         Try (Entry_Of (Annot, "A"));
         for Key of Triggers loop
            exit when Done or else Result /= Success;
            Try (Entry_Of (Actions, Ada.Strings.Fixed.Trim (Key, Ada.Strings.Right)));
         end loop;
         if Done then
            Append_Item (Item);
         end if;
      end Read_Screen;

      --  A Sound annotation's sample stream and format.
      procedure Read_Sound (Annot : Objects.Object; Item : in out Found) is
         Stream : constant Objects.Object := Entry_Of (Annot, "Sound");
      begin
         if Result /= Success or else Objects.Kind (Stream) /= Objects.Stream_Object then
            return;
         end if;
         declare
            Dict     : constant Objects.Object := Objects.Stream_Dictionary (Stream);
            Rate     : constant Objects.Object := Entry_Of (Dict, "R");
            Channels : constant Objects.Object := Entry_Of (Dict, "C");
            Bits     : constant Objects.Object := Entry_Of (Dict, "B");
            Encoding : constant Objects.Object := Entry_Of (Dict, "E");
            Format   : Sound_Format renames Item.Info.Format;
         begin
            if Objects.Is_Number (Rate) and then Objects.Number_Value (Rate) in 1.0 .. 1_000_000.0 then
               Format.Rate := Natural (Objects.Number_Value (Rate));
            end if;
            if Objects.Kind (Channels) = Objects.Integer_Object and then Objects.Integer_Value (Channels) in 1 .. 8
            then
               Format.Channels := Positive (Objects.Integer_Value (Channels));
            end if;
            if Objects.Kind (Bits) = Objects.Integer_Object and then Objects.Integer_Value (Bits) in 1 .. 32 then
               Format.Bits := Positive (Objects.Integer_Value (Bits));
            end if;
            Format.Encoding := (if Objects.Is_Name (Encoding, "Signed") then Signed
                                elsif Objects.Is_Name (Encoding, "muLaw") then Mu_Law
                                elsif Objects.Is_Name (Encoding, "ALaw") then A_Law else Raw);
            Format.Compressed := Objects.Has_Key (Dict, "CO");
            if Format.Rate = 0 then
               return;
            end if;
         end;
         Item.Stream := Stream;
         Item.Info.Embedded := True;
         Append_Item (Item);
      end Read_Sound;

      --  A RichMedia annotation: each entry of its content's /Assets name tree.
      procedure Read_Rich (Annot : Objects.Object; Item : Found) is
         Content : constant Objects.Object := Entry_Of (Annot, "RichMediaContent");
         Entries : Internal.Name_Trees.Name_Vectors.Vector;
      begin
         if Result /= Success or else not Is_Dict (Content) or else not Objects.Has_Key (Content, "Assets") then
            return;
         end if;
         Internal.Name_Trees.Read_Names (Walk, Objects.Get (Content, "Assets"), Budget, Entries, Result);
         for E of Entries loop
            exit when Result /= Success;
            declare
               Asset : Found := Item;
            begin
               Asset.Info.Name := Metadata.Decode_Text (Bytes_Of (E.Key)).Text;
               Read_Spec (E.Value, Asset);
               Append_Item (Asset);
            end;
         end loop;
      end Read_Rich;

      --  The /Rect of an annotation in canonical space, when it is four bounded numbers.
      procedure Read_Rect (Annot : Objects.Object; Place : Pages.Page_Descriptor; Info : in out Media_Info) is
         Box : constant Objects.Object := Entry_Of (Annot, "Rect");
         N   : array (1 .. 4) of Long_Float := [others => 0.0];
      begin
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
            Info.Rect := Geometry.Normalize (P.X, P.Y, Q.X, Q.Y);
            Info.Placed := True;
         end;
      end Read_Rect;

      procedure Read_Annotation (Annot : Objects.Object; Page : Positive; Place : Pages.Page_Descriptor) is
         Kind  : constant Objects.Object := Objects.Get (Annot, "Subtype");
         Title : constant Objects.Object := Entry_Of (Annot, "T");
         Item  : Found := ((Page => Page, Description => Text_Of (Entry_Of (Annot, "Contents")), others => <>),
                           Objects.Null_Value);
         Before : constant Natural := Natural (List.Length);
      begin
         if Result /= Success then
            return;
         end if;
         Read_Rect (Annot, Place, Item.Info);
         if Objects.Is_Name (Kind, "Screen") then
            Item.Info.Kind := Clip;
            Read_Screen (Annot, Item);
         elsif Objects.Is_Name (Kind, "Movie") then
            Item.Info.Kind := Movie;
            declare
               Film : constant Objects.Object := Entry_Of (Annot, "Movie");
            begin
               if Is_Dict (Film) and then Objects.Has_Key (Film, "F") then
                  Read_Spec (Objects.Get (Film, "F"), Item);
                  Append_Item (Item);
               end if;
            end;
         elsif Objects.Is_Name (Kind, "Sound") then
            Item.Info.Kind := Sound;
            Read_Sound (Annot, Item);
         elsif Objects.Is_Name (Kind, "RichMedia") then
            Item.Info.Kind := Rich_Media;
            Read_Rich (Annot, Item);
         end if;
         for K in Before + 1 .. Natural (List.Length) loop
            if Length (List (K).Info.Name) = 0 then
               List (K).Info.Name := Text_Of (Title);
            end if;
         end loop;
      end Read_Annotation;

      procedure Read_Page (Page : Positive) is
         Data   : constant Internal.Page_Tree.Page_Entry := Internal.Page_Tree.Element (State.Pages, Page);
         Annots : constant Objects.Object := Entry_Of (Data.Dictionary, "Annots");
         Annot  : Objects.Object;
         Place  : Pages.Page_Descriptor;
      begin
         if Objects.Kind (Annots) /= Objects.Array_Object then
            return;
         end if;
         Internal.Page_Geometry.Describe (Walk, Data, Page, Place, Result);
         for K in 1 .. Objects.Length (Annots) loop
            exit when not Counted;
            Walk.Direct (Objects.Element (Annots, K), Annot, Result);
            exit when Result /= Success;
            if Is_Dict (Annot) then
               Read_Annotation (Annot, Page, Place);
            end if;
         end loop;
      end Read_Page;
   begin
      List.Clear;
      Result := Success;
      for Page in 1 .. Count loop
         exit when Result /= Success;
         Read_Page (Page);
      end loop;
   end Collect;

   procedure Get_Media
     (Doc      : Documents.Document;
      Items    : out Media_List;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   is
      State : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Op    : aliased Internal.Budgets.Operation;
      List  : Found_Vectors.Vector;
   begin
      Items := (others => <>);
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
            Items.Items.Append (Item.Info);
         end loop;
      end if;
      Messages := Op.Messages.all;
   end Get_Media;

   procedure Read_Media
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
               Data  : constant Internal.Byte_Array_Access := Output.Data;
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
   end Read_Media;

end Pdflib.Media;
