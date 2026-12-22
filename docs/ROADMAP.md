# Roadmap and phase status

Phases are defined in §18 of `pdflib_implementation_plan.md`. A phase is "complete" only when every
acceptance ID passes; otherwise its state and blockers are listed.

| Phase | Title | State |
|---|---|---|
| 1 | Foundation, dependency audit, contracts | complete (P01-01..05; fixture generator `tools/generate_fixtures` added in phase 4) |
| 2 | Source, lexer, typed objects | complete (P02-01..05) |
| 3 | Byte stream filters | complete (P03-01..05) |
| 4 | Cross references and revisions | complete (P04-01..05) |
| 5 | Catalog, page tree, metadata | complete (P05-01..05) |
| 6 | Content compiler and display lists | complete (P06-01..05; text glyphs were added in phase 8, images in phase 10, colour, shadings and transparency in phase 11) |
| 7 | Software path renderer | complete (P07-01..05; transparency groups, blend modes and soft masks were added in phase 11) |
| 8 | Fonts and text rendering | complete (P08-01..05; Type3, embedded Type 1 and CFF2 programs are reported as Font_Unsupported) |
| 9 | Text extraction | complete (P09-01..04; reading order is a documented heuristic) |
| 10 | Raster images | complete (P10-01..05; JPX and JBIG2 deferred, reported as Unsupported_Feature) |
| 11 | Colour, functions, patterns, transparency | complete (P11-01..05; P11-05 includes font paths in groups, soft masks, patterns and text clips) |
| 12 | Navigation, annotations, forms, optional content | complete (P12-01..05; P12-02 includes text in appearances, P12-04 hidden-text extraction) |
| 13 | Search and selection | complete (P13-01..04; Unicode 17.0.0 folding/NFC from pinned UCD data; concurrent search and every-poll cancellation tested; examples pdf_render PPM/RGBA, pdf_info, pdf_text) |
| 14 | Tasking, cache, tile hardening | complete (P14-01..05 on pages with embedded-font text; concurrent extraction; cancellation inside glyph builds, rasterization, extraction and DCT decodes). Search is covered by the same concurrency and cancellation checks in P13-03 |
| 15 | Security, corpus, robustness | not started |
| 16 | Documentation and release | not started |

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

## Measurements

Phase 14 baseline (`examples/bin/pdf_bench FILE 72 TASKS 1`, synthetic 16-page file with 200 curve fills
and a radial shading per page, one shared document, 16-core x86-64, gnat_native 15.2.1 validation build):
serial 14.6 s; 1 task 14.5 s; 4 tasks 4.1 s (3.5x); 8 tasks 2.7 s (5.4x). No optimisation was made.
