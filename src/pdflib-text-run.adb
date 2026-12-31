separate (Pdflib.Text)
procedure Run
  (List       : Display_Lists.Display_List;
   Use_Region : Boolean;
   Region     : Geometry.Rectangle;
   Mode       : Selection_Mode;
   Target     : in out Extracted_Text;
   Messages   : out Diagnostics.Diagnostic_List;
   Result     : out Status;
   Options    : Extraction_Options;
   Cancel     : Cancellation.Token_Access)
is
   Data     : DD.Snapshot renames DD.Get (List).all;
   Op       : Internal.Budgets.Operation;
   Cap      : Natural;
   Items    : Item_Vectors.Vector;
   Members  : Natural_Vectors.Vector;   --  cluster indices, grouped by item
   Texts    : Natural_Vectors.Vector;   --  item texts
   Order    : Natural_Vectors.Vector;   --  items in output order
   Breaks   : Natural_Vectors.Vector;   --  per Order position: 0 none, 1 space, 2 line break before it
   Reserved : Byte_Count := 0;
   Unmapped_Seen, Invalid_Seen : Boolean := False;

   procedure Fail (Id : Diag.Code; Value : Status) is
   begin
      Op.Fail (Id, Value, Result);
   end Fail;

   --  The conditions of usage-dependent optional content that hold for Options (SPECIFICATION D34).
   Shown : Internal.Optional_Content_States.Flags_Access;

   function Eligible (C : DD.Cluster) return Boolean is
     (not C.In_Program and then not C.Hidden and then Internal.Optional_Content_States.Is_Shown (Shown, C.Condition)
      and then (C.Visible or else Options.Include_Invisible));

   function Selected (C : DD.Cluster) return Boolean is
     (not Use_Region
      or else (case Mode is
                  when Intersecting => Intersects (Box_Of (C), Region),
                  when Center_Inside => Center_In (Box_Of (C), Region)));

   procedure Charge (Units : Byte_Count) is
   begin
      Op.Charge (Units, Result);
   end Charge;

   --  Spans: whether any glyph is eligible, and selected.
   Span_Glyphs   : array (1 .. Natural (Data.Spans.Length)) of Natural := [others => 0];
   Span_Selected : array (1 .. Natural (Data.Spans.Length)) of Boolean := [others => False];

   procedure Add_Text_Only (S : Positive) is
      Sp : constant DD.Span := Data.Spans (S);
      It : Item := (Geometric => False, Text_First => Natural (Texts.Length) + 1, Text_Count => Sp.Text_Count,
                    Members_First => Natural (Members.Length) + 1, others => <>);
   begin
      for K in 0 .. Sp.Text_Count - 1 loop
         Texts.Append (Data.Scalars (Sp.Text_First + K));
      end loop;
      It.Invalid := not Sp.Valid;
      It.Faulty := not Sp.Valid;
      --  It follows the last geometric item before it.
      for K in reverse 1 .. Natural (Items.Length) loop
         if Items (K).Geometric then
            It.Anchor := K;
            exit;
         end if;
      end loop;
      Items.Append (It);
   end Add_Text_Only;

   procedure Build_Items is separate;

   function Gap_Kind (A, B : Item) return Natural is
      S : constant Long_Float := Long_Float'Max (A.Size, B.Size);
   begin
      if A.Key /= B.Key or else abs (B.V - A.V) > Line_Break_Shift * S then
         return 2;
      elsif B.U0 - A.U1 > Space_Gap * S or else B.U0 < A.U0 - S then
         return 1;
      else
         return 0;
      end if;
   end Gap_Kind;

   --  Source order: the items as shown, separators from their geometry.
   procedure Source_Layout is
      Previous : Natural := 0;
   begin
      for K in 1 .. Natural (Items.Length) loop
         Order.Append (K);
         if Items (K).Geometric and then Previous /= 0 then
            Breaks.Append (Gap_Kind (Items (Previous), Items (K)));
         else
            Breaks.Append (0);
         end if;
         if Items (K).Geometric then
            Previous := K;
         end if;
      end loop;
   end Source_Layout;

   --  Reading order: directions, lines, segments, blocks.
   procedure Reading_Layout is separate;

   --  The text source of a cluster.
   function Source_Of (C : DD.Cluster) return Mapping_Source is
     (if C.Span /= 0 then Actual_Text
      else (case C.Source is
               when DD.From_To_Unicode => To_Unicode,
               when DD.From_Unicode_Encoding => Unicode_Encoding,
               when DD.From_Collection => Collection_Map,
               when DD.From_Glyph_Name => Glyph_Name,
               when DD.From_Font_Cmap => Font_Cmap,
               when DD.No_Text => Unmapped,
               when DD.Invalid_Text => Invalid_Mapping));

   --  Writes the result.
   procedure Emit is
      Line_Start : Positive := 1;
      Line_Bounds : Geometry.Rectangle := ((0.0, 0.0), (0.0, 0.0));
      Line_Dir : Geometry.Point := (1.0, 0.0);
      Line_Has : Boolean := False;

      procedure Put (Ch : Natural; Owner : Natural; Inserted : Boolean) is
      begin
         if Natural (Target.Characters.Length) >= Cap then
            Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
            return;
         end if;
         Target.Characters.Append (Wide_Wide_Character'Val (Ch));
         Target.Owners.Append (Owner);
         Target.Inserted.Append (if Inserted then 1 else 0);
      end Put;

      function Last_Is_White return Boolean is
        (not Target.Characters.Is_Empty
         and then Is_White (Wide_Wide_Character'Pos (Target.Characters.Last_Element)));

      procedure Close_Line is
      begin
         if Line_Has then
            Target.Lines.Append (Text_Line'(Text_First => Line_Start,
                                  Text_Last  => Natural (Target.Characters.Length),
                                  Bounds     => Line_Bounds,
                                  Direction  => Line_Dir));
         end if;
         Line_Has := False;
      end Close_Line;

      --  The separator before an item (Kind 1 a space, 2 a line break) whose text begins with white
      --  space when Leads_White.
      procedure Separate_Item (Kind : Natural; Leads_White : Boolean) is
      begin
         if Kind = 2 then
            Close_Line;
            if Options.Insert_Line_Breaks then
               if Target.Characters.Is_Empty
                 or else Wide_Wide_Character'Pos (Target.Characters.Last_Element) /= Line_Feed
               then
                  Put (Line_Feed, 0, True);
               end if;
            elsif Options.Insert_Spaces and then not Last_Is_White and then not Leads_White then
               Put (Space, 0, True);
            end if;
            Line_Start := Natural (Target.Characters.Length) + 1;
         elsif Kind = 1 and then Options.Insert_Spaces and then not Last_Is_White and then not Leads_White then
            Put (Space, 0, True);
         end if;
      end Separate_Item;

      --  The item's clusters, owning its text from First_Char.
      procedure Add_Clusters (It : Item; First_Char : Positive) is
      begin
         for J in 0 .. It.Members_Count - 1 loop
            declare
               Index : constant Positive := Members (It.Members_First + J);
               C     : constant DD.Cluster := Data.Clusters (Index);
               Q     : constant Quad := Box_Of (C);
            begin
               Target.Clusters.Append
                 (Text_Cluster'(Text_First        => First_Char,
                   Text_Last         => First_Char + It.Text_Count - 1,
                   Source_Index      => Index,
                   Code              => C.Code,
                   Code_Length       => C.Code_Length,
                   Font              => C.Font,
                   Glyph             => C.Glyph,
                   Box               => Q,
                   Baseline_Start    => Apply (C.Placement, 0.0, 0.0),
                   Baseline_End      => Apply (C.Placement, C.Width, 0.0),
                   Advance           => C.Advance,
                   Ink               => C.Ink,
                   Has_Ink           => C.Has_Ink,
                   Visible           => C.Visible,
                   Vertical          => C.Vertical,
                   Right_To_Left     => It.Reversed,
                   Source            => Source_Of (C),
                   Marked_Content_Id => C.Marked_Id,
                   Run               => C.Run));
            end;
         end loop;
      end Add_Clusters;

      --  The item's text and clusters.
      procedure Put_Item (It : Item) is
         First_Char   : constant Positive := Natural (Target.Characters.Length) + 1;
         First_Member : constant Positive := Natural (Target.Clusters.Length) + 1;
      begin
         for J in 0 .. It.Text_Count - 1 loop
            Put (Texts (It.Text_First + J), (if It.Members_Count > 0 then First_Member else 0), False);
            exit when Result /= Success;
         end loop;
         if Result /= Success then
            return;
         end if;
         Add_Clusters (It, First_Char);
      end Put_Item;

      --  The line's bounds and direction, and the faults seen, after the item.
      procedure Note_Item (It : Item) is
      begin
         if It.Geometric then
            if not Line_Has then
               Line_Bounds := It.Bounds;
               Line_Dir := It.Dir;
               Line_Has := True;
            else
               Line_Bounds := Union (Line_Bounds, It.Bounds);
            end if;
         end if;
         if It.Faulty then
            if It.Invalid then
               Invalid_Seen := True;
            else
               Unmapped_Seen := True;
            end if;
         end if;
      end Note_Item;
   begin
      for P in 1 .. Natural (Order.Length) loop
         declare
            It    : constant Item := Items (Order (P));
            Kind  : constant Natural := Breaks (P);
            Leads_White : constant Boolean := It.Text_Count > 0 and then Is_White (Texts (It.Text_First));
         begin
            Separate_Item (Kind, Leads_White);
            exit when Result /= Success;
            if Target.Characters.Is_Empty and then not Line_Has then
               Line_Start := 1;
            end if;
            Put_Item (It);
            exit when Result /= Success;
            Note_Item (It);
         end;
      end loop;
      if Result = Success then
         Close_Line;
      end if;
   end Emit;

   --  Words: runs of non-white-space characters within each line.
   procedure Find_Words is
   begin
      for L of Target.Lines loop
         declare
            K : Natural := L.Text_First;
         begin
            while K <= L.Text_Last loop
               if Is_White (Wide_Wide_Character'Pos (Target.Characters (K))) then
                  K := K + 1;
               else
                  declare
                     First  : constant Positive := K;
                     Bounds : Geometry.Rectangle := ((0.0, 0.0), (0.0, 0.0));
                     Has    : Boolean := False;
                  begin
                     while K <= L.Text_Last and then not Is_White (Wide_Wide_Character'Pos (Target.Characters (K)))
                     loop
                        declare
                           Owner : constant Natural := Target.Owners (K);
                        begin
                           if Owner /= 0 and then (K = First or else Target.Owners (K - 1) /= Owner) then
                              --  Every cluster of the owner's group.
                              declare
                                 J : Natural := Owner;
                              begin
                                 while J <= Natural (Target.Clusters.Length)
                                   and then Target.Clusters (J).Text_First = Target.Clusters (Owner).Text_First
                                 loop
                                    declare
                                       B : constant Geometry.Rectangle := Bounds_Of (Target.Clusters (J).Box);
                                    begin
                                       Bounds := (if Has then Union (Bounds, B) else B);
                                       Has := True;
                                    end;
                                    J := J + 1;
                                 end loop;
                              end;
                           end if;
                        end;
                        K := K + 1;
                     end loop;
                     Target.Words.Append (Text_Word'(Text_First => First, Text_Last => K - 1, Bounds => Bounds));
                  end;
               end if;
            end loop;
         end;
      end loop;
   end Find_Words;

   --  Accounts the result's storage to its pool.
   procedure Account is
      Bytes  : constant Byte_Count :=
        Character_Bytes * Byte_Count (Target.Characters.Length)
        + Cluster_Bytes * Byte_Count (Target.Clusters.Length)
        + Line_Bytes * Byte_Count (Target.Lines.Length + Target.Words.Length);
   begin
      Target.Pool.Bind (Data.Session, Data.Profile.Total_Live_Bytes);
      Target.Pool.Reserve (Bytes, Result);
      if Result /= Success then
         Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
      end if;
   end Account;

   --  Whether the text is complete, with the warnings of what is not.
   procedure Report_Completeness is
   begin
      Target.Complete := Data.Text_Complete and then not Unmapped_Seen and then not Invalid_Seen;
      if not Data.Text_Complete or else Unmapped_Seen then
         Op.Note (Diag.Text_Unmapped, Diag.Warning);
         Op.Messages.Flag (Diag.Unmapped_Text);
      end if;
      if Invalid_Seen then
         Op.Note (Diag.Text_Invalid_Unicode, Diag.Warning);
         Op.Messages.Flag (Diag.Unmapped_Text);
      end if;
   end Report_Completeness;

   --  The layout of the items in the requested order.
   procedure Layout is
   begin
      if Options.Order = Source_Order then
         Source_Layout;
      else
         Reading_Layout;
      end if;
   end Layout;
   --  Decides the conditions of optional content for the options' usage settings (zoom 0.0: 1.0).
   procedure Decide_Conditions is
      Settings : Pdflib.Optional_Content.Usage_Settings := Options.Optional_Content;
   begin
      if Settings.Zoom = 0.0 then
         Settings.Zoom := 1.0;
      end if;
      Op.Reserve_Work (Internal.Optional_Content_States.Work_Bytes (Data.Layers), Result);
      if Result /= Success then
         Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded);
         return;
      end if;
      Internal.Optional_Content_States.Evaluate
        (Data.Layers, Settings,
         Internal.Optional_Content_States.Event_Of (Settings.Event, Data.Built_Event), Shown);
   end Decide_Conditions;
begin
   Clear (Target);
   Messages.Clear;
   if not Options.Optional_Content.Zoom'Valid or else Options.Optional_Content.Zoom < 0.0 then
      Messages.Add (Diag.Invalid_Argument_Value, Diag.Error);
      Result := Invalid_Argument;
      return;
   end if;
   Op.Start (Data.Session, Data.Profile, Cancel, Result => Result);
   if Result /= Success then
      Messages := Op.Messages.all;
      return;
   end if;
   Op.Set_Page (Data.Page_Index);
   Result := Op.Poll;   --  a token cancelled before the call is honoured at once
   if Result /= Success then
      Messages := Op.Messages.all;
      return;
   end if;
   Cap := Natural (Data.Profile.Extracted_Characters);
   if Options.Max_Characters > 0 then
      Cap := Natural'Min (Cap, Options.Max_Characters);
   end if;
   Decide_Conditions;
   if Result = Success then
      Build_Items;
      Internal.Optional_Content_States.Free (Shown);
      Op.Release_Work (Internal.Optional_Content_States.Work_Bytes (Data.Layers));
   end if;
   if Result = Success then
      Layout;
   end if;
   if Result = Success then
      Charge (Byte_Count (Texts.Length) + Byte_Count (Order.Length) + 1);
   end if;
   if Result = Success then
      Emit;
   end if;
   if Result = Success then
      Find_Words;
      Charge (Byte_Count (Target.Characters.Length) + 1);
   end if;
   if Reserved > 0 then
      Op.Release_Work (Reserved);
   end if;
   if Result = Success then
      Account;
   end if;
   if Result /= Success then
      Clear (Target);
      Messages := Op.Messages.all;
      return;
   end if;
   Report_Completeness;
   Result := (if Target.Complete then Success else Incomplete_Text);
   Messages := Op.Messages.all;
end Run;
