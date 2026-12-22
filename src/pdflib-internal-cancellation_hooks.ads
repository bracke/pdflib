with Pdflib.Cancellation;

--  @summary
--  Test-only cancellation at a chosen poll.
--
--  @description
--  Every poll of an operation's token (Budgets.Poll: at the operation's
--  start, every Cancellation_Interval work units and wherever work polls
--  directly, such as inside DCT decodes) is an observation. A token armed
--  here counts its observations and, when armed with After > 0, is requested
--  through Cancellation.Request at its After-th observation, which then sees
--  the request. Tests use it to cancel at exact points instead of after a
--  delay. While no token is armed an observation is one atomic read. The
--  hook never calls caller code; like all of Pdflib.Internal it is outside the public API.
package Pdflib.Internal.Cancellation_Hooks is

   --  Arms Token: counting restarts at zero; with After > 0 the token is
   --  requested at the After-th observation, with After = 0 only counted.
   --  At most Max_Armed tokens are armed at once (Program_Error beyond).
   --  @param Token The token.
   --  @param After The observation that requests it, or 0.
   procedure Arm (Token : not null Cancellation.Token_Access; After : Natural);

   --  Forgets Token. Idempotent.
   --  @param Token The token.
   procedure Disarm (Token : not null Cancellation.Token_Access);

   --  @param Token An armed token.
   --  @return Its observations since Arm; 0 when it is not armed.
   function Observed (Token : not null Cancellation.Token_Access) return Natural;

   --  Called by Budgets.Poll before it reads Token.
   --  @param Token The polled token.
   procedure Observe (Token : not null Cancellation.Token_Access);

   Max_Armed : constant := 4;

end Pdflib.Internal.Cancellation_Hooks;
