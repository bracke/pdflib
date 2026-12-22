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
| 6 | Content compiler and display lists | complete (P06-01..05; text glyph placement is gated to phase 8; images were enabled in phase 10, colour, shadings and transparency in phase 11) |
| 7 | Software path renderer | complete (P07-01..05; transparency groups, blend modes and soft masks were added in phase 11) |
| 8 | Fonts and text rendering | not started; the textrender extension (B1) is done upstream (d0d72bf). Needs the font-asset decision of §13.1 (B3) |
| 9 | Text extraction | not started (depends on 8) |
| 10 | Raster images | complete (P10-01..05; JPX and JBIG2 deferred, reported as Unsupported_Feature) |
| 11 | Colour, functions, patterns, transparency | implemented; P11-01..05 pass, except the font-path part of P11-05 (text inside groups, masks and patterns), which waits on phase 8 (B1). Not marked complete until then |
| 12 | Navigation, annotations, forms, optional content | implemented; P12-01..05 pass. Outstanding: text in appearances and hidden-text extraction (P12-04) need phases 8 and 9 (B1). Not marked complete until then |
| 13 | Search and selection | not started |
| 14 | Tasking, cache, tile hardening | implemented for every non-text path; P14-01..05 pass. Outstanding: the text and extraction parts (concurrent extraction in P14-01, font-loop cancellation in P14-03, text pages in P14-04) wait on phases 8, 9 (B1); the DCT decode is one indivisible jpeglib call (B2). Not marked complete until then |
| 15 | Security, corpus, robustness | not started |
| 16 | Documentation and release | not started |

## Known blockers

- B1 (phase 8), resolved upstream: textrender gained memory loading, raw CFF, CFF charset/CID mapping
  and completion-aware outlines in its commit d0d72bf. The work it held back (phase 8, then 9 and 13;
  the font-path element of P11-05, the extraction part of P12-04 and the text parts of P14-01, P14-03
  and P14-04) can now proceed once phase 8 is built.
- B3 (phase 8): §13.1 requires deciding the font assets before phase 8: redistributable
  metric-compatible substitutes for the standard 14 fonts (Helvetica, Times, Courier families, Symbol,
  ZapfDingbats), and the licensed Adobe Glyph List and predefined CJK CMap data, with sources, licenses
  and checksums recorded. This is the user's decision.
- B2 (phase 14, minor): jpeglib decodes an image in one call with no cooperative cancellation, so
  cancellation latency during a DCT decode is the whole decode (bounded by `Image_Pixels`). Bounding it
  further needs a jpeglib extension (scanline callback or cancel hook), an upstream change that needs the
  user's authorization.

## Measurements

Phase 14 baseline (`examples/bin/pdf_bench FILE 72 TASKS 1`, synthetic 16-page file with 200 curve fills
and a radial shading per page, one shared document, 16-core x86-64, gnat_native 15.2.1 validation build):
serial 14.6 s; 1 task 14.5 s; 4 tasks 4.1 s (3.5x); 8 tasks 2.7 s (5.4x). No optimisation was made.
