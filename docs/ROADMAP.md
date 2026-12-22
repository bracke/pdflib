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
| 6 | Content compiler and display lists | complete (P06-01..05; text glyph placement, shadings and non-device colour are gated to phases 8, 11; images were enabled in phase 10) |
| 7 | Software path renderer | complete (P07-01..05; transparency groups, blend modes and soft masks follow in phase 11) |
| 8 | Fonts and text rendering | blocked on textrender upstream extension (docs/DEPENDENCIES.md) |
| 9 | Text extraction | not started (depends on 8) |
| 10 | Raster images | complete (P10-01..05; JPX and JBIG2 deferred, reported as Unsupported_Feature) |
| 11 | Colour, functions, patterns, transparency | not started |
| 12 | Navigation, annotations, forms, optional content | not started |
| 13 | Search and selection | not started |
| 14 | Tasking, cache, tile hardening | not started |
| 15 | Security, corpus, robustness | not started |
| 16 | Documentation and release | not started |

## Known blockers

- B1 (phase 8): textrender lacks memory loading, raw CFF, CID mapping and completion-aware outlines.
