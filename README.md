# pdflib

A native Ada 2022 library for **reading** PDF documents: open a local file or a memory buffer, inspect
pages and metadata, render pages with a CPU software rasterizer, and extract, search and select Unicode
text. pdflib is read-only, executes no scripts or actions, performs no document-originated I/O, and binds
no foreign PDF, font, codec or rasterization engine.

**Status: under development (0.1.0-dev). Not release-ready.** `docs/ROADMAP.md` lists which
implementation phases are complete; `docs/PDF_SUBSET.md` is the authoritative list of what works today.
Anything not marked implemented there is not available.

## Build and test

```sh
alr build
alr test
```

See `AGENTS.md` for the full command list and `docs/QUICKSTART.md` for API use.

## License

MIT (see `LICENSE`). Third-party font, CMap and fixture assets carry their own recorded licenses in
`share/` and `tests/fixtures/MANIFEST.md`.
