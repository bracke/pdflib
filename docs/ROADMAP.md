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
| 8 | Fonts and text rendering | implemented; P08-01..05 pass. Outstanding: B4 (the Glyph_Operations and Glyph_Subroutine_Depth profile values are not applied; textrender's fixed bounds equal to the defaults are). Not marked complete until then |
| 9 | Text extraction | not started (depends on 8) |
| 10 | Raster images | complete (P10-01..05; JPX and JBIG2 deferred, reported as Unsupported_Feature) |
| 11 | Colour, functions, patterns, transparency | implemented; P11-01..05 pass, except the font-path part of P11-05 (text inside groups, masks and patterns), now unblocked by phase 8 but not yet tested. Not marked complete until then |
| 12 | Navigation, annotations, forms, optional content | implemented; P12-01..05 pass. Outstanding: text in appearances and hidden-text extraction (P12-04) need phase 9 (text in appearances renders since phase 8 but is not yet covered by P12 tests). Not marked complete until then |
| 13 | Search and selection | not started |
| 14 | Tasking, cache, tile hardening | implemented for every non-text path; P14-01..05 pass. Outstanding: the text and extraction parts (concurrent extraction in P14-01, font-loop cancellation in P14-03, text pages in P14-04) wait on phase 9 and on tests of text pages; the DCT decode is one indivisible jpeglib call (B2). Not marked complete until then |
| 15 | Security, corpus, robustness | not started |
| 16 | Documentation and release | not started |

## Known blockers

- B1 (phase 8), resolved upstream: textrender gained memory loading, raw CFF, CFF charset/CID mapping
  and completion-aware outlines in its commit d0d72bf; phase 8 is built on it.
- B3 (phase 8), resolved: the user chose the URW base35 fonts as separate files (share/fonts, AGPL with
  the font exception, never compiled into pdflib) and the Adobe Glyph List and predefined CMaps as
  pinned data compiled by tools/import_assets; sources, licenses and checksums are in share/ASSETS.md and
  checked by check_all.
- B4 (phase 8): textrender bounds CFF charstrings by fixed constants (50,000 operators, subroutine
  nesting 10, equal to pdflib's default Glyph_Operations and Glyph_Subroutine_Depth), so a profile with
  other values does not change them. Applying the profile needs a textrender extension taking the bounds
  per call, an upstream change that needs the user's authorization.
- B2 (phase 14, minor): jpeglib decodes an image in one call with no cooperative cancellation, so
  cancellation latency during a DCT decode is the whole decode (bounded by `Image_Pixels`). Bounding it
  further needs a jpeglib extension (scanline callback or cancel hook), an upstream change that needs the
  user's authorization.

## Measurements

Phase 14 baseline (`examples/bin/pdf_bench FILE 72 TASKS 1`, synthetic 16-page file with 200 curve fills
and a radial shading per page, one shared document, 16-core x86-64, gnat_native 15.2.1 validation build):
serial 14.6 s; 1 task 14.5 s; 4 tasks 4.1 s (3.5x); 8 tasks 2.7 s (5.4x). No optimisation was made.
