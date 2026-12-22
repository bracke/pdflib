package body Pdflib.Cancellation is

   protected body Flag is
      procedure Set is
      begin
         Value := True;
      end Set;

      procedure Clear is
      begin
         Value := False;
      end Clear;

      function Get return Boolean is (Value);
   end Flag;

   procedure Request (Item : in out Token) is
   begin
      Item.State.Set;
   end Request;

   function Is_Requested (Item : Token) return Boolean is (Item.State.Get);

   procedure Reset (Item : in out Token) is
   begin
      Item.State.Clear;
   end Reset;

end Pdflib.Cancellation;
