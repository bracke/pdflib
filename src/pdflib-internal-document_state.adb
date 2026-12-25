with Ada.Strings.Unbounded;

package body Pdflib.Internal.Document_State is

   protected body Font_Setting is
      procedure Set (Path : String) is
      begin
         Value.Directory := Ada.Strings.Unbounded.To_Unbounded_String (Path);
      end Set;

      procedure Set_CJK
        (Collection : Font_Substitutes.Collection; Style : Font_Substitutes.Style; Path : String; Face : Natural) is
      begin
         Value.CJK (Collection, Style) := (Ada.Strings.Unbounded.To_Unbounded_String (Path), Face);
      end Set_CJK;

      function Get return Font_Substitutes.Settings is (Value);
   end Font_Setting;

   function Get (Item : Pdflib.Document_Base'Class) return State_Access is
     (if Item.Core = null then null else State (Item.Core.all)'Unchecked_Access);

   procedure Begin_Query
     (Item   : not null State_Access;
      Op     : in out Budgets.Operation;
      Cancel : Cancellation.Token_Access;
      Result : out Status;
      Page   : Natural := 0)
   is
   begin
      Op.Start (Item.Session, Item.Settings, Cancel, Result => Result);
      if Result = Success and then Item.Store.Source.Tracked and then not Item.Store.Source.Current then
         Result := IO_Error;
      end if;
      if Result = Success and then Page > 0 then
         Op.Set_Page (Page);   --  every diagnostic of a page query names its page
      end if;
   end Begin_Query;

end Pdflib.Internal.Document_State;
