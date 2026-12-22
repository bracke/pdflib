# Testing

- Suite: `tests/` crate `pdflib_tests`, AUnit. `alr test` at the root builds it and runs
  `tests/bin/pdflib_tests`; the runner sets a failure exit status when any assertion fails, and alr
  propagates it (P01-02 demonstrated: a deliberately failing assertion produced
  `Test action exited with error code 1`; the assertion was then corrected).
- Test routine names carry the acceptance ID they cover (for example `P01-03 concurrent reserve race`),
  so `tools/check_subset` can map `docs/PDF_SUBSET.md` rows to tests.
- Test packages are `Pdflib.Testing.*`: public children of `Pdflib`, which lets their bodies use the
  private `Pdflib.Internal.*` units. The public API smoke crate checks the opposite boundary.
- Fixtures: `tests/fixtures/`, provenance in `tests/fixtures/MANIFEST.md`. Byte-exact structural
  fixtures are produced by the Ada generator `tools/generate_fixtures` and checked for drift.
