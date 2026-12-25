with Pdflib.Internal.Budgets;
with Pdflib.Internal.Document_State;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Resolver;
with Pdflib.Signatures;
private with Ada.Containers.Indefinite_Vectors;

--  @summary
--  What the revisions after a signed one change, and whether the signature
--  permits it (ISO 32000-2 12.8.2.2 and 12.8.2.4; docs/SPECIFICATION.md D40).
--
--  @description
--  The signed revision is read on its own: the file up to the signature's
--  last signed byte is opened as a second, read-only view, and its
--  cross-reference index is compared with the document's. Every object the
--  later revisions add, replace or free is classified from its current (and,
--  for the catalog, pages and the form dictionary, its signed) version.
--  Anything that cannot be classified is an Other_Changes, never permitted.
package Pdflib.Internal.Signature_Changes is

   use Pdflib.Signatures;

   package Objects renames Pdflib.Internal.Objects;

   --  A FieldMDP lock (ISO 32000-2 Table 256).
   type Lock_Action is (No_Lock, All_Fields, Include, Exclude);

   type Field_Lock is private;

   --  Whether the lock locks anything.
   --  @param Lock The lock.
   --  @return False for No_Lock.
   function Is_Locking (Lock : Field_Lock) return Boolean;

   --  The lock a FieldMDP transform's parameters (or a field's /Lock)
   --  state: /Action and /Fields.
   --  @param Walk Resolution for the /Fields array.
   --  @param Parameters The parameters dictionary.
   --  @param Lock The lock.
   --  @param Result Success or a resolution failure.
   procedure Read_Lock
     (Walk       : in out Pdflib.Internal.Resolver.Traversal;
      Parameters : Objects.Object;
      Lock       : out Field_Lock;
      Result     : out Status);

   --  Classifies the changes after Info.Signed_Bytes and sets Info's
   --  Later_Revisions, Changes and Modifications from Info.Permission and
   --  Lock.
   --  @param State The document.
   --  @param Walk Resolution in the current document.
   --  @param Op The operation.
   --  @param Lock This signature's FieldMDP lock.
   --  @param Info The signature, its integrity and coverage already set.
   --  @param Result Success (an unreadable signed revision gives
   --  Not_Checked), Resource_Limit_Exceeded, Cancelled or IO_Error.
   procedure Analyse
     (State  : Pdflib.Internal.Document_State.State_Access;
      Walk   : in out Pdflib.Internal.Resolver.Traversal;
      Op     : not null access Pdflib.Internal.Budgets.Operation;
      Lock   : Field_Lock;
      Info   : in out Signature_Info;
      Result : out Status);

private

   package Name_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, Wide_Wide_String);

   type Field_Lock is record
      Action : Lock_Action := No_Lock;
      Names  : Name_Vectors.Vector;
   end record;

end Pdflib.Internal.Signature_Changes;
