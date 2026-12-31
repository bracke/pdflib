# Agent instructions — pdflib

Native Ada 2022, read-only PDF reader and CPU software renderer. The normative
specification is `pdflib_implementation_plan.md` (§ numbers below refer to it);
`docs/PDF_SUBSET.md` records what is implemented today.

## Rules (§1.1, permanent)

- Ada 2022 only, for the library, tools, test generators and fixtures written as code.
  No C/C++/Rust/Java/Python/shell programs or scripts are committed. Alire, GNAT tools and GPR files are allowed.
- No bindings to Poppler, PDFium, MuPDF, Ghostscript, FreeType, Cairo, libjpeg or system zlib.
  No subprocesses from the library.
- No scripting of any kind (§5). Fixed operator set only; Type 4 functions only as the closed
  arithmetic of `Internal.Calculators` (SPECIFICATION D66: no loops, names or I/O), no TrueType bytecode,
  no actions, no document-originated I/O. No option or backend may change this.
- Correctness and security before performance. Never remove assertion, range, validity or overflow checks.
- Public specs carry GNATdoc comments in the leading style (`@summary`, `@description`, `@param`, `@return`,
  `@field`, `@enum`; GNATdoc 25 ignores `@value`). `check_all` requires zero GNATdoc warnings in public specs.
  Conventional Ada naming, no reserved-word identifiers, lines at most 120 characters (`-gnatyM120`).
- Every failure is a `Pdflib.Status` plus bounded diagnostics. Programming errors may raise; they are
  never converted into apparent success.
- Nothing is advertised as supported in `docs/PDF_SUBSET.md` without code and tests.
- One runtime library crate. Upstream changes to zlib, jpeglib, textrender or i18n are made in those
  projects, with the user's authorization, never by vendoring.

## Layout

| Path | Content |
|---|---|
| `src/` | library: public packages `Pdflib.*`, private implementation `Pdflib.Internal.*` |
| `tests/` | crate `pdflib_tests`: AUnit suite; test packages are `Pdflib.Testing.*` (children of Pdflib so they can use internals) |
| `tests/fixtures/` | hand-authored and generated fixtures, with `MANIFEST.md` provenance |
| `tools/` | crate `pdflib_tools`: `check_all`, `generate_fixtures`, `fuzz_pdf`, `check_subset`, `check_coverage` |
| `public_api_smoke/` | external consumer using only public packages |
| `examples/` | development examples |
| `docs/` | specification companions; `public_docs.gpr` drives GNATdoc |

## Commands (tested with alr 2.1.0, gnat_native 15.2.1, whose gnatls reports 15.2.0)

```sh
alr exec -- gnatls --version
alr build --validation
alr test                                   # builds tests/ and runs tests/bin/pdflib_tests; nonzero on failure
alr --chdir=tests build
alr --chdir=tests exec -- ./bin/pdflib_tests
alr --chdir=tests exec -- ./bin/pdflib_tests P15-02   # only routines whose name contains P15-02 (any case)
alr --chdir=public_api_smoke build
alr --chdir=public_api_smoke exec -- ./bin/pdflib_public_api_smoke
alr --chdir=examples build
alr --chdir=tools build
alr --chdir=tools exec -- ./bin/check_all  # the full gate; run from the repository root
alr exec -- gnatdoc -P docs/public_docs.gpr --style leading --generate public --backend html --warnings -O obj/docs/html
```

GNATprove: never `-j0` on this machine. Run it in a memory-capped scope:

```sh
systemd-run --user --scope -q -p MemoryMax=18G -p MemorySwapMax=0 \
  alr exec -- gnatprove -P pdflib.gpr --mode=prove --level=2 -j4
```

## Phase acceptance

Work phase by phase (§18). A phase is complete only when its acceptance IDs (P<phase>-<n>) have tests
whose names contain the ID, those tests pass under `alr test`, `docs/PDF_SUBSET.md` and `docs/ROADMAP.md`
state the status truthfully, and `check_all` passes. Do not mark a phase complete when any child task or
gate is outstanding; record blockers in `docs/ROADMAP.md` instead.

## Ada automation

Use Ada 2022 for automation, including builds, tests, fixture generators,
benchmarks, release checks and CI helpers. Do not create, generate, restore
or run scripts. This includes temporary wrappers and inline interpreter
commands. Use the existing compiled tools and pass arguments directly.
If a tool is missing, implement it in Ada and document how to build and
test it. Keep test inputs as data and use compiled helpers for executable
fixtures.
