with Ada.Command_Line;
with Ada.Text_IO;
with Pdflib;
with Pdflib.Contexts;
with Pdflib.Diagnostics;
with Pdflib.Limits;

--  An external consumer: it withs only public pdflib packages (a with of
--  Pdflib.Internal.* would not compile here, because this unit is not a
--  descendant of Pdflib). Each check prints a line; any failure sets a
--  nonzero exit status.
procedure Pdflib_Public_Api_Smoke is
   use type Pdflib.Status;

   Failures : Natural := 0;

   procedure Check (Condition : Boolean; Label : String) is
   begin
      Ada.Text_IO.Put_Line ((if Condition then "ok   " else "FAIL ") & Label);
      if not Condition then
         Failures := Failures + 1;
      end if;
   end Check;

   Context : Pdflib.Contexts.Context;
   Result  : Pdflib.Status;
   List    : Pdflib.Diagnostics.Diagnostic_List;
begin
   Check (Pdflib.Version = "0.1.0-dev", "version");
   Check (Pdflib.Limits.Validate (Pdflib.Limits.Default_Profile) = Pdflib.Success, "default limits");
   Pdflib.Contexts.Create (Context, Pdflib.Limits.Default_Profile, Result);
   Check (Result = Pdflib.Success and then Context.Is_Open, "context create");
   List.Add (Pdflib.Diagnostics.Object_Missing, Pdflib.Diagnostics.Error, 42);
   Check (List.Has_Error and then List.Primary_Failure.Offset = 42, "diagnostics");
   Check (Pdflib.Diagnostics.Identifier (Pdflib.Diagnostics.Object_Missing) = "pdf.syntax.object_missing",
          "diagnostic identifier");
   Context.Destroy;
   Check (not Context.Is_Open, "context destroy");

   if Failures > 0 then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Pdflib_Public_Api_Smoke;
