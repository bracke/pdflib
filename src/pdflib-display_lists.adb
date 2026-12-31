with Pdflib.Internal.Display_Data;
with Ada.Strings.Unbounded;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Content;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Image_Cache;
with Pdflib.Internal.Images;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Optional_Content;
with Pdflib.Internal.Optional_Content_States;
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
      Cancel   : Cancellation.Token_Access := null;
      Intent   : Render_Intent := View;
      Annotations : Boolean := True;
      Image_Resolution : Long_Float := 0.0;
      Use_Output_Intent : Boolean := True;
      Pictures : Boolean := True;
      Layers   : Optional_Content.Layer_Choices := Optional_Content.No_Layer_Choices)
   is
      State      : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Descriptor : Pages.Page_Descriptor;
      Op         : aliased Internal.Budgets.Operation;
      Snapshot   : DD.Snapshot_Access;
      Complete   : Boolean;
   begin
      Clear (List);
      Messages.Clear;
      if Page > Pages.Count (Doc) or else not Image_Resolution'Valid or else Image_Resolution < 0.0 then
         Result := Invalid_Argument;
         return;
      end if;
      Pages.Get (Doc, Page, Descriptor, Messages, Result);
      if Result /= Success then
         return;
      end if;
      Internal.Document_State.Begin_Query (State, Op, Cancel, Result, Page => Page);
      if Result /= Success then
         Messages := Op.Messages.all;
         return;
      end if;
      Op.Messages.Append (Messages);
      declare
         Entry_Value : constant Internal.Page_Tree.Page_Entry := Internal.Page_Tree.Element (State.Pages, Page);

         --  Compiles the page into a new snapshot Into.
         procedure Compile (Into : out DD.Snapshot_Access; Keep_Tints : Boolean; Done : out Boolean;
                            Outcome : out Status) is
            Walk : Internal.Resolver.Traversal (State.Store'Access, Op'Access);
         begin
            Into := DD.Create;
            Into.Pool.Bind (State.Session, State.Settings.Document_Live_Bytes);
            Internal.Content.Compile_Page
              (Walk, Entry_Value.Dictionary, Entry_Value.Resources, Descriptor.To_Canonical,
               (if Mode = Strict then Internal.Content.Strict else Internal.Content.Best_Effort),
               State.Catalog,
               (if Intent = View then Internal.Optional_Content.View else Internal.Optional_Content.Print),
               Annotations, Descriptor.Rotation /= 0, State.Images'Access, State.Fonts.Get,
               Into.all, Done, Outcome, Image_Resolution,
               (if Use_Output_Intent and then Pictures then State.Output_Intent'Access else null), Keep_Tints,
               Pictures => Pictures, Layers => Layers);
         end Compile;

         Before : Diagnostics.Diagnostic_List;
      begin
         --  Additional actions are recognized and never run.
         if Internal.Objects.Has_Key (Entry_Value.Dictionary, "AA") then
            Op.Note (Diagnostics.Active_Content_Present, Diagnostics.Warning);
            Op.Messages.Flag (Diagnostics.Active_Content_Ignored);
         end if;
         Before := Op.Messages.all;
         Compile (Snapshot, False, Complete, Result);
         if Result = Success and then (DD.Uses_Plates (Snapshot.all, True) or else Snapshot.CMYK_Groups)
           and then Snapshot.Wants_Tints
         then
            --  The page overprints and draws images whose components mark plates: compile it
            --  again with their tint planes (SPECIFICATION D33). Should that fail on a limit,
            --  the first list, whose images paint process complements, is kept.
            declare
               First_Messages : constant Diagnostics.Diagnostic_List := Op.Messages.all;
               Again          : DD.Snapshot_Access;
               Again_Complete : Boolean;
               Again_Result   : Status;
            begin
               Op.Messages.all := Before;
               Compile (Again, True, Again_Complete, Again_Result);
               if Again_Result = Success then
                  DD.Free (Snapshot);
                  Snapshot := Again;
                  Complete := Again_Complete;
               else
                  DD.Free (Again);
                  if Again_Result = Cancelled then
                     Result := Cancelled;
                  else
                     Op.Messages.all := First_Messages;
                  end if;
               end if;
            end;
         end if;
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
      Snapshot.Session := State.Session;
      Snapshot.Profile := State.Settings;
      DD.Set (List, Snapshot);
      Result := (if Complete then Success else Incomplete_Rendering);
   end Build;

   procedure Clear (List : in out Display_List) is
   begin
      DD.Clear (List);
   end Clear;

   function Data (List : Display_List) return DD.Snapshot_Access is (DD.Get (List));

   function Is_Built (List : Display_List) return Boolean is (DD.Get (List) /= null);

   function Is_Shown
     (List     : Display_List;
      Item     : DC.Command;
      Settings : Optional_Content.Usage_Settings := Optional_Content.Default_Settings) return Boolean
   is
      package States renames Internal.Optional_Content_States;
      Data  : constant DD.Snapshot_Access := DD.Get (List);
      Used  : Optional_Content.Usage_Settings := Settings;
      Shown : States.Flags_Access;
   begin
      if Item.Visibility = 0 then
         return True;
      end if;
      if Used.Zoom = 0.0 then
         Used.Zoom := 1.0;
      end if;
      States.Evaluate (Data.Layers, Used, States.Event_Of (Used.Event, Data.Built_Event), Shown);
      return Answer : constant Boolean := States.Is_Shown (Shown, Item.Visibility) do
         States.Free (Shown);
      end return;
   end Is_Shown;

   function Is_Complete (List : Display_List) return Boolean is (Data (List).Complete);

   function Page_Index (List : Display_List) return Positive is (Data (List).Page_Index);

   function Page_Width (List : Display_List) return Long_Float is (Data (List).Page_Width);

   function Page_Height (List : Display_List) return Long_Float is (Data (List).Page_Height);

   function Length (List : Display_List) return Natural is (Natural (Data (List).Commands.Length));

   function Element (List : Display_List; Index : Positive) return DC.Command is (Data (List).Commands (Index));

   function Segments (List : Display_List; Path : DC.Item_Range) return Segment_Array is
      Result : Segment_Array (1 .. Path.Count);
   begin
      for K in Result'Range loop
         Result (K) := Data (List).Segments (Path.First + K - 1);
      end loop;
      return Result;
   end Segments;

   function Dash_Lengths (List : Display_List; Dash : DC.Item_Range) return Length_Array is
      Result : Length_Array (1 .. Dash.Count);
   begin
      for K in Result'Range loop
         Result (K) := Data (List).Dashes (Dash.First + K - 1);
      end loop;
      return Result;
   end Dash_Lengths;

   function Text_Bytes (List : Display_List; Bytes : DC.Item_Range) return Byte_Array is
      Result : Byte_Array (1 .. Bytes.Count);
   begin
      for K in Result'Range loop
         Result (K) := Data (List).Bytes (Bytes.First + K - 1);
      end loop;
      return Result;
   end Text_Bytes;

   function Name (List : Display_List; Name : DC.Name_Id) return String is
     (if Name = DC.No_Name then "" else Ada.Strings.Unbounded.To_String (Data (List).Names (Positive (Name))));

   function Font_Count (List : Display_List) return Natural is (Natural (Data (List).Fonts.Length));

   function Font_Name (List : Display_List; Font : Positive) return String is
     (Ada.Strings.Unbounded.To_String (Data (List).Fonts (Font).Name));

   function Style (List : Display_List; Font : Positive) return Font_Style is
      Item : constant DD.Font_Style := Data (List).Fonts (Font);
   begin
      return (Bold => Item.Bold, Italic => Item.Italic, Serif => Item.Serif, Fixed_Pitch => Item.Fixed_Pitch);
   end Style;

   function Image_Count (List : Display_List) return Natural is (Natural (Data (List).Images.Length));

   function Image (List : Display_List; Image : Positive) return Image_Info is
      use type Pdflib.Internal.Byte_Array_Access;
      Item : constant Pdflib.Internal.Images.Image_Access :=
        Pdflib.Internal.Image_Cache.Get (Data (List).Images (Image));
   begin
      return (Width => Item.Width, Height => Item.Height, Stencil => Item.Stencil,
              Has_Alpha => (not Item.Stencil and then Item.Alpha /= null) or else Item.Mask /= null,
              Interpolate => Item.Interpolate, Reduced => Item.Reduced);
   end Image;

   procedure Visit (List : Display_List; Self : in out Visitor'Class) is
   begin
      for Index in 1 .. Length (List) loop
         Self.Visit_Command (List, Index, Data (List).Commands (Index));
      end loop;
   end Visit;

   overriding procedure Finalize (List : in out Display_List) is
   begin
      Clear (List);
   end Finalize;

end Pdflib.Display_Lists;
