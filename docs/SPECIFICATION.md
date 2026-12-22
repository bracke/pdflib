# Specification

The normative specification is `../pdflib_implementation_plan.md`. This file records decisions made
during implementation that refine it.

- D1 (phase 1): i18n is not a dependency (it needs a ~313 MB runtime data directory and lacks case
  folding and bidi); search folding/NFC will use a narrowly scoped internal implementation with pinned
  Unicode data (see DEPENDENCIES.md).
- D2 (phase 1): `gnat_native = "=15.2.1"`; its gnatls reports `15.2.0`, which check_all accepts.
- D3 (phase 1): tools are a separate `tools/` crate (`pdflib_tools`) as §6 specifies.
