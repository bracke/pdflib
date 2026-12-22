# Specification

The normative specification is `../pdflib_implementation_plan.md`. This file records decisions made
during implementation that refine it.

- D1 (phase 1): i18n is not a dependency (it needs a ~313 MB runtime data directory and lacks case
  folding and bidi); search folding/NFC will use a narrowly scoped internal implementation with pinned
  Unicode data (see DEPENDENCIES.md).
- D2 (phase 1): `gnat_native = "=15.2.1"`; its gnatls reports `15.2.0`, which check_all accepts.
- D3 (phase 1): tools are a separate `tools/` crate (`pdflib_tools`) as §6 specifies.
- D4 (phase 4): hybrid files (ISO 32000-1 §7.5.8.4). A /XRefStm stream belongs to the same revision
  as its classic table and is merged before /Prev is followed. It supplies entries the table omits or
  lists as free; an in-use table entry that the stream contradicts is `Invalid_Document`
  (`pdf.syntax.xref_malformed`) rather than either side winning silently.
- D5 (phase 4): references to an object number that no revision lists, to a free entry, or with a
  generation different from the newest in-use entry resolve to null with warning
  `pdf.syntax.object_missing` (ISO 32000-1 §7.3.10). A listed object whose bytes are not the expected
  indirect object (wrong header, generation or offset) is `Invalid_Document`.
- D6 (phase 4): the tail is the last 1,024 bytes. After the last `%%EOF` only PDF whitespace
  (NUL, HT, LF, FF, CR, space) is tolerated; `startxref`, one integer and `%%EOF` must be in that region.
  The header `%PDF-M.m` must start at offset 0; accepted versions are 1.0-1.7 and 2.0. No
  reconstruction by scanning.
- D7 (phase 4): any `/Encrypt` in the effective trailer is `Encrypted_Document`
  (`pdf.syntax.encryption_present`), decided before the catalog or any other ordinary object is
  parsed. No decryption is implemented.
