with Pdflib.Internal.Cancellation_Hooks;

package body Pdflib.Internal.Budgets is

   use type Ada.Real_Time.Time;
   use type Cancellation.Token_Access;

   procedure Bind (Item : in out Pool; Session : Session_Handle; Ceiling : Byte_Count) is
   begin
      Item.Session := Session;
      Item.Ceiling := Ceiling;
      Item.Reserved := 0;
      Item.Bound := True;
   end Bind;

   function Is_Bound (Item : Pool) return Boolean is (Item.Bound);

   procedure Reserve (Item : in out Pool; Bytes : Byte_Count; Result : out Status) is
      Granted : Boolean;
   begin
      if Bytes > Item.Ceiling - Item.Reserved then
         Result := Resource_Limit_Exceeded;
         return;
      end if;
      Pdflib.Reserve (Item.Session, Bytes, Granted);
      if not Granted then
         Result := Resource_Limit_Exceeded;
         return;
      end if;
      Item.Reserved := Item.Reserved + Bytes;
      Result := Success;
   end Reserve;

   procedure Release (Item : in out Pool; Bytes : Byte_Count) is
   begin
      Pdflib.Release (Item.Session, Bytes);
      Item.Reserved := Item.Reserved - Bytes;
   end Release;

   function Reserved (Item : Pool) return Byte_Count is (Item.Reserved);

   procedure Release_All (Item : in out Pool) is
   begin
      if Item.Bound then
         if Item.Reserved > 0 then
            Pdflib.Release (Item.Session, Item.Reserved);
         end if;
         Item.Reserved := 0;
         Item.Bound := False;
         Item.Session := No_Session;
      end if;
   end Release_All;

   overriding procedure Finalize (Item : in out Pool) is
   begin
      Release_All (Item);
   end Finalize;

   procedure Start
     (Item     : in out Operation;
      Session  : Session_Handle;
      Profile  : Limits.Limit_Profile;
      Cancel   : Cancellation.Token_Access := null;
      Deadline : Ada.Real_Time.Time := Cancellation.No_Deadline;
      Result   : out Status)
   is
      Granted : Boolean;
   begin
      if Item.Started or else Is_Null (Session) then
         Result := Invalid_State;
         return;
      end if;
      Begin_Operation (Session, Granted);
      if not Granted then
         Item.List.Clear;
         Item.List.Set_Capacity (Positive (Profile.Diagnostic_Count));
         Item.At_Place := Nowhere;
         Note (Item, Diagnostics.Limit_Exceeded, Diagnostics.Error);   --  Max_Concurrent_Operations
         Result := Resource_Limit_Exceeded;
         return;
      end if;
      Item.Session := Session;
      Item.Settings := Profile;
      Item.Cancel := Cancel;
      Item.Deadline := Deadline;
      Item.Work := 0;
      Item.Since_Poll := 0;
      Item.Decoded := 0;
      Item.At_Place := Nowhere;
      Item.List.Clear;
      Item.List.Set_Capacity (Positive (Profile.Diagnostic_Count));
      Item.Work_Pool.Bind (Session, Profile.Operation_Work_Bytes);
      Item.Started := True;
      --  A token requested (or a deadline passed) before the start cancels
      --  at once; the operation is then not admitted, its diagnostic kept.
      Result := Poll (Item);
      if Result /= Success then
         Finish (Item);
      end if;
   end Start;

   function Is_Started (Item : Operation) return Boolean is (Item.Started);

   procedure Finish (Item : in out Operation) is
   begin
      if Item.Started then
         Item.Work_Pool.Release_All;
         End_Operation (Item.Session);
         Item.Session := No_Session;
         Item.Started := False;
      end if;
   end Finish;

   function Profile (Item : Operation) return Limits.Limit_Profile is (Item.Settings);

   procedure Reserve_Work (Item : in out Operation; Bytes : Byte_Count; Result : out Status) is
   begin
      Item.Work_Pool.Reserve (Bytes, Result);
      if Result /= Success then
         Note (Item, Diagnostics.Limit_Exceeded, Diagnostics.Error);
      end if;
   end Reserve_Work;

   procedure Release_Work (Item : in out Operation; Bytes : Byte_Count) is
   begin
      Item.Work_Pool.Release (Bytes);
   end Release_Work;

   function Work_Remaining (Item : Operation) return Byte_Count is
     (Byte_Count'Max (0, Item.Settings.Operation_Work_Bytes - Item.Work_Pool.Reserved));

   function Poll (Item : in out Operation) return Status is
   begin
      Item.Since_Poll := 0;
      if Item.Cancel /= null then
         Cancellation_Hooks.Observe (Item.Cancel);
      end if;
      if Item.Cancel /= null and then Cancellation.Is_Requested (Item.Cancel.all) then
         Note (Item, Diagnostics.Operation_Cancelled, Diagnostics.Error);
         return Cancelled;
      end if;
      if Item.Deadline /= Cancellation.No_Deadline and then Ada.Real_Time.Clock >= Item.Deadline then
         Note (Item, Diagnostics.Deadline_Passed, Diagnostics.Error);
         return Cancelled;
      end if;
      return Success;
   end Poll;

   procedure Charge (Item : in out Operation; Units : Byte_Count; Result : out Status) is
      Limit : constant Byte_Count := Item.Settings.Work_Units;
   begin
      if Units > Limit - Item.Work then
         Item.Work := Limit;
         Note (Item, Diagnostics.Limit_Exceeded, Diagnostics.Error);
         Result := Resource_Limit_Exceeded;
         return;
      end if;
      Item.Work := Item.Work + Units;
      Item.Since_Poll := Item.Since_Poll + Units;
      if Item.Since_Poll >= Cancellation_Interval then
         Result := Poll (Item);
      else
         Result := Success;
      end if;
   end Charge;

   procedure Charge_Decoded (Item : in out Operation; Bytes : Byte_Count; Result : out Status) is
      Limit : constant Byte_Count := Item.Settings.Total_Decoded_Bytes;
   begin
      if Bytes > Limit - Item.Decoded then
         Note (Item, Diagnostics.Limit_Exceeded, Diagnostics.Error);
         Result := Resource_Limit_Exceeded;
         return;
      end if;
      Item.Decoded := Item.Decoded + Bytes;
      Result := Success;
   end Charge_Decoded;

   function Work_Used (Item : Operation) return Byte_Count is (Item.Work);

   function Decoded_Used (Item : Operation) return Byte_Count is (Item.Decoded);

   function Messages (Item : in out Operation) return Diagnostics_Access is
     (Item.List'Unchecked_Access);

   procedure Set_Quiet (Item : in out Operation; Quiet : Boolean) is
   begin
      Item.Quiet := Quiet;
   end Set_Quiet;

   function Is_Quiet (Item : Operation) return Boolean is (Item.Quiet);

   function Here (Item : Operation) return Location is (Item.At_Place);

   procedure Set_Location (Item : in out Operation; Value : Location) is
   begin
      Item.At_Place := Value;
   end Set_Location;

   procedure Set_Page (Item : in out Operation; Page : Positive) is
   begin
      Item.At_Place := (Page => Long_Long_Integer (Page), others => <>);
   end Set_Page;

   procedure Set_Object (Item : in out Operation; Number, Generation : Long_Long_Integer) is
   begin
      Item.At_Place.Object_Number := Number;
      Item.At_Place.Generation := Generation;
   end Set_Object;

   procedure Set_Operator (Item : in out Operation; Name : String) is
      Padded : Diagnostics.Operator_Name := Diagnostics.No_Operator;
   begin
      Padded (1 .. Name'Length) := Name;
      Item.At_Place.Operator := Padded;
   end Set_Operator;

   procedure Note
     (Item       : in out Operation;
      Id         : Diagnostics.Code;
      Level      : Diagnostics.Severity;
      Offset     : Long_Long_Integer := Diagnostics.No_Value;
      Arguments  : Argument_List := No_Arguments;
      Object     : Long_Long_Integer := Diagnostics.No_Value;
      Generation : Long_Long_Integer := Diagnostics.No_Value)
   is
      Value : Diagnostics.Diagnostic :=
        (Id             => Id,
         Level          => Level,
         Offset         => Offset,
         Object_Number  => Item.At_Place.Object_Number,
         Generation     => Item.At_Place.Generation,
         Page           => Item.At_Place.Page,
         Operator       => Item.At_Place.Operator,
         Argument_Count => Arguments'Length,
         Arguments      => [others => 0]);
   begin
      if Item.Quiet
        and then (Diagnostics."/=" (Level, Diagnostics.Error)
                  or else Id not in Diagnostics.Limit_Exceeded | Diagnostics.Operation_Cancelled
                                  | Diagnostics.Deadline_Passed | Diagnostics.Source_Read_Failed)
      then
         return;
      end if;
      if Object /= Diagnostics.No_Value then
         Value.Object_Number := Object;
         Value.Generation := Generation;
      end if;
      for K in Arguments'Range loop
         Value.Arguments (K - Arguments'First + 1) := Arguments (K);
      end loop;
      Item.List.Add (Value);
   end Note;

   procedure Fail
     (Item       : in out Operation;
      Id         : Diagnostics.Code;
      Value      : Status;
      Result     : out Status;
      Offset     : Long_Long_Integer := Diagnostics.No_Value;
      Arguments  : Argument_List := No_Arguments;
      Object     : Long_Long_Integer := Diagnostics.No_Value;
      Generation : Long_Long_Integer := Diagnostics.No_Value)
   is
   begin
      Note (Item, Id, Diagnostics.Error, Offset, Arguments, Object, Generation);
      Result := Value;
   end Fail;

   overriding procedure Finalize (Item : in out Operation) is
   begin
      Finish (Item);
   end Finalize;

end Pdflib.Internal.Budgets;
