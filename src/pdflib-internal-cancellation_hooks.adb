package body Pdflib.Internal.Cancellation_Hooks is

   use type Cancellation.Token_Access;

   type Entry_State is record
      Token : Cancellation.Token_Access := null;
      After : Natural := 0;
      Seen  : Natural := 0;
   end record;

   type Entry_Array is array (1 .. Max_Armed) of Entry_State;

   --  Number of armed tokens; read without a lock on every poll.
   Armed : Natural := 0
   with Atomic;

   protected Registry is
      procedure Arm (Token : Cancellation.Token_Access; After : Natural);
      procedure Disarm (Token : Cancellation.Token_Access);
      function Observed (Token : Cancellation.Token_Access) return Natural;
      --  Counts one observation; Fire when it is the arming one.
      procedure Observe (Token : Cancellation.Token_Access; Fire : out Boolean);
   private
      Items : Entry_Array;
   end Registry;

   protected body Registry is
      procedure Arm (Token : Cancellation.Token_Access; After : Natural) is
         Free : Natural := 0;
      begin
         for K in Items'Range loop
            if Items (K).Token = Token then
               Items (K) := (Token, After, 0);
               return;
            elsif Items (K).Token = null and then Free = 0 then
               Free := K;
            end if;
         end loop;
         if Free = 0 then
            raise Program_Error with "more than Max_Armed armed tokens";
         end if;
         Items (Free) := (Token, After, 0);
         Armed := Armed + 1;
      end Arm;

      procedure Disarm (Token : Cancellation.Token_Access) is
      begin
         for K in Items'Range loop
            if Items (K).Token = Token then
               Items (K) := (others => <>);
               Armed := Armed - 1;
            end if;
         end loop;
      end Disarm;

      function Observed (Token : Cancellation.Token_Access) return Natural is
      begin
         for Item of Items loop
            if Item.Token = Token then
               return Item.Seen;
            end if;
         end loop;
         return 0;
      end Observed;

      procedure Observe (Token : Cancellation.Token_Access; Fire : out Boolean) is
      begin
         Fire := False;
         for Item of Items loop
            if Item.Token = Token then
               if Item.Seen < Natural'Last then
                  Item.Seen := Item.Seen + 1;
               end if;
               Fire := Item.After > 0 and then Item.Seen = Item.After;
            end if;
         end loop;
      end Observe;
   end Registry;

   procedure Arm (Token : not null Cancellation.Token_Access; After : Natural) is
   begin
      Registry.Arm (Token, After);
   end Arm;

   procedure Disarm (Token : not null Cancellation.Token_Access) is
   begin
      Registry.Disarm (Token);
   end Disarm;

   function Observed (Token : not null Cancellation.Token_Access) return Natural is (Registry.Observed (Token));

   procedure Observe (Token : not null Cancellation.Token_Access) is
      Fire : Boolean;
   begin
      if Armed = 0 then
         return;
      end if;
      Registry.Observe (Token, Fire);
      if Fire then
         Cancellation.Request (Token.all);   --  outside the registry's lock
      end if;
   end Observe;

end Pdflib.Internal.Cancellation_Hooks;
