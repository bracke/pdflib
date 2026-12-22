--  @summary
--  Task-safe cooperative cancellation tokens and deadlines.
--
--  @description
--  A Token is an atomic flag that any task may set with Request. Long
--  operations poll it at least once per 4096 charged work units and at major
--  allocations and stream blocks. An optional monotonic deadline is checked
--  at the same points; it is cooperative, not a hard real-time guarantee.
--  pdflib never calls back into caller code from a token.

with Ada.Real_Time;

package Pdflib.Cancellation is

   --  A cancellation flag shared between a requester and running operations.
   type Token is limited private;

   --  Access used to pass an optional token to operations.
   type Token_Access is access all Token;

   --  Requests cancellation. Idempotent and task-safe.
   --  @param Item The token.
   procedure Request (Item : in out Token);

   --  Whether cancellation was requested.
   --  @param Item The token.
   --  @return True once Request was called and until Reset.
   function Is_Requested (Item : Token) return Boolean;

   --  Clears a request so the token can be reused for a new operation.
   --  Must not be called while an operation using the token is in flight.
   --  @param Item The token.
   procedure Reset (Item : in out Token);

   --  Optional monotonic deadline; No_Deadline means none.
   No_Deadline : constant Ada.Real_Time.Time := Ada.Real_Time.Time_Last;

private

   --  The flag is one atomic Boolean: Request, Is_Requested and Reset are a
   --  single store or load, so any task may use them without a lock. The
   --  explicitly limited record is a by-reference type, so every operation
   --  sees the caller's object.
   --  @field State True while cancellation is requested.
   type Token is limited record
      State : Boolean := False with Atomic;
   end record;

end Pdflib.Cancellation;
