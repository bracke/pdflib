with Pdflib.Internal.Display_Data;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Unicode;
with Pdflib.Internal.Word_Breaks;
with Pdflib.Limits;
with Pdflib.Pages;

package body Pdflib.Search is

   package DD renames Pdflib.Internal.Display_Data;
   package Diag renames Pdflib.Diagnostics;
   package UC renames Pdflib.Internal.Unicode;
   package WB renames Pdflib.Internal.Word_Breaks;

   --  Bytes accounted per stored item.
   Match_Bytes : constant Byte_Count := 64;
   Part_Bytes  : constant Byte_Count := 80;   --  a quad and a cluster index
   Char_Bytes  : constant Byte_Count := 4;
   Unit_Bytes  : constant Byte_Count := 16;   --  a normalized scalar with its origin

   overriding procedure Finalize (Item : in out Search_Result) is
   begin
      Clear (Item);
   end Finalize;

   procedure Clear (Item : in out Search_Result) is
   begin
      Item.Matches.Clear;
      Item.Characters.Clear;
      Item.Quads.Clear;
      Item.Clusters.Clear;
      Item.Cut := False;
      Item.Resume := From_Start;
      Item.Complete := True;
      Item.Pool.Release_All;
   end Clear;

   function Match_Count (Item : Search_Result) return Natural is (Natural (Item.Matches.Length));

   function Get (Item : Search_Result; Index : Positive) return Match is (Item.Matches (Index).Value);

   function Matched_Text (Item : Search_Result; Index : Positive) return Wide_Wide_String is
      M : constant Match_Record := Item.Matches (Index);
   begin
      return Result : Wide_Wide_String (1 .. M.Chars_Count) do
         for K in Result'Range loop
            Result (K) := Item.Characters (M.Chars_First + K - 1);
         end loop;
      end return;
   end Matched_Text;

   function Quad_Count (Item : Search_Result; Index : Positive) return Natural is (Item.Matches (Index).Parts_Count);

   function Quad (Item : Search_Result; Index, Part : Positive) return Text.Quad is
     (Item.Quads (Item.Matches (Index).Parts_First + Part - 1));

   function Cluster_Index (Item : Search_Result; Index, Part : Positive) return Positive is
     (Item.Clusters (Item.Matches (Index).Parts_First + Part - 1));

   function Truncated (Item : Search_Result) return Boolean is (Item.Cut);

   function Next (Item : Search_Result) return Search_Cursor is (Item.Resume);

   function Is_Complete (Item : Search_Result) return Boolean is (Item.Complete);

   ---------------------------------------------------------------------------

   function Transform_Of (Options : Search_Options) return UC.Transform is
     ((Fold => Options.Case_Fold, NFC => Options.Normalize_NFC, Whitespace => Options.Normalize_Whitespace,
       NFKC => Options.Normalize_NFKC, Turkic => Options.Turkic_Folding, Decompose_Only => False));

   type Natural_Array is array (Positive range <>) of Natural;

   --  A prepared query: its normalized scalars and KMP failure function.
   type Pattern (Length : Natural) is record
      Values  : Natural_Array (1 .. Length);
      Failure : Natural_Array (1 .. Length);
   end record;

   function Prepare (Units : UC.Unit_Vectors.Vector) return Pattern is
      N : constant Natural := Natural (Units.Length);
   begin
      return P : Pattern (N) do
         for K in 1 .. N loop
            P.Values (K) := Units (K).Value;
         end loop;
         if N > 0 then
            P.Failure (1) := 0;
            declare
               Q : Natural := 0;
            begin
               for K in 2 .. N loop
                  while Q > 0 and then P.Values (Q + 1) /= P.Values (K) loop
                     Q := P.Failure (Q);
                  end loop;
                  if P.Values (Q + 1) = P.Values (K) then
                     Q := Q + 1;
                  end if;
                  P.Failure (K) := Q;
               end loop;
            end;
         end if;
      end return;
   end Prepare;

   --  The last index of the word boundaries of a page text of Length characters (0 without Whole_Word).
   function Boundary_Count (Options : Search_Options; Length : Natural) return Natural is
     (if Options.Whole_Word then Length else 0);

   --  Whether unit J of Units comes from none of the source characters F .. L.
   function Outside (Units : UC.Unit_Vectors.Vector; J : Natural; F, L : Positive) return Boolean is
     (J = 0 or else J > Natural (Units.Length) or else Units (J).Last < F or else Units (J).First > L);

   --  Whether the match of Units S .. K, covering the source characters F .. L of a text whose first index
   --  is First and whose word boundaries are Breaks, is a whole-word match: it starts and ends at word
   --  boundaries and covers its source characters wholly (no unit next to it comes from them).
   function On_Boundaries
     (Breaks : WB.Boundary_Array; First : Positive; Units : UC.Unit_Vectors.Vector; S, K : Positive;
      F, L : Positive) return Boolean
   is (Breaks (F - First) and then Breaks (L - First + 1) and then Outside (Units, S - 1, F, L)
       and then Outside (Units, K + 1, F, L));

   --  Whether the match satisfies the whole-word option (see On_Boundaries).
   function Whole_Enough
     (Options : Search_Options; Breaks : WB.Boundary_Array; First : Positive; Units : UC.Unit_Vectors.Vector;
      S, K : Positive; F, L : Positive) return Boolean
   is (not Options.Whole_Word or else On_Boundaries (Breaks, First, Units, S, K, F, L));

   --  With Whole_Word, computes the word boundaries of Source into Breaks, charged as normalization is;
   --  on failure releases Work.
   procedure Segment
     (Op : in out Internal.Budgets.Operation; Options : Search_Options; Source : Wide_Wide_String;
      Breaks : out WB.Boundary_Array; Work : Byte_Count; Result : out Status)
   is
   begin
      Breaks := [others => False];
      Result := Success;
      if Options.Whole_Word then
         Op.Charge (Byte_Count (Source'Length) / 16 + 1, Result);
         if Result = Success then
            WB.Find_Boundaries (Source, Breaks);
         else
            Op.Release_Work (Work);
         end if;
      end if;
   end Segment;

   --  Searches one page's extracted text, appending to Target.
   --  Room: matches still allowed. Cut: a further match exists past Room.
   --  Last: the last recorded match's last character (for the cursor).
   procedure Search_Page
     (Op      : in out Internal.Budgets.Operation;
      Page    : Positive;
      Content : Text.Extracted_Text;
      P       : Pattern;
      Options : Search_Options;
      After   : Natural;
      Room    : in out Natural;
      Target  : in out Search_Result;
      Cut     : out Boolean;
      Last    : out Natural;
      Result  : out Status)
   is
      Source  : constant Wide_Wide_String := Text.Text (Content);
      Units   : UC.Unit_Vectors.Vector;
      Work    : Byte_Count;

      --  Clusters with text, in text order (Text_First nondecreasing).
      Count   : constant Natural := Text.Cluster_Count (Content);
      Firsts  : Natural_Array (1 .. Count);
      Lasts   : Natural_Array (1 .. Count);
      Indexes : Natural_Array (1 .. Count);
      With_Text : Natural := 0;
      Ordered : Boolean := True;

      procedure Record_Match (F, L : Positive) is
         M : Match_Record;
      begin
         M.Value := (Page => Page, Text_First => F, Text_Last => L);
         M.Chars_First := Natural (Target.Characters.Length) + 1;
         M.Chars_Count := L - F + 1;
         for K in F .. L loop
            Target.Characters.Append (Source (K));
         end loop;
         M.Parts_First := Natural (Target.Quads.Length) + 1;
         if Ordered then
            --  The first cluster ending at or after F, then on while beginning at or before L.
            declare
               Low  : Positive := 1;
               High : Natural := With_Text;
            begin
               while Low <= High loop
                  declare
                     Mid : constant Positive := Low + (High - Low) / 2;
                  begin
                     if Lasts (Mid) < F then
                        Low := Mid + 1;
                     else
                        High := Mid - 1;
                     end if;
                  end;
               end loop;
               for K in Low .. With_Text loop
                  exit when Firsts (K) > L;
                  Target.Quads.Append (Text.Cluster (Content, Indexes (K)).Box);
                  Target.Clusters.Append (Indexes (K));
                  M.Parts_Count := M.Parts_Count + 1;
               end loop;
            end;
         else
            for K in 1 .. With_Text loop
               if Firsts (K) <= L and then Lasts (K) >= F then
                  Target.Quads.Append (Text.Cluster (Content, Indexes (K)).Box);
                  Target.Clusters.Append (Indexes (K));
                  M.Parts_Count := M.Parts_Count + 1;
               end if;
            end loop;
         end if;
         Target.Matches.Append (M);
      end Record_Match;

      --  Collects the clusters with text into Firsts, Lasts and Indexes; Ordered tells whether they are in
      --  text order.
      procedure Collect_Clusters is
      begin
         for K in 1 .. Count loop
            declare
               C : constant Text.Text_Cluster := Text.Cluster (Content, K);
            begin
               if C.Text_Last >= C.Text_First then
                  With_Text := With_Text + 1;
                  Firsts (With_Text) := C.Text_First;
                  Lasts (With_Text) := C.Text_Last;
                  Indexes (With_Text) := K;
                  if With_Text > 1
                    and then (Firsts (With_Text) < Firsts (With_Text - 1)
                              or else Lasts (With_Text) < Lasts (With_Text - 1))
                  then
                     Ordered := False;
                  end if;
               end if;
            end;
         end loop;
      end Collect_Clusters;

      --  Word boundaries of the page text, when whole words are asked for.
      Breaks : WB.Boundary_Array (0 .. Boundary_Count (Options, Source'Length));

      --  Whether the match of units S .. K, covering source characters F .. L, satisfies the whole-word
      --  option.
      function Is_Whole (S, K : Positive; F, L : Positive) return Boolean is
        (Whole_Enough (Options, Breaks, Source'First, Units, S, K, F, L));

      --  The source characters F .. L covered by units S .. K.
      procedure Span_Of (S, K : Positive; F, L : out Positive) is
      begin
         F := Units (S).First;
         L := Units (S).Last;
         for J in S .. K loop
            F := Positive'Min (F, Units (J).First);
            L := Positive'Max (L, Units (J).Last);
         end loop;
      end Span_Of;

      --  Reserves the rest of the normalized text's storage when compatibility decompositions made it
      --  longer than the estimate reserved (up to 18 scalars per character, U+FDFA); on failure releases
      --  everything reserved.
      procedure Reserve_Expansion is
         Needed : constant Byte_Count := Unit_Bytes * Byte_Count (Units.Length) + Byte_Count (Breaks'Length);
      begin
         if Needed > Work then
            Op.Reserve_Work (Needed - Work, Result);
            if Result /= Success then
               Op.Release_Work (Work);
               Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
               return;
            end if;
            Work := Needed;
         end if;
      end Reserve_Expansion;
   begin
      Cut := False;
      Last := After;
      Result := Success;
      --  Normalization: charged per 16 scalars, its storage as work.
      Op.Charge (Byte_Count (Source'Length) / 16 + 1, Result);
      if Result /= Success then
         return;
      end if;
      Work := Unit_Bytes * Byte_Count (Source'Length) * 3 + Byte_Count (Breaks'Length);
      Op.Reserve_Work (Work, Result);
      if Result /= Success then
         Op.Fail (Diag.Limit_Exceeded, Resource_Limit_Exceeded, Result);
         return;
      end if;
      UC.Normalize (Source, Transform_Of (Options), Units);
      Reserve_Expansion;
      if Result /= Success then
         return;
      end if;
      Segment (Op, Options, Source, Breaks, Work, Result);
      if Result /= Success then
         return;
      end if;
      Collect_Clusters;
      declare
         N : constant Natural := Natural (Units.Length);
         Q : Natural := 0;   --  matched length
         K : Positive := 1;
      begin
         while K <= N loop
            if K mod 4_096 = 0 then
               Op.Charge (256, Result);
               exit when Result /= Success;
            end if;
            while Q > 0 and then P.Values (Q + 1) /= Units (K).Value loop
               Q := P.Failure (Q);
            end loop;
            if P.Values (Q + 1) = Units (K).Value then
               Q := Q + 1;
            end if;
            if Q = P.Length then
               declare
                  S : constant Positive := K - P.Length + 1;
                  F : Positive;
                  L : Positive;
               begin
                  Span_Of (S, K, F, L);
                  if Is_Whole (S, K, F, L) then
                     if F > After then
                        if Room = 0 then
                           Cut := True;
                           exit;
                        end if;
                        Record_Match (F, L);
                        Room := Room - 1;
                        Last := L;
                     end if;
                     Q := 0;   --  non-overlapping
                  else
                     Q := P.Failure (Q);
                  end if;
               end;
            end if;
            K := K + 1;
         end loop;
      end;
      Op.Release_Work (Work);
      if Result = Success then
         Op.Charge (Byte_Count (Units.Length) / 16 + 1, Result);
      end if;
   end Search_Page;

   --  Common checks of the query and the normalized pattern.
   procedure Check_Query (Query : Wide_Wide_String; Options : Search_Options; Units : out UC.Unit_Vectors.Vector;
                          Messages : in out Diagnostics.Diagnostic_List; Result : out Status) is
   begin
      Result := Success;
      if Query'Length = 0 or else Query'Length > Max_Query_Length then
         Messages.Add (Diag.Invalid_Argument_Value, Diag.Error);
         Result := Invalid_Argument;
         return;
      end if;
      UC.Normalize (Query, Transform_Of (Options), Units);
      if Units.Is_Empty then
         Messages.Add (Diag.Invalid_Argument_Value, Diag.Error);
         Result := Invalid_Argument;
      end if;
   end Check_Query;

   --  Accounts the result's storage to its pool.
   procedure Account (Target : in out Search_Result; Session : Session_Handle; Ceiling : Byte_Count;
                      Messages : in out Diagnostics.Diagnostic_List; Result : out Status) is
      Bytes : constant Byte_Count :=
        Match_Bytes * Byte_Count (Target.Matches.Length) + Part_Bytes * Byte_Count (Target.Quads.Length)
        + Char_Bytes * Byte_Count (Target.Characters.Length);
   begin
      Target.Pool.Bind (Session, Ceiling);
      Target.Pool.Reserve (Bytes, Result);
      if Result /= Success then
         Messages.Add (Diag.Limit_Exceeded, Diag.Error);
         Result := Resource_Limit_Exceeded;
      end if;
   end Account;

   function Cap (Options : Search_Options; Profile : Limits.Limit_Profile) return Natural is
     (if Options.Max_Matches = 0 then Natural (Profile.Search_Matches)
      else Natural'Min (Options.Max_Matches, Natural (Profile.Search_Matches)));

   function Extraction (Options : Search_Options) return Text.Extraction_Options is
     ((Order => Options.Order, Include_Invisible => Options.Include_Invisible, others => <>));

   --  Searches one page's built list: extraction, then a matching operation.
   procedure Page_Step
     (List     : Display_Lists.Display_List;
      Page     : Positive;
      P        : Pattern;
      Options  : Search_Options;
      After    : Natural;
      Room     : in out Natural;
      Target   : in out Search_Result;
      Messages : in out Diagnostics.Diagnostic_List;
      Cut      : out Boolean;
      Last     : out Natural;
      Result   : out Status;
      Cancel   : Cancellation.Token_Access)
   is
      Data    : DD.Snapshot renames DD.Get (List).all;
      Content : Text.Extracted_Text;
      Inner   : Diagnostics.Diagnostic_List;
      Op      : Internal.Budgets.Operation;
   begin
      Cut := False;
      Last := After;
      Text.Extract (List, Content, Inner, Result, Extraction (Options), Cancel);
      Messages.Append (Inner);
      if Result = Incomplete_Text then
         Target.Complete := False;
      elsif Result /= Success then
         return;
      end if;
      Op.Start (Data.Session, Data.Profile, Cancel, Result => Result);
      if Result = Success then
         Op.Set_Page (Page);
         Search_Page (Op, Page, Content, P, Options, After, Room, Target, Cut, Last, Result);
      end if;
      Messages.Append (Op.Messages.all);
      Op.Finish;
   end Page_Step;

   --  Whether First_Page .. Last_Page lies in a document of Pages_In pages and From resumes inside it.
   function Valid_Range (First_Page, Last_Page : Positive; Pages_In : Natural; From : Search_Cursor)
                         return Boolean is
     (not (Last_Page > Pages_In or else First_Page > Last_Page
           or else (From.Page /= 0 and then From.Page not in First_Page .. Last_Page)));

   procedure Find
     (Doc        : Documents.Document;
      Query      : Wide_Wide_String;
      First_Page : Positive;
      Last_Page  : Positive;
      Target     : in out Search_Result;
      Messages   : out Diagnostics.Diagnostic_List;
      Result     : out Status;
      Options    : Search_Options := Default_Options;
      From       : Search_Cursor := From_Start;
      Cancel     : Cancellation.Token_Access := null)
   is
      State : constant Internal.Document_State.State_Access := Internal.Document_State.Get (Doc);
      Units : UC.Unit_Vectors.Vector;
      Pages_In : constant Natural := Pages.Count (Doc);
   begin
      Clear (Target);
      Messages.Clear;
      Messages.Set_Capacity (Positive (State.Settings.Diagnostic_Count));
      Check_Query (Query, Options, Units, Messages, Result);
      if Result /= Success then
         return;
      end if;
      if not Valid_Range (First_Page, Last_Page, Pages_In, From) then
         Messages.Add (Diag.Invalid_Argument_Value, Diag.Error);
         Result := Invalid_Argument;
         return;
      end if;
      declare
         P    : constant Pattern := Prepare (Units);
         Room : Natural := Cap (Options, State.Settings);
         Start : constant Positive := (if From.Page = 0 then First_Page else From.Page);
      begin
         for Page in Start .. Last_Page loop
            declare
               List  : Display_Lists.Display_List;
               Inner : Diagnostics.Diagnostic_List;
               Cut   : Boolean;
               Last  : Natural;
               After : constant Natural := (if Page = Start then From.After else 0);
            begin
               Display_Lists.Build (List, Doc, Page, Inner, Result, Options.Mode, Cancel, Use_Output_Intent => False);
               Messages.Append (Inner);
               if Result not in Success | Incomplete_Rendering then
                  Clear (Target);
                  return;
               end if;
               Page_Step (List, Page, P, Options, After, Room, Target, Messages, Cut, Last, Result, Cancel);
               if Result not in Success | Incomplete_Text then
                  Clear (Target);
                  return;
               end if;
               if Cut then
                  Target.Cut := True;
                  Target.Resume := (Page => Page, After => Last);
                  exit;
               elsif Room = 0 and then Page < Last_Page then
                  --  The bound was reached at the end of a page: the rest of the
                  --  range is unsearched (it may hold nothing).
                  Target.Cut := True;
                  Target.Resume := (Page => Page + 1, After => 0);
                  exit;
               end if;
            end;
         end loop;
      end;
      Account (Target, State.Session, State.Settings.Total_Live_Bytes, Messages, Result);
      if Result /= Success then
         Clear (Target);
         return;
      end if;
      Result := (if Target.Complete then Success else Incomplete_Text);
   end Find;

   procedure Find
     (List     : Display_Lists.Display_List;
      Query    : Wide_Wide_String;
      Target   : in out Search_Result;
      Messages : out Diagnostics.Diagnostic_List;
      Result   : out Status;
      Options  : Search_Options := Default_Options;
      From     : Search_Cursor := From_Start;
      Cancel   : Cancellation.Token_Access := null)
   is
      Data  : DD.Snapshot renames DD.Get (List).all;
      Page  : constant Positive := Display_Lists.Page_Index (List);
      Units : UC.Unit_Vectors.Vector;
   begin
      Clear (Target);
      Messages.Clear;
      Messages.Set_Capacity (Positive (Data.Profile.Diagnostic_Count));
      Check_Query (Query, Options, Units, Messages, Result);
      if Result /= Success then
         return;
      end if;
      if From.Page /= 0 and then From.Page /= Page then
         Messages.Add (Diag.Invalid_Argument_Value, Diag.Error);
         Result := Invalid_Argument;
         return;
      end if;
      declare
         P    : constant Pattern := Prepare (Units);
         Room : Natural := Cap (Options, Data.Profile);
         Cut  : Boolean;
         Last : Natural;
      begin
         Page_Step (List, Page, P, Options, From.After, Room, Target, Messages, Cut, Last, Result, Cancel);
         if Result not in Success | Incomplete_Text then
            Clear (Target);
            return;
         end if;
         if Cut then
            Target.Cut := True;
            Target.Resume := (Page => Page, After => Last);
         end if;
      end;
      Account (Target, Data.Session, Data.Profile.Total_Live_Bytes, Messages, Result);
      if Result /= Success then
         Clear (Target);
         return;
      end if;
      Result := (if Target.Complete then Success else Incomplete_Text);
   end Find;

end Pdflib.Search;
