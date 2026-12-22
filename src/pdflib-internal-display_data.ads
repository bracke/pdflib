with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Pdflib.Display_Commands;
with Pdflib.Geometry;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Functions;
with Pdflib.Internal.Image_Cache;
with Pdflib.Internal.Shadings;
with Pdflib.Limits;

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
   package Image_Vectors is new Ada.Containers.Vectors (Positive, Image_Cache.Handle, Image_Cache."=");

   type Box_Values is array (1 .. 4) of Long_Float;

   type Pattern_Kind is (Tiling, Shaded);

   --  One use of a pattern: Matrix maps pattern space to the space of the
   --  program that uses it. Tiling patterns run Program (a range of
   --  Programs) in each cell, clipped to BBox; uncoloured ones in the colour
   --  of the painting command.
   type Pattern is record
      Kind       : Pattern_Kind := Tiling;
      Program    : DC.Item_Range;
      Matrix     : Geometry.Matrix := Geometry.Identity;
      BBox       : Box_Values := [others => 0.0];
      X_Step     : Long_Float := 1.0;
      Y_Step     : Long_Float := 1.0;
      Uncoloured : Boolean := False;
      Shading    : Natural := 0;
   end record;

   type Mask_Kind is (Alpha_Mask, Luminosity_Mask);

   --  A soft mask: Program (the mask group, with its BBox clip) runs in the
   --  space given by Matrix relative to the program that set the mask.
   type Soft_Mask is record
      Kind     : Mask_Kind := Luminosity_Mask;
      Program  : DC.Item_Range;
      Matrix   : Geometry.Matrix := Geometry.Identity;
      Backdrop : DC.Colour := DC.Black;   --  BC, converted
      Transfer : Functions.Function_Id := Functions.No_Function;
   end record;

   package Pattern_Vectors is new Ada.Containers.Vectors (Positive, Pattern);
   package Mask_Vectors is new Ada.Containers.Vectors (Positive, Soft_Mask);
   package Shading_Vectors is new Ada.Containers.Vectors (Positive, Shadings.Shading, Shadings."=");

   package Name_Vectors is new Ada.Containers.Vectors
     (Positive, Ada.Strings.Unbounded.Unbounded_String, Ada.Strings.Unbounded."=");

   --  One shown glyph, kept for text extraction (ISO 32000-2 §9.4.4).
   --  @field Run The Text_Run command of its string (0: inside a pattern
   --  cell or mask group, or hidden).
   --  @field Code_First Index in Bytes of its code's first byte.
   --  @field Code_Length Bytes of the code.
   --  @field Code The code's value.
   --  @field Font The build's font entry.
   --  @field Glyph The glyph index (0 when unmapped).
   --  @field Unicode The scalar its glyph name gives, or -1.
   --  @field Placement Text space (an em) to user space at the glyph.
   --  @field Advance User-space displacement to the next glyph.
   --  @field Visible Whether the glyph paints (render mode 3 and 7 do not).
   type Cluster is record
      Run         : Natural := 0;
      Code_First  : Positive := 1;
      Code_Length : Natural := 0;
      Code        : Interfaces.Unsigned_32 := 0;
      Font        : Natural := 0;
      Glyph       : Natural := 0;
      Unicode     : Integer := -1;
      Placement   : Geometry.Matrix := Geometry.Identity;
      Advance     : Geometry.Point := (0.0, 0.0);
      Visible     : Boolean := True;
   end record;

   package Cluster_Vectors is new Ada.Containers.Vectors (Positive, Cluster);

   --  Accounted sizes per stored element.
   Command_Bytes : constant := 512;
   Segment_Bytes : constant := 64;
   Float_Bytes   : constant := 8;
   Name_Bytes    : constant := 64;
   Cluster_Bytes : constant := 160;

   type Snapshot is new Pdflib.Snapshot_Core with record
      Pool        : Budgets.Pool;
      Commands    : Command_Vectors.Vector;
      Segments    : Segment_Vectors.Vector;
      Dashes      : Float_Vectors.Vector;
      Bytes       : Byte_Vectors.Vector;
      Names       : Name_Vectors.Vector;
      Images      : Image_Vectors.Vector;   --  shared decoded images, released with the snapshot
      Programs    : Command_Vectors.Vector; --  pattern cells and soft-mask groups (ranges)
      Patterns    : Pattern_Vectors.Vector;
      Masks       : Mask_Vectors.Vector;
      Shadings    : Shading_Vectors.Vector;
      Clusters    : Cluster_Vectors.Vector; --  shown glyphs in order
      Functions   : Pdflib.Internal.Functions.Store;
      Complete    : Boolean := False;
      Page_Index  : Positive := 1;
      Page_Width  : Long_Float := 0.0;
      Page_Height : Long_Float := 0.0;
      Session     : Session_Handle;                              --  for operations after Close
      Profile     : Limits.Limit_Profile := Limits.Default_Profile;
   end record;

   type Snapshot_Access is access all Snapshot;

   --  Allocates an empty snapshot.
   function Create return Snapshot_Access;

   --  Finalizes and deallocates a snapshot made by Create; sets Item null.
   procedure Free (Item : in out Snapshot_Access);

   --  The snapshot of a list, or null when it is not built.
   function Get (List : Pdflib.Display_List_Base'Class) return Snapshot_Access;

   --  Installs Item as the list's snapshot (the list must not hold one).
   procedure Set (List : in out Pdflib.Display_List_Base'Class; Item : Snapshot_Access);

   --  Frees the list's snapshot, if any.
   procedure Clear (List : in out Pdflib.Display_List_Base'Class);

end Pdflib.Internal.Display_Data;
