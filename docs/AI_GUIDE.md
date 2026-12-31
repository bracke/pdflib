# Guide for coding agents

Read `../AGENTS.md` first: it holds the permanent rules and the exact commands. This page adds the facts
that are easy to get wrong.

## Rules that are easy to break

- Ada 2022 only, for every committed program, generator and fixture. Scratch Python or shell is never
  committed. `check_all` fails on a file of another language anywhere in the tree.
- No foreign engines, no subprocesses from the library, no scripting. Never add TrueType
  bytecode or an action; type 4 functions stay the closed arithmetic of `Internal.Calculators` (no loops, names
  or I/O; SPECIFICATION D66). Documents never choose a path: only the caller's `Open_File` path, the fixed
  substitute-font names and the caller's `Set_CJK_Font` files are opened, and the P15-02 file audit checks that.
- Nothing is advertised in `docs/PDF_SUBSET.md` without code and a test whose routine name carries the
  acceptance ID. `tools/bin/check_subset` enforces it.
- Changes to `zlib`, `jpeglib`, `textrender` or `i18n` are made in those projects with the user's
  authorization, never by vendoring.
- GNATprove: never `-j0`. Run it in the memory-capped scope from `AGENTS.md`.

## How the code is put together

- All sizes and counts go through `Internal.Checked_Arithmetic`. Every allocation is reserved through
  `Internal.Budgets` before it is made, and every operation is an `Internal.Budgets.Operation`. That object
  holds the work ceiling, cancellation polls and diagnostics.
- Failures are `Status` plus `Diagnostics`. The classification rules are in `docs/ERRORS.md`:
  - malformed bytes are `Invalid_Document`;
  - valid but unimplemented is `Unsupported_Feature`;
  - a configured bound is `Resource_Limit_Exceeded`.

  Programming errors may raise. Never catch them to report success.
- Best_Effort may omit content only with a warning, a quality flag and an incomplete status. It never
  repairs malformed content syntax. The tolerances are SPECIFICATION D11 (page-level `n`) and D28's
  truncated Flate/LZW data, kept in Best_Effort builds only.
- Repair of damaged files (SPECIFICATION D28) happens only while a document opens (`Repair`, default
  True): cross-reference reconstruction by bounded scanning, a header after offset 0, the page list
  from page objects; and, for documents opened with repair, stream data delimited by `endstream` when
  /Length is wrong. Each repair is a `pdf.repair.*` warning; nothing in the index or page list changes
  after open. With `Repair => False` the old failures stand, and tests of malformed structure use it.
- Public specs are documented in GNATdoc's leading style (comments before declarations). They use
  `@summary`, `@description`, `@param`, `@return`, `@field` and `@enum`; GNATdoc 25 ignores `@value`.
  `check_all` lane P16-01 requires zero GNATdoc warnings in public specs.

## Tests

- AUnit packages are `Pdflib.Testing.*`, so their bodies can use `Pdflib.Internal.*`. Routine names start
  with the acceptance ID (`P13-02 ...`).
- Fixtures are built by Ada code (`Pdflib.Testing.Writer`, `Seeds`, `Font_Builder`) or listed with their
  provenance and SHA-256 in `tests/fixtures/MANIFEST.md`.
- Cancellation is tested at exact poll counts (`Internal.Cancellation_Hooks`), never with delays.
- Corpus baselines change only with `PDFLIB_CORPUS_RECORD=1` and a visual review. Recording rewrites all
  baselines; check that only the intended files changed.
- Before claiming a phase, run `tools/bin/check_all` from the repository root. It takes about 20 minutes,
  including 10,000 fuzz inputs, the coverage rebuild and GNATprove.
