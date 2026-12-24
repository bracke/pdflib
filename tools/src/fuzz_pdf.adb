with Ada.Calendar;
with Ada.Command_Line;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with GNAT.OS_Lib;
with Interfaces;
with Pdflib.Testing.Harness;
with Pdflib.Testing.Seeds;

--  Deterministic fuzzing gate (P15-02): fuzz_pdf [--count N] [--seed S]
--  [--store DIR] runs N mutated inputs (default 10,000, seed 1502) through
--  Pdflib.Testing.Harness. Any violated invariant, escaped exception or
--  input that runs longer than the hang bound fails the run; each failing
--  input is written to DIR (default tests/fixtures/fuzz) as
--  seed-<S>-<index>.pdf, where the AUnit regression test replays it. Every
--  100th input is run twice to check that outcomes are deterministic. The
--  summary reports how deep the inputs reached.
procedure Fuzz_Pdf is
   use Ada.Strings.Unbounded;
   use type Interfaces.Unsigned_64;
   use type Ada.Calendar.Time;

   package H renames Pdflib.Testing.Harness;

   Count    : Natural := 10_000;
   Seed     : Interfaces.Unsigned_64 := 1502;
   Store    : Unbounded_String := To_Unbounded_String ("tests/fixtures/fuzz");
   Hang     : constant Duration := 60.0;   --  per input, watchdog
   Slow     : constant Duration := 5.0;    --  reported

   protected Beat is
      procedure Mark (Index : Natural; Input : String);
      procedure Stop;
      procedure Get (Index : out Natural; Since : out Ada.Calendar.Time; Done : out Boolean;
                     Input : out Unbounded_String);
   private
      Current : Natural := 0;
      Started : Ada.Calendar.Time := Ada.Calendar.Clock;
      Last    : Unbounded_String;
      Finished : Boolean := False;
   end Beat;

   protected body Beat is
      procedure Mark (Index : Natural; Input : String) is
      begin
         Current := Index;
         Started := Ada.Calendar.Clock;
         Last := To_Unbounded_String (Input);
      end Mark;
      procedure Stop is
      begin
         Finished := True;
      end Stop;
      procedure Get (Index : out Natural; Since : out Ada.Calendar.Time; Done : out Boolean;
                     Input : out Unbounded_String) is
      begin
         Index := Current;
         Since := Started;
         Done := Finished;
         Input := Last;
      end Get;
   end Beat;

   procedure Save (Index : Natural; Input : String) is
      use Ada.Streams.Stream_IO;
      File : File_Type;
      Seed_Image  : constant String := Interfaces.Unsigned_64'Image (Seed);
      Index_Image : constant String := Natural'Image (Index);
      Name : constant String := To_String (Store) & "/seed-" & Seed_Image (2 .. Seed_Image'Last)
        & "-" & Index_Image (2 .. Index_Image'Last) & ".pdf";
   begin
      Ada.Directories.Create_Path (To_String (Store));
      Create (File, Out_File, Name);
      String'Write (Stream (File), Input);
      Close (File);
      Ada.Text_IO.Put_Line ("  stored " & Name);
   end Save;

   task Watchdog;
   task body Watchdog is
      Index : Natural;
      Since : Ada.Calendar.Time;
      Done  : Boolean;
      Input : Unbounded_String;
   begin
      loop
         delay 1.0;
         Beat.Get (Index, Since, Done, Input);
         exit when Done;
         if Ada.Calendar.Clock - Since > Hang then
            Ada.Text_IO.Put_Line ("FAIL hang: input" & Index'Image & " ran over" & Hang'Image & " s");
            Save (Index, To_String (Input));
            GNAT.OS_Lib.OS_Exit (2);
         end if;
      end loop;
   end Watchdog;

   G        : Pdflib.Testing.Seeds.Generator;
   Failures : Natural := 0;
   Opened, Built, Complete, With_Text, Slow_Count : Natural := 0;
   Max_Time : Duration := 0.0;
   Started  : constant Ada.Calendar.Time := Ada.Calendar.Clock;

   --  Reads the options into Count, Seed and Store; False, after printing why, when they are malformed.
   function Parse_Arguments return Boolean is
      K : Positive := 1;
   begin
      while K <= Ada.Command_Line.Argument_Count loop
         declare
            Flag : constant String := Ada.Command_Line.Argument (K);
         begin
            if K = Ada.Command_Line.Argument_Count then
               Ada.Text_IO.Put_Line ("usage: fuzz_pdf [--count N] [--seed S] [--store DIR]");
               return False;
            end if;
            declare
               Value : constant String := Ada.Command_Line.Argument (K + 1);
            begin
               if Flag = "--count" then
                  Count := Natural'Value (Value);
               elsif Flag = "--seed" then
                  Seed := Interfaces.Unsigned_64'Value (Value);
               elsif Flag = "--store" then
                  Store := To_Unbounded_String (Value);
               else
                  Ada.Text_IO.Put_Line ("fuzz_pdf: unknown option " & Flag);
                  return False;
               end if;
            end;
            K := K + 2;
         end;
      end loop;
      return True;
   end Parse_Arguments;

   --  Runs input number Index of G through the harness (twice for every 100th), stores it when it fails,
   --  and counts its outcome.
   procedure Run_Input (Index : Positive) is
      Input : constant String := Pdflib.Testing.Seeds.Mutant (G);
      Bytes : constant Pdflib.Byte_Array := H.To_Bytes (Input);
      T0    : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      Item  : H.Outcome;
      Spent : Duration;
   begin
      Beat.Mark (Index, Input);
      Item := H.Exercise (Bytes);
      Spent := Ada.Calendar.Clock - T0;
      Max_Time := Duration'Max (Max_Time, Spent);
      if Spent > Slow then
         Slow_Count := Slow_Count + 1;
      end if;
      if Item.Passed and then Index mod 100 = 0 and then H.Exercise (Bytes).Digest /= Item.Digest then
         Item.Passed := False;
         Item.Message := To_Unbounded_String ("nondeterministic outcome");
      end if;
      if not Item.Passed then
         Failures := Failures + 1;
         Ada.Text_IO.Put_Line ("FAIL input" & Index'Image & ": " & To_String (Item.Message));
         Save (Index, Input);
      end if;
      Opened := Opened + (if Item.Opened then 1 else 0);
      Built := Built + (if Item.Built > 0 then 1 else 0);
      Complete := Complete + (if Item.Complete > 0 then 1 else 0);
      With_Text := With_Text + (if Item.Glyphs > 0 then 1 else 0);
   end Run_Input;
begin
   if not Parse_Arguments then
      Beat.Stop;
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return;
   end if;

   Pdflib.Testing.Seeds.Reset (G, Seed);
   for Index in 1 .. Count loop
      Run_Input (Index);
   end loop;
   Beat.Stop;
   Ada.Text_IO.Put_Line
     ("fuzz_pdf: seed" & Seed'Image & "," & Count'Image & " inputs," & Failures'Image & " failures; opened"
      & Opened'Image & ", built a page" & Built'Image & ", a complete page" & Complete'Image & ", text"
      & With_Text'Image & "; slowest" & Duration'Image (Max_Time) & " s," & Slow_Count'Image & " over"
      & Slow'Image & " s; total" & Duration'Image (Ada.Calendar.Clock - Started) & " s");
   if Failures > 0 then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Fuzz_Pdf;
