with Pdflib.Diagnostics;
with Pdflib.Internal.ICC;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;

--  @summary
--  The CMYK OutputIntent profile through which DeviceCMYK is converted
--  (SPECIFICATION D30): the document's, or a page's own (PDF 2.0).
--
--  @description
--  An /OutputIntents array (the catalog's, or a page dictionary's: ISO
--  32000-2 Table 31, PDF 2.0, not inheritable) is examined in array order
--  (at most Max_Entries of its entries, whatever their /S subtype); the first
--  whose /DestOutputProfile stream is a usable four-channel (CMYK) ICC profile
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
--  A page whose dictionary has /OutputIntents uses its own selection; when
--  that array yields no usable CMYK profile the document's applies (the
--  page's warnings stay).
--
--  A Cache keeps the document's selection: the first build that asks reads
--  it (charged to its operation), later builds get the same selection and the
--  same warnings without reading again. It also keeps what each profile
--  stream read as, keyed by the stream's object (at most Max_Profiles
--  streams), so pages sharing an intent profile parse it once per document;
--  a stream past that bound is read again by every build that uses it.
package Pdflib.Internal.Output_Intents is

   --  Entries of /OutputIntents examined.
   Max_Entries : constant := 16;

   --  Profile streams whose outcome a Cache keeps.
   Max_Profiles : constant := 8;

   --  A selected profile.
   --  @field Found Whether a usable CMYK profile was selected.
   --  @field Profile The profile, when Found.
   --  @field Reference The profile stream's object ((0, 0) when it has no object number).
   type Selection is record
      Found     : Boolean := False;
      Profile   : aliased ICC.Profile;
      Reference : Objects.Reference := (0, 0);
   end record;

   --  What a profile stream read as.
   --  @field Usable Whether it is a usable CMYK profile.
   --  @field Profile The profile, when Usable.
   --  @field Warned Whether reading it is a warning.
   --  @field Warning The warning's code, when Warned.
   type Profile_Outcome is record
      Usable  : Boolean := False;
      Profile : ICC.Profile;
      Warned  : Boolean := False;
      Warning : Diagnostics.Code := Diagnostics.Resource_Invalid;
   end record;

   --  A kept profile stream.
   --  @field Reference The stream's object.
   --  @field Value What it read as.
   type Profile_Slot is record
      Reference : Objects.Reference;
      Value     : Profile_Outcome;
   end record;

   --  The kept profile streams.
   type Profile_Slots is array (1 .. Max_Profiles) of Profile_Slot;

   --  The once-per-document selection and the kept profile streams.
   protected type Cache is

      --  Whether the document's selection is kept.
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

      --  What a profile stream read as, when kept.
      --  @param Reference The stream's object.
      --  @param Found Whether it is kept.
      --  @param Value Its outcome, when Found.
      procedure Find_Profile (Reference : Objects.Reference; Found : out Boolean; Value : out Profile_Outcome);

      --  Keeps what a profile stream read as, unless it is kept already
      --  (the first one kept wins) or Max_Profiles streams are.
      --  @param Reference The stream's object.
      --  @param Value Its outcome.
      procedure Keep_Profile (Reference : Objects.Reference; Value : Profile_Outcome);

      --  Profile streams kept.
      --  @return At most Max_Profiles.
      function Profile_Count return Natural;

   private
      Kept  : Boolean := False;
      Value : Selection;
      Notes : Diagnostics.Diagnostic_List;
      Slots : Profile_Slots;
      Count : Natural range 0 .. Max_Profiles := 0;
   end Cache;

   --  Reads the selection of a dictionary's /OutputIntents; warnings go to
   --  Walk's operation.
   --  @param Walk Traversal (accounting, references, stream data).
   --  @param Owner The dictionary holding /OutputIntents (the catalog or a page).
   --  @param Item The selection.
   --  @param Result Success, or Cancelled, IO_Error or Resource_Limit_Exceeded
   --  from the operation.
   --  @param Holder The document's cache of profile streams, or null.
   procedure Read (Walk : in out Resolver.Traversal; Owner : Objects.Object; Item : out Selection;
                   Result : out Status; Holder : access Cache := null);

   --  The document's selection: read on the first call, kept in Holder.
   --  @param Holder The document's cache.
   --  @param Walk Traversal.
   --  @param Catalog The document catalog.
   --  @param Item The selection.
   --  @param Result As for Read.
   procedure Obtain (Holder : not null access Cache; Walk : in out Resolver.Traversal; Catalog : Objects.Object;
                     Item : out Selection; Result : out Status);

   --  The selection for a page: its own /OutputIntents when its dictionary
   --  has the key and a usable CMYK profile is found there, else the
   --  document's (Obtain). The page's warnings are reported either way.
   --  @param Holder The document's cache.
   --  @param Walk Traversal.
   --  @param Page The page dictionary (the key is not inherited).
   --  @param Catalog The document catalog.
   --  @param Item The selection.
   --  @param Result As for Read.
   procedure Obtain_Page (Holder : not null access Cache; Walk : in out Resolver.Traversal;
                          Page, Catalog : Objects.Object; Item : out Selection; Result : out Status);

end Pdflib.Internal.Output_Intents;
