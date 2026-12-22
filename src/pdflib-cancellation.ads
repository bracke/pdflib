with Ada.Real_Time;

--  @summary
--  Task-safe cooperative cancellation tokens and deadlines.
--
--  @description
--  A Token is a protected flag that any task may set with Request. Long
--  operations poll it at least once per 4096 charged work units and at major
--  allocations and stream blocks. An optional monotonic deadline is checked
--  at the same points; it is cooperative, not a hard real-time guarantee.
--  pdflib never calls back into caller code from a token.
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
   function Is_Requested (Item : Token) return Boolean;

   --  Clears a request so the token can be reused for a new operation.
   --  Must not be called while an operation using the token is in flight.
   procedure Reset (Item : in out Token);

   --  Optional monotonic deadline; No_Deadline means none.
   No_Deadline : constant Ada.Real_Time.Time := Ada.Real_Time.Time_Last;

private

   protected type Flag is
      procedure Set;
      procedure Clear;
      function Get return Boolean;
   private
      Value : Boolean := False;
   end Flag;

   type Token is limited record
      State : Flag;
   end record;

end Pdflib.Cancellation;
