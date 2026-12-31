with Ada.Containers.Ordered_Sets;
with Pdflib.Internal.Budgets;
with Pdflib.Internal.Byte_Buffers;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Object_Writer;
with Pdflib.Internal.Page_Tree;
with Pdflib.Internal.Filters;
with Pdflib.Internal.Resolver;
with Pdflib.Internal.Security;
with Pdflib.Internal.Sources;

package body Pdflib.Page_Copies is

   use type Internal.Objects.Object_Kind;
   use type Internal.Objects.Object_Number;
   use type Internal.Document_State.State_Access;

   package Objects renames Internal.Objects;
   package Writer renames Internal.Object_Writer;
   package Page_Tree renames Internal.Page_Tree;

   Chunk_Bytes : constant := 65_536;
   --  The most text one written object other than stream data may take.
   Object_Ceiling : constant := 64 * 1_048_576;
   --  The first number given to a copied object: 1 is the catalog and 2 the page tree.
   First_Copied : constant := 3;

   package Number_Maps is new Ada.Containers.Ordered_Maps (Objects.Object_Number, Objects.Object_Number, Objects."<");
   package Position_Sets is new Ada.Containers.Ordered_Sets (Positive);
   package Offset_Vectors is new Ada.Containers.Vectors (Positive, Byte_Count);

   --  One object of the new document, by its old reference in its source.
   --  @field Ref Its reference in the source.
   --  @field Value Its value there.
   --  @field Page Its position in the source's page tree when it is a chosen page, else 0.
   --  @field Rotate The page's new /Rotate when it is turned, else -1.
   --  @field Cropped, Crop The page's new /CropBox when it is cropped.
   --  @field Replaced Whether the object is written from Replacing.
   --  @field Choice The page's position in the new document when it is a chosen page, else 0.
   --  @field Resources, XObjects A stamped page's resources and their /XObject, resolved.
   --  @field Contents A stamped page's /Contents: its array, resolved, or its own value.
   --  @field Form, Tail A stamped page's stamp and the content stream that draws it (D61).
   type Copied is record
      Ref    : Objects.Reference;
      Value  : Objects.Object;
      Page   : Natural := 0;
      Rotate : Integer := -1;
      Cropped : Boolean := False;
      Crop   : Geometry.Rectangle;
      Replaced : Boolean := False;
      Choice : Natural := 0;
      Resources, XObjects, Contents : Objects.Object := Objects.Null_Value;
      Form, Tail : Objects.Object_Number := 0;
   end record;
   package Copied_Vectors is new Ada.Containers.Vectors (Positive, Copied);

   type Long_Float_Array is array (Positive range <>) of Long_Float;
   type Number_Table is array (Source_Number) of Number_Maps.Map;
   type Chosen_Table is array (Source_Number) of Position_Sets.Set;
   type Object_Table is array (Source_Number) of Objects.Object;

   --  The label of a chosen page in its source.
   --  @field Has Whether a /PageLabels range covers the page.
   --  @field Style The range's /S, or null.
   --  @field Prefix The range's /P, or null.
   --  @field Number The page's number in its range.
   type Label_Info is record
      Has    : Boolean := False;
      Style  : Objects.Object := Objects.Null_Value;
      Prefix : Objects.Object := Objects.Null_Value;
      Number : Long_Long_Integer := 1;
   end record;
   package Label_Vectors is new Ada.Containers.Vectors (Positive, Label_Info);

   --  An outline entry of a source, in the order read: an entry comes before its children.
   --  @field Source Its document.
   --  @field Title, Dest, Action, Colour, Flags Its /Title, /Dest, /A, /C and /F.
   --  @field Open Whether its /Count is positive.
   --  @field Parent The index of its parent entry, or 0 at the top.
   --  @field Kept Whether its page, or a page of an entry below it, is copied.
   --  @field Number Its number in the new document once kept.
   --  @field Given_Page The position in the chosen pages of a given entry's page, or 0.
   type Outline_Item is record
      Source : Source_Number := 1;
      Title, Dest, Action, Colour, Flags : Objects.Object := Objects.Null_Value;
      Open : Boolean := False;
      Parent : Natural := 0;
      Kept : Boolean := False;
      Number : Objects.Object_Number := 0;
      Given_Page : Natural := 0;
   end record;
   package Item_Vectors is new Ada.Containers.Vectors (Positive, Outline_Item);

   function Is_Type (Value : Objects.Object; Name : String) return Boolean is
     (Objects.Kind (Value) = Objects.Dictionary_Object and then Objects.Is_Name (Objects.Get (Value, "Type"), Name));

   --  Write, with the objects of First that Replacing names replaced, and without the form when Drop_Form.
   procedure Write
     (First  : Documents.Document;
      Second : Documents.Document;
      Pages  : Choice_Vectors.Vector;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access;
      Outline : Outline_Vectors.Vector;
      Replace_Outline : Boolean;
      Replacing : Replacement_Maps.Map;
      Protect : access constant Security.Protection;
      Stamp : Stamping;
      Drop_Form : Boolean := False) is separate;

   procedure Write
     (First  : Documents.Document;
      Second : Documents.Document;
      Pages  : Choice_Vectors.Vector;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null;
      Outline : Outline_Vectors.Vector := Outline_Vectors.Empty_Vector;
      Replace_Outline : Boolean := False;
      Protect : access constant Security.Protection := null;
      Stamp   : Stamping := (others => <>))
   is
   begin
      Write (First, Second, Pages, Emit, Result, Cancel, Outline, Replace_Outline, Replacement_Maps.Empty_Map,
             Protect, Stamp);
   end Write;

   procedure Write_Replacing
     (Doc       : Documents.Document;
      Pages     : Choice_Vectors.Vector;
      Replacing : Replacement_Maps.Map;
      Emit      : not null access procedure (Data : Byte_Array);
      Result    : out Status;
      Cancel    : Cancellation.Token_Access := null;
      Protect   : access constant Security.Protection := null;
      Drop_Form : Boolean := False)
   is
   begin
      if (for some C of Pages => C.Source /= 1) then
         Result := Invalid_Argument;
         return;
      end if;
      Write (Doc, Doc, Pages, Emit, Result, Cancel, Outline_Vectors.Empty_Vector, False, Replacing, Protect,
             (others => <>), Drop_Form);
   end Write_Replacing;

   procedure Write
     (Doc    : Documents.Document;
      Pages  : Choice_Vectors.Vector;
      Emit   : not null access procedure (Data : Byte_Array);
      Result : out Status;
      Cancel : Cancellation.Token_Access := null;
      Outline : Outline_Vectors.Vector := Outline_Vectors.Empty_Vector;
      Replace_Outline : Boolean := False;
      Protect : access constant Security.Protection := null;
      Stamp   : Stamping := (others => <>))
   is
   begin
      if (for some C of Pages => C.Source /= 1) then
         Result := Invalid_Argument;
         return;
      end if;
      Write (Doc, Doc, Pages, Emit, Result, Cancel, Outline, Replace_Outline, Protect, Stamp);
   end Write;

end Pdflib.Page_Copies;
