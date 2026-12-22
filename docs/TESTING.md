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
- Cancellation is tested at exact points, not after delays. `Pdflib.Internal.Cancellation_Hooks`
  counts a token's polls and requests it at a chosen one (`Arm (Token, After)`); while no token is
  armed a poll costs one atomic read. P14-03 runs each piece of work once to count its polls (after a
  warm-up run, so caches do not change the count), cancels it at its second, middle and last poll
  (every poll for a cold small page), checks `Cancelled` with no partial result each time, and checks
  that the next run equals the first. A JPEG decode must poll at least once per eight pixel rows,
  which shows jpeglib polls inside the decode. One test keeps a real cross-task request, with a wide
  margin: a render that takes minutes, cancelled from another task after 0.2 s.
