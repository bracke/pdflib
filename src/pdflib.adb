with Ada.Unchecked_Deallocation;

package body Pdflib is

   protected type Account_Protected is
      procedure Initialize (Total : Byte_Count; Operations : Positive);
      procedure Increment;
      procedure Decrement (Remaining : out Natural);
      procedure Reserve (Bytes : Byte_Count; Granted : out Boolean);
      procedure Release (Bytes : Byte_Count; Valid : out Boolean);
      procedure Begin_Operation (Granted : out Boolean);
      procedure End_Operation (Valid : out Boolean);
      procedure Close_Admission;
      function Admission_Open return Boolean;
      function Live return Byte_Count;
      function Peak return Byte_Count;
      function Active return Natural;
      function Limit return Byte_Count;
   private
      References : Natural := 1;
      Total      : Byte_Count := 0;
      Live_Bytes : Byte_Count := 0;
      Peak_Bytes : Byte_Count := 0;
      Max_Ops    : Natural := 0;
      Ops        : Natural := 0;
      Open       : Boolean := True;
   end Account_Protected;

   type Account_State is limited record
      Account : Account_Protected;
   end record;

   protected body Account_Protected is
      procedure Initialize (Total : Byte_Count; Operations : Positive) is
      begin
         Account_Protected.Total := Total;
         Max_Ops := Operations;
      end Initialize;

      procedure Increment is
      begin
         References := References + 1;
      end Increment;

      procedure Decrement (Remaining : out Natural) is
      begin
         References := References - 1;
         Remaining := References;
      end Decrement;

      procedure Reserve (Bytes : Byte_Count; Granted : out Boolean) is
      begin
         if Bytes <= Total - Live_Bytes then
            Live_Bytes := Live_Bytes + Bytes;
            Peak_Bytes := Byte_Count'Max (Peak_Bytes, Live_Bytes);
            Granted := True;
         else
            Granted := False;
         end if;
      end Reserve;

      procedure Release (Bytes : Byte_Count; Valid : out Boolean) is
      begin
         if Bytes <= Live_Bytes then
            Live_Bytes := Live_Bytes - Bytes;
            Valid := True;
         else
            Valid := False;
         end if;
      end Release;

      procedure Begin_Operation (Granted : out Boolean) is
      begin
         if Ops < Max_Ops then
            Ops := Ops + 1;
            Granted := True;
         else
            Granted := False;
         end if;
      end Begin_Operation;

      procedure End_Operation (Valid : out Boolean) is
      begin
         if Ops > 0 then
            Ops := Ops - 1;
            Valid := True;
         else
            Valid := False;
         end if;
      end End_Operation;

      procedure Close_Admission is
      begin
         Open := False;
      end Close_Admission;

      function Admission_Open return Boolean is (Open);
      function Live return Byte_Count is (Live_Bytes);
      function Peak return Byte_Count is (Peak_Bytes);
      function Active return Natural is (Ops);
      function Limit return Byte_Count is (Total);
   end Account_Protected;

   procedure Free is new Ada.Unchecked_Deallocation (Account_State, Account_Access);

   overriding procedure Adjust (Handle : in out Session_Handle) is
   begin
      if Handle.State /= null then
         Handle.State.Account.Increment;
      end if;
   end Adjust;

   overriding procedure Finalize (Handle : in out Session_Handle) is
      Remaining : Natural;
   begin
      if Handle.State /= null then
         Handle.State.Account.Decrement (Remaining);
         if Remaining = 0 then
            Free (Handle.State);
         end if;
         Handle.State := null;
      end if;
   end Finalize;

   function New_Session (Total_Bytes : Byte_Count; Max_Operations : Positive) return Session_Handle is
   begin
      return Result : constant Session_Handle := (Ada.Finalization.Controlled with State => new Account_State) do
         Result.State.Account.Initialize (Total_Bytes, Max_Operations);
      end return;
   end New_Session;

   procedure Reserve (Handle : Session_Handle; Bytes : Byte_Count; Granted : out Boolean) is
   begin
      Handle.State.Account.Reserve (Bytes, Granted);
   end Reserve;

   procedure Release (Handle : Session_Handle; Bytes : Byte_Count) is
      Valid : Boolean;
   begin
      Handle.State.Account.Release (Bytes, Valid);
      if not Valid then
         raise Program_Error with "pdflib: released more bytes than reserved";
      end if;
   end Release;

   procedure Begin_Operation (Handle : Session_Handle; Granted : out Boolean) is
   begin
      Handle.State.Account.Begin_Operation (Granted);
   end Begin_Operation;

   procedure End_Operation (Handle : Session_Handle) is
      Valid : Boolean;
   begin
      Handle.State.Account.End_Operation (Valid);
      if not Valid then
         raise Program_Error with "pdflib: operation ended twice";
      end if;
   end End_Operation;

   procedure Close_Admission (Handle : Session_Handle) is
   begin
      Handle.State.Account.Close_Admission;
   end Close_Admission;

   function Admission_Open (Handle : Session_Handle) return Boolean is (Handle.State.Account.Admission_Open);
   function Live_Bytes (Handle : Session_Handle) return Byte_Count is (Handle.State.Account.Live);
   function Peak_Bytes (Handle : Session_Handle) return Byte_Count is (Handle.State.Account.Peak);
   function Active_Operations (Handle : Session_Handle) return Natural is (Handle.State.Account.Active);
   function Total_Bytes_Limit (Handle : Session_Handle) return Byte_Count is (Handle.State.Account.Limit);

end Pdflib;
