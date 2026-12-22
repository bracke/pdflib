with Pdflib.Internal.Document_State;
with Pdflib.Internal.Name_Trees;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;
with Pdflib.Navigation;

--  @summary
--  Reads destinations and actions into inert Navigation values.
--
--  @description
--  Malformed destinations give an invalid value and a Destination_Invalid
--  warning (Result stays Success); only resolver, limit and tree-structure
--  failures are reported through Result. Actions are never performed.
package Pdflib.Internal.Destinations is

   --  The document being queried (its catalog and page index).
   --  @field State The open document's state.
   type Document_View is record
      State : Document_State.State_Access;
   end record;

   --  Reads a destination: an explicit array, a name (catalog /Dests), a
   --  string (/Names /Dests tree) or a dictionary with /D.
   --  @param Walk Resolver traversal of the query.
   --  @param View The document.
   --  @param Value The destination value (unresolved).
   --  @param Budget Entry budget of the query.
   --  @param Target The destination.
   --  @param Result Success, Invalid_Document (name tree malformed) or
   --  Resource_Limit_Exceeded.
   procedure Read_Destination
     (Walk   : in out Resolver.Traversal;
      View   : Document_View;
      Value  : Objects.Object;
      Budget : in out Name_Trees.Entry_Budget;
      Target : out Navigation.Destination;
      Result : out Status);

   --  Reads the target of an outline item or link: /Dest, else /A.
   --  @param Walk Resolver traversal of the query.
   --  @param View The document.
   --  @param Dict The outline item or annotation dictionary.
   --  @param Budget Entry budget of the query.
   --  @param Target The target.
   --  @param Result As for Read_Destination.
   procedure Read_Target
     (Walk   : in out Resolver.Traversal;
      View   : Document_View;
      Dict   : Objects.Object;
      Budget : in out Name_Trees.Entry_Budget;
      Target : out Navigation.Link_Target;
      Result : out Status);

   --  Reads an action dictionary (or an explicit destination, as allowed
   --  for /OpenAction).
   --  @param Walk Resolver traversal of the query.
   --  @param View The document.
   --  @param Value The action (unresolved).
   --  @param Budget Entry budget of the query.
   --  @param Target The target.
   --  @param Result As for Read_Destination.
   procedure Read_Action
     (Walk   : in out Resolver.Traversal;
      View   : Document_View;
      Value  : Objects.Object;
      Budget : in out Name_Trees.Entry_Budget;
      Target : out Navigation.Link_Target;
      Result : out Status);

end Pdflib.Internal.Destinations;
