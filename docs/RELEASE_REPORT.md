# Release report: pdflib 0.1.0-dev

**Verdict: not release-ready (P16-05).** Every functionality, robustness and documentation gate passes on
Linux. A release is blocked by three items that cannot be resolved in this repository:

| Blocker | What it needs |
|---|---|
| B7: native dependencies unpublished (P16-02) | jpeglib, textrender, imagelib, giflib, cryptolib and the native zlib published in an index; the jpeglib, textrender and imagelib `*` constraints replaced by those versions |
| ada_quality: 9 of 33 indicators not passing (B8) | ada_quality fixes for BLD-03, TST-03, DOC-01, DOC-02 and SEC-01; a decision on SRC-03, SRC-05 and SRC-06; B7 for DEP-02 (see below) |

`tools/bin/check_all --release` fails while any lane is pending, so it reports these blockers instead of a
pass.

Recorded 2026-12-22 on Linux 7.0.0 x86-64.

## Revisions and versions

| Item | Revision / version |
|---|---|
| pdflib | 0.1.0-dev, the commit that adds this report (parent 1dc9f3c) |
| zlib (native Ada, local pin) | 0.1.0 at b381bd8 |
| jpeglib (local pin) | 0.1.0-dev at b4bf967 (includes `Decoding.Options.Continue`, `Jpeglib.JPEG2000` with JPX files, `Decode_Tiles` and `Working_Bytes_Needed`, decode-time width and height limits, and `Jpeglib.JBIG2` with the extended template); the working tree has only two untracked alire test logs |
| textrender (local pin) | 1.1.0 at 3db6a70 (includes caller-supplied CFF bounds, Type 1 fonts, bitmap strikes, sbix JPEG/TIFF pictures and GSUB vertical forms) |
| imagelib (local pin) | 0.1.0-dev at 093a990 (sbix TIFF glyphs only), with giflib 0.1.0-dev at 7dd7976 |
| cryptolib (direct since D24, local pin) | 0.1.0-dev at def40e3 (includes `CryptoLib.RC4`) |
| project_tools (tools crate only) | 0.1.0 at f52d685 |
| Toolchain | Alire 2.1.0, gnat_native 15.2.1 (GNATLS 15.2.0), GPRbuild 25.0.0, GNATprove FSF 15 (Why3 1.7.1), GNATdoc 25.2.0 |

## Commands and results

`alr --chdir=tools exec -- ./bin/check_all`, from the repository root: **0 failed, 1 pending** (B7), at
commit e217b17. B5 is resolved: the Windows and macOS lanes are CI jobs, counted from CI run 51457814788.

| Lane | Result |
|---|---|
| P01-01 toolchain, Ada-only sources, forbidden tokens, root validation build | pass |
| `alr test`: AUnit suite | pass: 103 of 103 tests, no skipped tests |
| P01-02 a failing assertion makes `alr test` exit nonzero | pass |
| Fixture generation repeatable (`generate_fixtures` drift check) | pass |
| P01-05 share/ checksums, generated data units, dependency link closure | pass |
| P01-04 public API smoke: public packages only, build and run | pass |
| Examples build; P16-03 quickstart renders and extracts a corpus document | pass |
| GNATprove check mode (whole library); prove `Pdflib.Internal.Checked_Arithmetic` at level 2 | pass: 26 checks, 6 by flow analysis, 20 by provers (15 run-time, 5 functional contracts), 0 unproved |
| P15-01 feature matrix and completed acceptance IDs map to tests | pass |
| P15-02 fuzzing: 10,000 inputs, seed 1502 | pass (details below) |
| P15-03 line coverage of `src/`, no exclusions | pass: 90.99 % (12,936 of 14,216 lines) |
| P16-01 GNATdoc: no warning or error in a public spec; every package publishes its own description | pass: 0 warnings, 18 of 18 packages |
| P15-05 Linux lane | pass |
| P15-05 Windows and macOS lanes | pass: jobs `lane (Windows)` and `lane (macOS)` of CI run 51457814788 passed on e217b17; `check_all` looks them up for the checked-out commit |
| P16-02 release manifest staged without local pins (`obj/release/pdflib`), checked by project_tools | pass |
| P16-02 dependencies resolve to native crates of the configured indexes | pending: B7 (with `zlib = "*"`, `alr update` of the staged manifest chose the system zlib 1.3.0; now `^0.1.0` excludes it; no index has jpeglib or textrender) |

## Fuzzing

`fuzz_pdf --count 10000 --seed 1502`:
- 0 failures;
- 6,617 inputs opened, 1,893 built a page, 1,517 built a complete page, and 368 reached text extraction;
- slowest input 0.085 s; total 15.6 s.

