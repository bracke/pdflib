with Ada.Real_Time;
with Pdflib.Cancellation;
with Pdflib.Diagnostics;
with Pdflib.Limits;
private with Ada.Finalization;

--  @summary
--  Byte reservations and per-operation work accounting.
--
--  @description
--  A Pool charges bytes against an owner ceiling (document live bytes, or an
--  operation's work bytes) and against the shared session total, always
--  reserving before allocating. Everything still reserved is released when
--  the pool is finalized, including on failure paths. An Operation is the
--  accounting scope of one public call: it holds a concurrency slot, a work
--  pool, weighted work units, cumulative decoded bytes, the cancellation
--  token, the deadline and the diagnostic list. Work units never reset
--  through nested calls because every subsystem charges the same Operation.
package Pdflib.Internal.Budgets is

   --  Bytes reserved against an owner ceiling and the session total.
   type Pool is tagged limited private;

   --  Binds a pool to a session with an owner ceiling. A pool is bound once.
   procedure Bind (Item : in out Pool; Session : Session_Handle; Ceiling : Byte_Count)
   with Pre => not Item.Is_Bound;

   function Is_Bound (Item : Pool) return Boolean;

   --  Reserves Bytes; Success or Resource_Limit_Exceeded, nothing charged on failure.
   procedure Reserve (Item : in out Pool; Bytes : Byte_Count; Result : out Status)
   with Pre => Item.Is_Bound;

   --  Releases Bytes previously reserved through this pool.
   procedure Release (Item : in out Pool; Bytes : Byte_Count)
   with Pre => Item.Is_Bound and then Bytes <= Item.Reserved;

   --  Bytes currently reserved through this pool.
   function Reserved (Item : Pool) return Byte_Count;

   --  Releases everything reserved and unbinds.
   procedure Release_All (Item : in out Pool);

   --  How often, in charged work units, cancellation is polled at least.
   Cancellation_Interval : constant := 4_096;

   --  The accounting scope of one operation.
   type Operation is tagged limited private;

   --  Admits an operation on Session.
   --  @param Item An operation not yet started.
   --  @param Session The context account.
   --  @param Profile The validated limit profile governing the operation.
   --  @param Cancel Optional cancellation token.
   --  @param Deadline Optional monotonic deadline.
   --  @param Result Success, Resource_Limit_Exceeded when the context's
   --  concurrency cap is reached, or Cancelled when Cancel is already
   --  requested or Deadline has passed (the operation is then not started).
   procedure Start
     (Item     : in out Operation;
      Session  : Session_Handle;
      Profile  : Limits.Limit_Profile;
      Cancel   : Cancellation.Token_Access := null;
      Deadline : Ada.Real_Time.Time := Cancellation.No_Deadline;
      Result   : out Status);

   function Is_Started (Item : Operation) return Boolean;

   --  Releases the work pool and the concurrency slot. Idempotent; also
   --  performed by finalization.
   procedure Finish (Item : in out Operation);

   --  The governing profile.
   function Profile (Item : Operation) return Limits.Limit_Profile
   with Pre => Item.Is_Started;

   --  Reserves temporary bytes against Operation_Work_Bytes and the session.
   procedure Reserve_Work (Item : in out Operation; Bytes : Byte_Count; Result : out Status)
   with Pre => Item.Is_Started;

   procedure Release_Work (Item : in out Operation; Bytes : Byte_Count)
   with Pre => Item.Is_Started;

   --  Temporary bytes still reservable under Operation_Work_Bytes (the
   --  session's Total_Live_Bytes may refuse fewer).
   function Work_Remaining (Item : Operation) return Byte_Count
   with Pre => Item.Is_Started;

   --  Charges weighted work units; polls cancellation at least once per
   --  Cancellation_Interval units. Returns Resource_Limit_Exceeded or
   --  Cancelled on failure and records a diagnostic.
   procedure Charge (Item : in out Operation; Units : Byte_Count; Result : out Status)
   with Pre => Item.Is_Started;

   --  Charges decoded output bytes against Total_Decoded_Bytes.
   procedure Charge_Decoded (Item : in out Operation; Bytes : Byte_Count; Result : out Status)
   with Pre => Item.Is_Started;

   --  Polls cancellation and deadline now.
   function Poll (Item : in out Operation) return Status
   with Pre => Item.Is_Started;

   --  Work units charged so far.
   function Work_Used (Item : Operation) return Byte_Count;

   --  Decoded bytes charged so far.
   function Decoded_Used (Item : Operation) return Byte_Count;

   --  Operation diagnostics, writable by subsystems.
   type Diagnostics_Access is access all Diagnostics.Diagnostic_List;
   function Messages (Item : in out Operation) return Diagnostics_Access;

   --  While quiet, Note and Fail record no diagnostic except the failures that end any operation
   --  (Limit_Exceeded, Operation_Cancelled, Deadline_Passed, Source_Read_Failed); Fail still returns
   --  its status. Repair (SPECIFICATION D28) probes possibly damaged objects quietly, so that a
   --  probe that fails leaves no error behind.
   procedure Set_Quiet (Item : in out Operation; Quiet : Boolean);

   --  Whether the operation is quiet (see Set_Quiet).
   function Is_Quiet (Item : Operation) return Boolean;

   --  Where in the document an operation is working. Every diagnostic it
   --  records (Note, Fail and the limit, cancellation and deadline failures
   --  of this package) takes its Page, Object_Number, Generation and Operator
   --  from here, so subsystems set the location once instead of at each
   --  diagnostic. A field is No_Value (No_Operator) when unknown.
   --  @field Page 1-based page index being built or queried.
   --  @field Object_Number Indirect object being parsed or stream being decoded.
   --  @field Generation Generation of Object_Number.
   --  @field Operator Content operator being executed.
   type Location is record
      Page          : Long_Long_Integer := Diagnostics.No_Value;
      Object_Number : Long_Long_Integer := Diagnostics.No_Value;
      Generation    : Long_Long_Integer := Diagnostics.No_Value;
      Operator      : Diagnostics.Operator_Name := Diagnostics.No_Operator;
   end record;

   --  No location known.
   Nowhere : constant Location := (others => <>);

   --  The current location.
   function Here (Item : Operation) return Location;

   --  Replaces the current location; callers save Here first and restore it.
   procedure Set_Location (Item : in out Operation; Value : Location);

   --  Sets the page and clears the object and operator.
   procedure Set_Page (Item : in out Operation; Page : Positive);

   --  Sets the object (indirect object or stream) and keeps the page.
   procedure Set_Object (Item : in out Operation; Number, Generation : Long_Long_Integer);

   --  Sets the content operator (three characters, padded with spaces).
   procedure Set_Operator (Item : in out Operation; Name : String)
   with Pre => Name'Length <= Diagnostics.Operator_Name'Length;

   --  Numeric arguments of one diagnostic; the meaning is fixed per code.
   type Argument_List is array (Positive range <>) of Long_Long_Integer
   with Dynamic_Predicate => Argument_List'Length <= Diagnostics.Max_Arguments;

   --  No arguments.
   No_Arguments : constant Argument_List (1 .. 0) := [];

   --  Records a diagnostic at the current location. Object, when given,
   --  overrides the location's object (with Generation, which may be
   --  No_Value), for a diagnostic about an object other than the one being
   --  parsed.
   procedure Note
     (Item       : in out Operation;
      Id         : Diagnostics.Code;
      Level      : Diagnostics.Severity;
      Offset     : Long_Long_Integer := Diagnostics.No_Value;
      Arguments  : Argument_List := No_Arguments;
      Object     : Long_Long_Integer := Diagnostics.No_Value;
      Generation : Long_Long_Integer := Diagnostics.No_Value);

   --  Records an error diagnostic at the current location (see Note) and
   --  returns Value, for concise failure paths.
   procedure Fail
     (Item       : in out Operation;
      Id         : Diagnostics.Code;
      Value      : Status;
      Result     : out Status;
      Offset     : Long_Long_Integer := Diagnostics.No_Value;
      Arguments  : Argument_List := No_Arguments;
      Object     : Long_Long_Integer := Diagnostics.No_Value;
      Generation : Long_Long_Integer := Diagnostics.No_Value);

private

   type Pool is new Ada.Finalization.Limited_Controlled with record
      Session  : Session_Handle;
      Ceiling  : Byte_Count := 0;
      Reserved : Byte_Count := 0;
      Bound    : Boolean := False;
   end record;

   overriding procedure Finalize (Item : in out Pool);

   type Operation is new Ada.Finalization.Limited_Controlled with record
      Session    : Session_Handle;
      Settings   : Limits.Limit_Profile := Limits.Default_Profile;
      Work_Pool  : Pool;
      Cancel     : Cancellation.Token_Access;
      Deadline   : Ada.Real_Time.Time := Cancellation.No_Deadline;
      Work       : Byte_Count := 0;
      Since_Poll : Byte_Count := 0;
      Decoded    : Byte_Count := 0;
      Started    : Boolean := False;
      List       : aliased Diagnostics.Diagnostic_List;
      At_Place   : Location;
      Quiet      : Boolean := False;
   end record;

   overriding procedure Finalize (Item : in out Operation);

end Pdflib.Internal.Budgets;
