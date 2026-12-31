# Testing

- Suite: `tests/` crate `pdflib_tests`, AUnit. `alr test` at the root builds it and runs
  `tests/bin/pdflib_tests`; the runner sets a failure exit status when any assertion fails, and alr
  propagates it. P01-02 is checked on every gate: with `PDFLIB_TESTS_DEMONSTRATE_FAILURE=P01-02` the
  suite registers one always-failing test, and `check_all` requires `alr test` to exit nonzero.
- Test routine names carry the acceptance ID they cover (for example `P01-03 concurrent reserve race`),
  so `tools/check_subset` can map `docs/PDF_SUBSET.md` rows to tests.
- Running part of the suite: arguments to `pdflib_tests` select the routines whose name
  ("case : routine", as the report prints it) contains one of them, ignoring case, for example
  `alr --chdir=tests exec -- ./bin/pdflib_tests P15-02 d28-`. With no arguments the whole suite runs;
  arguments that select nothing make the run fail, so a mistyped name cannot pass.
- Test packages are `Pdflib.Testing.*`: public children of `Pdflib`, which lets their bodies use the
  private `Pdflib.Internal.*` units. The public API smoke crate checks the opposite boundary.
- Fixtures: `tests/fixtures/`, provenance in `tests/fixtures/MANIFEST.md`. Byte-exact structural
  fixtures are produced by the Ada generator `tools/generate_fixtures` and checked for drift.
- Repair (SPECIFICATION D28): `Pdflib.Testing.Test_Repair` (D28-01 to D28-10) opens the damaged
  fixtures with and without `Repair`. Tests of malformed structure from phases 4, 5 and 15 open with
  `Repair => False`, so they keep asserting the failure. Each repair path has a test that fails when the
  path is disabled (checked by hand when D28 was added; `tests/fixtures/MANIFEST.md` lists them).
- Output intents (SPECIFICATION D30): `Pdflib.Testing.Test_Output_Intents` (D30-01 to D30-05) builds its
  profiles in code (`ICC_Builder.CMYK_Press`); the expected sRGB values agree with LittleCMS 2.14 within
  one level at the points checked. The tests fail when the intent is not passed to the build.
- Cancellation is tested at exact points, not after delays. `Pdflib.Internal.Cancellation_Hooks`
  counts a token's polls and requests it at a chosen one (`Arm (Token, After)`); while no token is
  armed a poll costs one atomic read. P14-03 runs each piece of work once to count its polls (after a
  warm-up run, so caches do not change the count), cancels it at its second, middle and last poll
  (every poll for a cold small page), checks `Cancelled` with no partial result each time, and checks
  that the next run equals the first. A JPEG decode must poll at least once per eight pixel rows,
  which shows jpeglib polls inside the decode. One test keeps a real cross-task request, with a wide
  margin: a render that takes minutes, cancelled from another task after 0.2 s.

## Phase 15 gates

All run by `tools/bin/check_all` (lane names carry the acceptance ID):

- **P15-01 `tools/bin/check_subset`** reads the AUnit routine names under `tests/src` and the lane labels
  of `check_all`. It fails when a row of `docs/PDF_SUBSET.md` names an ID that no test or lane has, when
  a row whose state is not prohibited, deferred, not yet or not supported names none, or when an
  acceptance ID of a phase that `docs/ROADMAP.md` calls complete has no test or lane.
- **P15-02 robustness.** `Pdflib.Testing.Harness.Exercise` opens a document and runs every query, both
  build modes, thumbnail, extraction, selection and search on the first pages and the last. It checks
  for:
  - no escaped exception;
  - no Success with an error diagnostic, and no failure without one;
  - Success equals complete;
  - a failed open leaves the document closed;
  - zero live bytes and operations after close.

  The fuzz sources are:
  - seven structural seeds (`Pdflib.Testing.Seeds`) covering graphics, shadings and patterns,
    transparency, images and all filters, fonts, document features, and unsupported features, mutated
    at token, object and byte level;
  - the structural fixtures of `Pdflib.Testing.Fixtures`, the five phase 4 files and the eighteen
    damaged ones of SPECIFICATION D28, mutated at byte level (one input in ten) and each also exercised
    unmutated. The harness opens with repair (the default), so mutants reach the repair paths;
  - `tools/bin/fuzz_pdf --count N --seed S`, which reruns every hundredth input for determinism, stops
    a hang after 60 s and saves failing inputs as `tests/fixtures/fuzz/seed-S-I.pdf`. The gate runs
    10,000 inputs with seed 1502. With repair (SPECIFICATION D28) about 81 % open, 29 % build a page
    and 17 % reach text; the slowest input takes 0.14 s, and the whole run about 75 s.

  The suite also includes:
  - a 1,000-input sample;
  - every stored regression;
  - directed cycle, bomb, overflow, limit, invalid-font, invalid-image and unsupported cases with exact
    status and diagnostic (`Pdflib.Testing.Directed`);
  - cancellation before and during work;
  - the file audit: `Pdflib.Internal.File_Audit` records every path `Sources.Open_File` is given.
