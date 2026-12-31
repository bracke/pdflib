# Dependencies

Audit of the sibling projects named in §4 of the specification, performed 2026-12-22 against the
working copies under `../`. Upstream types never appear in the pdflib public API; each dependency is
used through a `Pdflib.Internal.*` adapter that maps status and accounts resources.

| Project | Revision audited | Used by pdflib | State |
|---|---|---|---|
| zlib | b381bd8ad764761f0469e6ec3cd80513d8e459f2 (0.1.0) | FlateDecode (phase 3) | usable through streaming API; see notes |
| cryptolib | def40e3 (0.1.0-dev + `CryptoLib.RC4`, added for pdflib) | decryption (D24): MD5, SHA-256/384/512, AES-CBC, RC4; zlib uses its Adler-32/CRC32 | pure Ada; pinned by path (`../cryptolib`); used by `Pdflib.Internal.Security` only |
| jpeglib | b4bf967 (0.1.0-dev + upstream extensions for pdflib: 55dd4db cooperative cancellation; JPEG 2000 and JBIG2 decoders, merged at f1fcf6c; the JBIG2 extended template d3dcc08, JPEG 2000 resolution reduction 6fb6692, JPX files c063ae2; 32-bit tile planes, `Decode_Tiles` and `Working_Bytes_Needed` 0050ac1; decode-time `Max_Width`/`Max_Height` 65d14a7; T.81 conformance fixes a16e29b, 338c0ef, 6532fc9; progressive coefficient clearing 4fcedb0; DC/EOB decision c4b179c; 64 KiB stack bound d5d429b, b4bf967) | DCTDecode (phase 10), JPXDecode and JBIG2Decode (D19) | usable; see notes |
| textrender | 3db6a70 (1.1.0 + upstream extensions for pdflib: d0d72bf, b688ae4, 3a4fba5, fcb8eb9, e0626ae, 1217796, 049c698, 36bea28, 11375a1 and 3db6a70) | glyph outlines (phase 8), vertical forms by language system (D31) | pinned by path (`../textrender`, all crates); used by `Pdflib.Internal.Fonts` only |
| imagelib | 093a990 (0.1.0-dev) | sbix TIFF glyphs (D20) | pinned by path (`../imagelib`, all crates); used by `Pdflib.Internal.Glyph_Pictures` only |
| giflib | 7dd7976 (0.1.0-dev) | none directly; imagelib needs it | pinned by path (`../giflib`, all crates) |
| i18n | 7e942449656da48f208d2982eea7b31a7e1fbe73 (1.1.0) | not adopted | see notes |
| project_tools | f52d6857c2fb7da97329105a1d34769b1e479d25 (0.1.0) | tools crate only | not a runtime dependency |
| aunit | 26.0.0 (Alire index) | tests crate only | |

Toolchain: `gnat_native = "=15.2.1"` (its `gnatls --version` prints `GNATLS 15.2.0`), alr 2.1.0.
Release policy: development uses root-level local path pins; the release manifest must resolve released
versions without paths (checked by `check_all` in the release lane, phase 16).

## zlib

