--  @summary
--  Shared session contexts: one limit profile and one live-byte and
--  concurrency account shared by several documents.
--
--  @description
--  A Context is optional: a document opened without one gets a private
--  context with the same accounting model. Documents, display-list snapshots
--  and owned outputs retain the context's accounting state through an
--  internal reference count, so finalizing the caller's Context object closes
--  admission of new documents but never invalidates operations that already
--  hold it. The profile is fixed at Create; there is no call to change shared
--  limits afterwards. All queries are task-safe.

with Pdflib.Limits;
private with Ada.Finalization;

package Pdflib.Contexts is

   --  A shared accounting context. Limited and controlled: not copyable.
   type Context is tagged limited private;

   --  Validates Profile and makes Item an open context.
   --  @param Item A context that is not yet created.
   --  @param Profile The limit profile; validated with Limits.Validate.
   --  @param Result Success, Invalid_State when Item is already created, or
   --  Invalid_Argument when Profile is rejected.
   procedure Create
     (Item    : in out Context;
      Profile : Limits.Limit_Profile := Limits.Default_Profile;
      Result  : out Status);

   --  Closes admission of new documents and releases the caller's handle.
   --  Idempotent. Documents already opened keep a valid account.
   --  @param Item The context; afterwards Is_Open (Item) is False.
   procedure Destroy (Item : in out Context);

   --  Whether Item was created and not destroyed.
   --  @param Item The context.
   --  @return True between a successful Create and Destroy.
   function Is_Open (Item : Context) return Boolean;

   --  The profile given to the last successful Create; Default_Profile when
   --  Item was never created. Destroy does not reset it.
   --  @param Item The context.
   --  @return The stored limit profile.
   function Profile (Item : Context) return Limits.Limit_Profile;

   --  Bytes currently charged to the context by all holders.
   --  @param Item An open context.
   --  @return The live byte count of the shared account.
   function Live_Bytes (Item : Context) return Byte_Count
   with Pre => Is_Open (Item);

   --  Largest Live_Bytes observed.
   --  @param Item An open context.
   --  @return The peak live byte count since Create.
   function Peak_Bytes (Item : Context) return Byte_Count
   with Pre => Is_Open (Item);

   --  Operations currently admitted.
   --  @param Item An open context.
   --  @return The number of operations admitted and not yet finished.
   function Active_Operations (Item : Context) return Natural
   with Pre => Is_Open (Item);

   --  The context's accounting reference, used by Documents.Open.
   --  @param Item An open context.
   --  @return An opaque handle that keeps the account alive.
   function Session (Item : Context) return Session_Handle
   with Pre => Is_Open (Item);

private

   type Context is new Ada.Finalization.Limited_Controlled with record
      Session  : Session_Handle;
      Settings : Limits.Limit_Profile := Limits.Default_Profile;
   end record;

   --  Calls Destroy, so finalizing a context closes admission.
   --  @param Item The context being finalized.
   overriding procedure Finalize (Item : in out Context);

   --  Returns the stored session handle.
   --  @param Item An open context.
   --  @return The handle held by Item.
   function Session (Item : Context) return Session_Handle is (Item.Session);

end Pdflib.Contexts;
