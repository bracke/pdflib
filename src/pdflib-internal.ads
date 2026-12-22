--  @summary
--  Private implementation hierarchy of pdflib.
--
--  @description
--  Packages under Pdflib.Internal are not part of the stable public API.
--  Consumers must not with them; the public API smoke crate checks that the
--  documented public packages suffice.
private package Pdflib.Internal
  with Preelaborate
is

   --  An owned heap byte buffer, shared by sources, filters and caches.
   type Byte_Array_Access is access Byte_Array;

end Pdflib.Internal;
