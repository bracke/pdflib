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
| Content compiler: all §11.1 operators parsed with exact arity, types and contexts; graphics state (CTM, line style, dash, device colours, alpha), paths (m l c v y h re), all painting operators, W/W* pending clips, q/Q with clip restore, ExtGState allowlist (LW LC LJ ML D CA ca; BM Normal/Compatible, SMask None, TR Identity), device colour spaces direct or by resource, Form XObjects (Matrix, BBox clip, Resources inheritance, cycle and depth checks), marked content (BMC BDC EMC MP DP), BX/EX, concatenated Contents streams; detached `Display_Lists` snapshots with visitor | implemented | 6 | P06-* |
| Content features of later phases: text showing (recorded as raw `Text_Run` only in Best_Effort), shadings, colour spaces other than those of phase 10, patterns, blend modes, soft masks, transparency groups, optional content, clipping text modes | partial: Unsupported_Feature in Strict; Best_Effort omits/records and reports Incomplete_Rendering, never complete | 8, 11–12 | P06-02 |
| Actions (OpenAction, AA, JavaScript name tree) and PostScript XObjects detected and never run (`Active_Content_Ignored`) | implemented | 6 | P06-04 |
| Software rasterizer: adaptive device-space flattening (0.125 px, bounded depth and segment budget, exact chord culling outside the region), nonzero/even-odd fills on a fixed global sample grid (1, 4, 16 or 64 samples; half-open edges at sample centers), strokes built in user space (butt/round/square caps, miter/round/bevel joins, miter fallback, dash phase, zero-length dash dots, degenerate subpaths, nonuniform transforms, zero-width one-pixel hairlines), sample-exact clip intersection with q/Q restore, page-box clip, source-over with constant alpha, DeviceGray/RGB, naive DeviceCMYK (Approximate_Colour); RGBA8 premultiplied and RGB8 surfaces, `Render`, `Render_Tile`, `Render_Into` (validated stride/size, untouched padding, transactional), `Thumbnail`; tiles bit-identical to whole renders | implemented | 7 | P07-* |
| Fonts TrueType/CFF/Type0/CID, encodings, CMaps, text rendering | not yet (blocked B1) | 8 | |
| Text extraction | not yet | 9 | |
| Image XObjects and inline images (BI/ID/EI with abbreviations; unfiltered data delimited by exact length, filtered data by the first of at most 32 `EI` candidates that decodes to exactly the image's samples, else an error); dimensions, pixel count and decoded size validated before decoding; BitsPerComponent 1/2/4/8/16 with byte-aligned rows and exact sample counts; Decode arrays; Interpolate (bilinear) or nearest sampling at pixel centers; colour spaces DeviceGray/RGB/CMYK (direct, by resource, inline abbreviations), Indexed over a device base, ICCBased through N or its device Alternate (`ICC_Profile_Not_Applied`); stencil masks (ImageMask, Decode [0 1]/[1 0]) in the fill colour; colour-key Mask arrays on raw samples; explicit Mask streams and DeviceGray SMask (with Matte) at their own resolution; DCTDecode through jpeglib (gray, RGB/YCbCr, CMYK/YCCK; ColorTransform; baseline and progressive; dimensions and components must match the dictionary); native CCITTFaxDecode (K < 0, = 0, > 0, EncodedByteAlign, EndOfLine, EndOfBlock, Rows, BlackIs1); images decoded once per display list | implemented | 10 | P10-* |
| Image features of later phases: optional content on images (/OC), soft-mask groups (SMask in ExtGState) | Unsupported_Feature in Strict; Best_Effort omits with `Unsupported_Visible_Content` | 11–12 | P10-05 |
| JPXDecode, JBIG2Decode images | Unsupported_Feature in Strict; Best_Effort omits with `Unsupported_Visible_Content` (deferred) | — | P10-05 |
| Colour spaces, functions 0/2/3, shadings 2/3, patterns, transparency | not yet | 11 | |
| Navigation, annotations, AcroForm data, optional content | not yet | 12 | |
| Search and selection | not yet | 13 | |
| Scripts, JavaScript, actions, Type 4 functions, TT bytecode, external I/O | prohibited | — | |
| Encryption/decryption, JPX, JBIG2, Type1 PFA/PFB, Type3 glyphs, signatures validation | deferred | — | |
