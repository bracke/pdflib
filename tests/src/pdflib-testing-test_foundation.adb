with AUnit.Assertions;
with Pdflib.Cancellation;
with Pdflib.Contexts;
with Pdflib.Diagnostics;
with Pdflib.Limits;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Checked_Arithmetic;

package body Pdflib.Testing.Test_Foundation is
   use AUnit.Assertions;

   package CA renames Pdflib.Internal.Checked_Arithmetic;
   package Budgets renames Pdflib.Internal.Budgets;
   package Diag renames Pdflib.Diagnostics;
   use type Limits.Count_Limit;
   use type Diag.Code;
   use type Diag.Quality_Flags;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P01 foundation");
   end Name;

   --  P01-03 limits ---------------------------------------------------------

   procedure Default_Profile_Is_Valid (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      P : constant Limits.Limit_Profile := Limits.Default_Profile;
   begin
      Assert (Limits.Validate (P) = Success, "default profile rejected");
      Assert (Limits.Validate (Limits.Maximum_Profile) = Success, "maximum profile rejected");
      Assert (P.Input_File_Bytes = Limits.GiB, "Input_File_Bytes default");
      Assert (P.Total_Live_Bytes = 1_536 * Limits.MiB, "Total_Live_Bytes default (SPECIFICATION D27)");
      Assert (P.Operation_Work_Bytes = Limits.GiB, "Operation_Work_Bytes default (SPECIFICATION D27)");
      Assert (P.Max_Concurrent_Operations = 4, "Max_Concurrent_Operations default");
      Assert (P.Object_Count = 500_000, "Object_Count default");
      Assert (P.Work_Units = 200_000_000, "Work_Units default");
      Assert (P.Diagnostic_Bytes = 256 * Limits.KiB, "Diagnostic_Bytes default");
   end Default_Profile_Is_Valid;

   procedure Oversized_Profile_Rejected (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      P : Limits.Limit_Profile := Limits.Default_Profile;
   begin
      P.Input_File_Bytes := Limits.Maximum_Profile.Input_File_Bytes + 1;
      Assert (Limits.Validate (P) = Invalid_Argument, "oversized input limit accepted");
      P := Limits.Default_Profile;
      P.Glyph_Subroutine_Depth := 11;
      Assert (Limits.Validate (P) = Invalid_Argument, "subroutine depth above 10 accepted");
      P := Limits.Default_Profile;
      P.Document_Live_Bytes := P.Total_Live_Bytes + 1;
      Assert (Limits.Validate (P) = Invalid_Argument, "document limit above context total accepted");
      P := Limits.Default_Profile;
      P.Decoded_Stream_Bytes := P.Total_Decoded_Bytes + 1;
      Assert (Limits.Validate (P) = Invalid_Argument, "per-stream decode above cumulative accepted");
   end Oversized_Profile_Rejected;

   --  Checked arithmetic -----------------------------------------------------

   procedure Arithmetic_Detects_Overflow (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R : CA.Count_Result;
   begin
      R := CA.Add (Byte_Count'Last, 1);
      Assert (not R.Valid, "add overflow accepted");
      R := CA.Add (2, 3);
      Assert (R.Valid and then R.Value = 5, "add");
      R := CA.Subtract (2, 3);
      Assert (not R.Valid, "negative subtract accepted");
      R := CA.Multiply (2 ** 31, 2 ** 31);
      Assert (R.Valid and then R.Value = 2 ** 62, "multiply at limit");
      R := CA.Multiply (2 ** 31 + 1, 2 ** 31);
      Assert (not R.Valid, "multiply overflow accepted");
      R := CA.Multiply (0, Byte_Count'Last);
      Assert (R.Valid and then R.Value = 0, "multiply by zero");
      Assert (CA.Bytes_For_Bits (0) = 0 and then CA.Bytes_For_Bits (1) = 1 and then CA.Bytes_For_Bits (16) = 2,
              "bytes for bits");
      R := CA.Row_Bytes (Columns => 3, Components => 3, Bits => 1);
      Assert (R.Valid and then R.Value = 2, "row bytes 9 bits");
      R := CA.Row_Bytes (Columns => 2 ** 40, Components => 2 ** 20, Bits => 16);
      Assert (not R.Valid, "row bytes overflow accepted");
      Assert (CA.Slice_Within (0, 10, 10), "full slice");
      Assert (not CA.Slice_Within (5, 6, 10), "slice past end");
      Assert (not CA.Slice_Within (11, 0, 10), "offset past end");
      Assert (not CA.Slice_Within (1, Byte_Count'Last, 10), "huge length");
   end Arithmetic_Detects_Overflow;

   --  Diagnostics -----------------------------------------------------------

   procedure Diagnostics_Are_Bounded (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      L : Diag.Diagnostic_List;
   begin
      L.Set_Capacity (2);
      L.Add (Diag.Xref_Malformed, Diag.Warning, 10);
      L.Add (Diag.Object_Missing, Diag.Warning);
      L.Add (Diag.Encryption_Present, Diag.Error, 99);
      L.Add (Diag.Object_Cycle, Diag.Error);
      Assert (L.Length = 2, "capacity not enforced");
      Assert (L.Suppressed = 2, "suppressed count");
      Assert (L.Has_Error, "error lost when list was full");
      Assert (L.Primary_Failure.Id = Diag.Encryption_Present, "primary failure must be the first error");
      Assert (L.Primary_Failure.Offset = 99, "primary offset");
      Assert (L.Contains (Diag.Encryption_Present), "contains primary");
      L.Flag (Diag.Font_Substituted);
      Assert (L.Flags (Diag.Font_Substituted) and then not L.Flags (Diag.Approximate_Colour), "flags");
      L.Clear;
      Assert (L.Length = 0 and then not L.Has_Error and then L.Flags = Diag.No_Flags, "clear");
      Assert (Diag.Identifier (Diag.Xref_Bad_Offset) = "pdf.syntax.xref_bad_offset", "identifier stable");
      Assert (Diag.Identifier (Diag.Active_Content_Present) = "pdf.active.active_content_present",
              "active identifier");
   end Diagnostics_Are_Bounded;

   --  Contexts and reservations ---------------------------------------------

   procedure Context_Lifecycle (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      C : Contexts.Context;
      R : Status;
      P : Limits.Limit_Profile := Limits.Default_Profile;
   begin
      Assert (not C.Is_Open, "new context open");
      P.Total_Live_Bytes := 0 + 1;
      Contexts.Create (C, P, R);
      Assert (R = Invalid_Argument, "inconsistent profile accepted");
      Assert (not C.Is_Open, "failed create left context open");
      Contexts.Create (C, Limits.Default_Profile, R);
      Assert (R = Success and then C.Is_Open, "create");
      Contexts.Create (C, Limits.Default_Profile, R);
      Assert (R = Invalid_State, "second create accepted");
      Assert (C.Live_Bytes = 0 and then C.Active_Operations = 0, "fresh accounting");
      C.Destroy;
      C.Destroy;
      Assert (not C.Is_Open, "destroy");
   end Context_Lifecycle;

   procedure Small_Context (C : in out Contexts.Context; Total : Byte_Count; Ops : Limits.Count_Limit) is
      P : Limits.Limit_Profile := Limits.Default_Profile;
      R : Status;
   begin
      P.Total_Live_Bytes := Total;
      P.Document_Live_Bytes := Total;
      P.Operation_Work_Bytes := Total;
      P.Memory_Source_Bytes := Total;
      P.Cache_Bytes := Total;
      P.Max_Concurrent_Operations := Ops;
      Contexts.Create (C, P, R);
      Assert (R = Success, "small context");
   end Small_Context;

   procedure Reservations_Are_Accounted (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      C : Contexts.Context;
      R : Status;
   begin
      Small_Context (C, 1_000, 4);
      declare
         A, B : Budgets.Pool;
      begin
         A.Bind (C.Session, 600);
         B.Bind (C.Session, 1_000);
         A.Reserve (500, R);
         Assert (R = Success and then C.Live_Bytes = 500, "reserve");
         A.Reserve (200, R);
         Assert (R = Resource_Limit_Exceeded and then C.Live_Bytes = 500, "owner ceiling, nothing charged");
         B.Reserve (501, R);
         Assert (R = Resource_Limit_Exceeded and then C.Live_Bytes = 500, "context total, nothing charged");
         B.Reserve (500, R);
         Assert (R = Success and then C.Live_Bytes = 1_000, "exact total");
         A.Release (100);
         Assert (C.Live_Bytes = 900 and then A.Reserved = 400, "release");
         Assert (C.Peak_Bytes = 1_000, "peak");
      end;
      Assert (C.Live_Bytes = 0, "pools released on finalization");
   end Reservations_Are_Accounted;

   procedure Release_On_Failure (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      C : Contexts.Context;
      Failure : exception;
   begin
      Small_Context (C, 1_000, 4);
      begin
         declare
            A : Budgets.Pool;
            R : Status;
         begin
            A.Bind (C.Session, 1_000);
            A.Reserve (700, R);
            raise Failure;
         end;
      exception
         when Failure =>
            null;
      end;
      Assert (C.Live_Bytes = 0, "reservation leaked through exception");
   end Release_On_Failure;

   procedure Concurrent_Reserve_Race (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      C : Contexts.Context;
      Granted_Total : Natural := 0;

      --  Every worker holds its reservations until all four have finished
      --  reserving, so no grant can reuse bytes another worker released.
      protected Counter is
         procedure Add (N : Natural);
         entry Wait_All;
         function Get return Natural;
      private
         Value : Natural := 0;
         Done  : Natural := 0;
      end Counter;

      protected body Counter is
         procedure Add (N : Natural) is
         begin
            Value := Value + N;
            Done := Done + 1;
         end Add;
         entry Wait_All when Done = 4 is
         begin
            null;
         end Wait_All;
         function Get return Natural is (Value);
      end Counter;
   begin
      Small_Context (C, 10_000, 4);
      declare
         Session : constant Session_Handle := C.Session;

         task type Worker;
         task body Worker is
            P : Budgets.Pool;
            R : Status;
            Got : Natural := 0;
         begin
            P.Bind (Session, 10_000);
            for I in 1 .. 1_000 loop
               P.Reserve (7, R);
               if R = Success then
                  Got := Got + 1;
               end if;
            end loop;
            Counter.Add (Got);
            Counter.Wait_All;
            --  Reservations stay held until the pool is finalized at task end.
         end Worker;
      begin
         declare
            Workers : array (1 .. 4) of Worker;
         begin
            null;
         end;
      end;
      Granted_Total := Counter.Get;
      --  10_000 / 7 = 1428 grants fit; with 4000 attempts exactly that many succeed.
      Assert (Granted_Total = 10_000 / 7, "racing reservations over- or under-granted:" & Granted_Total'Image);
      Assert (C.Live_Bytes = 0, "racing pools leaked");
      Assert (C.Peak_Bytes = Byte_Count (10_000 / 7) * 7, "peak");
   end Concurrent_Reserve_Race;

   procedure Account_Outlives_Context (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      P : Budgets.Pool;
      R : Status;
   begin
      declare
         C : Contexts.Context;
      begin
         Small_Context (C, 1_000, 4);
         P.Bind (C.Session, 1_000);
         P.Reserve (10, R);
         Assert (R = Success, "reserve");
      end;
      --  The caller's context is gone; the pool still holds a valid account.
      P.Reserve (20, R);
      Assert (R = Success and then P.Reserved = 30, "retained account unusable after context finalized");
      P.Release_All;
   end Account_Outlives_Context;

   --  Operations, work and cancellation --------------------------------------

   procedure Operation_Concurrency_Cap (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      C : Contexts.Context;
      R : Status;
      A, B, D : Budgets.Operation;
   begin
      Small_Context (C, 1_000, 2);
      A.Start (C.Session, C.Profile, Result => R);
      Assert (R = Success, "first op");
      B.Start (C.Session, C.Profile, Result => R);
      Assert (R = Success, "second op");
      D.Start (C.Session, C.Profile, Result => R);
      Assert (R = Resource_Limit_Exceeded, "concurrency cap not enforced");
      A.Finish;
      A.Finish;
      Assert (C.Active_Operations = 1, "finish idempotent");
      D.Start (C.Session, C.Profile, Result => R);
      Assert (R = Success, "slot not released");
      D.Reserve_Work (300, R);
      Assert (R = Success and then C.Live_Bytes = 300, "work bytes");
      D.Finish;
      Assert (C.Live_Bytes = 0, "work bytes released by finish");
   end Operation_Concurrency_Cap;

   procedure Work_Budget_And_Cancellation (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      C : Contexts.Context;
      R : Status;
      P : Limits.Limit_Profile := Limits.Default_Profile;
      Token : aliased Cancellation.Token;
   begin
      P.Work_Units := 10_000;
      P.Total_Decoded_Bytes := P.Decoded_Stream_Bytes;
      Contexts.Create (C, P, R);
      Assert (R = Success, "create");
      declare
         Op : Budgets.Operation;
      begin
         Op.Start (C.Session, C.Profile, Token'Unchecked_Access, Result => R);
         Op.Charge (9_000, R);
         Assert (R = Success, "charge within budget");
         Op.Charge (1_001, R);
         Assert (R = Resource_Limit_Exceeded, "work limit not enforced");
         Assert (Op.Messages.Contains (Diag.Limit_Exceeded), "limit diagnostic");
      end;
      declare
         Op : Budgets.Operation;
         Seen : Natural := 0;
      begin
         Op.Start (C.Session, C.Profile, Token'Unchecked_Access, Result => R);
         Cancellation.Request (Token);
         --  Polling happens at least every Cancellation_Interval units.
         for I in 1 .. Budgets.Cancellation_Interval loop
            Op.Charge (1, R);
            exit when R /= Success;
            Seen := Seen + 1;
         end loop;
         Assert (R = Cancelled, "cancellation not observed");
         Assert (Seen < Budgets.Cancellation_Interval, "cancellation polled too late");
         Cancellation.Reset (Token);
         Assert (Op.Poll = Success, "reset");
      end;
   end Work_Budget_And_Cancellation;

   procedure Decoded_Budget (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      C : Contexts.Context;
      R : Status;
      Op : Budgets.Operation;
   begin
      Contexts.Create (C, Limits.Default_Profile, R);
      Op.Start (C.Session, C.Profile, Result => R);
      Op.Charge_Decoded (Limits.Default_Profile.Total_Decoded_Bytes, R);
      Assert (R = Success and then Op.Decoded_Used = Limits.Default_Profile.Total_Decoded_Bytes, "decoded at limit");
      Op.Charge_Decoded (1, R);
      Assert (R = Resource_Limit_Exceeded, "cumulative decoded limit not enforced");
   end Decoded_Budget;

   procedure Status_And_Version (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      Assert (Succeeded (Success) and then not Succeeded (Cancelled), "succeeded");
      Assert (Version = "0.1.0-dev", "version must match alire.toml");
   end Status_And_Version;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Status_And_Version'Access, "P01 status and version");
      Register_Routine (T, Default_Profile_Is_Valid'Access, "P01-03 default limits valid");
      Register_Routine (T, Oversized_Profile_Rejected'Access, "P01-03 invalid limits rejected");
      Register_Routine (T, Arithmetic_Detects_Overflow'Access, "P01-03 checked arithmetic overflow");
      Register_Routine (T, Diagnostics_Are_Bounded'Access, "P01 diagnostics bounded");
      Register_Routine (T, Context_Lifecycle'Access, "P01 context lifecycle");
      Register_Routine (T, Reservations_Are_Accounted'Access, "P01-03 reservation over-budget");
      Register_Routine (T, Release_On_Failure'Access, "P01-03 release on failure");
      Register_Routine (T, Concurrent_Reserve_Race'Access, "P01-03 concurrent reserve race");
      Register_Routine (T, Account_Outlives_Context'Access, "P01 account outlives context");
      Register_Routine (T, Operation_Concurrency_Cap'Access, "P01 operation concurrency cap");
      Register_Routine (T, Work_Budget_And_Cancellation'Access, "P01 work budget and cancellation");
      Register_Routine (T, Decoded_Budget'Access, "P01 cumulative decoded budget");
   end Register_Tests;

   overriding function Name (T : Failure_Demonstration) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("P01-02 failure demonstration");
   end Name;

   procedure Fail_On_Purpose (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      Assert (False, "deliberate failure: the runner must exit nonzero");
   end Fail_On_Purpose;

   overriding procedure Register_Tests (T : in out Failure_Demonstration) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Fail_On_Purpose'Access, "P01-02 a failing assertion makes alr test exit nonzero");
   end Register_Tests;

end Pdflib.Testing.Test_Foundation;
