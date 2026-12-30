with Pdflib.Internal.Budgets;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Resolver;

separate (Pdflib.Annotation_Exchange)
procedure Document_Markups
  (Doc     : Documents.Document;
   Edits   : Annotation_Copies.Edit_Vectors.Vector;
   Markups : out Annotation_Copies.Markup_Vectors.Vector;
   Skipped : out Natural;
   Result  : out Status)
is
   package Objects renames Internal.Objects;
   use type Objects.Object_Kind;
   use type Internal.Document_State.State_Access;
   use type AC.Edit_Action;

   State : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);

   --  The last of Edits for the annotation at Position on Page, or 0.
   function Edit_Of (Page, Position : Positive) return Natural is
   begin
      for K in reverse Edits.First_Index .. Edits.Last_Index loop
         if Edits (K).Page = Page and then Edits (K).Position = Position then
            return K;
         end if;
      end loop;
      return 0;
   end Edit_Of;

   --  M, in canonical page space, moved and stretched from its rectangle to Frame.
   procedure Reframe (M : in out Markup; Frame : Geometry.Rectangle) is
      Old : constant Geometry.Rectangle := M.Box;
      Old_Width : constant Long_Float := Old.Upper_Right.X - Old.Lower_Left.X;
      Old_Height : constant Long_Float := Old.Upper_Right.Y - Old.Lower_Left.Y;
      SX : constant Long_Float :=
        (if Old_Width > 0.0 then (Frame.Upper_Right.X - Frame.Lower_Left.X) / Old_Width else 1.0);
      SY : constant Long_Float :=
        (if Old_Height > 0.0 then (Frame.Upper_Right.Y - Frame.Lower_Left.Y) / Old_Height else 1.0);
      function Moved (P : Geometry.Point) return Geometry.Point is
        ((Frame.Lower_Left.X + (P.X - Old.Lower_Left.X) * SX, Frame.Lower_Left.Y + (P.Y - Old.Lower_Left.Y) * SY));
   begin
      for Q of M.Quads loop
         for P of Q loop
            P := Moved (P);
         end loop;
      end loop;
      for S of M.Strokes loop
         for P of S loop
            P := Moved (P);
         end loop;
      end loop;
      M.Anchor := Moved (M.Anchor);
      M.Line_End := Moved (M.Line_End);
      M.Box := Frame;
   end Reframe;

   Count : Natural;
begin
   Markups.Clear;
   Skipped := 0;
   Result := Invalid_State;
   if State = null then
      return;
   end if;
   Count := Pages.Count (Doc);
   if Natural (Edits.Length) > AC.Max_Edits or else (for some E of Edits => E.Page > Count) then
      Result := Invalid_Argument;
      return;
   end if;
   Result := Success;
   for Page in 1 .. Count loop
      declare
         Descriptor : Pages.Page_Descriptor;
         Op : aliased Internal.Budgets.Operation;
      begin
         Pages.Get (Doc, Page, Descriptor, Result);
         if Result = Success then
            Internal.Document_State.Begin_Query (State, Op, null, Result, Page => Page);
         end if;
         if Result /= Success then
            Markups.Clear;
            return;
         end if;
         declare
            Walk : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
            Data : constant Internal.Page_Tree.Page_Entry := Internal.Page_Tree.Element (State.Pages, Page);
            Failed : Status := Success;

            --  Value, or the object it refers to; null once resolving has failed.
            function Resolved (Value : Objects.Object) return Objects.Object is
               Item : Objects.Object;
               Code : Status;
            begin
               if Failed /= Success then
                  return Objects.Null_Value;
               end if;
               Walk.Direct (Value, Item, Code);
               if Code /= Success then
                  Failed := Code;
                  return Objects.Null_Value;
               end if;
               return Item;
            end Resolved;

            Annots : constant Objects.Object := Resolved (Objects.Get (Data.Dictionary, "Annots"));
         begin
            if Objects.Kind (Annots) = Objects.Array_Object then
               for Position in 1 .. Objects.Length (Annots) loop
                  declare
                     Annotation : constant Objects.Object := Resolved (Objects.Element (Annots, Position));
                     Edit : constant Natural := Edit_Of (Page, Position);
                     Kind : constant Objects.Object :=
                       (if Objects.Kind (Annotation) = Objects.Dictionary_Object
                        then Resolved (Objects.Get (Annotation, "Subtype")) else Objects.Null_Value);
                     Name : constant String :=
                       (if Objects.Kind (Kind) = Objects.Name_Object then Objects.Name_Text (Kind) else "");
                     M : Markup;
                     Taken : Boolean;
                  begin
                     exit when Failed /= Success;
                     --  Pop-ups, links and form widgets are no comments; removed annotations are gone.
                     if Objects.Kind (Annotation) /= Objects.Dictionary_Object
                       or else Name in "Popup" | "Link" | "Widget"
                       or else (Edit > 0 and then Edits (Edit).Action = AC.Remove)
                     then
                        null;
                     else
                        Take_Annotation (Annotation, Resolved'Access, Page, M, Taken);
                        exit when Failed /= Success;
                        if Taken then
                           M := In_Page_Space (M, Descriptor.To_Canonical);
                           if Edit > 0 then
                              if Edits (Edit).Action = AC.Replace_Contents then
                                 M.Contents := Edits (Edit).Contents;
                              end if;
                              if Edits (Edit).Recolour then
                                 M.Colour := Edits (Edit).Colour;
                              end if;
                              if Edits (Edit).Reframe then
                                 Reframe (M, Edits (Edit).Frame);
                              end if;
                           end if;
                           Taken := AC.Is_Valid (M, Count) and then Natural (Markups.Length) < AC.Max_Markups;
                        end if;
                        if Taken then
                           Markups.Append (M);
                        else
                           Skipped := Skipped + 1;
                        end if;
                     end if;
                  end;
               end loop;
            end if;
            if Failed /= Success then
               Result := Failed;
               Markups.Clear;
               return;
            end if;
         end;
      end;
   end loop;
end Document_Markups;
