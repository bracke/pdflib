with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;

--  @summary
--  Bounded name-tree lookup and number-tree reading (ISO 32000-2 7.9.6, 7.9.7).
--
--  @description
--  Trees are untrusted: every node is visited at most once (a node reached
--  twice is a cycle or a shared node and is rejected), depth is bounded by
--  Outline_Depth and every node and entry counts against an entry budget
--  (Navigation_Entries of the query). Lookup descends through /Limits when
--  they are present and well formed and searches every kid otherwise; a
--  key not found that way is searched again in every node (with a warning
--  when found), so a wrong /Limits never hides an entry; the first entry
--  found with a key wins. Number trees out of order are sorted, with a
--  warning, and keep the first entry of a duplicated key.
package Pdflib.Internal.Name_Trees is

   --  Shared bound on entries read by one query.
   --  @field Used Entries and nodes read so far.
   type Entry_Budget is record
      Used : Natural := 0;
   end record;

   --  Looks Key up in the name tree Root.
   --  @param Walk Resolver traversal of the query.
   --  @param Root The tree's root (dictionary or reference).
   --  @param Key The key's bytes.
   --  @param Budget Entry budget of the query.
   --  @param Value The value (unresolved) when Found.
   --  @param Found Whether Key is present.
   --  @param Result Success (also when absent), Invalid_Document (malformed
   --  tree or cycle) or Resource_Limit_Exceeded.
   procedure Find_Name
     (Walk   : in out Resolver.Traversal;
      Root   : Objects.Object;
      Key    : Byte_Array;
      Budget : in out Entry_Budget;
      Value  : out Objects.Object;
      Found  : out Boolean;
      Result : out Status);

   --  @field Key The number.
   --  @field Value Its value (unresolved).
   --  @field Order Position of the entry in tree order.
   type Number_Entry is record
      Key   : Long_Long_Integer := 0;
      Value : Objects.Object;
      Order : Natural := 0;
   end record;

   package Number_Vectors is new Ada.Containers.Vectors (Positive, Number_Entry);

   --  Reads every entry of the number tree Root in ascending key order;
   --  duplicate keys keep the first entry.
   --  @param Walk Resolver traversal of the query.
   --  @param Root The tree's root.
   --  @param Budget Entry budget of the query.
   --  @param Entries The entries.
   --  @param Result Success, Invalid_Document or Resource_Limit_Exceeded.
   procedure Read_Numbers
     (Walk    : in out Resolver.Traversal;
      Root    : Objects.Object;
      Budget  : in out Entry_Budget;
      Entries : out Number_Vectors.Vector;
      Result  : out Status);

   --  @field Key The name's bytes as Latin-1 characters.
   --  @field Value Its value (unresolved).
   type Name_Entry is record
      Key   : Ada.Strings.Unbounded.Unbounded_String;
      Value : Objects.Object;
   end record;

   package Name_Vectors is new Ada.Containers.Vectors (Positive, Name_Entry);

   --  Reads every entry of the name tree Root in tree order (SPECIFICATION D43).
   --  @param Walk Resolver traversal of the query.
   --  @param Root The tree's root.
   --  @param Budget Entry budget of the query.
   --  @param Entries The entries; a key that is not a string is Invalid_Document.
   --  @param Result Success, Invalid_Document or Resource_Limit_Exceeded.
   procedure Read_Names
     (Walk    : in out Resolver.Traversal;
      Root    : Objects.Object;
      Budget  : in out Entry_Budget;
      Entries : out Name_Vectors.Vector;
      Result  : out Status);

   --  Counts one entry against the budget.
   --  @param Walk Resolver traversal of the query (for its profile and diagnostics).
   --  @param Budget Entry budget.
   --  @param Result Success or Resource_Limit_Exceeded.
   procedure Count_Entry (Walk : in out Resolver.Traversal; Budget : in out Entry_Budget; Result : out Status);

end Pdflib.Internal.Name_Trees;
