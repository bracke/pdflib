# Supported PDF subset — current implementation state

Source of semantics: ISO 32000-1:2008 (PDF 1.7) and the common clauses of ISO 32000-2:2020 with the
PDF Association approved corrections current at implementation time. The normative V1 target is §3 of
`pdflib_implementation_plan.md`. This file states what the code in this repository does **today**; a row
moves to "implemented" only together with its tests (test names carry the acceptance ID).

States: **implemented** (code + passing tests), **partial** (listed limits), **not yet** (scheduled
phase), **prohibited** (never), **deferred** (not V1).

| Capability | State | Phase | Tests |
|---|---|---|---|
| Status, diagnostics, limits, contexts, cancellation | implemented | 1 | P01-* |
| Random-access file/memory source, lexer, objects, stream framing | implemented | 2 | P02-*, P04-03 |
| Filters ASCIIHex, ASCII85, RunLength, Flate (strict zlib), LZW, TIFF/PNG predictors, chains | implemented | 3 | P03-* |
| Header/tail (D6), classic tables, xref streams (W, Index, default type), hybrid /XRefStm (D4), /Prev revisions, free entries, generations, object streams, indirect /Length, linearized files read as ordinary files, `Documents.Open_File`/`Open_Memory`/`Close` | implemented | 4 | P04-* |
| Encryption detection (rejection, D7) | implemented | 4 | P04-04 |
| Catalog, page tree (D8), inherited Resources/MediaBox/CropBox/Rotate, boxes, rotation, UserUnit (D9), canonical/device transforms, Info text strings (PDFDocEncoding, UTF-16BE, UTF-8), dates, raw XMP bytes (D10), catalog /Version | implemented | 5 | P05-* |
| Content operators §11.1, Form XObjects, display lists | not yet | 6 | |
| Software rasterizer: fill, stroke, clip, surfaces, tiles | not yet | 7 | |
| Fonts TrueType/CFF/Type0/CID, encodings, CMaps, text rendering | not yet (blocked B1) | 8 | |
| Text extraction | not yet | 9 | |
| Images, DCT, CCITT, inline images, masks | not yet | 10 | |
| Colour spaces, functions 0/2/3, shadings 2/3, patterns, transparency | not yet | 11 | |
| Navigation, annotations, AcroForm data, optional content | not yet | 12 | |
| Search and selection | not yet | 13 | |
| Scripts, JavaScript, actions, Type 4 functions, TT bytecode, external I/O | prohibited | — | |
| Encryption/decryption, JPX, JBIG2, Type1 PFA/PFB, Type3 glyphs, signatures validation | deferred | — | |
