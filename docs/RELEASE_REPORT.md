# Release report: pdflib 0.1.0-dev

**Verdict: not release-ready (P16-05).** Every functionality, robustness and documentation gate passes on
Linux. A release is blocked by three items that cannot be resolved in this repository:

| Blocker | What it needs |
|---|---|
| B5: no Windows or macOS lane (P15-05) | A Windows and a macOS host, or CI runners, running `alr test` and `check_all` with gnat_native 15.2.1 |
| B7: native dependencies unpublished (P16-02) | jpeglib, textrender, imagelib, giflib, cryptolib and the native zlib published in an index; the native zlib's published name settled (the community `zlib` is the system external; pdflib's `^0.1.0` constraint already excludes it); the jpeglib, textrender and imagelib `*` constraints replaced by those versions |
| ada_quality measurement not obtained | ada_quality could not assess pdflib in this session (see below) |

`tools/bin/check_all --release` fails while any lane is pending, so it reports these blockers instead of a
pass.

Recorded 2026-12-22 on Linux 7.0.0 x86-64.

## Revisions and versions

| Item | Revision / version |
|---|---|
| pdflib | 0.1.0-dev, the commit that adds this report (parent 1dc9f3c) |
| zlib (native Ada, local pin) | 0.1.0 at b381bd8 |
| jpeglib (local pin) | 0.1.0-dev at 0050ac1 (includes `Decoding.Options.Continue`, `Jpeglib.JPEG2000` with JPX files, `Decode_Tiles` and `Working_Bytes_Needed`, and `Jpeglib.JBIG2` with the extended template); the working tree has only two untracked alire test logs |
| textrender (local pin) | 1.1.0 at e0626ae (includes caller-supplied CFF bounds, Type 1 fonts, bitmap strikes and sbix JPEG/TIFF pictures) |
| imagelib (local pin) | 0.1.0-dev at 093a990 (sbix TIFF glyphs only), with giflib 0.1.0-dev at 7dd7976 |
| cryptolib (direct since D24, local pin) | 0.1.0-dev at def40e3 (includes `CryptoLib.RC4`) |
| project_tools (tools crate only) | 0.1.0 at f52d685 |
| Toolchain | Alire 2.1.0, gnat_native 15.2.1 (GNATLS 15.2.0), GPRbuild 25.0.0, GNATprove FSF 15 (Why3 1.7.1), GNATdoc 25.2.0 |

## Commands and results

`alr --chdir tools exec -- ./bin/check_all`, from the repository root: **0 failed, 23 passed, 2 pending**
(B5 and B7).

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
| P15-05 Windows and macOS lanes | pending: B5 |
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

The measurement could not be obtained.
- The user's ada_quality database reports "unsupported logical table inventory" with the current binary.
- An assessment against a fresh database (`database init`, `project add`, `check --project 1 --jobs 1`,
  with ada_quality's own `quality-policy.toml`) stopped at once. It reported
  `assessment interrupted: s-intman.adb:136 explicit raise` before recording any indicator.
- A rerun outside the memory-capped scope was not attempted, given the documented GNATprove memory risk
  on this machine.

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