Earlier phase 15 runs with seeds 1, 2 and 3 also had 0 failures. The suite replays 11 stored regressions
from `tests/fixtures/fuzz`.

## Corpus outcomes (P15-04)

Six documents, seven pages, each with a reviewed status, reasons, text and a 24 DPI pixel baseline.

| Page | Best_Effort / Strict / text | Why |
|---|---|---|
| book-pdflatex 1, office-calc 1, office-writer 1, scanned-ocr 1, unicode-xelatex 1 | Success / Success / Success | — (book-pdflatex's Computer Modern Type 1 fonts are drawn since D13) |
| technical-lualatex 1 | Success / Success / Incomplete_Text | the Type 1 math fonts have no ToUnicode; link borders and the empty widget drawn from their entries (D18) |
| technical-lualatex 2 | Success / Success / Success | TikZ's page-level `n` is only a warning (D11) |

## Measurements

| Page | Resolution | Time | Peak memory |
|---|---|---|---|
| A4 page (office-writer) | 72 DPI | 0.13 s | 32 MB |
| A4 page (office-writer) | 150 DPI | 0.45 s | 56 MB |
| A4 page (office-writer) | 300 DPI | 1.72 s | 74 MB |

At 600 DPI an A4 page is refused by `Output_Pixels`; render it as tiles. More figures, including a
multi-task speed-up and cancellation granularity, are in `docs/ROADMAP.md`.

## ada_quality

Measured on 2026-12-24 with ada_quality 533abcf (built in its own worktree) and its central
`quality-policy.toml`, in a fresh database (`database init`, `project add`, `check --project 1`): the
user's database is of an older schema, which the current binary refuses without migrating. GNATprove ran
under an 18 GB memory cap with one job; the rest of the assessment ran uncapped and took 15 minutes.

24 of 33 indicators pass: STR-01..05, BLD-01, BLD-02, BLD-04, TST-01 (198 registered tests), TST-02,
TST-04 (two runs identical), SRC-01, SRC-02, SRC-04, DOC-03, DEP-01, DEP-03, SEC-02, SEC-03, REL-01..04
and PRF-01 (the designated SPARK units through `pdflib_spark.gpr`, 26 checks proved, none unproved).

| Indicator | Result | Why |
|---|---|---|
| BLD-03 warnings gate | failed | ada_quality defect: its generated project extending pdflib.gpr lacks the `Library_Dir` gprbuild requires of a project extending a library project. With it added, pdflib builds with -gnatwa -gnatwe and no warnings (pdflib.gpr already compiles with both). |
| TST-03 coverage | not measurable | ada_quality accepts only its own `coverage/gcov-summary.txt` format with its source fingerprint; pdflib's own gate measures 96.37% of src/ with no exclusions. |
| DOC-01, DOC-02 GNATdoc | not measurable | ada_quality runs GNATdoc over every spec, internal ones included, and the output passed its 1 MiB bound; the public specs have no GNATdoc warnings (P16-01). |
| DEP-02 local path pins | violation | B7: the pins stay until the dependencies are published. |
| SEC-01 embedded secret | false positive | `src/pdflib-forms.adb:186` sets `Info.Password`, a Boolean saying whether a field is a password field. |
| SRC-03 complexity | 178 over 15 | ada_quality's central limit of 15 per subprogram. |
| SRC-05 broad handlers | 2 | Test code: a task body that reports failure, and the leak harness that records the exception. |
| SRC-06 file size | 19 over 1,000 lines | 8 library bodies, 4 generated data packages, 6 test packages and one tool. |

## Known exclusions

`docs/PDF_SUBSET.md` lists them exhaustively:
- public-key security handlers (standard-handler encryption is read, D24);
- ICC profiles of other kinds than D17 lists (output-device, lutBtoA and multiProcessElement tags,
  non-GRAY/RGB/CMYK data), which fall back to the alternate, flagged;
- appearances made of text or icons for annotations without appearance streams (geometric ones are
  drawn, D18);
- XFA;
- all actions and scripting (prohibited);
- compatibility-form and Turkish case matching in search;
- whole-word search in scripts written without spaces.

## Outstanding risks

- Reading order is a heuristic. It is reviewed on six documents and has regression tests, but unusual
  layouts can read in the wrong order.
- Timing assumptions remain in one cross-task cancellation test and in the fuzzer's 60 s hang limit. Both
  have wide margins.
- The two upstream defects found here (zlib level-9 speed and size, the project_tools gcov total line)
  are fixed in those projects (zlib 64325f2, project_tools 7cecd4c); `docs/DEPENDENCIES.md` records
  them. A release must use versions containing those commits.
