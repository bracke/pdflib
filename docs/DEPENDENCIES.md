# Dependencies

Audit of the sibling projects named in §4 of the specification, performed 2026-12-22 against the
working copies under `../`. Upstream types never appear in the pdflib public API; each dependency is
used through a `Pdflib.Internal.*` adapter that maps status and accounts resources.

| Project | Revision audited | Used by pdflib | State |
|---|---|---|---|
| zlib | b381bd8ad764761f0469e6ec3cd80513d8e459f2 (0.1.0) | FlateDecode (phase 3) | usable through streaming API; see notes |
| cryptolib | transitive via zlib | Adler-32/CRC32 only | pure Ada |
| jpeglib | 9d80be43fdd5348f83acfa5433b8f545744c119b (0.1.0-dev, 2 uncommitted files) | DCTDecode (phase 10) | usable; see notes |
| textrender | d59165ce9717f9fec090cfd794e8394f94b75276 (1.1.0) | glyph outlines (phase 8) | **blocked: upstream extension required** |
| i18n | 7e942449656da48f208d2982eea7b31a7e1fbe73 (1.1.0) | not adopted | see notes |
| project_tools | f52d6857c2fb7da97329105a1d34769b1e479d25 (0.1.0) | tools crate only | not a runtime dependency |
| aunit | 26.0.0 (Alire index) | tests crate only | |

Toolchain: `gnat_native = "=15.2.1"` (its `gnatls --version` prints `GNATLS 15.2.0`), alr 2.1.0.
Release policy: development uses root-level local path pins; the release manifest must resolve released
versions without paths (checked by `check_all` in the release lane, phase 16).

## zlib

- Pure Ada, no C sources and no linker options. The only imports are OS file primitives in
  `src/platform/*/zlib-native_files.adb` (POSIX `utimes`, `fdopen`; Win32 wide-character file calls).
  These are operating-system primitives, not foreign codecs (§4), and pdflib never calls the archive
  file APIs that use them. The library also compiles native Ada bzip2, zstd, LZMA/XZ, LZ4, PPMd,
  7z/ZIP/CAB/RAR4/ISO/cpio/ar code into the same static library. **Finding (phase 3):** the `Zlib`
  body withs `Zlib.Native_Files`, so those archive units and the OS file primitives are in pdflib's
  link closure even though pdflib calls only the inflate filter. They are native Ada and OS calls,
  not foreign codecs, so this is not a §4 blocker; `check_all` (lane "dependency link closure")
  fails if any linked unit comes from another hierarchy or if any external entry point outside the
  allowlisted OS file primitives appears in zlib or cryptolib. A possible upstream improvement is a
  codec-only zlib library project that leaves archive and file units out of the closure.
- One-shot `Inflate_With_Header (Input, Zlib_Header, Status)` verifies the strict RFC 1950 header and
  Adler-32 but has **no output limit** and **silently accepts trailing bytes**. pdflib therefore does
  not use it.
- pdflib uses the streaming `Filter_Type` (`Inflate_Init (F, Zlib_Header)`, `Translate`, `Flush`,
  `Stream_End`, `Close`) with a fixed output chunk, charging every chunk to the operation budget before
  copying. Trailing input after `Stream_End` is visible from `In_Last` and is a `Filter_Trailing_Data`
  diagnostic. Errors arrive as the exceptions `Zlib_Error` / `Status_Error` with no public status code;
  the adapter maps them to `Invalid_Document` with `Filter_Data_Corrupt`. `Filter_Type` is not
  controlled, so the adapter closes it on every path.
- Upstream improvement worth proposing (not required): a public status code on `Zlib_Error`.

## jpeglib

- Pure Ada, no imports. Decoder API: `Jpeglib.Decoding` (`Initialize`, `Read_Header`, `Header`,
  `Decode_Image`, `Decode_Raw_Components`), memory input `Jpeglib.Streams.Memory_Source`, status via
  `Jpeglib.Results.Result` (no exceptions).
- `Image_Info.Color_Model` is inferred only from component IDs; common files come back `Unknown`. The
  Adobe APP14 transform byte is not public. The adapter therefore scans APP14 itself and sets
  `Options.Color_Model` per the PDF DCTDecode rules: `/ColorTransform` (0 or 1) when present, else the
  APP14 transform byte; 3 components are YCbCr unless the transform is 0, 4 components are YCCK when the
  transform is 1 (parameter) or 2 (APP14), else CMYK. pdflib applies `/Decode` itself.
- Phase 10 links jpeglib into the library: `check_all` audits its units (`Jpeglib*`) and scans
  `../jpeglib/src` for foreign entry points (there are none). The P10 tests encode their JPEG fixtures at
  test time with `Jpeglib.Encoding` and compare against the encoder's input pixels, not against the
  decoder.
- `Max_Width` / `Max_Height` are not enforced by the decoder; the adapter checks the header dimensions
  against pdflib's image limits before allocating.
- Options are fixed at `Initialize`, so the adapter reads the header, then re-opens the memory source
  and re-initializes with the chosen options.

## textrender — blocker for phase 8

Pure Ada; no hinting bytecode is executed (hints are ignored). Gaps against §4/§13:

1. `Font.Load` accepts only a path; there is **no load from bounded memory**. pdflib must not write
   temporary font files.
2. **No raw CFF** (bare `FontFile3/Type1C` or `CIDFontType0C`) loading; CFF is parsed only as an sfnt
   table, and the parser package is private.
3. **No CFF charset / CID→GID mapping API.**
4. `Glyph_Outline` can stop early without reporting failure (budget exhaustion, and a blanket
   `exception when others => null`), so an incomplete glyph looks complete.
5. `Font` is a non-controlled record with an owned buffer; copying aliases it (pdflib wraps it in a
   limited controlled owner).
6. No choice of cmap subtable ((3,0) symbol, (1,0) Mac Roman) for PDF simple-font rules; raw table
   access (`Table_Offset`, `U16`, …) exists and is enough for pdflib to parse cmap itself.

Required upstream work (to be done in textrender's own project, with authorization): a
`Load_From_Memory` overload, a raw CFF loader (name-keyed and CID-keyed) with charset/CID mapping, and a
completion-aware `Glyph_Outline` variant returning an explicit status. Until it exists, phase 8
acceptance is blocked per §4.1 step 6; no temporary-file or C fallback is used.

## i18n

Provides UAX #15 normalization, UAX #29 segmentation and full case *mapping* (not case folding) on UTF-8
`String`, Unicode 17.0.0, but needs about 313 MB of runtime data files located through a data directory.
It has no case folding and no bidi. Requiring a runtime data directory for a document library is not
acceptable for the core, so pdflib does not depend on it; §14 search folding and NFC use a narrowly
scoped internal implementation with pinned Unicode data (phase 13), documented in `docs/SPECIFICATION.md`.

## project_tools

Used only by the tools crate (`Project_Tools.Processes`, `Files`, `Ada_Source`, `Tree_Checks`, `Gcov`,
`AUnit_Checks`, `Alire_Manifests`). Not a runtime dependency.

## messages, hostkit, ada_quality, cryptolib, guikit

- messages: not used in core; diagnostics expose stable identifiers for a consumer adapter.
- hostkit: not needed; standard `Ada.Streams.Stream_IO` suffices for caller-authorized file sources.
- ada_quality: run by the user's normal measurement process (phase 16).
- cryptolib: no direct dependency; transitive through zlib for checksums only.
- guikit: no dependency (future consumer).
