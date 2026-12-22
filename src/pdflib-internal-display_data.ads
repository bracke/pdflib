with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Pdflib.Display_Commands;
with Pdflib.Internal.Budgets;

--  @summary
--  Storage of one immutable display-list snapshot.
--
--  @description
--  A Snapshot is filled by the content compiler and never modified after
--  Build publishes it. It holds no reference to the document: everything a
--  visitor needs is copied in, and its memory is reserved in its own pool
--  bound to the document's session, so it outlives Document.Close and is
--  released when the owning Display_List is finalized.
package Pdflib.Internal.Display_Data is

   package DC renames Pdflib.Display_Commands;

   package Command_Vectors is new Ada.Containers.Vectors (Positive, DC.Command, DC."=");
   package Segment_Vectors is new Ada.Containers.Vectors (Positive, DC.Segment, DC."=");
   package Float_Vectors is new Ada.Containers.Vectors (Positive, Long_Float);
   package Byte_Vectors is new Ada.Containers.Vectors (Positive, Byte, Interfaces."=");
   package Name_Vectors is new Ada.Containers.Vectors
     (Positive, Ada.Strings.Unbounded.Unbounded_String, Ada.Strings.Unbounded."=");

   --  Accounted sizes per stored element.
   Command_Bytes : constant := 512;
   Segment_Bytes : constant := 64;
   Float_Bytes   : constant := 8;
   Name_Bytes    : constant := 64;

   type Snapshot is limited record
      Pool        : Budgets.Pool;
      Commands    : Command_Vectors.Vector;
      Segments    : Segment_Vectors.Vector;
      Dashes      : Float_Vectors.Vector;
      Bytes       : Byte_Vectors.Vector;
      Names       : Name_Vectors.Vector;
      Complete    : Boolean := False;
      Page_Index  : Positive := 1;
      Page_Width  : Long_Float := 0.0;
      Page_Height : Long_Float := 0.0;
   end record;

   type Snapshot_Access is access Snapshot;

   procedure Free (Item : in out Snapshot_Access);

end Pdflib.Internal.Display_Data;
