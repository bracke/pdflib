with Pdflib.Cancellation;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Font_Substitutes;
with Pdflib.Internal.Image_Cache;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Output_Intents;
with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Resolver;
with Pdflib.Limits;

--  @summary
--  The internal state of an open document, reached by facade packages
--  through Pdflib.Document_Base.
--
--  @description
--  A State is created by Pdflib.Documents on a successful open and is
--  immutable afterwards except for the resolver's protected caches, so
--  concurrent queries share it safely. Each query runs in its own
--  Budgets.Operation started with Begin_Query.
package Pdflib.Internal.Document_State is

   --  The caller's substitute fonts, set while builds may run.
   protected type Font_Setting is
      procedure Set (Path : String);
      procedure Set_CJK
        (Collection : Font_Substitutes.Collection; Style : Font_Substitutes.Style; Path : String; Face : Natural);
      function Get return Font_Substitutes.Settings;
   private
      Value : Font_Substitutes.Settings;
   end Font_Setting;

   type State is new Pdflib.Document_Core with record
      Store    : aliased Resolver.Store;
      Pages    : Page_Tree.Page_Index;
      Catalog  : Objects.Object;
      Session  : Session_Handle;
      Settings : Limits.Limit_Profile := Limits.Default_Profile;
      Images   : aliased Image_Cache.Cache;   --  decoded images shared by builds
      Output_Intent : aliased Output_Intents.Cache;   --  the CMYK OutputIntent profile, read once (D30)
      Fonts    : Font_Setting;                --  substitute fonts (none at first)
      Repaired : Boolean := False;            --  repair was applied at open (SPECIFICATION D28)
      Pages_Rebuilt : Boolean := False;       --  the page list was rebuilt from the page objects (D28 E)
      Found_Catalog : Objects.Reference := (0, 0);   --  the catalog repair found, when not the trailer's /Root
   end record;

   type State_Access is access all State;

   --  The state of a document, or null when it is closed.
   --  @param Item A document.
   --  @return Its state.
   function Get (Item : Pdflib.Document_Base'Class) return State_Access;

   --  Starts a query operation on the document's context.
   --  @param Item An open document's state.
   --  @param Op A fresh operation.
   --  @param Cancel Optional cancellation token.
   --  @param Result Success, Invalid_State (context admits no more
   --  operations) or Resource_Limit_Exceeded.
   procedure Begin_Query
     (Item   : not null State_Access;
      Op     : in out Budgets.Operation;
      Cancel : Cancellation.Token_Access;
      Result : out Status;
      Page   : Natural := 0);

end Pdflib.Internal.Document_State;
