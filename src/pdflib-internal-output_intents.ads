with Pdflib.Diagnostics;
with Pdflib.Internal.ICC;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;

--  @summary
--  The document's CMYK OutputIntent profile, through which DeviceCMYK is
--  converted (SPECIFICATION D30).
--
--  @description
--  The catalog's /OutputIntents entries are examined in array order (at most
--  Max_Entries of them, whatever their /S subtype); the first whose
--  /DestOutputProfile stream is a usable four-channel (CMYK) ICC profile
--  (Pdflib.Internal.ICC with the Function_Samples ceiling) is selected. An
--  entry whose profile stream declares /N other than 4 is an RGB or gray
--  intent and is skipped silently, as is one without /N whose profile is not
--  CMYK; /DestOutputProfileRef (an external profile) is never followed. A
--  four-channel profile that cannot be used is skipped with a warning
--  (Resource_Invalid when malformed or undecodable, Colour_Space_Unsupported
--  when outside what is read, Limit_Exceeded when its tables exceed
--  Function_Samples) and the next entry is tried; nothing here fails a
--  build except cancellation, I/O errors and the operation's own limits.
--
--  A Cache keeps the outcome for the document: the first build that asks
--  reads the profile (charged to its operation), later builds get the same
--  selection and the same warnings without reading again.
package Pdflib.Internal.Output_Intents is

   --  Entries of /OutputIntents examined.
   Max_Entries : constant := 16;

   --  A selected profile.
   --  @field Found Whether a usable CMYK profile was selected.
   --  @field Profile The profile, when Found.
   --  @field Reference The profile stream's reference ((0, 0) for a direct stream).
   type Selection is record
      Found     : Boolean := False;
      Profile   : aliased ICC.Profile;
      Reference : Objects.Reference := (0, 0);
   end record;

   --  Reads the selection of a catalog; warnings go to Walk's operation.
   --  @param Walk Traversal (accounting, references, stream data).
   --  @param Catalog The document catalog.
   --  @param Item The selection.
   --  @param Result Success, or Cancelled, IO_Error or Resource_Limit_Exceeded
   --  from the operation.
   procedure Read (Walk : in out Resolver.Traversal; Catalog : Objects.Object; Item : out Selection;
                   Result : out Status);

   --  The once-per-document selection.
   protected type Cache is

      --  Whether a selection is kept.
      --  @return True after Keep.
      function Is_Kept return Boolean;

      --  The kept selection and the warnings its reading produced.
      --  @param Item The selection.
      --  @param Messages The warnings.
      procedure Get (Item : out Selection; Messages : out Diagnostics.Diagnostic_List);

      --  Keeps a selection; the first one kept wins.
      --  @param Item The selection.
      --  @param Messages The warnings its reading produced.
      procedure Keep (Item : Selection; Messages : Diagnostics.Diagnostic_List);

   private
      Kept  : Boolean := False;
      Value : Selection;
      Notes : Diagnostics.Diagnostic_List;
   end Cache;

   --  The document's selection: read on the first call, kept in Holder.
   --  @param Holder The document's cache.
   --  @param Walk Traversal.
   --  @param Catalog The document catalog.
   --  @param Item The selection.
   --  @param Result As for Read.
   procedure Obtain (Holder : in out Cache; Walk : in out Resolver.Traversal; Catalog : Objects.Object;
                     Item : out Selection; Result : out Status);

end Pdflib.Internal.Output_Intents;
