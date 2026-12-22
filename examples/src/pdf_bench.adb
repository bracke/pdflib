with Ada.Command_Line;
with Ada.Real_Time;
with Ada.Text_IO;
with Pdflib;
with Pdflib.Diagnostics;
with Pdflib.Display_Lists;
with Pdflib.Documents;
with Pdflib.Limits;
with Pdflib.Pages;
with Pdflib.Rendering;

--  Development example: pdf_bench FILE DPI TASKS ROUNDS builds and renders
--  every page ROUNDS times, first in one task, then spread over TASKS tasks
--  sharing the document, and prints both wall-clock times. This is the
--  single- versus multi-task baseline of phase 14; it measures, never tunes.
procedure Pdf_Bench is
   use type Pdflib.Status;
   use type Ada.Real_Time.Time;

   package Cl renames Ada.Command_Line;

   Doc     : aliased Pdflib.Documents.Document;
   Result  : Pdflib.Status;
   Profile : constant Pdflib.Limits.Limit_Profile :=
     (Pdflib.Limits.Default_Profile with delta Max_Concurrent_Operations => 64);

   --  Builds and renders one page; False on failure.
   function Render_Page (Page : Positive; DPI : Long_Float) return Boolean is
      List     : Pdflib.Display_Lists.Display_List;
      Messages : Pdflib.Diagnostics.Diagnostic_List;
      Status   : Pdflib.Status;
      Surface  : Pdflib.Rendering.Surface;
   begin
      Pdflib.Display_Lists.Build (List, Doc, Page, Messages, Status, Pdflib.Display_Lists.Best_Effort);
      if Status not in Pdflib.Success | Pdflib.Incomplete_Rendering then
         return False;
      end if;
      Pdflib.Rendering.Render (List, DPI, Surface, Messages, Status);
      return Status in Pdflib.Success | Pdflib.Incomplete_Rendering;
   end Render_Page;

   task type Worker is
      entry Start (First, Step, Rounds : Positive; DPI : Long_Float);
      entry Done (Ok : out Boolean);
   end Worker;

   task body Worker is
      From, By, Count : Positive;
      Scale : Long_Float;
      Good  : Boolean := True;
   begin
      accept Start (First, Step, Rounds : Positive; DPI : Long_Float) do
         From := First;
         By := Step;
         Count := Rounds;
         Scale := DPI;
      end Start;
      for Round in 1 .. Count loop
         declare
            Page : Natural := From;
         begin
            while Page <= Pdflib.Pages.Count (Doc) loop
               Good := Render_Page (Page, Scale) and then Good;
               Page := Page + By;
            end loop;
         end;
      end loop;
      accept Done (Ok : out Boolean) do
         Ok := Good;
      end Done;
   end Worker;

begin
   if Cl.Argument_Count /= 4 then
      Ada.Text_IO.Put_Line ("usage: pdf_bench FILE DPI TASKS ROUNDS");
      Cl.Set_Exit_Status (Cl.Failure);
      return;
   end if;
   Pdflib.Documents.Open_File (Doc, Cl.Argument (1), Profile, Result);
   if Result /= Pdflib.Success then
      Ada.Text_IO.Put_Line ("open: " & Result'Image);
      Cl.Set_Exit_Status (Cl.Failure);
      return;
   end if;
   declare
      DPI    : constant Long_Float := Long_Float'Value (Cl.Argument (2));
      Tasks  : constant Positive := Positive'Value (Cl.Argument (3));
      Rounds : constant Positive := Positive'Value (Cl.Argument (4));
      Start  : Ada.Real_Time.Time := Ada.Real_Time.Clock;
      Ok     : Boolean := True;
   begin
      for Round in 1 .. Rounds loop
         for Page in 1 .. Pdflib.Pages.Count (Doc) loop
            Ok := Render_Page (Page, DPI) and then Ok;
         end loop;
      end loop;
      Ada.Text_IO.Put_Line ("serial:   " & Duration'Image (Ada.Real_Time.To_Duration (Ada.Real_Time.Clock - Start))
                            & " s");
      Start := Ada.Real_Time.Clock;
      declare
         Workers : array (1 .. Tasks) of Worker;
         Good    : Boolean;
      begin
         for K in Workers'Range loop
            Workers (K).Start (K, Tasks, Rounds, DPI);
         end loop;
         for W of Workers loop
            W.Done (Good);
            Ok := Ok and then Good;
         end loop;
      end;
      Ada.Text_IO.Put_Line ("parallel:" & Duration'Image (Ada.Real_Time.To_Duration (Ada.Real_Time.Clock - Start))
                            & " s with" & Tasks'Image & " tasks");
      if not Ok then
         Ada.Text_IO.Put_Line ("some pages failed");
         Cl.Set_Exit_Status (Cl.Failure);
      end if;
   end;
end Pdf_Bench;
