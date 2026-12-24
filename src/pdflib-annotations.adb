with Ada.Strings.Wide_Wide_Unbounded;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Name_Trees;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Page_Geometry;
with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Resolver;
with Pdflib.Pages;

package body Pdflib.Annotations is

   use type Internal.Objects.Object_Kind;

   package Objects renames Internal.Objects;
   package Diag renames Pdflib.Diagnostics;

   function Length (List : Annotation_List) return Natural is (Natural (List.Items.Length));

   function Element (List : Annotation_List; Index : Positive) return Annotation_Info is (List.Items (Index));

   --  The kinds of Kind_Of from Highlight on.
   function Markup_Kind_Of (Name : String) return Annotation_Kind is
     (if Name = "Highlight" then Highlight elsif Name = "Underline" then Underline
      elsif Name = "Squiggly" then Squiggly elsif Name = "StrikeOut" then Strike_Out
      elsif Name = "Caret" then Caret elsif Name = "Stamp" then Stamp elsif Name = "Ink" then Ink
      elsif Name = "Popup" then Popup elsif Name = "FileAttachment" then File_Attachment
      elsif Name = "Widget" then Widget elsif Name = "Redact" then Redact else Other_Kind);

   function Kind_Of (Name : String) return Annotation_Kind is
     (if Name = "Text" then Text elsif Name = "Link" then Link elsif Name = "FreeText" then Free_Text
      elsif Name = "Line" then Line elsif Name = "Square" then Square elsif Name = "Circle" then Circle
      elsif Name = "Polygon" then Polygon elsif Name = "PolyLine" then Poly_Line
      else Markup_Kind_Of (Name));

   procedure Get_Annotations
     (Doc      : Documents.Document;
      Page     : Positive;
      Items    : out Annotation_List;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   is
      State  : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Op     : aliased Internal.Budgets.Operation;
      Budget : Internal.Name_Trees.Entry_Budget;
   begin
      Items.Items.Clear;
      Messages.Clear;
      if Page > Pages.Count (Doc) then
         Result := Invalid_Argument;
         return;
      end if;
      Internal.Document_State.Begin_Query (State, Op, Cancel, Result, Page => Page);
      if Result /= Success then
         Messages := Op.Messages.all;
         return;
      end if;
      declare
         Walk       : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
         Data       : constant Internal.Page_Tree.Page_Entry := Internal.Page_Tree.Element (State.Pages, Page);
         Descriptor : Pages.Page_Descriptor;
         Annots     : Objects.Object;

         --  Text entry Key of Dict, decoded.
         procedure Read_Text (Dict : Objects.Object; Key : String; Value : out Metadata.Text_Value) is
            Item : Objects.Object;
         begin
            Value := (others => <>);
            Walk.Direct (Objects.Get (Dict, Key), Item, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Item) = Objects.String_Object then
               Value := Metadata.Decode_Text (Objects.Bytes (Item));
               if not Value.Valid then
                  Op.Note (Diag.Text_Invalid_Unicode, Diag.Warning);
               end if;
            elsif not Objects.Is_Null (Item) then
               Op.Note (Diag.Object_Malformed, Diag.Warning);
            end if;
         end Read_Text;

         function Latin_1 (Name : String) return Unbounded_String is (To_Unbounded_String (Name));

         --  Resolves the /Subtype, /Rect, /F, /AP and /AS entries of Dict.
         procedure Resolve_Entries (Dict : Objects.Object; Kind, Rect, Flags, AP, State_Name : out Objects.Object) is
         begin
            Walk.Direct (Objects.Get (Dict, "Subtype"), Kind, Result);
            if Result = Success then
               Walk.Direct (Objects.Get (Dict, "Rect"), Rect, Result);
            end if;
            if Result = Success then
               Walk.Direct (Objects.Get (Dict, "F"), Flags, Result);
            end if;
            if Result = Success then
               Walk.Direct (Objects.Get (Dict, "AP"), AP, Result);
            end if;
            if Result = Success then
               Walk.Direct (Objects.Get (Dict, "AS"), State_Name, Result);
            end if;
         end Resolve_Entries;

         --  Maps the /Rect array to canonical space in Info.Rect; Ok is False (with a warning) when it is not
         --  four bounded numbers.
         procedure Read_Rect
           (Rect : Objects.Object; Position : Positive; Info : in out Annotation_Info; Ok : out Boolean)
         is
            N : array (1 .. 4) of Long_Float := [others => 0.0];
         begin
            Ok := False;
            if Objects.Kind (Rect) /= Objects.Array_Object or else Objects.Length (Rect) /= 4 then
               Op.Note (Diag.Object_Malformed, Diag.Warning, Arguments => [1 => Long_Long_Integer (Position)]);
               return;
            end if;
            for K in 1 .. 4 loop
               declare
                  E : constant Objects.Object := Objects.Element (Rect, K);
               begin
                  if not Objects.Is_Number (E) or else not Geometry.Is_Finite (Objects.Number_Value (E))
                    or else abs Objects.Number_Value (E) > Long_Float (Op.Profile.Page_Coordinate_Magnitude)
                  then
                     Op.Note (Diag.Object_Malformed, Diag.Warning, Arguments => [1 => Long_Long_Integer (Position)]);
                     return;
                  end if;
                  N (K) := Objects.Number_Value (E);
               end;
            end loop;
            declare
               P : constant Geometry.Point := Geometry.Apply (Descriptor.To_Canonical, (N (1), N (2)));
               Q : constant Geometry.Point := Geometry.Apply (Descriptor.To_Canonical, (N (3), N (4)));
            begin
               Info.Rect := Geometry.Normalize (P.X, P.Y, Q.X, Q.Y);
            end;
            Ok := True;
         end Read_Rect;

         --  Sets Info.Flags from the /F value, warning when it is neither an integer nor null.
         procedure Read_Flags (Flags : Objects.Object; Position : Positive; Info : in out Annotation_Info) is
         begin
            if Objects.Kind (Flags) = Objects.Integer_Object and then Objects.Integer_Value (Flags) >= 0 then
               declare
                  F : constant Long_Long_Integer := Objects.Integer_Value (Flags);
                  function Bit (Position : Natural) return Boolean is ((F / 2 ** Position) mod 2 = 1);
               begin
                  Info.Flags := (Bit (0), Bit (1), Bit (2), Bit (3), Bit (4), Bit (5), Bit (6), Bit (7), Bit (8),
                                 Bit (9));
               end;
            elsif not Objects.Is_Null (Flags) then
               Op.Note (Diag.Object_Malformed, Diag.Warning, Arguments => [1 => Long_Long_Integer (Position)]);
            end if;
         end Read_Flags;

         --  Reads /Contents, /NM, /T and /M of Dict into Info.
         procedure Read_Texts (Dict : Objects.Object; Info : in out Annotation_Info) is
         begin
            Read_Text (Dict, "Contents", Info.Contents);
            if Result = Success then
               Read_Text (Dict, "NM", Info.Name);
            end if;
            if Result = Success then
               Read_Text (Dict, "T", Info.Author);
            end if;
            if Result /= Success then
               return;
            end if;
            declare
               Raw : Metadata.Text_Value;
            begin
               Read_Text (Dict, "M", Raw);
               if Result /= Success then
                  return;
               end if;
               if Raw.Present then
                  Info.Modified := Metadata.Parse_Date (Ada.Strings.Wide_Wide_Unbounded.To_Wide_Wide_String (Raw.Text));
               end if;
            end;
         end Read_Texts;

         --  Sets Info.Has_Appearance from the appearance dictionary AP and the state name.
         procedure Read_Appearance (AP, State_Name : Objects.Object; Info : in out Annotation_Info) is
            Normal : Objects.Object;
         begin
            Walk.Direct (Objects.Get (AP, "N"), Normal, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Normal) = Objects.Stream_Object then
               Info.Has_Appearance := True;
            elsif Objects.Kind (Normal) = Objects.Dictionary_Object
              and then Objects.Kind (State_Name) = Objects.Name_Object
              and then Objects.Has_Key (Normal, Objects.Name_Text (State_Name))
            then
               declare
                  Stream : Objects.Object;
               begin
                  Walk.Direct (Objects.Get (Normal, Objects.Name_Text (State_Name)), Stream, Result);
                  if Result /= Success then
                     return;
                  end if;
                  Info.Has_Appearance := Objects.Kind (Stream) = Objects.Stream_Object;
               end;
            end if;
         end Read_Appearance;

         procedure Read (Position : Positive; Value : Objects.Object) is
            Dict  : Objects.Object;
            Kind  : Objects.Object;
            Rect  : Objects.Object;
            Flags : Objects.Object;
            AP    : Objects.Object;
            State_Name : Objects.Object;
            Info  : Annotation_Info;
            Ok    : Boolean;
         begin
            Walk.Direct (Value, Dict, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Dict) /= Objects.Dictionary_Object then
               Op.Note (Diag.Object_Malformed, Diag.Warning, Arguments => [1 => Long_Long_Integer (Position)]);
               return;
            end if;
            Internal.Name_Trees.Count_Entry (Walk, Budget, Result);
            if Result /= Success then
               return;
            end if;
            Info.Position := Position;
            Resolve_Entries (Dict, Kind, Rect, Flags, AP, State_Name);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (Kind) = Objects.Name_Object then
               Info.Subtype_Name := Latin_1 (Objects.Name_Text (Kind));
               Info.Kind := Kind_Of (Objects.Name_Text (Kind));
            end if;
            --  Rect: four bounded numbers, mapped to canonical space.
            Read_Rect (Rect, Position, Info, Ok);
            if not Ok then
               return;
            end if;
            Read_Flags (Flags, Position, Info);
            Read_Texts (Dict, Info);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (State_Name) = Objects.Name_Object then
               Info.Appearance_State := Latin_1 (Objects.Name_Text (State_Name));
            end if;
            if Objects.Kind (AP) = Objects.Dictionary_Object then
               Read_Appearance (AP, State_Name, Info);
               if Result /= Success then
                  return;
               end if;
            end if;
            Info.Has_Actions := Objects.Has_Key (Dict, "AA") or else Objects.Has_Key (Dict, "A");
            if Objects.Has_Key (Dict, "AA") then
               Op.Note (Diag.Active_Content_Present, Diag.Warning, Arguments => [1 => Long_Long_Integer (Position)]);
               Op.Messages.Flag (Diag.Active_Content_Ignored);
            end if;
            Info.Optional := Objects.Has_Key (Dict, "OC");
            if Info.Kind = File_Attachment then
               Op.Note (Diag.Attachment_Present, Diag.Warning, Arguments => [1 => Long_Long_Integer (Position)]);
            end if;
            Items.Items.Append (Info);
         end Read;
      begin
         Internal.Page_Geometry.Describe (Walk, Data, Page, Descriptor, Result);
         if Result = Success then
            Walk.Direct (Objects.Get (Data.Dictionary, "Annots"), Annots, Result);
         end if;
         if Result = Success then
            if Objects.Kind (Annots) = Objects.Array_Object then
               for K in 1 .. Objects.Length (Annots) loop
                  Read (K, Objects.Element (Annots, K));
                  exit when Result /= Success;
               end loop;
            elsif not Objects.Is_Null (Annots) then
               Op.Note (Diag.Object_Malformed, Diag.Warning);
            end if;
         end if;
         if Result /= Success then
            Items.Items.Clear;
         end if;
         Messages := Op.Messages.all;
      end;
   end Get_Annotations;

end Pdflib.Annotations;
