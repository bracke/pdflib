with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Deallocation;
with Pdflib.Diagnostics;
with Pdflib.Internal.Content;
with Pdflib.Internal.Display_Data;
with Pdflib.Internal.Optional_Content;
with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Redaction_Log;

separate (Pdflib.Page_Copies.Compactions.Write)
procedure Scan_Page (Page : Positive) is
   use Ada.Numerics.Long_Elementary_Functions;

   package Log renames Internal.Redaction_Log;
   use type Log.Hit_Kind;
   package DD renames Internal.Display_Data;

   procedure Free is new Ada.Unchecked_Deallocation (Log.Log, Log.Log_Access);

   Descriptor : Pages.Page_Descriptor;
   Messages   : Diagnostics.Diagnostic_List;
   Op         : aliased Internal.Budgets.Operation;
   Found      : Log.Log_Access := new Log.Log;

   --  Whether R ends the scan of this page without failing the copy: anything but a cancellation.
   function Tolerated (R : Status) return Boolean is (R /= Cancelled);
begin
   Pages.Get (Doc, Page, Descriptor, Messages, Result);
   if Result = Success then
      Internal.Document_State.Begin_Query (State, Op, Cancel, Result, Page => Page);
   end if;
   if Result /= Success then
      Whole := False;
      Result := (if Tolerated (Result) then Success else Result);
      Free (Found);
      return;
   end if;
   declare
      Entry_Value : constant Internal.Page_Tree.Page_Entry := Internal.Page_Tree.Element (State.Pages, Page);
      Walk        : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
      Snapshot    : DD.Snapshot_Access := DD.Create;
      Complete    : Boolean := False;
   begin
      Snapshot.Pool.Bind (State.Session, State.Settings.Document_Live_Bytes);
      Internal.Content.Compile_Page
        (Walk, Entry_Value.Dictionary, Entry_Value.Resources, Descriptor.To_Canonical, Internal.Content.Strict,
         State.Catalog, Internal.Optional_Content.View, False, Descriptor.Rotation /= 0, State.Images'Access,
         State.Fonts.Get, Snapshot.all, Complete, Result, Log => Found);
      DD.Free (Snapshot);
      if Result /= Success or else not Complete then
         Whole := False;
         Result := (if Tolerated (Result) then Success else Result);
         Free (Found);
         return;
      end if;
      for H of Found.Hits loop
         exit when Result /= Success;
         if H.Kind = Log.Image then
            declare
               Wide  : constant Long_Float := Sqrt (H.Placement.A ** 2 + H.Placement.B ** 2);
               Tall  : constant Long_Float := Sqrt (H.Placement.C ** 2 + H.Placement.D ** 2);
               Image : Objects.Object;
            begin
               Walk.Resolve (H.Ref, Image, Result);
               if Result = Success and then Objects.Kind (Image) = Objects.Stream_Object
                 and then Wide > 0.01 and then Tall > 0.01
               then
                  declare
                     Dict   : constant Objects.Object := Objects.Stream_Dictionary (Image);
                     Width  : constant Objects.Object := Objects.Get (Dict, "Width");
                     Height : constant Objects.Object := Objects.Get (Dict, "Height");
                  begin
                     if Objects.Kind (Width) = Objects.Integer_Object
                       and then Objects.Kind (Height) = Objects.Integer_Object
                     then
                        declare
                           Fine : constant Long_Float :=
                             Long_Float'Max (Long_Float (Objects.Integer_Value (Width)) * 72.0 / Wide,
                                             Long_Float (Objects.Integer_Value (Height)) * 72.0 / Tall);
                        begin
                           if not Images.Contains (H.Ref.Number) then
                              Images.Insert (H.Ref.Number, (Ref => H.Ref, Coarsest => Fine));
                           elsif Fine < Images (H.Ref.Number).Coarsest then
                              Images (H.Ref.Number).Coarsest := Fine;
                           end if;
                        end;
                     end if;
                  end;
               end if;
               Result := (if Result = Success or else Tolerated (Result) then Success else Result);
            end;
         end if;
      end loop;
   end;
   Free (Found);
end Scan_Page;
