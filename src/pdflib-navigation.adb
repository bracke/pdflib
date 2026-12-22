with Ada.Containers.Ordered_Sets;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Destinations;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Name_Trees;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Page_Geometry;
with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Resolver;
with Pdflib.Pages;

package body Pdflib.Navigation is

   use type Internal.Objects.Object_Kind;

   package Objects renames Internal.Objects;
   package Diag renames Pdflib.Diagnostics;
   package Trees renames Internal.Name_Trees;

   package Number_Sets is new Ada.Containers.Ordered_Sets (Objects.Object_Number, Objects."<", Objects."=");

   function Length (List : Outline_List) return Natural is (Natural (List.Items.Length));

   function Element (List : Outline_List; Index : Positive) return Outline_Item is (List.Items (Index));

   function Length (List : Link_List) return Natural is (Natural (List.Links.Length));

   function Element (List : Link_List; Index : Positive) return Link is (List.Links (Index));

   function Element_Quad (List : Link_List; Index : Positive; Position : Positive) return Quad is
     (List.Quads (List.First (Index) + Position - 1));

   ------------------------------------------------------------------

   procedure Find_Destination
     (Doc      : Documents.Document;
      Name     : Byte_Array;
      Target   : out Destination;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   is
      State  : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Op     : aliased Internal.Budgets.Operation;
      Budget : Trees.Entry_Budget;
   begin
      Target := (others => <>);
      Messages.Clear;
      Internal.Document_State.Begin_Query (State, Op, Cancel, Result);
      if Result /= Success then
         Messages := Op.Messages.all;
         return;
      end if;
      declare
         Walk : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
         Key  : Objects.Object;
      begin
         Key := Objects.Make_Name (Name);   --  legacy /Dests by name, then the name tree
         Internal.Destinations.Read_Destination (Walk, (State => State), Key, Budget, Target, Result);
         Messages := Op.Messages.all;
      end;
   end Find_Destination;

   ------------------------------------------------------------------

   procedure Get_Outline
     (Doc      : Documents.Document;
      Items    : out Outline_List;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   is
      State  : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Op     : aliased Internal.Budgets.Operation;
      Budget : Trees.Entry_Budget;
   begin
      Items.Items.Clear;
      Messages.Clear;
      Internal.Document_State.Begin_Query (State, Op, Cancel, Result);
      if Result /= Success then
         Messages := Op.Messages.all;
         return;
      end if;
      declare
         Walk    : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
         Root    : Objects.Object;
         Visited : Number_Sets.Set;

         --  Reads the chain of siblings starting at First, at Level.
         procedure Chain (First : Objects.Object; Level : Positive; Count : out Natural) is
            Current : Objects.Object := First;
         begin
            Count := 0;
            Result := Success;
            if Level > Natural (Op.Profile.Outline_Depth) then
               Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
               return;
            end if;
            while not Objects.Is_Null (Current) loop
               if Objects.Kind (Current) /= Objects.Reference_Object then
                  Op.Note (Diag.Object_Malformed, Diag.Warning);
                  return;
               end if;
               if Visited.Contains (Objects.Reference_Value (Current).Number) then
                  Op.Note (Diag.Object_Cycle, Diag.Warning,
                                   Long_Long_Integer (Objects.Reference_Value (Current).Number));
                  return;
               end if;
               Visited.Insert (Objects.Reference_Value (Current).Number);
               Trees.Count_Entry (Walk, Budget, Result);
               if Result /= Success then
                  return;
               end if;
               declare
                  Node     : Objects.Object;
                  Item     : Outline_Item;
                  Title    : Objects.Object;
                  Shown    : Objects.Object;
                  Style    : Objects.Object;
                  Position : Positive;
               begin
                  Walk.Direct (Current, Node, Result);
                  if Result /= Success then
                     return;
                  end if;
                  if Objects.Kind (Node) /= Objects.Dictionary_Object then
                     Op.Note (Diag.Object_Missing, Diag.Warning,
                              Object     => Long_Long_Integer (Objects.Reference_Value (Current).Number),
                              Generation => Long_Long_Integer (Objects.Reference_Value (Current).Generation));
                     return;   --  a missing item ends its chain
                  end if;
                  Item.Level := Level;
                  Walk.Direct (Objects.Get (Node, "Title"), Title, Result);
                  if Result = Success then
                     Walk.Direct (Objects.Get (Node, "Count"), Shown, Result);
                  end if;
                  if Result = Success then
                     Walk.Direct (Objects.Get (Node, "F"), Style, Result);
                  end if;
                  if Result /= Success then
                     return;
                  end if;
                  if Objects.Kind (Title) = Objects.String_Object then
                     Item.Title := Metadata.Decode_Text (Objects.Bytes (Title));
                     if not Item.Title.Valid then
                        Op.Note (Diag.Text_Invalid_Unicode, Diag.Warning);
                     end if;
                  else
                     Op.Note (Diag.Object_Malformed, Diag.Warning);
                  end if;
                  Item.Open := Objects.Kind (Shown) = Objects.Integer_Object and then Objects.Integer_Value (Shown) > 0;
                  if Objects.Kind (Style) = Objects.Integer_Object then
                     Item.Italic := Objects.Integer_Value (Style) mod 2 = 1;
                     Item.Bold := (Objects.Integer_Value (Style) / 2) mod 2 = 1;
                  end if;
                  Internal.Destinations.Read_Target (Walk, (State => State), Node, Budget, Item.Target, Result);
                  if Result /= Success then
                     return;
                  end if;
                  Items.Items.Append (Item);
                  Position := Natural (Items.Items.Length);
                  Count := Count + 1;
                  declare
                     Children : Natural;
                  begin
                     Chain (Objects.Get (Node, "First"), Level + 1, Children);
                     if Result /= Success then
                        return;
                     end if;
                     Items.Items (Position).Children := Children;
                  end;
                  Current := Objects.Get (Node, "Next");
               end;
            end loop;
         end Chain;

         Ignored : Natural;
      begin
         Walk.Direct (Objects.Get (State.Catalog, "Outlines"), Root, Result);
         if Result = Success and then Objects.Kind (Root) = Objects.Dictionary_Object then
            Chain (Objects.Get (Root, "First"), 1, Ignored);
         elsif Result = Success and then not Objects.Is_Null (Root) then
            Op.Note (Diag.Object_Malformed, Diag.Warning);
         end if;
         if Result /= Success then
            Items.Items.Clear;
         end if;
         Messages := Op.Messages.all;
      end;
   end Get_Outline;

   ------------------------------------------------------------------

   function Roman (Value : Positive; Upper : Boolean) return Wide_Wide_String is
      type Step is record
         Amount : Positive;
         Glyphs : String (1 .. 2);
         Width  : Positive;
      end record;
      Steps : constant array (1 .. 13) of Step :=
        [(1000, "M ", 1), (900, "CM", 2), (500, "D ", 1), (400, "CD", 2), (100, "C ", 1), (90, "XC", 2),
         (50, "L ", 1), (40, "XL", 2), (10, "X ", 1), (9, "IX", 2), (5, "V ", 1), (4, "IV", 2), (1, "I ", 1)];
      Rest : Natural := Value;
      Text : Unbounded_Wide_Wide_String;
   begin
      for S of Steps loop
         while Rest >= S.Amount loop
            for K in 1 .. S.Width loop
               declare
                  C : constant Character := S.Glyphs (K);
               begin
                  Append (Text, Wide_Wide_Character'Val
                            (Character'Pos (if Upper then C else Character'Val (Character'Pos (C) + 32))));
               end;
            end loop;
            Rest := Rest - S.Amount;
         end loop;
      end loop;
      return To_Wide_Wide_String (Text);
   end Roman;

   procedure Get_Page_Label
     (Doc       : Documents.Document;
      Page      : Positive;
      Label     : out Unbounded_Wide_Wide_String;
      Has_Label : out Boolean;
      Messages  : out Diagnostics.Diagnostic_List;
      Result    : out Status;
      Cancel    : Cancellation.Token_Access := null)
   is
      State  : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Op     : aliased Internal.Budgets.Operation;
      Budget : Trees.Entry_Budget;
   begin
      Label := Null_Unbounded_Wide_Wide_String;
      Has_Label := False;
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
         Walk    : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
         Entries : Trees.Number_Vectors.Vector;
         Found   : Natural := 0;
         Dict    : Objects.Object;
         Style   : Objects.Object;
         Prefix  : Objects.Object;
         Start   : Objects.Object;
         First   : Long_Long_Integer := 1;
         Max     : constant Long_Long_Integer := Long_Long_Integer (Op.Profile.Token_Bytes);

         procedure Done is
         begin
            Messages := Op.Messages.all;
         end Done;
      begin
         if not Objects.Has_Key (State.Catalog, "PageLabels") then
            Done;
            return;
         end if;
         Trees.Read_Numbers (Walk, Objects.Get (State.Catalog, "PageLabels"), Budget, Entries, Result);
         if Result /= Success then
            Done;
            return;
         end if;
         for K in 1 .. Natural (Entries.Length) loop
            exit when Entries (K).Key > Long_Long_Integer (Page - 1);
            if Entries (K).Key >= 0 then
               Found := K;
            end if;
         end loop;
         if Found = 0 then
            Done;
            return;
         end if;
         Walk.Direct (Entries (Found).Value, Dict, Result);
         if Result /= Success then
            Done;
            return;
         end if;
         if Objects.Kind (Dict) /= Objects.Dictionary_Object then
            Op.Note (Diag.Object_Malformed, Diag.Warning);   --  wrong type: page-number fallback
            Done;
            return;
         end if;
         Walk.Direct (Objects.Get (Dict, "S"), Style, Result);
         if Result = Success then
            Walk.Direct (Objects.Get (Dict, "P"), Prefix, Result);
         end if;
         if Result = Success then
            Walk.Direct (Objects.Get (Dict, "St"), Start, Result);
         end if;
         if Result /= Success then
            Done;
            return;
         end if;
         if Objects.Kind (Start) = Objects.Integer_Object and then Objects.Integer_Value (Start) in 1 .. 2 ** 31 - 1
         then
            First := Objects.Integer_Value (Start);
         elsif not Objects.Is_Null (Start) then
            Op.Note (Diag.Object_Malformed, Diag.Warning);
         end if;
         if Objects.Kind (Prefix) = Objects.String_Object then
            declare
               Text : constant Metadata.Text_Value := Metadata.Decode_Text (Objects.Bytes (Prefix));
            begin
               Label := Text.Text;
            end;
         elsif not Objects.Is_Null (Prefix) then
            Op.Note (Diag.Object_Malformed, Diag.Warning);
         end if;
         declare
            Number : constant Long_Long_Integer := First + Long_Long_Integer (Page - 1) - Entries (Found).Key;
         begin
            if Objects.Is_Null (Style) then
               null;   --  prefix only
            elsif Objects.Is_Name (Style, "D") then
               declare
                  Image : constant String := Long_Long_Integer'Image (Number);
               begin
                  for C of Image (Image'First + 1 .. Image'Last) loop
                     Append (Label, Wide_Wide_Character'Val (Character'Pos (C)));
                  end loop;
               end;
            elsif Objects.Is_Name (Style, "R") or else Objects.Is_Name (Style, "r") then
               if Number / 1000 > Max then
                  Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
                  Label := Null_Unbounded_Wide_Wide_String;
                  Done;
                  return;
               end if;
               Append (Label, Roman (Positive (Number), Objects.Is_Name (Style, "R")));
            elsif Objects.Is_Name (Style, "A") or else Objects.Is_Name (Style, "a") then
               --  A..Z, then AA..ZZ, AAA..ZZZ, ...
               declare
                  Repeat : constant Long_Long_Integer := (Number - 1) / 26 + 1;
                  Letter : constant Wide_Wide_Character :=
                    Wide_Wide_Character'Val
                      ((if Objects.Is_Name (Style, "A") then Character'Pos ('A') else Character'Pos ('a'))
                       + Integer ((Number - 1) mod 26));
               begin
                  if Repeat > Max then
                     Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
                     Label := Null_Unbounded_Wide_Wide_String;
                     Done;
                     return;
                  end if;
                  Append (Label, Wide_Wide_String'(1 .. Natural (Repeat) => Letter));
               end;
            else
               Op.Note (Diag.Object_Malformed, Diag.Warning);
            end if;
         end;
         Has_Label := True;
         Done;
      end;
   end Get_Page_Label;

   ------------------------------------------------------------------

   procedure Get_Links
     (Doc      : Documents.Document;
      Page     : Positive;
      Links    : out Link_List;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   is
      State  : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Op     : aliased Internal.Budgets.Operation;
      Budget : Trees.Entry_Budget;
   begin
      Links := (others => <>);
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
      begin
         Internal.Page_Geometry.Describe (Walk, Data, Page, Descriptor, Result);
         if Result = Success then
            Walk.Direct (Objects.Get (Data.Dictionary, "Annots"), Annots, Result);
         end if;
         if Result /= Success then
            Messages := Op.Messages.all;
            return;
         end if;
         if Objects.Kind (Annots) = Objects.Array_Object then
            for K in 1 .. Objects.Length (Annots) loop
               declare
                  Dict  : Objects.Object;
                  Rect  : Objects.Object;
                  Quads : Objects.Object;
                  Item  : Link;
                  N     : array (1 .. 4) of Long_Float;
                  Valid : Boolean := True;

                  function Number_At (List : Objects.Object; Position : Positive; Value : out Long_Float)
                    return Boolean
                  is
                     Element : constant Objects.Object := Objects.Element (List, Position);
                  begin
                     Value := 0.0;
                     if not Objects.Is_Number (Element) or else not Geometry.Is_Finite (Objects.Number_Value (Element))
                       or else abs Objects.Number_Value (Element) > Long_Float (Op.Profile.Page_Coordinate_Magnitude)
                     then
                        return False;
                     end if;
                     Value := Objects.Number_Value (Element);
                     return True;
                  end Number_At;
               begin
                  Walk.Direct (Objects.Element (Annots, K), Dict, Result);
                  exit when Result /= Success;
                  if Objects.Kind (Dict) = Objects.Dictionary_Object
                    and then Objects.Is_Name (Objects.Get (Dict, "Subtype"), "Link")
                  then
                     Trees.Count_Entry (Walk, Budget, Result);
                     exit when Result /= Success;
                     Item.Annotation := K;
                     Walk.Direct (Objects.Get (Dict, "Rect"), Rect, Result);
                     exit when Result /= Success;
                     if Objects.Kind (Rect) = Objects.Array_Object and then Objects.Length (Rect) = 4 then
                        for J in 1 .. 4 loop
                           Valid := Valid and then Number_At (Rect, J, N (J));
                        end loop;
                     else
                        Valid := False;
                     end if;
                     if Valid then
                        declare
                           P : constant Geometry.Point := Geometry.Apply (Descriptor.To_Canonical, (N (1), N (2)));
                           Q : constant Geometry.Point := Geometry.Apply (Descriptor.To_Canonical, (N (3), N (4)));
                        begin
                           Item.Rect := Geometry.Normalize (P.X, P.Y, Q.X, Q.Y);
                        end;
                        Internal.Destinations.Read_Target (Walk, (State => State), Dict, Budget, Item.Target, Result);
                        exit when Result /= Success;
                        Links.First.Append (Natural (Links.Quads.Length) + 1);
                        Walk.Direct (Objects.Get (Dict, "QuadPoints"), Quads, Result);
                        exit when Result /= Success;
                        if Objects.Kind (Quads) = Objects.Array_Object and then Objects.Length (Quads) > 0
                          and then Objects.Length (Quads) mod 8 = 0
                        then
                           declare
                              Values : array (1 .. Objects.Length (Quads)) of Long_Float;
                              Good   : Boolean := True;
                           begin
                              for J in Values'Range loop
                                 Good := Good and then Number_At (Quads, J, Values (J));
                              end loop;
                              if Good then
                                 for Q in 1 .. Values'Length / 8 loop
                                    declare
                                       Shape : Quad;
                                    begin
                                       for C in 1 .. 4 loop
                                          Shape (C) := Geometry.Apply
                                            (Descriptor.To_Canonical,
                                             (Values (8 * (Q - 1) + 2 * C - 1), Values (8 * (Q - 1) + 2 * C)));
                                       end loop;
                                       Links.Quads.Append (Shape);
                                    end;
                                 end loop;
                                 Item.Quad_Count := Values'Length / 8;
                              else
                                 Op.Note (Diag.Object_Malformed, Diag.Warning,
                                          Arguments => [1 => Long_Long_Integer (K)]);
                              end if;
                           end;
                        elsif not Objects.Is_Null (Quads) then
                           Op.Note (Diag.Object_Malformed, Diag.Warning, Arguments => [1 => Long_Long_Integer (K)]);
                        end if;
                        Links.Links.Append (Item);
                     else
                        Op.Note (Diag.Object_Malformed, Diag.Warning, Arguments => [1 => Long_Long_Integer (K)]);
                     end if;
                  end if;
               end;
            end loop;
         elsif not Objects.Is_Null (Annots) then
            Op.Note (Diag.Object_Malformed, Diag.Warning);
         end if;
         if Result /= Success then
            Links := (others => <>);
         end if;
         Messages := Op.Messages.all;
      end;
   end Get_Links;

   ------------------------------------------------------------------

   procedure Get_Features
     (Doc      : Documents.Document;
      Features : out Document_Features;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access := null)
   is
      State  : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Op     : aliased Internal.Budgets.Operation;
      Budget : Trees.Entry_Budget;
   begin
      Features := (others => <>);
      Messages.Clear;
      Internal.Document_State.Begin_Query (State, Op, Cancel, Result);
      if Result /= Success then
         Messages := Op.Messages.all;
         return;
      end if;
      declare
         Walk  : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
         Names : Objects.Object;
         Form  : Objects.Object;
         Files : Objects.Object;

         procedure Active is
         begin
            Op.Note (Diag.Active_Content_Present, Diag.Warning);
            Op.Messages.Flag (Diag.Active_Content_Ignored);
         end Active;
      begin
         Internal.Destinations.Read_Action
           (Walk, (State => State), Objects.Get (State.Catalog, "OpenAction"), Budget, Features.Open_Action, Result);
         if Result = Success then
            Walk.Direct (Objects.Get (State.Catalog, "Names"), Names, Result);
         end if;
         if Result = Success then
            Walk.Direct (Objects.Get (State.Catalog, "AcroForm"), Form, Result);
         end if;
         if Result = Success then
            Walk.Direct (Objects.Get (State.Catalog, "AF"), Files, Result);
         end if;
         if Result /= Success then
            Messages := Op.Messages.all;
            return;
         end if;
         Features.Document_Actions := Objects.Has_Key (State.Catalog, "AA");
         if Features.Document_Actions then
            Active;
         end if;
         if Objects.Kind (Names) = Objects.Dictionary_Object then
            Features.JavaScript := Objects.Has_Key (Names, "JavaScript");
            Features.Embedded_Files := Objects.Has_Key (Names, "EmbeddedFiles");
            if Features.JavaScript then
               Active;
            end if;
         end if;
         if Objects.Kind (Files) = Objects.Array_Object and then Objects.Length (Files) > 0 then
            Features.Embedded_Files := True;
         end if;
         if Features.Embedded_Files then
            Op.Note (Diag.Attachment_Present, Diag.Warning);
         end if;
         if Objects.Kind (Form) = Objects.Dictionary_Object then
            Features.XFA := Objects.Has_Key (Form, "XFA");
            if Features.XFA then
               Active;   --  XFA is never interpreted
            end if;
            declare
               Flags : Objects.Object;
            begin
               Walk.Direct (Objects.Get (Form, "SigFlags"), Flags, Result);
               if Result /= Success then
                  Messages := Op.Messages.all;
                  return;
               end if;
               Features.Signatures := Objects.Kind (Flags) = Objects.Integer_Object
                 and then Objects.Integer_Value (Flags) mod 2 = 1;
            end;
         end if;
         Features.Optional_Content := Objects.Has_Key (State.Catalog, "OCProperties");
         Features.Outline := Objects.Has_Key (State.Catalog, "Outlines");
         Features.Page_Labels := Objects.Has_Key (State.Catalog, "PageLabels");
         Messages := Op.Messages.all;
      end;
   end Get_Features;

end Pdflib.Navigation;
