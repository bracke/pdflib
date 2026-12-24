with Ada.Strings.Unbounded;
with Pdflib.Diagnostics;
with Pdflib.Geometry;
with Pdflib.Internal.Page_Geometry;
with Pdflib.Internal.Page_Tree;
with Pdflib.Pages;

package body Pdflib.Internal.Destinations is

   use type Objects.Object_Kind;
   use type Navigation.Fit_Mode;
   use Ada.Strings.Unbounded;

   package Diag renames Pdflib.Diagnostics;
   package Nav renames Pdflib.Navigation;

   --  Raw bytes as Latin-1 characters.
   function To_Text (Bytes : Byte_Array) return String is
   begin
      return Text : String (1 .. Bytes'Length) do
         for K in Bytes'Range loop
            Text (K - Bytes'First + 1) := Character'Val (Bytes (K));
         end loop;
      end return;
   end To_Text;

   procedure Invalid (Walk : in out Resolver.Traversal; Target : in out Nav.Destination) is
   begin
      Walk.Op.Note (Diag.Destination_Invalid, Diag.Warning);
      Target.Valid := False;
      Target.Page := 0;
   end Invalid;

   --  An explicit destination array [page /Mode args...].
   procedure Read_Explicit
     (Walk   : in out Resolver.Traversal;
      View   : Document_View;
      List   : Objects.Object;
      Target : in out Nav.Destination;
      Result : out Status)
   is
      Page_Ref : constant Objects.Object := (if Objects.Length (List) >= 1 then Objects.Element (List, 1)
                                             else Objects.Null_Value);
      Mode     : Objects.Object;
      Values   : array (1 .. 4) of Nav.Optional_Number;
      Count    : Natural;
      Page     : Natural := 0;
      Expected : Natural;

      function Fit_Of (Name : String; Mode : out Nav.Fit_Mode; Arity : out Natural) return Boolean is
      begin
         Arity := 0;
         Mode := Nav.Fit;
         if Name = "XYZ" then
            Mode := Nav.XYZ;
            Arity := 3;
         elsif Name = "Fit" then
            Mode := Nav.Fit;
         elsif Name = "FitH" then
            Mode := Nav.Fit_H;
            Arity := 1;
         elsif Name = "FitV" then
            Mode := Nav.Fit_V;
            Arity := 1;
         elsif Name = "FitR" then
            Mode := Nav.Fit_R;
            Arity := 4;
         elsif Name = "FitB" then
            Mode := Nav.Fit_B;
         elsif Name = "FitBH" then
            Mode := Nav.Fit_BH;
            Arity := 1;
         elsif Name = "FitBV" then
            Mode := Nav.Fit_BV;
            Arity := 1;
         else
            return False;
         end if;
         return True;
      end Fit_Of;
      --  Sets Page from the first element: a page object reference (local destinations), or a
      --  0-based page number accepted with a warning.
      procedure Read_Page is
      begin
         if Objects.Kind (Page_Ref) = Objects.Reference_Object then
            Page := Page_Tree.Find (View.State.Pages, Objects.Reference_Value (Page_Ref));
         elsif Objects.Kind (Page_Ref) = Objects.Integer_Object
           and then Objects.Integer_Value (Page_Ref) in 0 .. Long_Long_Integer (Page_Tree.Count (View.State.Pages)) - 1
         then
            --  A page number is only defined for remote destinations; accepted
            --  as a 0-based index with a warning.
            Walk.Op.Note (Diag.Destination_Invalid, Diag.Warning);
            Page := Natural (Objects.Integer_Value (Page_Ref)) + 1;
         end if;
      end Read_Page;

      --  Reads the Count present operands into Values. Continue is False when Read_Explicit must return.
      procedure Read_Operands (Continue : out Boolean) is
      begin
         Continue := False;
         for K in 1 .. Expected loop
            if K <= Count then
               declare
                  Item : Objects.Object;
               begin
                  Walk.Direct (Objects.Element (List, K + 2), Item, Result);
                  if Result /= Success then
                     return;
                  end if;
                  if Objects.Is_Number (Item) then
                     if not Geometry.Is_Finite (Objects.Number_Value (Item))
                       or else abs Objects.Number_Value (Item) > Long_Float (Walk.Op.Profile.Page_Coordinate_Magnitude)
                     then
                        Invalid (Walk, Target);
                        return;
                     end if;
                     Values (K) := (True, Objects.Number_Value (Item));
                  elsif not Objects.Is_Null (Item) then
                     Invalid (Walk, Target);
                     return;
                  end if;
               end;
            end if;
         end loop;
         Continue := True;
      end Read_Operands;

      --  Assigns Values to the target fields of its fit mode. Continue is False when they are invalid.
      procedure Assign_Mode (Continue : out Boolean) is
      begin
         Continue := False;
         case Target.Mode is
            when Nav.XYZ =>
               Target.Left := Values (1);
               Target.Top := Values (2);
               Target.Zoom := Values (3);
               if Target.Zoom.Present and then Target.Zoom.Value < 0.0 then
                  Invalid (Walk, Target);
                  return;
               end if;
            when Nav.Fit_H | Nav.Fit_BH =>
               Target.Top := Values (1);
            when Nav.Fit_V | Nav.Fit_BV =>
               Target.Left := Values (1);
            when Nav.Fit_R =>
               Target.Left := Values (1);
               Target.Bottom := Values (2);
               Target.Right := Values (3);
               Target.Top := Values (4);
               if not (Values (1).Present and then Values (2).Present and then Values (3).Present
                       and then Values (4).Present)
               then
                  Invalid (Walk, Target);
                  return;
               end if;
            when Nav.Fit | Nav.Fit_B =>
               null;
         end case;
         Continue := True;
      end Assign_Mode;

      --  Takes the target page's geometry. Continue is False when Read_Explicit must return.
      procedure Read_Geometry (Continue : out Boolean) is
         Descriptor : Pages.Page_Descriptor;
         Before     : constant Diag.Diagnostic_List := Walk.Op.Messages.all;
      begin
         Continue := False;
         Page_Geometry.Describe (Walk, Page_Tree.Element (View.State.Pages, Page), Page, Descriptor, Result);
         if Result = Invalid_Document then
            --  The page itself is broken: the destination is not usable, and
            --  the query goes on. Its errors become one warning, so a
            --  successful query never carries an error.
            Walk.Op.Messages.all := Before;
            Walk.Op.Note (Diag.Page_Box_Invalid, Diag.Warning);
            Result := Success;
            Invalid (Walk, Target);
            return;
         elsif Result /= Success then
            return;
         end if;
         Target.To_Canonical := Descriptor.To_Canonical;
         Continue := True;
      end Read_Geometry;

      --  Sets the canonical point (XYZ) or box (FitR) of the destination.
      procedure Set_Canonical is
      begin
         if Target.Mode = Nav.XYZ and then Target.Left.Present and then Target.Top.Present then
            Target.Has_Point := True;
            Target.Point := Geometry.Apply (Target.To_Canonical, (Target.Left.Value, Target.Top.Value));
         elsif Target.Mode = Nav.Fit_R then
            declare
               P : constant Geometry.Point :=
                 Geometry.Apply (Target.To_Canonical, (Target.Left.Value, Target.Bottom.Value));
               Q : constant Geometry.Point :=
                 Geometry.Apply (Target.To_Canonical, (Target.Right.Value, Target.Top.Value));
            begin
               Target.Has_Box := True;
               Target.Box := Geometry.Normalize (P.X, P.Y, Q.X, Q.Y);
            end;
         end if;
      end Set_Canonical;

      Ok : Boolean;
   begin
      Result := Success;
      if Objects.Length (List) < 2 then
         Invalid (Walk, Target);
         return;
      end if;
      Read_Page;
      Walk.Direct (Objects.Element (List, 2), Mode, Result);
      if Result /= Success then
         return;
      end if;
      if Page = 0 or else Objects.Kind (Mode) /= Objects.Name_Object
        or else not Fit_Of (Objects.Name_Text (Mode), Target.Mode, Expected)
      then
         Invalid (Walk, Target);
         return;
      end if;
      --  Missing trailing operands are null; extra ones are malformed.
      Count := Objects.Length (List) - 2;
      if Count > Expected then
         Invalid (Walk, Target);
         return;
      end if;
      Read_Operands (Ok);
      if not Ok then
         return;
      end if;
      Assign_Mode (Ok);
      if not Ok then
         return;
      end if;
      Read_Geometry (Ok);
      if not Ok then
         return;
      end if;
      Target.Page := Page;
      Target.Valid := True;
      Set_Canonical;
   end Read_Explicit;

   procedure Read_Destination
     (Walk   : in out Resolver.Traversal;
      View   : Document_View;
      Value  : Objects.Object;
      Budget : in out Name_Trees.Entry_Budget;
      Target : out Navigation.Destination;
      Result : out Status)
   is
      Current  : Objects.Object;
      Found : Boolean := False;

      --  Looks Name up in the PDF 1.1 /Dests dictionary of the catalog.
      procedure Lookup_Dests (Name : String; Found_Value : in out Objects.Object) is
         Dests : Objects.Object;
      begin
         Walk.Direct (Objects.Get (View.State.Catalog, "Dests"), Dests, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Dests) = Objects.Dictionary_Object
           and then Objects.Has_Key (Dests, Name)
         then
            Found_Value := Objects.Get (Dests, Name);
            Found := True;
         end if;
      end Lookup_Dests;

      --  Looks Key up in the catalog's /Names /Dests name tree.
      procedure Lookup_Name_Tree (Key : Byte_Array; Found_Value : in out Objects.Object) is
         Names : Objects.Object;
      begin
         Walk.Direct (Objects.Get (View.State.Catalog, "Names"), Names, Result);
         if Result /= Success then
            return;
         end if;
         if Objects.Kind (Names) = Objects.Dictionary_Object and then Objects.Has_Key (Names, "Dests") then
            Name_Trees.Find_Name (Walk, Objects.Get (Names, "Dests"), Key, Budget, Found_Value, Found, Result);
         end if;
      end Lookup_Name_Tree;

      --  Replaces the name or string Current by the destination array it names. Continue is False
      --  when Read_Destination must return.
      procedure Resolve_Named (Continue : out Boolean) is
         Key    : constant Byte_Array :=
           (if Objects.Kind (Current) = Objects.String_Object then Objects.Bytes (Current)
            else [for C of Objects.Name_Text (Current) => Byte (Character'Pos (C))]);
         Found_Value : Objects.Object;
      begin
         Continue := False;
         Target.Name := To_Unbounded_String (To_Text (Key));
         if Objects.Kind (Current) = Objects.Name_Object then
            Lookup_Dests (Objects.Name_Text (Current), Found_Value);
            if Result /= Success then
               return;
            end if;
         end if;
         if not Found then
            Lookup_Name_Tree (Key, Found_Value);
            if Result /= Success then
               return;
            end if;
         end if;
         if not Found then
            Invalid (Walk, Target);
            return;
         end if;
         Walk.Direct (Found_Value, Current, Result);
         if Result /= Success then
            return;
         end if;
         --  A named value is an array or a dictionary whose /D is one.
         if Objects.Kind (Current) = Objects.Dictionary_Object then
            Walk.Direct (Objects.Get (Current, "D"), Current, Result);
            if Result /= Success then
               return;
            end if;
         end if;
         if Objects.Kind (Current) /= Objects.Array_Object then
            Invalid (Walk, Target);
            return;
         end if;
         Continue := True;
      end Resolve_Named;

      Ok : Boolean;
   begin
      Target := (others => <>);
      Name_Trees.Count_Entry (Walk, Budget, Result);
      if Result = Success then
         Walk.Direct (Value, Current, Result);
      end if;
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Current) in Objects.Name_Object | Objects.String_Object then
         Target.Named := True;
         Resolve_Named (Ok);
         if not Ok then
            return;
         end if;
      elsif Objects.Kind (Current) = Objects.Dictionary_Object then
         Walk.Direct (Objects.Get (Current, "D"), Current, Result);
         if Result /= Success then
            return;
         end if;
      end if;
      if Objects.Kind (Current) /= Objects.Array_Object then
         Invalid (Walk, Target);
         return;
      end if;
      Read_Explicit (Walk, View, Current, Target, Result);
   end Read_Destination;

   procedure Read_Action
     (Walk   : in out Resolver.Traversal;
      View   : Document_View;
      Value  : Objects.Object;
      Budget : in out Name_Trees.Entry_Budget;
      Target : out Navigation.Link_Target;
      Result : out Status)
   is
      Action : Objects.Object;
      Kind   : Objects.Object;
   begin
      Target := (others => <>);
      Walk.Direct (Value, Action, Result);
      if Result /= Success or else Objects.Is_Null (Action) then
         return;
      end if;
      if Objects.Kind (Action) = Objects.Array_Object then
         Target.Kind := Nav.Internal_Destination;   --  /OpenAction may be a destination
         Read_Destination (Walk, View, Action, Budget, Target.Destination, Result);
         return;
      end if;
      if Objects.Kind (Action) /= Objects.Dictionary_Object then
         Walk.Op.Note (Diag.Destination_Invalid, Diag.Warning);
         return;
      end if;
      Walk.Direct (Objects.Get (Action, "S"), Kind, Result);
      if Result /= Success then
         return;
      end if;
      if Objects.Kind (Kind) /= Objects.Name_Object then
         Walk.Op.Note (Diag.Destination_Invalid, Diag.Warning);
         return;
      end if;
      if Objects.Name_Text (Kind) = "GoTo" then
         Target.Kind := Nav.Internal_Destination;
         Read_Destination (Walk, View, Objects.Get (Action, "D"), Budget, Target.Destination, Result);
      elsif Objects.Name_Text (Kind) = "URI" then
         declare
            URI : Objects.Object;
         begin
            Walk.Direct (Objects.Get (Action, "URI"), URI, Result);
            if Result /= Success then
               return;
            end if;
            if Objects.Kind (URI) /= Objects.String_Object then
               Walk.Op.Note (Diag.Destination_Invalid, Diag.Warning);
               return;
            end if;
            Target.Kind := Nav.External_URI;
            Target.URI := To_Unbounded_String (To_Text (Objects.Bytes (URI)));
            Target.URI_Is_ASCII := (for all B of Objects.Bytes (URI) => B in 16#20# .. 16#7E#);
         end;
      else
         --  Every other action is recognized and never performed.
         Target.Kind := Nav.Ignored_Action;
         Target.Action := To_Unbounded_String (Objects.Name_Text (Kind));
         Walk.Op.Note (Diag.Active_Content_Present, Diag.Warning);
         Walk.Op.Messages.Flag (Diag.Active_Content_Ignored);
      end if;
   end Read_Action;

   procedure Read_Target
     (Walk   : in out Resolver.Traversal;
      View   : Document_View;
      Dict   : Objects.Object;
      Budget : in out Name_Trees.Entry_Budget;
      Target : out Navigation.Link_Target;
      Result : out Status)
   is
   begin
      Target := (others => <>);
      Result := Success;
      if Objects.Has_Key (Dict, "Dest") then
         Target.Kind := Nav.Internal_Destination;
         Read_Destination (Walk, View, Objects.Get (Dict, "Dest"), Budget, Target.Destination, Result);
      elsif Objects.Has_Key (Dict, "A") then
         Read_Action (Walk, View, Objects.Get (Dict, "A"), Budget, Target, Result);
      end if;
   end Read_Target;

end Pdflib.Internal.Destinations;
