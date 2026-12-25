# Roadmap and phase status

Phases are defined in §18 of `pdflib_implementation_plan.md`. A phase is "complete" only when every
acceptance ID passes; otherwise its state and blockers are listed.

| Phase | Title | State |
|---|---|---|
| 1 | Foundation, dependency audit, contracts | complete (P01-01..05; fixture generator `tools/generate_fixtures` added in phase 4) |
| 2 | Source, lexer, typed objects | complete (P02-01..05) |
| 3 | Byte stream filters | complete (P03-01..05) |
| 4 | Cross references and revisions | complete (P04-01..05; P04-04 covers decrypting the standard security handler, added after phase 16, SPECIFICATION D24; repair of damaged files added after phase 16, SPECIFICATION D28, D28-01..10) |
| 5 | Catalog, page tree, metadata | complete (P05-01..05) |
| 6 | Content compiler and display lists | complete (P06-01..05; text glyphs were added in phase 8, images in phase 10, colour, shadings and transparency in phase 11) |
| 7 | Software path renderer | complete (P07-01..05; transparency groups, blend modes and soft masks were added in phase 11) |
| 8 | Fonts and text rendering | complete (P08-01..05; Type3 glyphs drawn since D12, embedded Type 1 since D13, CFF2 since D14; CID fonts without a program drawn with caller-supplied CJK fonts since D31, D31-01..08) |
| 9 | Text extraction | complete (P09-01..04; reading order is a documented heuristic) |
| 10 | Raster images | complete (P10-01..05; JPX and JBIG2 added after phase 16, SPECIFICATION D19; reduced JPX decoding, D26) |
| 11 | Colour, functions, patterns, transparency | complete (P11-01..05; P11-05 includes font paths in groups, soft masks, patterns and text clips; shading types 1 and 4–7 added after phase 16, SPECIFICATION D29; DeviceCMYK through the document's output intent added after phase 16, SPECIFICATION D30, D30-01..09, including page-level /OutputIntents; non-separable blend modes and TR/TR2 transfer functions added after phase 16, SPECIFICATION D32; overprint simulation on ink plates added after phase 16, SPECIFICATION D33, D33-01..11, with CMYK, Separation and DeviceN images and shadings on their plates and 32 spot plates; type 0 Order 3, unknown blend modes as Normal, shading-pattern ExtGState, stencil masks painted with patterns, BG/UCR and DeviceCMYK page groups added after phase 16, SPECIFICATION D37, D37-01..06; group colour spaces, D39, D39-01..05) |
| 12 | Navigation, annotations, forms, optional content | complete (P12-01..05; P12-02 includes text in appearances and appearances drawn from entries, D18 and D21, and NoZoom and NoRotate, D25; P12-03 widgets drawn from field values, D21; P12-04 hidden-text extraction; visibility expressions and usage application for every event and category added after phase 16, SPECIFICATION D34, D34-01..10; Redact, push-button, Screen and Movie appearances, text stream values and Type0/Type3 /DR fonts, D38, D38-01..04; signature validation, D40, D40-01..08) |
| 13 | Search and selection | complete (P13-01..04; Unicode 17.0.0 folding/NFC from pinned UCD data; NFKC and Turkic folding added after phase 16, SPECIFICATION D35, D35-01..05; concurrent search and every-poll cancellation tested; examples pdf_render PPM/RGBA, pdf_info, pdf_text) |
| 14 | Tasking, cache, tile hardening | complete (P14-01..05 on pages with embedded-font text; concurrent extraction; cancellation inside glyph builds, rasterization, extraction and DCT decodes). Search is covered by the same concurrency and cancellation checks in P13-03 |
| 15 | Security, corpus, robustness | complete (P15-01..05; P15-05 verified on Linux, Windows and macOS: B5 resolved; B6 resolved by D11) |
| 16 | Documentation and release | blocked: documentation, GNATdoc (P16-01), staged release manifest, notices and quickstart lane (P16-03) done and passing; release report written (P16-04) and states not release-ready (P16-05). Open: B7 (also ada_quality DEP-02, B8) |

## Known blockers

- B1 (phase 8), resolved upstream: textrender gained memory loading, raw CFF, CFF charset/CID mapping
  and completion-aware outlines in its commit d0d72bf; phase 8 is built on it.
- B3 (phase 8), resolved: the user chose the URW base35 fonts as separate files (share/fonts, AGPL with
  the font exception, never compiled into pdflib) and the Adobe Glyph List and predefined CMaps as
  pinned data compiled by tools/import_assets; sources, licenses and checksums are in share/ASSETS.md and
  checked by check_all.
- B4 (phase 8), resolved upstream: textrender's commit b688ae4 takes the charstring bounds per glyph
  (`Charstring_Bounds`), so the profile's Glyph_Operations and Glyph_Subroutine_Depth apply.
- B2 (phase 14), resolved upstream: jpeglib's commit 55dd4db adds `Decoding.Options.Continue`, polled
  each 4,096 input bytes and each reconstruction row; pdflib polls the operation's token and deadline
  through it, so a DCT decode stops at the next poll.

- B5 (phase 15), resolved: P15-05 requires Linux, Windows and macOS lanes with GNAT 15.2.1.
  `.github/workflows/ci.yml` runs `alr test` and `check_all` with gnat_native 15.2.1 on ubuntu-latest,
  windows-latest and macos-15-intel, one job per platform named `lane (<platform>)`. `check_all` is the
  lane of the host it runs on; it counts another platform's lane only when that job passed on the
  checked-out commit, looked up with the GitHub CLI (`tools/src/platform_lanes.ads`), and otherwise
  reports it pending, which fails `check_all --release`. All three jobs passed on e217b17 (CI run
  51457814788) and `check_all` counted them; each release commit is checked the same way.
- B6 (phase 15), resolved by user decision (SPECIFICATION D11): PGF/TikZ ends pictures with `n` outside a
  path object; it is now accepted at page level as a no-op with a warning, so TikZ pages render (corpus:
  technical-lualatex.pdf page 2). Every other out-of-context painting operator stays malformed.

- B7 (phase 16), open, blocks release: the release manifest is the root manifest without its local pins
  (`check_all` stages it in `obj/release/pdflib` and validates it with project_tools). Without the pins the
  native dependencies do not resolve: `jpeglib` and `textrender` are in no configured Alire index.
  pdflib requires `zlib = "^0.1.0"` (as Files does), so an unpinned build never falls back to the system
  C library. Needed, in the dependency projects and with the user's authorization:
  - publish `jpeglib`, `textrender`, `imagelib`, `giflib`, `cryptolib` and the native zlib in an index
    pdflib's users configure;
  - release versions that contain the commits pdflib needs: jpeglib `Decoding.Options.Continue` (55dd4db), JPEG 2000 and JBIG2 (f1fcf6c), JPX files and the JBIG2
    extended template (c063ae2), tile output and exact working memory (0050ac1), decode-time width and height limits (65d14a7), T.81 conformance fixes (a16e29b, 338c0ef, 6532fc9, 4fcedb0, c4b179c), the 64 KiB stack bound (b4bf967)
    and textrender caller-supplied CFF bounds (b688ae4), Type 1 fonts (3a4fba5), bitmap strikes
    (fcb8eb9), sbix JPEG/TIFF pictures (e0626ae) and GSUB vertical forms (049c698, 36bea28, 11375a1,
    3db6a70).

  Then replace the remaining `*` constraints (jpeglib, textrender) in `alire.toml` with those versions.
- B8 (phase 16), resolved except for B7: ada_quality measured on 2026-12-24 with ada_quality 76897d1 (branch
  `fix/library-doc-secret-indicators`, which fixes its BLD-03, SEC-01, DOC-01 and DOC-02 defects), the
  quality-manager release policy and a fresh scratch database (the user's database is of an older schema the
  current binary refuses): 32 of 33 indicators pass, TST-03 through the evidence `tools/evidence` writes and
  PRF-01 through `pdflib_spark.gpr`. SRC-03, SRC-05 and SRC-06 pass after the refactoring of 2026-12-24 (every
  subprogram at defined complexity 15 or less, every source file at 1,000 lines or less, no waivers). The one
  remaining indicator, DEP-02 (local path pins), is B7.

## Measurements

Phase 14 baseline (`examples/bin/pdf_bench FILE 72 TASKS 1`, synthetic 16-page file with 200 curve fills
and a radial shading per page, one shared document, 16-core x86-64, gnat_native 15.2.1 validation build):
serial 14.6 s; 1 task 14.5 s; 4 tasks 4.1 s (3.5x); 8 tasks 2.7 s (5.4x). No optimisation was made.

Phase 15 (gnat_native 15.2.1 validation build, x86-64, default profile, `examples/bin/pdf_render`,
time and peak resident memory of the whole process including opening and building):

| Page | 72 DPI | 150 DPI | 300 DPI |
|---|---|---|---|
| office-writer (A4, before banding) | 0.18 s, 32 MB | 0.49 s, 97 MB | Resource_Limit_Exceeded (about 280 MB of float working memory over Operation_Work_Bytes) |
| office-writer (A4, banded) | 0.13 s, 32 MB | 0.45 s, 56 MB | 1.72 s, 74 MB |
| other corpus pages (banded or not at 72 DPI) | 0.11–0.42 s, 25–32 MB | 0.38–0.84 s, 52–96 MB before banding | — |

Budget evaluation: the default profile opened, built and rendered every corpus page at 72–300 DPI
after banding; no corpus page came within an order of magnitude of a count limit. The one default that
failed an ordinary use (a 300 DPI A4 render) was fixed by composing whole renders in bands of at most
1,048,576 pixels instead of raising Operation_Work_Bytes; 600 DPI A4 (34.8 million pixels) stays over
Output_Pixels and must be rendered as tiles. Cancellation granularity (P14-03 counts): a 1200 × 1200
DCT decode polls 1,593 times (about every 80 µs), a 100,000-glyph page build 26 times, a big-glyph
render 62 times; the work ceiling polls at least every 4,096 units. Fuzzing: 10,000 inputs in about
30 s, slowest 0.17 s, so the default Work_Units ceiling is far from reached by hostile small inputs.
