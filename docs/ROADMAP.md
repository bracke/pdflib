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
| 8 | Fonts and text rendering | blocked on textrender upstream extension (docs/DEPENDENCIES.md) |
| 9 | Text extraction | not started (depends on 8) |
| 10 | Raster images | complete (P10-01..05; JPX and JBIG2 deferred, reported as Unsupported_Feature) |
| 11 | Colour, functions, patterns, transparency | implemented; P11-01..05 pass, except the font-path part of P11-05 (text inside groups, masks and patterns), which waits on phase 8 (B1). Not marked complete until then |
| 12 | Navigation, annotations, forms, optional content | implemented; P12-01..05 pass. Outstanding: text in appearances and hidden-text extraction (P12-04) need phases 8 and 9 (B1). Not marked complete until then |
| 13 | Search and selection | not started |
| 14 | Tasking, cache, tile hardening | not started |
| 15 | Security, corpus, robustness | not started |
| 16 | Documentation and release | not started |

## Known blockers

- B1 (phase 8): textrender lacks memory loading, raw CFF, CID mapping and completion-aware outlines.
  It also holds back the font-path element of P11-05 and, through phase 9, the extraction part of P12-04.
