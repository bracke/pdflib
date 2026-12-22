with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Resolver;
with Pdflib.Pages;

--  @summary
--  Page boxes, rotation, UserUnit and the canonical transform of one page.
--
--  @description
--  Shared by Pdflib.Pages and the navigation queries, which need the
--  geometry of destination pages within their own operation.
package Pdflib.Internal.Page_Geometry is

   --  Computes the descriptor of a page entry.
   --  @param Walk Resolver traversal of the calling operation.
   --  @param Data The page-tree entry.
   --  @param Index Its 1-based page number.
   --  @param Page The descriptor.
   --  @param Result Success, Invalid_Document (box, rotation or UserUnit
   --  invalid) or a resolver failure.
   procedure Describe
     (Walk   : in out Resolver.Traversal;
      Data   : Page_Tree.Page_Entry;
      Index  : Positive;
      Page   : out Pages.Page_Descriptor;
      Result : out Status);

end Pdflib.Internal.Page_Geometry;