- Pure Ada, no C sources and no linker options. The only imports are OS file primitives in
  `src/platform/*/zlib-native_files.adb` and `src/zlib-archive_unix.adb` (POSIX `utimes`, `fdopen`,
  the `*at` calls, `statx`, `readlink`, `fchmod`, `lchown`, extended attributes; Win32 wide-character
  file calls and handle queries) and the Linux CPU feature query `getauxval` of its XZ acceleration.
  These are operating-system primitives, not foreign codecs (§4), and pdflib never calls the archive
  file APIs that use them. The library also compiles native Ada bzip2, zstd, LZMA/XZ, LZ4, PPMd,
  7z/ZIP/CAB/RAR4/ISO/cpio/ar code into the same static library. **Finding (phase 3):** the `Zlib`
  body withs `Zlib.Native_Files`, so those archive units and the OS file primitives are in pdflib's
  link closure even though pdflib calls only the inflate filter. They are native Ada and OS calls,
  not foreign codecs, so this is not a §4 blocker; `check_all` (lane "dependency link closure")
  fails if any linked unit comes from another hierarchy or if any external entry point outside the
  allowlisted OS file primitives, compiler intrinsics (`__builtin_*`, instructions the compiler emits
  for zlib's Zstandard codec, with no library behind them), `getauxval` and the macOS clock
  `clock_gettime_nsec_np` appears in zlib or cryptolib. A possible upstream improvement is a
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
- pdflib requires `zlib = "^0.1.0"` (as Files does), so an unpinned build can never resolve to the
  system C library (1.3.x), which §4 forbids.
- **Finding (phase 15), fixed upstream in zlib 64325f2:** `Zlib.Deflate` at levels 8-9 was quadratic on
  repetitive input (100 KB with a 37-byte period took 64 s), and its output was larger than level 6's
  (100 KB of zeros: 313 bytes against 245). The causes were a match-chain walk that only stopped early
  at distances up to 4, and a Huffman length builder that ignored frequencies. Both are fixed: the
  same input now takes 0.17 s, and level 9 is never larger than level 6 on the inputs measured (every
  level is smaller: 197 bytes for those zeros). zlib 8cad8f6 also tokenizes each block once instead of
  three times, so level 9 takes about 1.0 s on 500 KB of Ada source (it was 3.5 s). pdflib only
  inflates at run time, so the library was never affected.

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
- Cancellation (B2, resolved upstream in 55dd4db): `Decoding.Options.Continue` is a function without
  arguments that jpeglib calls each 4,096 input bytes and each reconstruction row. The adapter's
  function finds the decoding task's operation through `Ada.Task_Attributes` and polls its token and
  deadline; a False answer ends the decode with `Operation_Cancelled`, and the adapter returns the
  operation's `Cancelled` status with its diagnostic and releases the pixel reservation.
- JPEG 2000 and JBIG2 (SPECIFICATION D19) were added to jpeglib for pdflib, in jpeglib's own project with
  the user's authorization: the shared MQ arithmetic decoder (5d7d4b5, checked against the T.88 Annex H.2
  sequence), `Jpeglib.JPEG2000` (Part 1; tested against OpenJPEG 2.5.0 and ffmpeg 6.1.1) and
  `Jpeglib.JBIG2` (T.88 generic decoding procedures; a T.88 test encoder whose streams Poppler 24.02 and
  MuPDF 1.23.10 decode in jpeglib's gate), merged at f1fcf6c. Both return failures as values, check
  caller-visible limits before allocating, and poll `Options.Continue` like the JPEG decoder, so the
  adapters use the same task-attribute polling. jpeglib's JBIG2 output uses 1 for black; the adapter
  inverts it for PDF.
- Later jpeglib commits, also for pdflib: the extended generic template of T.88 Amendment 2 (d3dcc08),
  JPEG 2000 resolution reduction (`Options.Reduce`, `Read_Reduced_Header`, 6fb6692) and the JPX file
  format's first codestream (Annex M of ISO/IEC 15444-2, c063ae2). pdflib uses resolution reduction for
  `Display_Lists.Build`'s `Image_Resolution` (SPECIFICATION D26), and for JPEG images `IDCT_Scaling`.
- jpeglib 0050ac1, for pdflib's memory bounds (SPECIFICATION D27): tile-component planes of 32 bits where
  a bound derived from the codestream proves no overflow (64 bits otherwise), `Decode_Tiles`, which hands
  each tile to the caller without a whole-image buffer, and `Working_Bytes_Needed`, the exact working
  memory a decode will hold. pdflib reserves that figure, its own copy of the compressed data and its
  2-byte sample planes as operation work before decoding.
- jpeglib 65d14a7: a decode now enforces `Limits.Max_Width` and `Max_Height`, which pdflib's DCT adapter sets
  from its own image limits (before, only `Max_Pixels` held), and requires the output view's format to be
  `Options.Output_Format`, which the adapter already passes.
- jpeglib a16e29b: T.81 conformance fixes to the encoder headers, the DCT entropy coders, lossless coding
  (Annex H restarts, predictors 5-7, point transform, the arithmetic lossless model) and the decoder's
  colour-model inference (libjpeg 9 order). pdflib's DCT adapter sets `Color_Model` itself from
  `/ColorTransform` and the component count, so the new inference does not change its output; lossless
  JPEG does not occur in PDF's DCTDecode.
- jpeglib 338c0ef: hierarchical decoding reconstructs differential frames (Annex J), sequential scans
  that code the components out of frame order decode correctly (they came out swapped), lossless Ah other
  than 0 is refused, lossless coding covers precisions 2 to 16, and the decoder's lossless samples live on
  the heap. For pdflib only the scan-order fix can change output: a DCTDecode image whose separate scans
  come in another order than its frame header now decodes with the right colours. pdflib still decodes
  8-bit DCT frames only (`Info.Precision /= 8` is refused), so the widened `Sample_Precision` does not reach
  it.
- jpeglib 6532fc9: each DCT component is dequantized with the table its destination held when the first
  scan containing it began (T.81 B.2.2). For pdflib this can change output: a DCTDecode image that defines
  or redefines a table between scans now decodes with the right table (it was refused or decoded with the
  old one), and one that changes a component's table before another of its scans is refused with
  `Table_Invalid_Definition`, which pdflib's DCT adapter reports as `Filter_Data_Corrupt` with status
  `Invalid_Document`, as for any other corrupt DCT stream.
- jpeglib 4fcedb0 and c4b179c do not change pdflib's output. 4fcedb0 makes `Decode_Coefficients` clear a
  progressive frame's blocks before its first scan; pdflib decodes DCT images to samples, never through
  `Decode_Coefficients`. c4b179c corrects the end-of-block decision in a DC/EOB block decoder that only
  jpeglib's tests use.
- jpeglib d5d429b and b4bf967 keep its large decoder records and input-sized working arrays on the heap, so
  every decode and encode path runs in a 64 KiB task stack (measured peak 40 KiB on x86_64 Linux, was up to
  344 KiB); jpeglib's stack_budget test holds it. Decoded samples and errors are unchanged. pdflib decodes
  DCT, JPEG 2000 and JBIG2 images in the caller's task, so a caller needs that much less stack.

## textrender — phase 8 font outlines

Pure Ada; no hinting bytecode is executed (hints are ignored). The gaps found against §4/§13 at
d59165c were closed upstream, in textrender's own project with the user's authorization, by commit
d0d72bf ("fonts from memory, bare CFF, CFF charsets, outline status"):

1. Memory loading: `Textrender.Fonts.Load_From_Memory (F, Data, Face_Index)` (bytes are copied;
   no temporary files).
2. Raw CFF: `Load_CFF (F, Data)` for bare `FontFile3 /Type1C` and `/CIDFontType0C`, name-keyed and
   CID-keyed; `Font_Matrix` gives the FontMatrix (units per em follow from it).
3. Charsets: `Glyph_Of_Name`, `Glyph_Name`, `Glyph_Of_CID`, `CID_Of_Glyph`, `CFF_Encoding`,
   `Glyph_Of_Code` (StandardEncoding and custom encodings with supplements; the predefined Expert
   encoding and Expert charsets are not mapped).
4. Completion: a `Glyph_Outline` overload with `Outline_Status` (`Outline_Complete`,
   `Outline_No_Such_Glyph`, `Outline_Budget_Exhausted`, `Outline_Limit_Exceeded`,
   `Outline_Malformed`); an exception raised by the caller's `Emit` propagates.

Still handled on the pdflib side:

5. `Font` is a non-controlled record with an owned buffer; copying aliases it, so pdflib wraps it in
   a limited controlled owner and never copies it.
6. No choice of cmap subtable ((3,0) symbol, (1,0) Mac Roman) for PDF simple-font rules; pdflib parses
   cmap itself through `Table_Offset`, `Table_Length` and `Byte_At`.
7. Bare CFF fonts have no hmtx; pdflib places glyphs by the PDF widths (as §13.2 requires anyway).
8. textrender refuses an sfnt without a cmap table, which CIDFontType2 programs often are; pdflib
   adds an empty (3,1) cmap to its own copy before loading (the glyphs are chosen through the
   CIDToGIDMap, or the code, never through that table).

Closed upstream later, by textrender commit b688ae4 ("caller-supplied CFF charstring bounds"):

9. A `Glyph_Outline` variant taking `Charstring_Bounds` (operators of the whole glyph, seac components
   included, and subroutine nesting up to `Max_Allowed_Nesting` = 64); pdflib passes the profile's
   `Glyph_Operations` and `Glyph_Subroutine_Depth` (at most 10 in `Maximum_Profile`).

Added upstream by textrender commit 3a4fba5 ("Type 1 fonts from memory"), with the user's authorization
(SPECIFICATION D13):

10. `Load_Type1 (F, Data, Clear_Length)` reads a PFB, a PFA or a PDF FontFile stream: binary or
    hexadecimal eexec, the clear-text /Length1 when it ends at eexec. Only /FontMatrix, /Encoding,
    /lenIV, /Subrs and /CharStrings are read; no PostScript is run. Its glyphs draw from Type 1
    charstrings under the same `Charstring_Bounds` and point budget as CFF, with the flex and
    hint-replacement OtherSubrs handled natively; any other OtherSubr returns its arguments. On the
    URW base35 fonts every glyph of the text faces equals the same font's OpenType CFF outline.

Added upstream by textrender commit fcb8eb9 ("embedded bitmap strikes (EBLC/EBDT)"), with the user's
authorization (SPECIFICATION D15):

11. `Coverage_Bitmap_For` and `Read_Coverage` read EBLC/EBDT (and bloc/bdat) strikes: index formats 1–5,
    image formats 1, 2, 5, 6, 7, 8, 9 (composites one level deep), 1, 2, 4 and 8-bit coverage; data must
    lie within the EBDT table. Fonts with such strikes and no outlines load and are `Is_Bitmap_Only`;
    `Colour_Bitmap.Source` now tells CBDT bearings (top-left) from sbix ones (bottom-left origin).

Added upstream by textrender commit e0626ae, with the user's authorization (SPECIFICATION D20):

12. `Colour_Bitmap_For (F, Glyph, Size, Any_Format => True)` also offers sbix "jpg " and "tiff" pictures
    (`Jpeg_Colour_Image`, `Tiff_Colour_Image`), their size read from the JPEG frame header or the first
    TIFF image directory; without `Any_Format` only PNG is offered, as before, so other callers that
    decode PNG alone are unaffected.

Added upstream by textrender commits 049c698 and 36bea28, with the user's authorization (SPECIFICATION D31):

13. `Vertical_Glyph (F, Glyph)` and `Has_Vertical_Forms (F)` read GSUB single substitutions (lookup type
    1, formats 1 and 2, also behind type 7 Extension lookups) of the `vrt2` feature, else `vert`, from the
    DFLT script's default language system or, when it names neither, every script's default language
    system; indexed once at load, every subtable, coverage table and substitute bounded by the GSUB table
    and the glyph count (malformed data substitutes nothing). No other GSUB lookup is read.

Added upstream by textrender commit 11375a1 (on its branch feat/lang), with the user's authorization
(SPECIFICATION D31):

14. `Vertical_Glyph (F, Glyph, Language)` and `Has_Vertical_Forms (F, Language)` take an optional
    OpenType language system tag (`Language_Tag`, default `Default_Language`: the behaviour of item 13).
    A language reads the language system records of its tag first (the DFLT script's, else every
    script's), and the default language systems only when no such record names `vrt2` or `vert`; a
    language system's required feature counts. `Prepare_Vertical_Forms (F, Language)` reads one
    language's subtables once; pdflib calls it when it loads a CJK substitute for vertical writing.

Changed upstream by textrender commit 3db6a70, with the user's authorization (SPECIFICATION D31):

15. `Vertical_Glyph` applies `vert` to a glyph that the font's `vrt2` leaves alone, so a form a font has
    only under `vert` (Noto CJK's fullwidth colon) is drawn; `vert` is not applied after a `vrt2`
    substitution. This changes pdflib's output for such glyphs.

## imagelib and giflib

- Pure Ada, no imports (checked by `check_all`'s link-closure lane, which scans `../imagelib/src` and
  `../giflib/src`). imagelib decodes many formats from memory to straight-alpha RGBA under explicit
  `Limits` (side, pixels, input bytes), returning an `Outcome` rather than raising; it has no cooperative
  cancellation, so pdflib uses it only for sbix TIFF glyphs, whose size the profile's image limits bound
  before the decode starts.
- Its private codec packages are not visible to pdflib, so `Pdflib.Internal.Glyph_Pictures` calls the
  public `Imagelib.Decode`, which picks a decoder by `Detect`. pdflib calls it only when `Detect` says
  TIFF, so the SVG renderer (which looks up system fonts) and `Decode_File` (which reads files) are
  linked but never reached from a document.
- giflib is a dependency of imagelib only. Its library project warns at build time that some internal
  units are not in its interface set; that is giflib's own build configuration and does not affect
  pdflib.

## i18n

Provides UAX #15 normalization, UAX #29 segmentation and full case *mapping* (not case folding) on UTF-8
`String`, Unicode 17.0.0, but needs about 313 MB of runtime data files located through a data directory.
It has no case folding and no bidi. Requiring a runtime data directory for a document library is not
acceptable for the core, so pdflib does not depend on it; §14 search folding and NFC use a narrowly
scoped internal implementation with pinned Unicode data (phase 13), documented in `docs/SPECIFICATION.md`:
`Pdflib.Internal.Unicode`, over tables that `tools/bin/import_assets` compiles from the Unicode 17.0.0
UCD files in `share/data/unicode` (UnicodeData, CompositionExclusions, CaseFolding, PropList; Unicode
License v3; checksums in `share/ASSETS.md`). They are byte-identical to the copies i18n pins.

## project_tools

Used only by the tools crate (`Project_Tools.Processes`, `Files`, `Ada_Source`, `Tree_Checks`, `Gcov`,
`AUnit_Checks`, `Alire_Manifests`). Not a runtime dependency.
**Finding (phase 15), fixed upstream in project_tools 7cecd4c:** `Project_Tools.Gcov.Parse_Lines_Executed_Output`
credited gcov's closing overall "Lines executed" line, which follows no "File" line, to the last file
read; with a source prefix that file could be a library unit, inflating its total (34.56 % instead of
90.30 % was reported). Each file now contributes only the first "Lines executed" line after its "File"
line, and `tools/check_coverage` passes gcov's raw output to it. Its own per-file report still reads
only File/Lines pairs.

The tools crate also names `jpeglib` (pdflib's own dependency) because `fuzz_pdf` links the shared test
sources, which build JPEG seeds.

## messages, hostkit, ada_quality, cryptolib, guikit

- messages: not used in core; diagnostics expose stable identifiers for a consumer adapter.
- hostkit: not needed; standard `Ada.Streams.Stream_IO` suffices for caller-authorized file sources.
- ada_quality: run by the user's normal measurement process (phase 16).
- cryptolib: a direct dependency since D24, for decrypting the standard security handler; also
  transitive through zlib for checksums. RC4 was added upstream (cryptolib def40e3) as a legacy cipher
  for reading old files; its SECURITY.md says so.
- guikit: no dependency (future consumer).
