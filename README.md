# pdflib

A native Ada 2022 library for **reading** PDF documents. It opens a local file or a memory buffer, inspects
pages, metadata, outlines, links, annotations and form fields, renders pages with a CPU software rasterizer,
and extracts, searches and selects Unicode text.

pdflib is read-only and inert. It executes no scripts, actions or form calculations, performs no I/O that a
document asks for, and binds no foreign PDF, font, codec or rasterization engine: parsing, Flate (through the
native Ada `zlib` crate), DCT, JPEG 2000 and JBIG2 (native `jpeglib`), font outlines (native `textrender`),
TIFF colour glyphs (native `imagelib`) and rasterization are all Ada. Every operation is bounded by a limit profile, cancellable, and reports a `Pdflib.Status` with
bounded diagnostics; a failure is never turned into apparent success.

**Status: 0.1.0-dev, not release-ready.** All sixteen implementation phases have their code, tests and
documentation, and its gate passes on Linux, Windows and macOS (CI). A release is blocked on two things
(`docs/ROADMAP.md`): the native dependencies are not published in an Alire index (B7), and the
ada_quality measurement has not been obtained (B8). `docs/PDF_SUBSET.md` is the authoritative list of what works; anything not marked implemented there is
not available. Encrypted documents (standard security handler) open with their password. Notable exclusions:
public-key encryption and all active content. ICC profiles are
converted to sRGB, not colour-managed for an output device. Annotations and form fields without an
appearance stream are drawn by a simple, documented fallback (SPECIFICATION D18, D21), not as a viewer would.

## Use

```sh
alr with pdflib          # once the crates are published; until then pin the sibling crates (AGENTS.md)
```

`docs/QUICKSTART.md` walks through `examples/src/pdf_quickstart.adb`: open, build a display list, render,
extract text, close. `docs/API_CHEATSHEET.md` lists the common calls. The generated API reference is built
by `alr exec -- gnatdoc -P docs/public_docs.gpr --style leading --generate public -O obj/docs/html`.

Fonts a document does not embed are drawn only if the caller names a directory holding the URW base35
substitutes with `Documents.Set_Standard_Font_Directory` (`share/fonts/urw-base35`, distributed separately
under AGPL-3.0 with a font exception). CID-keyed CJK fonts a document does not embed are drawn with font files
the caller names per collection and style with `Documents.Set_CJK_Font` (for example Noto Sans/Serif CJK; none
are shipped). Otherwise their text is still placed and extracted but not drawn.

## Build and test

```sh
alr build
alr test                                   # AUnit suite; nonzero exit on any failure
alr --chdir=tools build
alr --chdir=tools exec -- ./bin/check_all  # the full gate, from the repository root
```

Tested with Alire 2.1.0 and gnat_native 15.2.1 on Linux x86-64. `AGENTS.md` has the full command list.

## Documentation

| File | Content |
|---|---|
| `docs/QUICKSTART.md`, `docs/API_CHEATSHEET.md`, `docs/API.md` | Using the library |
| `docs/PDF_SUBSET.md` | Supported features, each with its tests |
| `docs/ERRORS.md` | Status values, diagnostics and how failures are classified |
| `docs/SECURITY.md` | Threat model, limits and the work-unit table |
| `docs/ARCHITECTURE.md`, `docs/SPECIFICATION.md` | Design and recorded decisions |
| `docs/TESTING.md`, `docs/SPARK.md` | Test suite, gates, fuzzing, coverage, proof |
| `docs/DEPENDENCIES.md` | Native dependencies and their findings |
| `docs/ROADMAP.md`, `docs/RELEASE_REPORT.md` | Phase status, blockers, measurements, release evidence |
| `docs/AI_GUIDE.md` | Notes for coding agents |

## License

MIT (`LICENSE`). Data compiled into the library (Adobe glyph list, CMaps and core-font metrics; Unicode
character data) keep their own licenses, listed in `NOTICE.md`, which binary distributions must include.
