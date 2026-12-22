package body Pdflib.Internal.Document_State is

   function Get (Item : Pdflib.Document_Base'Class) return State_Access is
     (if Item.Core = null then null else State (Item.Core.all)'Unchecked_Access);

   procedure Begin_Query
     (Item   : not null State_Access;
      Op     : in out Budgets.Operation;
      Cancel : Cancellation.Token_Access;
      Result : out Status)
   is
   begin
      Op.Start (Item.Session, Item.Settings, Cancel, Result => Result);
   end Begin_Query;

end Pdflib.Internal.Document_State;
