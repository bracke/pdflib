package body Pdflib.Cancellation is

   procedure Request (Item : in out Token) is
   begin
      Item.State := True;
   end Request;

   function Is_Requested (Item : Token) return Boolean is (Item.State);

   procedure Reset (Item : in out Token) is
   begin
      Item.State := False;
   end Reset;

end Pdflib.Cancellation;