- **P15-03 `tools/bin/check_coverage`** builds the suite with `PDFLIB_BUILD_MODE=coverage`, runs it,
  runs gcov over the library objects and requires 90 % of the executable lines of `src/`, with no
  exclusions. It reports the ten files with the most uncovered lines and rebuilds the development
  suite. The coverage tests (`Pdflib.Testing.Test_Boundaries`) assert outcomes, not just execution:
  - the PDFDocEncoding table against Annex D;
  - text-string decoding;
  - every malformed function form;
  - colour spaces and shadings, checked by rendered values;
  - optional-content intents;
  - name and number trees;
  - banded renders against tiles.
- **B8 ada_quality coverage evidence.** A passing coverage run leaves its line counts in
  `obj/coverage-lines.txt`. As the gate's last step, `tools/evidence` (its own crate, because it depends on
  ada_quality) writes `coverage/gcov-summary.txt`, the file ada_quality's TST-03 reads: those counts, bound
  to ada_quality's source and toolchain fingerprints of the tree. ada_quality accepts it only while both
  still match, so it is committed together with the sources the gate measured; any later change to a file
  outside `coverage/`, `obj/`, `bin/` and `alire/` makes it stale until the next gate run. It runs only on
  a local Linux gate run with the ada_quality checkout beside pdflib. CI does not check out ada_quality, and
  neither does the staged copy in which ada_quality runs this gate for REL-01, so both report the step as SKIP.
- **P15-04 corpus** (`Pdflib.Testing.Corpus`, fixtures in `tests/fixtures/corpus`): every page of six
  ordinary documents has a reviewed outcome. It records the Strict and Best_Effort status, the
  distinct warning and error identifiers, text in reading order, and a 24 DPI grayscale pixel baseline.
  Baselines are recorded only with `PDFLIB_CORPUS_RECORD=1`, and that run fails on purpose, after the
  renders were reviewed.
- **P15-05 platform lanes.** `check_all` is the lane of the platform it runs on (Linux, Windows or
  macOS). `.github/workflows/ci.yml` runs the test suite and `check_all` on all three, with gnat_native
  15.2.1, in jobs named `lane (Linux)`, `lane (Windows)` and `lane (macOS)`. Run outside CI from a
  checkout whose tracked files match a pushed commit, `check_all` asks GitHub, with the `gh` CLI, how
  that commit's jobs for the other two platforms concluded, and counts each lane only when its job
  passed; otherwise the lane is pending. The P16-01 GNATdoc check reads only the sources, so it runs on
  the Linux lane, which every release needs, and the Windows and macOS lanes report it as SKIP: GNATdoc's
  libadalang closure does not build from source on those runners. The P15-03 coverage gate likewise runs on
  the Linux lane only: it measures one suite over one set of sources, and pdflib has no platform-specific
  code, while gcov miscounts on macOS (lines attributed to the wrong file) and names files with
  backslashes on Windows.

## Diagnostic tools

- **`tools/bin/linearize_pdf INPUT OUTPUT [PASSWORD [USER OWNER]]`** writes a linearized copy of INPUT
  (SPECIFICATION D74, D75) with `Linearized_Copies.Write`, so that other programs can check its layout. PASSWORD
  opens an encrypted INPUT, and USER and OWNER protect the copy. `pdfinfo` reports such a copy as "Optimized: yes"
  (with `-upw` for a protected one), and `mutool draw` renders its pages as it renders the source's. It exits with 0
  when the copy was written and prints the status.
