private with Ada.Containers.Ordered_Maps;
private with Ada.Containers.Vectors;
with Pdflib.Internal.Cross_References;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;

--  @summary
--  Page tree traversal and the ordered page index (ISO 32000-1 §7.7.3).
--
--  @description
--  Build walks the tree from the catalog's /Pages with an explicit stack
--  bounded by Page_Tree_Depth, so recursion depth never depends on the
--  document. Pages are recorded in tree order (Kids order), independent of
--  object numbers. Every node must be an indirect /Type /Pages or /Page
--  dictionary reached exactly once: reaching a node a second time (a cycle or
--  a shared node) is Invalid_Document. A /Parent that names another node is
--  Invalid_Document; an absent /Parent is a warning. /Count is compared with
--  the pages actually found and a mismatch is a warning; storage grows only
--  with pages found, never with /Count, up to Page_Count. Inheritable
--  attributes (Resources, MediaBox, CropBox, Rotate) are resolved through
--  the ancestors and recorded per page as unvalidated objects; geometry is
--  validated when a page is requested.
package Pdflib.Internal.Page_Tree is

   --  One page: its dictionary and its effective inherited attributes
   --  (Null_Value when no node on the path defines them).
   type Page_Entry is record
      Ref        : Objects.Reference;
      Dictionary : Objects.Object;
      Resources  : Objects.Object;
      Media_Box  : Objects.Object;
      Crop_Box   : Objects.Object;
      Rotate     : Objects.Object;
   end record;

   type Page_Index is tagged limited private;

   --  Builds the index from the resolved catalog dictionary.
   --  @param Walk Resolution state of the opening operation.
   --  @param Catalog The catalog dictionary.
   --  @param Index An empty index.
   --  @param Bytes Accounted size of the index on success.
   --  @param Result Success, Invalid_Document, Resource_Limit_Exceeded or
   --  Cancelled.
   procedure Build
     (Walk    : in out Resolver.Traversal;
      Catalog : Objects.Object;
      Index   : in out Page_Index;
      Bytes   : out Byte_Count;
      Result  : out Status);

   --  Repair (SPECIFICATION D28): rebuilds the index from every /Type /Page
   --  dictionary among Candidates (references in file order), after the tree
   --  could not be used. Each candidate is resolved quietly; one that does not
   --  resolve, is not a page or repeats an earlier number is skipped. A page
   --  inherits Resources, MediaBox, CropBox and Rotate along its /Parent chain
   --  as far as it resolves to dictionaries; a chain that revisits a node is
   --  Invalid_Document and one deeper than Page_Tree_Depth is
   --  Resource_Limit_Exceeded, as in Build. A page still without MediaBox gets
   --  US Letter, [0 0 612 792]. Emits Page_Tree_Rebuilt.
   --  @param Walk Resolution state of the opening operation.
   --  @param Candidates Every in-use object, in file order.
   --  @param Index Emptied first.
   --  @param Bytes Accounted size of the index on success.
   --  @param Result Success, Invalid_Document, Resource_Limit_Exceeded,
   --  Cancelled or IO_Error.
   procedure Rebuild
     (Walk       : in out Resolver.Traversal;
      Candidates : Cross_References.Reference_Vectors.Vector;
      Index      : in out Page_Index;
      Bytes      : out Byte_Count;
      Result     : out Status);

   --  Number of pages.
   function Count (Index : Page_Index) return Natural;

   --  Page at a 1-based position.
   function Element (Index : Page_Index; Position : Positive) return Page_Entry
   with Pre => Position <= Count (Index);

   --  The page whose object is Ref (generation included), or 0.
   function Find (Index : Page_Index; Ref : Objects.Reference) return Natural;

private

   package Page_Vectors is new Ada.Containers.Vectors (Positive, Page_Entry);

   package Position_Maps is new Ada.Containers.Ordered_Maps (Objects.Object_Number, Positive, Objects."<");

   type Page_Index is tagged limited record
      Pages     : Page_Vectors.Vector;
      Positions : Position_Maps.Map;   --  page object number to position
   end record;

end Pdflib.Internal.Page_Tree;
